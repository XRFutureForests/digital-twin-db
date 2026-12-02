-- Tree matching on import (XRFF-728, owner decision 2026-12-01: every tree
-- import checks for matches against the trees already in the database).
--
-- trees.match_observations() decides, for observations already loaded into
-- trees.observations, which existing tree entity each one is. It writes
-- nothing. trees.record_observation_matches() runs it and stores the outcome in
-- trees.entity_matches, giving every 'new' observation a fresh tree_entity_id
-- for the importer to use.
--
-- The rule is lidar-to-unreal scripts/tls_reference/match_inventory.py, moved
-- into the database so every importer (and the partner app) uses the same one:
--
--   * candidates: the current trees at the observation's location
--     (trees.v_trees_latest), positions in the location's projected CRS;
--   * an observation matches its nearest candidate when the two are each
--     other's nearest partner within p_max_dist_m, their attributes agree and
--     no other compatible candidate on either side lies within p_ambiguity_m
--     of that distance;
--   * attributes: the DBH ratio (observation / tree) inside p_dbh_ratio when
--     both have a DBH, else the height ratio inside p_height_ratio when both
--     have a height (drone data), else position alone;
--   * two passes: the first finds confident pairs, their median offset
--     (a GNSS or registration shift between the two datasets) is removed, and
--     the second pass decides. Skipped below p_min_offset_pairs pairs.
--
-- Outcomes: 'matched' (tree_entity_id set), 'new' (no tree within
-- p_max_dist_m), 'ambiguous' (a pair exists but is not safe: not mutual,
-- attributes disagree, or a competitor is as plausible; the candidate is
-- returned for a curator, never linked).
BEGIN;

INSERT INTO shared.processes (process_name, algorithm_name, version, description, category)
VALUES ('Tree matching on import',
        'Mutual nearest neighbour with DBH or height window and ambiguity margin, median offset removed',
        '1',
        'trees.match_observations(): which existing tree entity an imported observation is. Port of lidar-to-unreal match_inventory.py (XRFF-574). Thresholds per decision in trees.entity_matches.notes.',
        'analysis')
ON CONFLICT (process_name, version) DO NOTHING;

