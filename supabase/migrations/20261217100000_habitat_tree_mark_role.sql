-- Habitat trees as a third mark role (owner 2026-12-17, OD-089).
--
-- A habitat tree is kept for good (habitat, deadwood; the retention of
-- ProSilva-style marking), unlike a crop tree, which is favoured for timber.
-- Applying a plan spares habitat trees exactly as it spares crop trees: no
-- removal mark, skid road, windthrow or biotic area takes them.

ALTER TABLE management.tree_marks DROP CONSTRAINT IF EXISTS tree_marks_role_check;
ALTER TABLE management.tree_marks ADD CONSTRAINT tree_marks_role_check
    CHECK (role IN ('crop_tree', 'removal', 'habitat_tree'));

COMMENT ON COLUMN management.tree_marks.role IS
    'crop_tree = crop tree (Zukunftsbaum), stays and is favoured; removal = marked for removal; habitat_tree = kept for good as a habitat tree. apply_plan never harvests a crop or habitat tree.';

CREATE OR REPLACE FUNCTION management.apply_plan(
    p_plan_id    integer,
    p_event_date date DEFAULT current_date,
    p_entered_by text DEFAULT NULL)
RETURNS TABLE (harvest_cause text, n_trees integer)
LANGUAGE plpgsql SECURITY DEFINER SET search_path = pg_catalog, extensions AS $$
DECLARE
    f        record;
    who      text := COALESCE(auth.uid()::text, p_entered_by, 'system');
    ev_id    integer;
    harv_id  integer;
    post_id  integer;
    cols     text;
