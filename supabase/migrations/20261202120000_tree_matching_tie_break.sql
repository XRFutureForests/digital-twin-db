-- Tree matching: tie-break by tree number and species (XRFF-728, owner 2026-12-02).
--
-- Trees standing on the same spot (multi-stem clumps; 38 ECOSENSE trees share
-- exact coordinates with another) cannot be told apart by position and DBH, so
-- the rule of 20261202110000 holds them back as 'ambiguous'. They usually
-- carry a tree number and a species. A pair that would be ambiguous is matched
-- instead when, among the compatible trees within the ambiguity margin of the
-- observation's nearest one, exactly one agrees best on
--   tree number (observations.source_attributes->>'tree_number' = trees.tree_number)
--   and then species (observations.taxon_id = trees.taxon_id),
-- and, seen from that tree, the observation is likewise the only best one among
-- its compatible observations within the margin. Agreement only breaks ties:
-- a different number or species never vetoes a match, since campaigns may
-- number trees differently. Observations without a tree number or species
-- (TLS, drone) are decided exactly as before. A tree never gets two matches.
BEGIN;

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
    SELECT ob.observation_id, ob.location_id, ob.dbh_cm, ob.height_m, ob.taxon_id,
           CASE WHEN ob.source_attributes ->> 'tree_number' ~ '^[0-9]+$'
                THEN (ob.source_attributes ->> 'tree_number')::integer END AS tree_number,
           ST_Translate(ST_Transform(ob.position, l.crs_epsg), -p_dx, -p_dy) AS g
      FROM trees.observations ob
      JOIN shared.locations l ON l.location_id = ob.location_id
     WHERE ob.observation_id = ANY (p_observation_ids) AND ob.position IS NOT NULL
), c AS (
    SELECT v.tree_entity_id, v.location_id, v.dbh_cm, v.height_m, t.taxon_id, t.tree_number,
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
                ELSE true END AS ok,
           (CASE WHEN o.tree_number = c.tree_number THEN 2 ELSE 0 END
            + CASE WHEN o.taxon_id = c.taxon_id THEN 1 ELSE 0 END) AS tie_key
      FROM o JOIN c ON c.location_id = o.location_id
                   AND ST_DWithin(o.g, c.g, p_max_dist_m + p_ambiguity_m)
), r AS (
    SELECT p.*,
           row_number() OVER (PARTITION BY p.observation_id ORDER BY p.d, p.tree_entity_id) AS rn_o,
           row_number() OVER (PARTITION BY p.tree_entity_id ORDER BY p.d, p.observation_id) AS rn_c,
           min(p.d) OVER (PARTITION BY p.observation_id) AS d0_o,
           min(p.d) OVER (PARTITION BY p.tree_entity_id) AS d0_c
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
), tie_o AS (   -- per observation: the compatible trees as close as its nearest one
    SELECT x.observation_id, x.tree_entity_id, x.d, x.dx, x.dy, x.attribute, x.tie_key,
           count(*) OVER (PARTITION BY x.observation_id, x.tie_key) AS n_key,
           max(x.tie_key) OVER (PARTITION BY x.observation_id) AS best_key
      FROM r x WHERE x.ok AND x.d <= p_max_dist_m AND x.d - x.d0_o <= p_ambiguity_m
), tie_c AS (   -- per tree: the compatible observations as close as its nearest one
    SELECT x.observation_id, x.tree_entity_id, x.tie_key,
           count(*) OVER (PARTITION BY x.tree_entity_id, x.tie_key) AS n_key,
           max(x.tie_key) OVER (PARTITION BY x.tree_entity_id) AS best_key
      FROM r x WHERE x.ok AND x.d - x.d0_c <= p_ambiguity_m
), tie AS (
    SELECT t.observation_id, t.tree_entity_id, t.d, t.dx, t.dy, t.attribute, t.tie_key
      FROM tie_o t
      JOIN tie_c u ON u.observation_id = t.observation_id AND u.tree_entity_id = t.tree_entity_id
     WHERE t.best_key > 0 AND t.tie_key = t.best_key AND t.n_key = 1
       AND u.tie_key = u.best_key AND u.n_key = 1
), decided AS (
    SELECT o.observation_id,
           CASE WHEN j.observation_id IS NULL OR j.d > p_max_dist_m THEN 'new'
                WHEN j.mutual AND j.ok AND j.comp_trees + j.comp_obs = 0 THEN 'matched'
                WHEN tie.observation_id IS NOT NULL THEN 'tie'
                ELSE 'ambiguous' END AS outcome,
           j.tree_entity_id AS j_tree, j.d AS j_d, j.attribute AS j_attr, j.dx AS j_dx, j.dy AS j_dy,
           j.mutual, j.ok, j.comp_trees, j.comp_obs,
           tie.tree_entity_id AS t_tree, tie.d AS t_d, tie.attribute AS t_attr, tie.dx AS t_dx, tie.dy AS t_dy,
           tie.tie_key
      FROM o
      LEFT JOIN judged j ON j.observation_id = o.observation_id
      LEFT JOIN tie ON tie.observation_id = o.observation_id
), resolved AS (
    SELECT d.*,
           CASE WHEN d.outcome = 'tie' THEN d.t_tree ELSE d.j_tree END AS tree,
           count(*) FILTER (WHERE d.outcome IN ('matched', 'tie'))
               OVER (PARTITION BY CASE WHEN d.outcome = 'tie' THEN d.t_tree
                                       WHEN d.outcome = 'matched' THEN d.j_tree END) AS n_on_tree
      FROM decided d
)
SELECT x.observation_id,
       CASE WHEN x.outcome = 'new' THEN NULL ELSE x.tree END,
       CASE WHEN x.outcome = 'new' THEN 'new'
            WHEN x.outcome IN ('matched', 'tie') AND x.n_on_tree = 1 THEN 'matched'
            ELSE 'ambiguous' END,
       CASE WHEN x.outcome = 'tie' THEN x.t_d ELSE x.j_d END,
       CASE WHEN x.outcome = 'tie' THEN x.t_attr ELSE x.j_attr END,
       CASE WHEN x.outcome = 'new' THEN 'no tree within the maximum distance'
            WHEN x.outcome IN ('matched', 'tie') AND x.n_on_tree > 1 THEN 'two observations matched the same tree'
            WHEN x.outcome = 'tie' THEN 'tie broken by ' || CASE x.tie_key WHEN 3 THEN 'tree number and species'
                                                                         WHEN 2 THEN 'tree number'
                                                                         ELSE 'species' END
            WHEN x.outcome = 'matched' THEN NULL
            WHEN NOT x.mutual THEN 'the tree is nearer to another observation'
            WHEN NOT x.ok THEN x.j_attr || ' outside the window'
            ELSE format('competitors: trees %s, observations %s', x.comp_trees, x.comp_obs)
       END,
       CASE WHEN x.outcome = 'tie' THEN x.t_dx ELSE x.j_dx END,
       CASE WHEN x.outcome = 'tie' THEN x.t_dy ELSE x.j_dy END
  FROM resolved x
$$;

COMMENT ON FUNCTION trees.match_observations_pass IS
    'One pass of trees.match_observations() with a fixed offset removed; call match_observations() instead. Ties among equally close trees are broken by tree number, then species (20261202120000).';

COMMIT;
