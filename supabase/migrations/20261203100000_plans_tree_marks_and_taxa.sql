-- =============================================================================
-- Mirrored to docker/volumes/db/init/91-plans-tree-marks-and-taxa.sql.
-- Tests: tests/automated/integration/migrations/91-plans-tree-marks-and-taxa.test.sql
-- Not yet reviewed by the repo owner (twinfrontend, 2026-12-03).
-- =============================================================================
-- Planning vocabulary of the app ("plan" instead of "fork"), and shared.species
-- renamed to shared.taxa
-- =============================================================================
-- Decided by the owner on 2026-12-03:
--
--   management.forks            -> management.plans
--   fork_id (every table/view)  -> plan_id
--   management.fork_locks       -> management.plan_locks
--   fork_lock_acquire/_heartbeat/_release -> plan_lock_*  (management and public)
--   management.apply_fork()     -> management.apply_plan()
--   management.can_edit_fork()  -> management.can_edit_plan()
--   forks.is_committed          -> plans.status, 'open' | 'applied'
--   management.thinning_trees   -> management.tree_marks
--   management.thinning_runs    -> management.thinning_parameters
--   tree_marks.role 'z'         -> 'crop_tree'
--   z_tree_entity_id            -> crop_tree_entity_id
--   public planning views       -> all prefixed management_:
--       management_forks        -> management_plans
--       thinning_trees          -> management_tree_marks
--       thinning_runs           -> management_thinning_parameters
--       thinning_open           -> management_thinning_open
--       fork_locks              -> management_plan_locks
--   shared.species              -> shared.taxa. The API view public.species
--                                  keeps its name; species_id columns stay.
--
-- Constraint, index, sequence, trigger and policy names follow the new table
-- names. Rows already in shared.audit_log_management get the new table name;
-- the row snapshots in shared.audit_log (old_value/new_value) are history and
-- keep the keys they were written with (fork_id, is_committed, role 'z').
--
-- Consumers:
--   * twinfrontend (Shiny app): adapted in the same change.
--   * qfield-forest-twin: reads public.species only (name kept); its e2e test
--     queried shared.species and is adapted.
--   * digital-twin-dashboard reads shared.species directly
--     (shared/queries.R) and is NOT adapted here (owner's decision); it fails
--     on that query until it reads shared.taxa.
--   * silva-connector mentions shared.species in a comment only.
-- Migrations 87, 89 and 90 and their tests describe the schema before this
-- change and are left as they are.
-- =============================================================================


-- -----------------------------------------------------------------------------
-- 0. Drop what exposes or hard-codes the old names
-- -----------------------------------------------------------------------------
-- Views: a renamed column keeps its old name in a view's output, so every view
-- that shows fork_id / is_committed / z_tree_entity_id is rebuilt below.
DROP VIEW IF EXISTS public.fork_locks;
DROP VIEW IF EXISTS public.thinning_open;
DROP VIEW IF EXISTS public.thinning_trees;
DROP VIEW IF EXISTS public.thinning_runs;
DROP VIEW IF EXISTS public.management_forks;
DROP VIEW IF EXISTS public.management_features;
DROP VIEW IF EXISTS public.management_events_trees;
DROP VIEW IF EXISTS public.tree_change_conflicts;
DROP VIEW IF EXISTS public.tree_changes;
DROP VIEW IF EXISTS trees.v_tree_change_conflicts;
DROP VIEW IF EXISTS management.v_fork_locks;
DROP VIEW IF EXISTS management.v_thinning_open;

-- Functions whose parameter names change cannot be replaced in place.
DROP FUNCTION IF EXISTS public.fork_lock_acquire(integer, text, interval);
DROP FUNCTION IF EXISTS public.fork_lock_heartbeat(integer, text);
DROP FUNCTION IF EXISTS public.fork_lock_release(integer, text);
DROP FUNCTION IF EXISTS management.fork_lock_acquire(integer, text, text, interval);
DROP FUNCTION IF EXISTS management.fork_lock_heartbeat(integer, text);
DROP FUNCTION IF EXISTS management.fork_lock_release(integer, text);
DROP FUNCTION IF EXISTS management.apply_fork(integer, date, text);

-- Policies that call can_edit_fork() or carry "fork"/"thinning" in their name.
-- Recreated in section 5.
DO $$
DECLARE
    p record;
BEGIN
    FOR p IN
        SELECT pol.polname, n.nspname, c.relname
          FROM pg_policy pol
          JOIN pg_class c ON c.oid = pol.polrelid
          JOIN pg_namespace n ON n.oid = c.relnamespace
         WHERE n.nspname = 'management'
           AND c.relname IN ('forks', 'fork_locks', 'features', 'thinning_trees', 'thinning_runs')
           AND pol.polname <> 'Dataset access level'
    LOOP
        EXECUTE format('DROP POLICY %I ON %I.%I', p.polname, p.nspname, p.relname);
    END LOOP;
END $$;
DROP FUNCTION IF EXISTS management.can_edit_fork(integer);

-- Row audit triggers: their arguments name the key column (fork_id).
-- Recreated in section 6.
DROP TRIGGER IF EXISTS trigger_forks_audit_row ON management.forks;
DROP TRIGGER IF EXISTS trigger_thinning_trees_audit_row ON management.thinning_trees;
DROP TRIGGER IF EXISTS trigger_thinning_runs_audit_row ON management.thinning_runs;


-- -----------------------------------------------------------------------------
-- 1. Renames
-- -----------------------------------------------------------------------------
-- Guarded, so the file can run twice. Each entry: kind, schema, old, new,
-- and for constraints/columns/triggers the table they belong to.
DO $$
DECLARE
    r record;
BEGIN
    -- Tables
    FOR r IN SELECT * FROM (VALUES
        ('management', 'forks',          'plans'),
        ('management', 'fork_locks',     'plan_locks'),
        ('management', 'thinning_trees', 'tree_marks'),
        ('management', 'thinning_runs',  'thinning_parameters'),
        ('shared',     'species',        'taxa')
    ) AS v(sch, old, new) LOOP
        IF to_regclass(format('%I.%I', r.sch, r.old)) IS NOT NULL
           AND to_regclass(format('%I.%I', r.sch, r.new)) IS NULL THEN
            EXECUTE format('ALTER TABLE %I.%I RENAME TO %I', r.sch, r.old, r.new);
        END IF;
    END LOOP;

    -- Columns
    FOR r IN SELECT * FROM (VALUES
        ('management', 'plans',                   'fork_id',          'plan_id'),
        ('management', 'plan_locks',              'fork_id',          'plan_id'),
        ('management', 'features',                'fork_id',          'plan_id'),
        ('management', 'tree_marks',              'fork_id',          'plan_id'),
        ('management', 'tree_marks',              'z_tree_entity_id', 'crop_tree_entity_id'),
        ('management', 'thinning_parameters',     'fork_id',          'plan_id'),
        ('shared',     'management_events_trees', 'fork_id',          'plan_id'),
        ('shared',     'audit_log_management',    'fork_id',          'plan_id'),
        ('trees',      'tree_changes',            'fork_id',          'plan_id')
    ) AS v(sch, tbl, old, new) LOOP
        IF EXISTS (SELECT 1 FROM information_schema.columns
                    WHERE table_schema = r.sch AND table_name = r.tbl AND column_name = r.old) THEN
            EXECUTE format('ALTER TABLE %I.%I RENAME COLUMN %I TO %I', r.sch, r.tbl, r.old, r.new);
        END IF;
    END LOOP;

    -- Constraints
    FOR r IN SELECT * FROM (VALUES
        ('management', 'plans',                   'forks_pkey',                         'plans_pkey'),
        ('management', 'plans',                   'forks_area_id_fkey',                 'plans_area_id_fkey'),
        ('management', 'plans',                   'forks_base_variant_id_fkey',         'plans_base_variant_id_fkey'),
        ('management', 'plans',                   'forks_scenario_id_fkey',             'plans_scenario_id_fkey'),
        ('management', 'plan_locks',              'fork_locks_pkey',                    'plan_locks_pkey'),
        ('management', 'plan_locks',              'fork_locks_fork_id_fkey',            'plan_locks_plan_id_fkey'),
        ('management', 'features',                'features_fork_id_fkey',              'features_plan_id_fkey'),
        ('management', 'tree_marks',              'thinning_trees_pkey',                'tree_marks_pkey'),
        ('management', 'tree_marks',              'thinning_trees_fork_id_fkey',        'tree_marks_plan_id_fkey'),
        ('management', 'thinning_parameters',     'thinning_runs_pkey',                 'thinning_parameters_pkey'),
        ('management', 'thinning_parameters',     'thinning_runs_fork_id_fkey',         'thinning_parameters_plan_id_fkey'),
        ('shared',     'management_events_trees', 'management_events_trees_fork_id_fkey', 'management_events_trees_plan_id_fkey'),
        ('trees',      'tree_changes',            'tree_changes_fork_id_fkey',          'tree_changes_plan_id_fkey'),
        ('shared',     'taxa',                    'species_pkey',                       'taxa_pkey'),
        ('shared',     'taxa',                    'species_scientific_name_key',        'taxa_scientific_name_key'),
        ('shared',     'taxa',                    'species_growth_rate_check',          'taxa_growth_rate_check'),
        ('shared',     'taxa',                    'species_leaf_type_check',            'taxa_leaf_type_check'),
        ('shared',     'taxa',                    'species_shade_tolerance_check',      'taxa_shade_tolerance_check')
    ) AS v(sch, tbl, old, new) LOOP
        IF EXISTS (SELECT 1 FROM pg_constraint
                    WHERE conrelid = to_regclass(format('%I.%I', r.sch, r.tbl)) AND conname = r.old) THEN
            EXECUTE format('ALTER TABLE %I.%I RENAME CONSTRAINT %I TO %I', r.sch, r.tbl, r.old, r.new);
        END IF;
    END LOOP;

    -- Indexes and sequences (ALTER INDEX / ALTER SEQUENCE ... RENAME)
    FOR r IN SELECT * FROM (VALUES
        ('INDEX',    'management', 'idx_management_forks_area',            'idx_management_plans_area'),
        ('INDEX',    'management', 'idx_management_forks_base_variant',    'idx_management_plans_base_variant'),
        ('INDEX',    'management', 'idx_management_features_fork',         'idx_management_features_plan'),
        ('INDEX',    'management', 'idx_management_fork_locks_heartbeat',  'idx_management_plan_locks_heartbeat'),
        ('INDEX',    'management', 'idx_management_thinning_trees_entity', 'idx_management_tree_marks_entity'),
        ('INDEX',    'shared',     'idx_mgmt_events_trees_fork',           'idx_mgmt_events_trees_plan'),
        ('INDEX',    'shared',     'idx_audit_log_management_fork',        'idx_audit_log_management_plan'),
        ('INDEX',    'trees',      'idx_tree_changes_fork',                'idx_tree_changes_plan'),
        ('INDEX',    'shared',     'idx_species_common_name',              'idx_taxa_common_name'),
        ('INDEX',    'shared',     'idx_species_growth_rate',              'idx_taxa_growth_rate'),
        ('INDEX',    'shared',     'idx_species_scientific_name',          'idx_taxa_scientific_name'),
        ('INDEX',    'shared',     'idx_species_shade_tolerance',          'idx_taxa_shade_tolerance'),
        ('SEQUENCE', 'management', 'forks_fork_id_seq',                    'plans_plan_id_seq'),
        ('SEQUENCE', 'shared',     'species_species_id_seq',               'taxa_species_id_seq')
    ) AS v(kind, sch, old, new) LOOP
        IF to_regclass(format('%I.%I', r.sch, r.old)) IS NOT NULL THEN
            EXECUTE format('ALTER %s %I.%I RENAME TO %I', r.kind, r.sch, r.old, r.new);
        END IF;
    END LOOP;

    -- Triggers
    FOR r IN SELECT * FROM (VALUES
        ('management', 'plans',               'trigger_management_forks_created_by',          'trigger_management_plans_created_by'),
        ('management', 'plans',               'trigger_management_forks_updated_at',          'trigger_management_plans_updated_at'),
        ('management', 'plans',               'trigger_management_forks_site',                'trigger_management_plans_site'),
        ('management', 'tree_marks',          'trigger_management_thinning_trees_created_by', 'trigger_management_tree_marks_created_by'),
        ('management', 'tree_marks',          'trigger_management_thinning_trees_check',      'trigger_management_tree_marks_check'),
        ('management', 'thinning_parameters', 'trigger_management_thinning_runs_created_by',  'trigger_management_thinning_parameters_created_by')
    ) AS v(sch, tbl, old, new) LOOP
        IF EXISTS (SELECT 1 FROM pg_trigger
                    WHERE tgrelid = to_regclass(format('%I.%I', r.sch, r.tbl)) AND tgname = r.old) THEN
            EXECUTE format('ALTER TRIGGER %I ON %I.%I RENAME TO %I', r.old, r.sch, r.tbl, r.new);
        END IF;
    END LOOP;

    -- Trigger functions without parameters keep their body here; renamed only
    IF to_regprocedure('management.check_fork_site()') IS NOT NULL THEN
        ALTER FUNCTION management.check_fork_site() RENAME TO check_plan_site;
    END IF;
    IF to_regprocedure('management.check_thinning_tree()') IS NOT NULL THEN
        ALTER FUNCTION management.check_thinning_tree() RENAME TO check_tree_mark;
    END IF;
END $$;

-- The lookup registry resolves 'species' (logical key, species.csv) to a table
UPDATE shared.lookup_registry SET table_name = 'taxa'
 WHERE schema_name = 'shared' AND table_name = 'species';


-- -----------------------------------------------------------------------------
-- 2. Data: plan status and crop-tree role
-- -----------------------------------------------------------------------------
-- User triggers are off while the rows are rewritten, so the change is not
-- recorded as an edit (updated_at, audit) of every plan and mark.
DO $$
BEGIN
    IF EXISTS (SELECT 1 FROM information_schema.columns
                WHERE table_schema = 'management' AND table_name = 'plans'
                  AND column_name = 'is_committed') THEN
        ALTER TABLE management.plans
            ADD COLUMN status text NOT NULL DEFAULT 'open'
            CONSTRAINT plans_status_check CHECK (status IN ('open', 'applied'));
        ALTER TABLE management.plans DISABLE TRIGGER USER;
        UPDATE management.plans SET status = 'applied' WHERE is_committed;
        ALTER TABLE management.plans ENABLE TRIGGER USER;
        ALTER TABLE management.plans DROP COLUMN is_committed;
    END IF;
END $$;

ALTER TABLE management.tree_marks DROP CONSTRAINT IF EXISTS thinning_trees_role_check;
ALTER TABLE management.tree_marks DROP CONSTRAINT IF EXISTS tree_marks_role_check;
ALTER TABLE management.tree_marks DISABLE TRIGGER USER;
UPDATE management.tree_marks SET role = 'crop_tree' WHERE role = 'z';
ALTER TABLE management.tree_marks ENABLE TRIGGER USER;
ALTER TABLE management.tree_marks
    ADD CONSTRAINT tree_marks_role_check CHECK (role IN ('crop_tree', 'removal'));

UPDATE shared.audit_log_management
   SET table_name = CASE table_name
                        WHEN 'management.forks'          THEN 'management.plans'
                        WHEN 'management.thinning_trees' THEN 'management.tree_marks'
                        WHEN 'management.thinning_runs'  THEN 'management.thinning_parameters'
                    END
 WHERE table_name IN ('management.forks', 'management.thinning_trees', 'management.thinning_runs');


-- -----------------------------------------------------------------------------
-- 2b. English keys in the thinning data written by the app
-- -----------------------------------------------------------------------------
-- The app now uses English keys for the Df-24 species groups and in the
-- stored thinning parameters (owner's decision 2026-12-03, code in English):
--   df24 groups   fi_ta_dgl -> spruce_fir_douglas, kiefer -> pine,
--                 laerche -> larch, buche -> beech, ei_es_ah -> oak_ash_maple
--   params keys   mean_per_z -> mean_per_crop, max_per_z -> max_per_crop,
--                 ansatz_mode -> approach_mode,
--                 ignore_area_forks -> ignore_area_plans
--   params values marketing gut/schlecht -> good/poor,
--                 storm_risk niedrig/hoch -> low/high
-- Group keys also occur as object keys (mean_per_z, target_dbh, max_n,
-- spacing_override) and as array elements (excluded_groups). Running this
-- twice changes nothing. User triggers are off, as in section 2.

CREATE FUNCTION pg_temp.df24_group_en(k text) RETURNS text
    LANGUAGE sql IMMUTABLE
AS $$
    SELECT CASE k
               WHEN 'fi_ta_dgl' THEN 'spruce_fir_douglas'
               WHEN 'kiefer'    THEN 'pine'
               WHEN 'laerche'   THEN 'larch'
               WHEN 'buche'     THEN 'beech'
               WHEN 'ei_es_ah'  THEN 'oak_ash_maple'
               ELSE k
           END
$$;

CREATE FUNCTION pg_temp.df24_rekey(j jsonb) RETURNS jsonb
    LANGUAGE sql IMMUTABLE
AS $$
    SELECT CASE jsonb_typeof(j)
               WHEN 'object' THEN coalesce(
                   (SELECT jsonb_object_agg(pg_temp.df24_group_en(e.key), e.value)
                      FROM jsonb_each(j) e), '{}'::jsonb)
               WHEN 'array' THEN coalesce(
                   (SELECT jsonb_agg(CASE jsonb_typeof(e.value)
                                         WHEN 'string' THEN to_jsonb(pg_temp.df24_group_en(e.value #>> '{}'))
                                         ELSE e.value
                                     END ORDER BY e.ord)
                      FROM jsonb_array_elements(j) WITH ORDINALITY AS e(value, ord)), '[]'::jsonb)
               ELSE j
           END
$$;

ALTER TABLE management.thinning_parameters DISABLE TRIGGER USER;
UPDATE management.thinning_parameters tp
   SET params = (
       SELECT jsonb_object_agg(
                  CASE e.key
                      WHEN 'mean_per_z'        THEN 'mean_per_crop'
                      WHEN 'max_per_z'         THEN 'max_per_crop'
                      WHEN 'ansatz_mode'       THEN 'approach_mode'
                      WHEN 'ignore_area_forks' THEN 'ignore_area_plans'
                      ELSE e.key
                  END,
                  CASE
                      WHEN e.key IN ('mean_per_z', 'max_per_z', 'mean_per_crop', 'max_per_crop',
                                     'target_dbh', 'max_n', 'spacing_override', 'excluded_groups')
                          THEN pg_temp.df24_rekey(e.value)
                      WHEN e.key = 'marketing' AND e.value #>> '{}' IN ('gut', 'schlecht')
                          THEN to_jsonb(CASE e.value #>> '{}' WHEN 'gut' THEN 'good' ELSE 'poor' END)
                      WHEN e.key = 'storm_risk' AND e.value #>> '{}' IN ('niedrig', 'hoch')
                          THEN to_jsonb(CASE e.value #>> '{}' WHEN 'niedrig' THEN 'low' ELSE 'high' END)
                      ELSE e.value
                  END)
         FROM jsonb_each(tp.params) e)
 WHERE jsonb_typeof(tp.params) = 'object'
   AND tp.params <> '{}'::jsonb;
ALTER TABLE management.thinning_parameters ENABLE TRIGGER USER;

ALTER TABLE management.tree_marks DISABLE TRIGGER USER;
UPDATE management.tree_marks
   SET df24_group = pg_temp.df24_group_en(df24_group)
 WHERE df24_group IN ('fi_ta_dgl', 'kiefer', 'laerche', 'buche', 'ei_es_ah');
ALTER TABLE management.tree_marks ENABLE TRIGGER USER;


-- -----------------------------------------------------------------------------
-- 3. Functions
-- -----------------------------------------------------------------------------

CREATE OR REPLACE FUNCTION management.can_edit_plan(p_plan_id integer) RETURNS boolean
    LANGUAGE sql STABLE
    AS $$
    SELECT shared.is_curator()
        OR (shared.is_contributor() AND EXISTS (
                SELECT 1 FROM management.plans p
                 WHERE p.plan_id = p_plan_id AND p.created_by = auth.uid()::text));
$$;

COMMENT ON FUNCTION management.can_edit_plan(integer) IS
    'True when the caller may change the plan, its features, marks, thinning parameters and lock: curator, or the contributor who created it.';

CREATE OR REPLACE FUNCTION management.check_tree_mark() RETURNS trigger
    LANGUAGE plpgsql
    AS $$
DECLARE
    v_variant integer;
    v_entity  uuid;
BEGIN
    SELECT base_variant_id INTO v_variant FROM management.plans WHERE plan_id = NEW.plan_id;

    FOREACH v_entity IN ARRAY ARRAY[NEW.tree_entity_id, NEW.crop_tree_entity_id] LOOP
        CONTINUE WHEN v_entity IS NULL;
        IF NOT EXISTS (SELECT 1 FROM trees.trees
                       WHERE tree_entity_id = v_entity AND variant_id = v_variant) THEN
            RAISE EXCEPTION 'tree_entity_id % is not in base variant % of plan %',
                v_entity, v_variant, NEW.plan_id
                USING ERRCODE = 'foreign_key_violation';
        END IF;
    END LOOP;

    RETURN NEW;
END;
$$;

-- Plan locks
CREATE OR REPLACE FUNCTION management.plan_lock_acquire(
    p_plan_id    integer,
    p_user       text,
    p_session_id text,
    p_stale      interval DEFAULT interval '10 minutes'
) RETURNS TABLE (plan_id integer, locked_by character varying, locked_at timestamptz)
    LANGUAGE sql
    AS $$
    INSERT INTO management.plan_locks AS l (plan_id, locked_by, session_id)
    VALUES (p_plan_id, COALESCE(auth.uid()::text, p_user, 'system'), p_session_id)
    ON CONFLICT (plan_id) DO UPDATE
       SET locked_by    = EXCLUDED.locked_by,
           session_id   = EXCLUDED.session_id,
           locked_at    = now(),
           heartbeat_at = now()
     WHERE l.session_id = EXCLUDED.session_id
        OR l.heartbeat_at < now() - p_stale
    RETURNING l.plan_id, l.locked_by, l.locked_at;
$$;

CREATE OR REPLACE FUNCTION management.plan_lock_heartbeat(p_plan_id integer, p_session_id text)
    RETURNS boolean
    LANGUAGE sql
    AS $$
    WITH beat AS (
        UPDATE management.plan_locks
           SET heartbeat_at = now()
         WHERE plan_id = p_plan_id AND session_id = p_session_id
        RETURNING 1
    )
    SELECT count(*) > 0 FROM beat;
$$;

CREATE OR REPLACE FUNCTION management.plan_lock_release(p_plan_id integer, p_session_id text)
    RETURNS boolean
    LANGUAGE sql
    AS $$
    WITH released AS (
        DELETE FROM management.plan_locks
         WHERE plan_id = p_plan_id AND session_id = p_session_id
        RETURNING 1
    )
    SELECT count(*) > 0 FROM released;
$$;

-- Applying a plan: same logic as apply_fork (migration 89). The messages stay
-- German because the app shows them to the user as they are.
CREATE OR REPLACE FUNCTION management.apply_plan(
    p_plan_id    integer,
    p_event_date date DEFAULT CURRENT_DATE,
    p_entered_by text DEFAULT NULL
) RETURNS TABLE (harvest_cause text, n_trees integer)
    LANGUAGE plpgsql SECURITY DEFINER
    SET search_path TO 'pg_catalog', 'extensions'
    AS $$
DECLARE
    f        record;
    who      text := COALESCE(auth.uid()::text, p_entered_by, 'system');
    ev_id    integer;
    harv_id  integer;
BEGIN
    SELECT p.plan_id, p.status, p.description, a.location_id
      INTO f
      FROM management.plans p JOIN management.areas a ON a.area_id = p.area_id
     WHERE p.plan_id = p_plan_id
       FOR UPDATE OF p;
    IF NOT FOUND THEN
        RAISE EXCEPTION 'Plan #% existiert nicht.', p_plan_id;
    END IF;
    IF NOT (management.can_edit_plan(p_plan_id) OR trees.may_resolve_tree_changes()) THEN
        RAISE EXCEPTION 'Keine Berechtigung, Plan #% anzuwenden.', p_plan_id USING ERRCODE = '42501';
    END IF;
    IF f.status = 'applied' THEN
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
        SELECT tm.tree_entity_id, 'planned'::text AS cause, 1 AS prio
          FROM management.tree_marks tm
         WHERE tm.plan_id = p_plan_id AND tm.role = 'removal'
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
                   SELECT ct.tree_entity_id FROM management.tree_marks ct
                    WHERE ct.plan_id = p_plan_id AND ct.role = 'crop_tree')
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

    UPDATE management.plans SET status = 'applied' WHERE plan_id = p_plan_id;

    RETURN QUERY SELECT h.cause, count(*)::integer FROM _harvest h GROUP BY h.cause ORDER BY 1;
END;
$$;

COMMENT ON FUNCTION management.apply_plan(integer, date, text) IS
    'Records the harvest of a saved plan: removal marks, trees on skid roads and in damage polygons, crop trees excepted. One shared.management_events row, its tree links and a harvest change per tree; sets the plan to applied.';

-- Row audit: the link table now carries plan_id
CREATE OR REPLACE FUNCTION shared.audit_row_trigger() RETURNS trigger
LANGUAGE plpgsql SECURITY DEFINER SET search_path = '' AS $$
DECLARE
    v_old   jsonb := CASE WHEN TG_OP IN ('UPDATE', 'DELETE') THEN to_jsonb(OLD) END;
    v_new   jsonb := CASE WHEN TG_OP IN ('INSERT', 'UPDATE') THEN to_jsonb(NEW) END;
    v_row   jsonb := COALESCE(v_new, v_old);
    v_key   text;
    v_id    bigint;
    v_noise text[] := ARRAY['updated_at', 'updated_by'];
BEGIN
    IF TG_OP = 'UPDATE' AND (v_old - v_noise) = (v_new - v_noise) THEN
        RETURN NULL;
    END IF;

    SELECT string_agg(v_row ->> k, '/' ORDER BY ord)
      INTO v_key
      FROM unnest(TG_ARGV) WITH ORDINALITY AS a(k, ord);

    INSERT INTO shared.audit_log (field_name, old_value, new_value, change_reason,
                                  user_id, change_type, ip_address)
    VALUES ('*', v_old::text, v_new::text,
            NULLIF(current_setting('app.change_reason', true), ''),
            auth.uid()::text,
            CASE TG_OP WHEN 'UPDATE' THEN 'field_update' ELSE lower(TG_OP) END,
            inet_client_addr())
    RETURNING audit_log_id INTO v_id;

    INSERT INTO shared.audit_log_management (audit_log_id, table_name, record_key, plan_id, area_id)
    VALUES (v_id, TG_TABLE_SCHEMA || '.' || TG_TABLE_NAME, COALESCE(v_key, ''),
            (v_row ->> 'plan_id')::integer, (v_row ->> 'area_id')::integer);
    RETURN NULL;
END;
$$;

REVOKE ALL ON FUNCTION management.apply_plan(integer, date, text) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION management.apply_plan(integer, date, text) TO authenticated, service_role;
REVOKE ALL ON FUNCTION management.plan_lock_acquire(integer, text, text, interval) FROM PUBLIC;
REVOKE ALL ON FUNCTION management.plan_lock_heartbeat(integer, text) FROM PUBLIC;
REVOKE ALL ON FUNCTION management.plan_lock_release(integer, text) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION management.plan_lock_acquire(integer, text, text, interval) TO authenticated, service_role;
GRANT EXECUTE ON FUNCTION management.plan_lock_heartbeat(integer, text) TO authenticated, service_role;
GRANT EXECUTE ON FUNCTION management.plan_lock_release(integer, text) TO authenticated, service_role;


-- -----------------------------------------------------------------------------
-- 4. Views
-- -----------------------------------------------------------------------------

CREATE OR REPLACE VIEW management.v_plan_locks WITH (security_invoker = on) AS
SELECT l.plan_id,
       p.description AS plan_description,
       p.area_id,
       l.locked_by,
       l.locked_at,
       l.heartbeat_at,
       l.heartbeat_at < now() - interval '10 minutes' AS is_stale
  FROM management.plan_locks l
  JOIN management.plans p ON p.plan_id = l.plan_id;

CREATE OR REPLACE VIEW management.v_thinning_open WITH (security_invoker = on) AS
SELECT tm.plan_id,
       tm.tree_entity_id,
       tm.role,
       tm.crop_tree_entity_id,
       tm.quality_rvr,
       tm.dbh_cm,
       tm.spacing_radius_m,
       p.area_id,
       p.description AS plan_description,
       p.base_variant_id,
       t.tree_id,
       t.tree_number,
       extensions.st_x(t."position") AS longitude,
       extensions.st_y(t."position") AS latitude,
       tx.scientific_name AS species_scientific_name,
       l.location_name
  FROM management.tree_marks tm
  JOIN management.plans p ON p.plan_id = tm.plan_id
  JOIN trees.trees t ON t.tree_entity_id = tm.tree_entity_id AND t.variant_id = p.base_variant_id
  LEFT JOIN trees.tree_status ts ON ts.tree_status_id = t.tree_status_id
  LEFT JOIN shared.taxa tx ON tx.species_id = t.species_id
  LEFT JOIN shared.locations l ON l.location_id = t.location_id
 WHERE p.status = 'open'
   AND ts.tree_status_name IS DISTINCT FROM 'harvested';

CREATE OR REPLACE VIEW trees.v_tree_change_conflicts WITH (security_invoker = on) AS
SELECT c.change_id,
       c.tree_entity_id,
       c.location_id,
       c.attribute,
       c.kind,
       c.old_value AS seen_by_change,
       c.new_value AS change_value,
       c.created_by AS changed_by,
       c.event_date,
       c.plan_id,
       c.state_note,
       s.survey_uuid,
       s.surveyed_at,
       s.surveyed_by,
       field.survey_attr(s.*, c.attribute, true) AS seen_in_field,
       field.survey_attr(s.*, c.attribute, false) AS field_value
  FROM trees.tree_changes c
  LEFT JOIN field.tree_surveys s ON s.survey_uuid = c.survey_uuid
 WHERE c.state = 'conflict'
UNION ALL
SELECT NULL::bigint AS change_id,
       s.tree_entity_id,
       NULL::integer AS location_id,
       NULL::text AS attribute,
       NULL::text AS kind,
       NULL::jsonb AS seen_by_change,
       NULL::jsonb AS change_value,
       NULL::character varying AS changed_by,
       NULL::date AS event_date,
       NULL::integer AS plan_id,
       s.message AS state_note,
       s.survey_uuid,
       s.surveyed_at,
       s.surveyed_by,
       NULL::jsonb AS seen_in_field,
       NULL::jsonb AS field_value
  FROM field.tree_surveys s
 WHERE s.state = 'konflikt'
   AND NOT EXISTS (SELECT 1 FROM trees.tree_changes c
                    WHERE c.survey_uuid = s.survey_uuid AND c.state = 'conflict');

COMMENT ON VIEW management.v_plan_locks IS
    'Current plan locks; is_stale = heartbeat older than 10 minutes, so the lock can be taken over.';
COMMENT ON VIEW management.v_thinning_open IS
    'Marks of plans not yet applied, with the position of each tree in the plan''s base variant. Harvested trees drop out.';
COMMENT ON VIEW trees.v_tree_change_conflicts IS
    'Review list: changes contested by a field survey, and surveys that contradict a newer measurement.';

GRANT SELECT ON management.v_plan_locks, management.v_thinning_open TO anon, authenticated, service_role;
GRANT SELECT ON trees.v_tree_change_conflicts TO anon, authenticated;

-- PostgREST surface. Single-table views are auto-updatable; RLS on the base
-- table decides.
CREATE OR REPLACE VIEW public.management_plans WITH (security_invoker = on) AS
SELECT plan_id, area_id, base_variant_id, scenario_id, description, status,
       created_at, updated_at, created_by
  FROM management.plans;

CREATE OR REPLACE VIEW public.management_features WITH (security_invoker = on) AS
SELECT feature_id, plan_id, feature_type_id, skid_width_m, skid_distance_m, geom,
       description, created_at, created_by
  FROM management.features;

CREATE OR REPLACE VIEW public.management_tree_marks WITH (security_invoker = on) AS
SELECT plan_id, tree_entity_id, role, crop_tree_entity_id, quality_rvr, dbh_cm, df24_group,
       target_dbh_cm, spacing_radius_m, hegyi_index, hegyi_share, created_at, created_by
  FROM management.tree_marks;

CREATE OR REPLACE VIEW public.management_thinning_parameters WITH (security_invoker = on) AS
SELECT plan_id, params, created_at, created_by
  FROM management.thinning_parameters;

CREATE OR REPLACE VIEW public.management_thinning_open WITH (security_invoker = on) AS
SELECT * FROM management.v_thinning_open;

CREATE OR REPLACE VIEW public.management_plan_locks WITH (security_invoker = on) AS
SELECT * FROM management.v_plan_locks;

CREATE OR REPLACE VIEW public.management_events_trees WITH (security_invoker = on) AS
SELECT management_event_id, tree_id, harvest_cause, plan_id, notes
  FROM shared.management_events_trees;

CREATE OR REPLACE VIEW public.tree_changes WITH (security_invoker = on) AS
    SELECT * FROM trees.tree_changes;
CREATE OR REPLACE VIEW public.tree_change_conflicts WITH (security_invoker = on) AS
    SELECT * FROM trees.v_tree_change_conflicts;

COMMENT ON VIEW public.management_plans IS 'Plans of management areas (management.plans).';
COMMENT ON VIEW public.management_features IS 'Features drawn in a plan (management.features).';
COMMENT ON VIEW public.management_tree_marks IS 'Crop-tree and removal marks per plan (management.tree_marks).';
COMMENT ON VIEW public.management_thinning_parameters IS 'Thinning parameters per plan (management.thinning_parameters).';
COMMENT ON VIEW public.management_thinning_open IS 'Open marks with tree positions (management.v_thinning_open). Read-only.';
COMMENT ON VIEW public.management_plan_locks IS 'Current plan locks (management.v_plan_locks). Read-only; lock through the plan_lock_* functions.';
COMMENT ON VIEW public.management_events_trees IS 'Trees affected by management events (shared.management_events_trees).';
COMMENT ON VIEW public.species IS 'Public API view for the taxa reference table (shared.taxa).';

-- Locks are written through the functions only; the read-only views get no
-- write grants.
REVOKE INSERT, UPDATE, DELETE, TRUNCATE ON public.management_thinning_open, public.management_plan_locks
    FROM anon, authenticated;
GRANT SELECT ON
    public.management_plans, public.management_features, public.management_tree_marks,
    public.management_thinning_parameters, public.management_thinning_open,
    public.management_plan_locks, public.management_events_trees
    TO anon, authenticated, service_role;
GRANT INSERT, UPDATE, DELETE ON
    public.management_plans, public.management_features, public.management_tree_marks,
    public.management_thinning_parameters, public.management_events_trees
    TO authenticated;
GRANT ALL ON
    public.management_plans, public.management_features, public.management_tree_marks,
    public.management_thinning_parameters, public.management_events_trees
    TO service_role;
GRANT SELECT ON public.tree_changes, public.tree_change_conflicts TO anon, authenticated;

-- RPC wrappers in public for PostgREST (/rest/v1/rpc/plan_lock_acquire ...)
CREATE OR REPLACE FUNCTION public.plan_lock_acquire(
    p_plan_id    integer,
    p_session_id text,
    p_stale      interval DEFAULT interval '10 minutes'
) RETURNS TABLE (plan_id integer, locked_by character varying, locked_at timestamptz)
    LANGUAGE sql
    AS $$ SELECT * FROM management.plan_lock_acquire(p_plan_id, NULL, p_session_id, p_stale); $$;

CREATE OR REPLACE FUNCTION public.plan_lock_heartbeat(p_plan_id integer, p_session_id text)
    RETURNS boolean
    LANGUAGE sql
    AS $$ SELECT management.plan_lock_heartbeat(p_plan_id, p_session_id); $$;

CREATE OR REPLACE FUNCTION public.plan_lock_release(p_plan_id integer, p_session_id text)
    RETURNS boolean
    LANGUAGE sql
    AS $$ SELECT management.plan_lock_release(p_plan_id, p_session_id); $$;

REVOKE ALL ON FUNCTION public.plan_lock_acquire(integer, text, interval) FROM PUBLIC, anon;
REVOKE ALL ON FUNCTION public.plan_lock_heartbeat(integer, text) FROM PUBLIC, anon;
REVOKE ALL ON FUNCTION public.plan_lock_release(integer, text) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.plan_lock_acquire(integer, text, interval) TO authenticated, service_role;
GRANT EXECUTE ON FUNCTION public.plan_lock_heartbeat(integer, text) TO authenticated, service_role;
GRANT EXECUTE ON FUNCTION public.plan_lock_release(integer, text) TO authenticated, service_role;


-- -----------------------------------------------------------------------------
-- 5. Policies
-- -----------------------------------------------------------------------------
-- Same rules as migration 87: everyone reads; contributors create; the creator
-- or a curator changes and deletes. Features, marks, parameters and locks
-- inherit the right from their plan.

CREATE POLICY "Plans are viewable by everyone" ON management.plans
    FOR SELECT USING (true);
CREATE POLICY "Contributors can create plans" ON management.plans
    FOR INSERT TO authenticated
    WITH CHECK (shared.is_contributor() AND created_by::text = auth.uid()::text);
CREATE POLICY "Owners and curators can update plans" ON management.plans
    FOR UPDATE TO authenticated
    USING (shared.is_curator() OR (shared.is_contributor() AND created_by::text = auth.uid()::text))
    WITH CHECK (shared.is_curator() OR (shared.is_contributor() AND created_by::text = auth.uid()::text));
CREATE POLICY "Owners and curators can delete plans" ON management.plans
    FOR DELETE TO authenticated
    USING (shared.is_curator() OR (shared.is_contributor() AND created_by::text = auth.uid()::text));
CREATE POLICY "Service role can manage all plans" ON management.plans
    TO service_role USING (true) WITH CHECK (true);

DO $$
DECLARE
    t record;
BEGIN
    FOR t IN SELECT * FROM (VALUES
        ('features',            'management features'),
        ('tree_marks',          'tree marks'),
        ('thinning_parameters', 'thinning parameters'),
        ('plan_locks',          'plan locks')
    ) AS v(tbl, label) LOOP
        EXECUTE format('CREATE POLICY %I ON management.%I FOR SELECT USING (true)',
                       initcap(substr(t.label, 1, 1)) || substr(t.label, 2) || ' are viewable by everyone', t.tbl);
        EXECUTE format('CREATE POLICY %I ON management.%I FOR INSERT TO authenticated '
                       'WITH CHECK (management.can_edit_plan(plan_id))',
                       'Contributors can create ' || t.label, t.tbl);
        EXECUTE format('CREATE POLICY %I ON management.%I FOR UPDATE TO authenticated '
                       'USING (management.can_edit_plan(plan_id)) WITH CHECK (management.can_edit_plan(plan_id))',
                       'Owners and curators can update ' || t.label, t.tbl);
        EXECUTE format('CREATE POLICY %I ON management.%I FOR DELETE TO authenticated '
                       'USING (management.can_edit_plan(plan_id))',
                       'Owners and curators can delete ' || t.label, t.tbl);
        EXECUTE format('CREATE POLICY %I ON management.%I TO service_role USING (true) WITH CHECK (true)',
                       'Service role can manage all ' || t.label, t.tbl);
    END LOOP;
END $$;


-- -----------------------------------------------------------------------------
-- 6. Row audit triggers (migration 90), keyed by plan_id
-- -----------------------------------------------------------------------------
DROP TRIGGER IF EXISTS trigger_plans_audit_row ON management.plans;
DROP TRIGGER IF EXISTS trigger_tree_marks_audit_row ON management.tree_marks;
DROP TRIGGER IF EXISTS trigger_thinning_parameters_audit_row ON management.thinning_parameters;
CREATE TRIGGER trigger_plans_audit_row AFTER INSERT OR UPDATE OR DELETE ON management.plans
    FOR EACH ROW EXECUTE FUNCTION shared.audit_row_trigger('plan_id');
CREATE TRIGGER trigger_tree_marks_audit_row AFTER INSERT OR UPDATE OR DELETE ON management.tree_marks
    FOR EACH ROW EXECUTE FUNCTION shared.audit_row_trigger('plan_id', 'tree_entity_id');
CREATE TRIGGER trigger_thinning_parameters_audit_row AFTER INSERT OR UPDATE OR DELETE ON management.thinning_parameters
    FOR EACH ROW EXECUTE FUNCTION shared.audit_row_trigger('plan_id');


-- -----------------------------------------------------------------------------
-- 7. Comments
-- -----------------------------------------------------------------------------
COMMENT ON SCHEMA management IS
    'Forest management planning: areas, plans, drawn features, crop-tree and '
    'removal marks, plan locks. Planning never changes trees.trees.';
COMMENT ON TABLE management.plans IS 'Plan (planning variant) of a management area.';
COMMENT ON COLUMN management.plans.base_variant_id IS
    'shared.variants row whose trees the plan was made on. Same site as the area.';
COMMENT ON COLUMN management.plans.scenario_id IS
    'Optional shared.scenarios row the plan works towards (e.g. crop_tree_thinning). Same site as the area.';
COMMENT ON COLUMN management.plans.status IS
    'open: still being planned; applied: the harvest has been recorded (management.apply_plan). Marks of an applied plan no longer show in v_thinning_open.';
COMMENT ON TABLE management.feature_types IS 'Kinds of features drawn in a plan. Fixed ids, read by the Shiny app.';
COMMENT ON TABLE management.features IS
    'Areas and lines drawn in a plan: skid roads, windthrow/biotic damage polygons, crop-tree buffers.';
COMMENT ON TABLE management.plan_locks IS
    'Check-out lock per plan, held by the editing session. Taken, refreshed and released through management.plan_lock_acquire/_heartbeat/_release.';
COMMENT ON COLUMN management.plan_locks.locked_by IS
    'auth.uid() of the holder; for a caller without a user token, the name it passed.';
COMMENT ON TABLE management.tree_marks IS
    'Crop trees and removal marks per plan. A mark never changes the tree; it takes effect when the harvest is recorded.';
COMMENT ON COLUMN management.tree_marks.tree_entity_id IS
    'trees.trees.tree_entity_id: the tree across all its versions. Must exist in the plan''s base variant.';
COMMENT ON COLUMN management.tree_marks.role IS
    'crop_tree: stays and is favoured; removal: competitor marked for removal.';
COMMENT ON COLUMN management.tree_marks.crop_tree_entity_id IS
    'For a removal: the crop tree it competes with.';
COMMENT ON TABLE management.thinning_parameters IS
    'Parameters of the thinning per plan (target diameter per species, upper storey, Hegyi factor, quality classes), so a saved thinning can be reopened with the values it was computed with.';
COMMENT ON COLUMN shared.management_events_trees.plan_id IS 'The plan the removal was planned in, if any.';
COMMENT ON COLUMN shared.audit_log_management.plan_id IS 'Plan the audited row belongs to, if any.';
COMMENT ON TABLE shared.taxa IS 'Tree taxa reference with growth characteristics';

NOTIFY pgrst, 'reload schema';