-- One pass of the rule, with a given offset (observation minus tree, metres in
-- the location's CRS) removed from the observations.
CREATE OR REPLACE FUNCTION trees.match_observations_pass(
    p_observation_ids bigint[],
    p_dx double precision,
    p_dy double precision,
    p_max_dist_m double precision,
    p_ambiguity_m double precision,
    p_dbh_ratio numrange,
    p_height_ratio numrange)
RETURNS TABLE (observation_id bigint, candidate_tree_entity_id uuid, decision text,
               dist_m double precision, attribute text, note text,
               dx_m double precision, dy_m double precision)
LANGUAGE sql STABLE
SET search_path = trees, shared, extensions, public
AS $$
WITH o AS (
    SELECT ob.observation_id, ob.location_id, ob.dbh_cm, ob.height_m,
           ST_Translate(ST_Transform(ob.position, l.crs_epsg), -p_dx, -p_dy) AS g
      FROM trees.observations ob
      JOIN shared.locations l ON l.location_id = ob.location_id
     WHERE ob.observation_id = ANY (p_observation_ids) AND ob.position IS NOT NULL
), c AS (
    SELECT v.tree_entity_id, v.location_id, v.dbh_cm, v.height_m,
           ST_Transform(t.position, l.crs_epsg) AS g
      FROM trees.v_trees_latest v
      JOIN trees.trees t ON t.tree_id = v.tree_id
      JOIN shared.locations l ON l.location_id = v.location_id
     WHERE v.location_id IN (SELECT DISTINCT location_id FROM o) AND t.position IS NOT NULL
), p AS (
    SELECT o.observation_id, c.tree_entity_id,
           ST_Distance(o.g, c.g) AS d,
           ST_X(o.g) - ST_X(c.g) AS dx, ST_Y(o.g) - ST_Y(c.g) AS dy,
           CASE WHEN o.dbh_cm > 0 AND c.dbh_cm > 0 THEN 'dbh'
                WHEN o.height_m > 0 AND c.height_m > 0 THEN 'height'
                ELSE 'position' END AS attribute,
           CASE WHEN o.dbh_cm > 0 AND c.dbh_cm > 0 THEN (o.dbh_cm / c.dbh_cm)::numeric <@ p_dbh_ratio
                WHEN o.height_m > 0 AND c.height_m > 0 THEN (o.height_m / c.height_m)::numeric <@ p_height_ratio
                ELSE true END AS ok
      FROM o JOIN c ON c.location_id = o.location_id
                   AND ST_DWithin(o.g, c.g, p_max_dist_m + p_ambiguity_m)
), r AS (
    SELECT p.*,
           row_number() OVER (PARTITION BY p.observation_id ORDER BY p.d, p.tree_entity_id) AS rn_o,
           row_number() OVER (PARTITION BY p.tree_entity_id ORDER BY p.d, p.observation_id) AS rn_c
      FROM p
), best AS (
    SELECT r.* FROM r WHERE r.rn_o = 1
), judged AS (
    SELECT b.observation_id, b.tree_entity_id, b.d, b.attribute, b.ok, b.dx, b.dy,
           (b.rn_c = 1) AS mutual,
           (SELECT count(*) FROM r x WHERE x.observation_id = b.observation_id AND x.rn_o > 1
                                       AND x.d - b.d <= p_ambiguity_m AND x.ok) AS comp_trees,
           (SELECT count(*) FROM r x WHERE x.tree_entity_id = b.tree_entity_id
                                       AND x.observation_id <> b.observation_id
                                       AND x.d - b.d <= p_ambiguity_m AND x.ok) AS comp_obs
      FROM best b
)
SELECT o.observation_id,
       CASE WHEN j.d <= p_max_dist_m THEN j.tree_entity_id END,
       CASE WHEN j.observation_id IS NULL OR j.d > p_max_dist_m THEN 'new'
            WHEN NOT j.mutual OR NOT j.ok OR j.comp_trees + j.comp_obs > 0 THEN 'ambiguous'
            ELSE 'matched' END,
       j.d,
       j.attribute,
       CASE WHEN j.observation_id IS NULL OR j.d > p_max_dist_m THEN 'no tree within the maximum distance'
            WHEN NOT j.mutual THEN 'the tree is nearer to another observation'
            WHEN NOT j.ok THEN j.attribute || ' outside the window'
            WHEN j.comp_trees + j.comp_obs > 0 THEN format('competitors: trees %s, observations %s', j.comp_trees, j.comp_obs)
       END,
       j.dx, j.dy
  FROM o LEFT JOIN judged j ON j.observation_id = o.observation_id
$$;

COMMENT ON FUNCTION trees.match_observations_pass IS
    'One pass of trees.match_observations() with a fixed offset removed; call match_observations() instead.';

CREATE OR REPLACE FUNCTION trees.match_observations(
    p_observation_ids bigint[],
    p_max_dist_m double precision DEFAULT 1.0,
    p_ambiguity_m double precision DEFAULT 0.5,
    p_dbh_ratio numrange DEFAULT numrange(0.7, 1.4, '[]'),
    p_height_ratio numrange DEFAULT numrange(0.8, 1.25, '[]'),
    p_min_offset_pairs integer DEFAULT 10)
RETURNS TABLE (observation_id bigint, tree_entity_id uuid, candidate_tree_entity_id uuid,
               decision text, dist_m numeric, score numeric, attribute text, note text,
               offset_dx_m numeric, offset_dy_m numeric)
LANGUAGE plpgsql STABLE
SET search_path = trees, shared, extensions, public
AS $$
#variable_conflict use_column
DECLARE
    n_loc integer;
    dx double precision := 0;
    dy double precision := 0;
    n_pairs integer;
BEGIN
    SELECT count(DISTINCT ob.location_id) INTO n_loc
      FROM trees.observations ob WHERE ob.observation_id = ANY (p_observation_ids);
    IF n_loc > 1 THEN
        RAISE EXCEPTION 'match_observations: the observations span % locations; match one location at a time', n_loc
            USING ERRCODE = '22023';
    END IF;

    SELECT count(*), percentile_cont(0.5) WITHIN GROUP (ORDER BY m.dx_m),
                     percentile_cont(0.5) WITHIN GROUP (ORDER BY m.dy_m)
      INTO n_pairs, dx, dy
      FROM trees.match_observations_pass(p_observation_ids, 0, 0, p_max_dist_m, p_ambiguity_m,
                                         p_dbh_ratio, p_height_ratio) m
     WHERE m.decision = 'matched';
    IF n_pairs < p_min_offset_pairs THEN
        dx := 0;
        dy := 0;
    END IF;

    RETURN QUERY
    SELECT m.observation_id,
           CASE WHEN m.decision = 'matched' THEN m.candidate_tree_entity_id END,
           m.candidate_tree_entity_id,
           m.decision,
           round(m.dist_m::numeric, 3),
           CASE WHEN m.decision = 'matched' THEN round((1 - m.dist_m / p_max_dist_m)::numeric, 3) END,
           m.attribute,
           m.note,
           round(dx::numeric, 3),
           round(dy::numeric, 3)
      FROM trees.match_observations_pass(p_observation_ids, dx, dy, p_max_dist_m, p_ambiguity_m,
                                         p_dbh_ratio, p_height_ratio) m;
END $$;

COMMENT ON FUNCTION trees.match_observations IS
    'Which existing tree entity each observation is (XRFF-728): matched / new / ambiguous, with distance, score (1 - distance / maximum), the attribute compared and the offset removed. Writes nothing; record_observation_matches() stores the outcome.';

-- Stores the outcome. A 'new' observation gets a fresh tree_entity_id (returned,
-- for the importer to put on its tree row). An observation that already has a
-- current decision gets the new one as a superseding row, unless nothing
-- changed. Invoker rights: the caller needs the contributor write on
-- entity_matches.
CREATE OR REPLACE FUNCTION trees.record_observation_matches(
    p_observation_ids bigint[],
    p_reference_campaign_id integer DEFAULT NULL,
    p_decided_by text DEFAULT NULL,
    p_max_dist_m double precision DEFAULT 1.0,
    p_ambiguity_m double precision DEFAULT 0.5,
    p_dbh_ratio numrange DEFAULT numrange(0.7, 1.4, '[]'),
    p_height_ratio numrange DEFAULT numrange(0.8, 1.25, '[]'))
RETURNS TABLE (observation_id bigint, tree_entity_id uuid, decision text, entity_match_id bigint)
LANGUAGE plpgsql
SET search_path = trees, shared, extensions, public
AS $$
#variable_conflict use_column
DECLARE
    v_process integer;
    v_params jsonb := jsonb_build_object('max_dist_m', p_max_dist_m, 'ambiguity_m', p_ambiguity_m,
                                         'dbh_ratio', p_dbh_ratio::text, 'height_ratio', p_height_ratio::text);
BEGIN
    SELECT process_id INTO v_process FROM shared.processes
     WHERE process_name = 'Tree matching on import' AND version = '1';

    RETURN QUERY
    WITH m AS (
        SELECT x.*, CASE WHEN x.decision = 'new' THEN gen_random_uuid() ELSE x.tree_entity_id END AS entity
          FROM trees.match_observations(p_observation_ids, p_max_dist_m, p_ambiguity_m,
                                        p_dbh_ratio, p_height_ratio) x
    ), cur AS (
        SELECT DISTINCT ON (e.observation_id) e.observation_id, e.entity_match_id, e.decision, e.tree_entity_id
          FROM trees.entity_matches e
         WHERE e.observation_id = ANY (p_observation_ids)
           AND NOT EXISTS (SELECT 1 FROM trees.entity_matches s WHERE s.supersedes_entity_match_id = e.entity_match_id)
         ORDER BY e.observation_id, e.entity_match_id DESC
    ), ins AS (
        INSERT INTO trees.entity_matches (observation_id, tree_entity_id, decision, method, score,
                                          reference_campaign_id, process_id, decided_by,
                                          supersedes_entity_match_id, notes)
        SELECT m.observation_id, m.entity, m.decision, 'spatial', m.score,
               p_reference_campaign_id, v_process,
               COALESCE(p_decided_by, auth.uid()::text, current_user),
               cur.entity_match_id,
               jsonb_build_object('distance_m', m.dist_m, 'attribute', m.attribute, 'note', m.note,
                                  'candidate_tree_entity_id', m.candidate_tree_entity_id,
                                  'offset_m', jsonb_build_array(m.offset_dx_m, m.offset_dy_m),
                                  'parameters', v_params)::text
          FROM m LEFT JOIN cur ON cur.observation_id = m.observation_id
         WHERE cur.observation_id IS NULL
            OR cur.decision IS DISTINCT FROM m.decision
            OR (m.decision <> 'new' AND cur.tree_entity_id IS DISTINCT FROM m.entity)
        RETURNING trees.entity_matches.observation_id, trees.entity_matches.tree_entity_id,
                  trees.entity_matches.decision, trees.entity_matches.entity_match_id
    )
    SELECT i.observation_id, i.tree_entity_id, i.decision::text, i.entity_match_id FROM ins i
    UNION ALL
    SELECT cur.observation_id, cur.tree_entity_id, cur.decision::text, cur.entity_match_id
      FROM cur JOIN m ON m.observation_id = cur.observation_id
     WHERE NOT (cur.decision IS DISTINCT FROM m.decision
                OR (m.decision <> 'new' AND cur.tree_entity_id IS DISTINCT FROM m.entity));
END $$;

COMMENT ON FUNCTION trees.record_observation_matches IS
    'Runs trees.match_observations() and stores each outcome in trees.entity_matches (method spatial, process "Tree matching on import" v1, thresholds in notes). New observations get a fresh tree_entity_id; an unchanged current decision is kept, a changed one is superseded.';

REVOKE ALL ON FUNCTION trees.match_observations_pass(bigint[], double precision, double precision, double precision, double precision, numrange, numrange) FROM PUBLIC;
REVOKE ALL ON FUNCTION trees.match_observations(bigint[], double precision, double precision, numrange, numrange, integer) FROM PUBLIC;
REVOKE ALL ON FUNCTION trees.record_observation_matches(bigint[], integer, text, double precision, double precision, numrange, numrange) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION trees.match_observations_pass(bigint[], double precision, double precision, double precision, double precision, numrange, numrange) TO authenticated, service_role;
GRANT EXECUTE ON FUNCTION trees.match_observations(bigint[], double precision, double precision, numrange, numrange, integer) TO authenticated, service_role;
GRANT EXECUTE ON FUNCTION trees.record_observation_matches(bigint[], integer, text, double precision, double precision, numrange, numrange) TO authenticated, service_role;

COMMIT;