BEGIN
    SELECT fk.plan_id, fk.state, fk.description, fk.base_variant_id, a.location_id
      INTO f
      FROM management.plans fk JOIN management.areas a ON a.area_id = fk.area_id
     WHERE fk.plan_id = p_plan_id
       FOR UPDATE OF fk;
    IF NOT FOUND THEN
        RAISE EXCEPTION 'Plan #% existiert nicht.', p_plan_id;
    END IF;
    IF NOT (management.can_edit_plan(p_plan_id) OR trees.may_resolve_tree_changes()) THEN
        RAISE EXCEPTION 'Keine Berechtigung, Plan #% anzuwenden.', p_plan_id USING ERRCODE = '42501';
    END IF;
    IF f.state = 'applied' THEN
        RAISE EXCEPTION 'Plan #% wurde bereits angewandt.', p_plan_id;
    END IF;

    SELECT tree_status_id INTO harv_id FROM trees.tree_status WHERE tree_status_name = 'harvested';

    INSERT INTO shared.management_events
           (location_id, event_type, event_date, description, performed_by, created_by)
    VALUES (f.location_id, 'harvesting', p_event_date,
            'Plan #' || p_plan_id || COALESCE(': ' || f.description, ''), who, who)
    RETURNING management_event_id INTO ev_id;

    DROP TABLE IF EXISTS _harvest;
    CREATE TEMP TABLE _harvest ON COMMIT DROP AS
    WITH cand AS (
        SELECT tt.tree_entity_id, 'planned'::text AS cause, 1 AS prio
          FROM management.tree_marks tt
         WHERE tt.plan_id = p_plan_id AND tt.role = 'removal'
        UNION ALL
        SELECT c.tree_entity_id,
               CASE ft.feature_type_id WHEN 1 THEN 'skid_road' WHEN 2 THEN 'windthrow' ELSE 'biotic' END,
               1 + ft.feature_type_id
          FROM management.features ft
          JOIN trees.v_trees_current c
            ON c.location_id = f.location_id
           AND CASE WHEN ft.feature_type_id = 1
                    THEN st_dwithin(c."position"::geography, ft.geom::geography,
                                    COALESCE(ft.skid_width_m, 0) / 2.0)
                    ELSE st_within(c."position", ft.geom) END
         WHERE ft.plan_id = p_plan_id AND ft.feature_type_id IN (1, 2, 3)
    ), pick AS (
        SELECT DISTINCT ON (cand.tree_entity_id) cand.tree_entity_id, cand.cause
          FROM cand
         WHERE cand.tree_entity_id NOT IN (
                   SELECT z.tree_entity_id FROM management.tree_marks z
                    WHERE z.plan_id = p_plan_id AND z.role IN ('crop_tree', 'habitat_tree'))
         ORDER BY cand.tree_entity_id, cand.prio
    )
    SELECT p.tree_entity_id, p.cause, c.tree_id, c.tree_status_id, c.location_id
      FROM pick p
      JOIN trees.v_trees_current c ON c.tree_entity_id = p.tree_entity_id
     WHERE NOT c.is_harvested
       AND NOT EXISTS (SELECT 1 FROM trees.tree_changes oc
                        WHERE oc.tree_entity_id = p.tree_entity_id
                          AND oc.attribute = 'tree_status_id'
                          AND oc.state IN ('active', 'conflict'));

    INSERT INTO shared.management_events_trees (management_event_id, tree_id, harvest_cause, plan_id)
    SELECT ev_id, h.tree_id, h.cause, p_plan_id FROM _harvest h;

    INSERT INTO trees.tree_changes
           (tree_entity_id, location_id, base_tree_id, attribute, old_value, new_value,
            kind, source, event_date, plan_id, management_event_id, created_by)
    SELECT h.tree_entity_id, h.location_id, h.tree_id, 'tree_status_id',
           to_jsonb(h.tree_status_id), to_jsonb(harv_id),
           'harvest', 'app', p_event_date, p_plan_id, ev_id, who
      FROM _harvest h;

    INSERT INTO shared.variants (location_id, scenario_id, variant_type_id, variant_name,
                                 simulation_year, sort_order, parent_variant_id, description)
    SELECT b.location_id, b.scenario_id, vt.variant_type_id, 'plan_' || p_plan_id || '_post_harvest',
           extract(year FROM p_event_date)::integer,
           (SELECT max(v.sort_order) + 1 FROM shared.variants v
             WHERE v.location_id = b.location_id AND v.scenario_id = b.scenario_id),
           b.variant_id,
           'Nach der Ernte von Plan #' || p_plan_id || COALESCE(': ' || f.description, '')
      FROM shared.variants b JOIN shared.variant_types vt ON vt.variant_type_name = 'post_harvest'
     WHERE b.variant_id = f.base_variant_id
    RETURNING variant_id INTO post_id;

    -- Copy every stored column, so a column added to trees later comes along
    SELECT string_agg(quote_ident(column_name), ', ' ORDER BY ordinal_position) INTO cols
      FROM information_schema.columns
     WHERE table_schema = 'trees' AND table_name = 'trees' AND is_generated = 'NEVER'
       AND column_name NOT IN ('tree_id', 'variant_id', 'parent_tree_id', 'variant_type_id',
                               'created_at', 'updated_at', 'created_by', 'updated_by');
    EXECUTE format(
        'INSERT INTO trees.trees (variant_id, parent_tree_id, variant_type_id, created_by, %s)
         SELECT $1, t.tree_id, v.variant_type_id, $2, t.%s
           FROM trees.trees t, shared.variants v
          WHERE t.variant_id = $3 AND v.variant_id = $1
            AND t.tree_entity_id NOT IN (SELECT c.tree_entity_id FROM trees.v_trees_current c
                                          WHERE c.location_id = t.location_id AND c.is_harvested)',
        cols, replace(cols, ', ', ', t.'))
    USING post_id, who, f.base_variant_id;

    SELECT string_agg(quote_ident(column_name), ', ' ORDER BY ordinal_position) INTO cols
      FROM information_schema.columns
     WHERE table_schema = 'trees' AND table_name = 'stems' AND is_generated = 'NEVER'
       AND column_name NOT IN ('stem_id', 'tree_id', 'created_at', 'updated_at');
    EXECUTE format(
        'INSERT INTO trees.stems (tree_id, %s)
         SELECT n.tree_id, s.%s FROM trees.trees n JOIN trees.stems s ON s.tree_id = n.parent_tree_id
          WHERE n.variant_id = $1',
        cols, replace(cols, ', ', ', s.'))
    USING post_id;

    UPDATE management.plans SET state = 'applied', post_harvest_variant_id = post_id
     WHERE plan_id = p_plan_id;

    RETURN QUERY SELECT h.cause, count(*)::integer FROM _harvest h GROUP BY h.cause ORDER BY 1;
END;
$$;
