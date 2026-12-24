-- English keys in the thinning data. Self-contained: builds one plan with German
-- keys, runs the migration on it, checks the result, rolls back.
--   docker cp supabase/migrations/20261207100000_thinning_keys_english.sql dftdb-db:/tmp/m.sql
--   docker cp <this file> dftdb-db:/tmp/t.sql
--   docker exec dftdb-db psql -U supabase_admin -d postgres -f /tmp/t.sql
-- Expected: every row says ok = t.
\set ON_ERROR_STOP 1
\pset footer off
BEGIN;

-- A scenario, a variant, an area and a plan to hang the rows on
WITH loc AS (SELECT location_id FROM shared.locations ORDER BY location_id LIMIT 1),
     sc AS (
       INSERT INTO shared.scenarios (scenario_name, location_id, management_regime_id, climate_pathway_id)
       SELECT 'test_thinning_keys', loc.location_id,
              (SELECT min(management_regime_id) FROM shared.management_regimes),
              (SELECT min(climate_pathway_id) FROM shared.climate_pathways)
         FROM loc RETURNING scenario_id, location_id),
     va AS (
       INSERT INTO shared.variants (variant_type_id, scenario_id, variant_name, location_id)
       SELECT (SELECT variant_type_id FROM shared.variant_types WHERE variant_type_name = 'original'),
              sc.scenario_id, 'test_thinning_keys', sc.location_id
         FROM sc RETURNING variant_id, location_id),
     ar AS (
       INSERT INTO management.areas (location_id, geom, description)
       SELECT va.location_id,
              extensions.st_setsrid(extensions.st_makeenvelope(0, 0, 0.001, 0.001), 4326),
              'test_thinning_keys'
         FROM va RETURNING area_id)
INSERT INTO management.plans (area_id, base_variant_id, description)
SELECT ar.area_id, va.variant_id, 'test_thinning_keys' FROM ar, va;
CREATE TEMP TABLE pl AS
SELECT plan_id FROM management.plans WHERE description = 'test_thinning_keys';

-- German keys as the app wrote them before 2026-12-03
INSERT INTO management.thinning_parameters (plan_id, params)
SELECT plan_id, '{
  "mean_per_z": {"fi_ta_dgl": 7, "buche": 5},
  "max_per_z": {"kiefer": 6},
  "target_dbh": {"laerche": 55, "ei_es_ah": 70},
  "excluded_groups": ["kiefer", "unknown"],
  "ansatz_mode": "df24",
  "ignore_area_forks": true,
  "marketing": "gut",
  "storm_risk": "hoch",
  "crop_buffer": 5
}'::jsonb FROM pl;
ALTER TABLE management.tree_marks DISABLE TRIGGER USER;   -- no trees in the variant
INSERT INTO management.tree_marks (plan_id, tree_entity_id, role, df24_group)
SELECT plan_id, gen_random_uuid(), 'crop_tree', 'fi_ta_dgl' FROM pl
UNION ALL
SELECT plan_id, gen_random_uuid(), 'removal', 'kiefer' FROM pl;
ALTER TABLE management.tree_marks ENABLE TRIGGER USER;

\i /tmp/m.sql
CREATE TEMP TABLE once AS SELECT params FROM management.thinning_parameters WHERE plan_id = (SELECT plan_id FROM pl);
\i /tmp/m.sql

SELECT 'T1 params rewritten' AS t, params = '{
  "mean_per_crop": {"spruce_fir_douglas": 7, "beech": 5},
  "max_per_crop": {"pine": 6},
  "target_dbh": {"larch": 55, "oak_ash_maple": 70},
  "excluded_groups": ["pine", "unknown"],
  "approach_mode": "df24",
  "ignore_area_plans": true,
  "marketing": "good",
  "storm_risk": "high",
  "crop_buffer": 5
}'::jsonb AS ok
  FROM management.thinning_parameters WHERE plan_id = (SELECT plan_id FROM pl);
SELECT 'T2 marks rewritten' AS t,
       array_agg(df24_group ORDER BY role) = ARRAY['spruce_fir_douglas', 'pine'] AS ok
  FROM management.tree_marks WHERE plan_id = (SELECT plan_id FROM pl);
SELECT 'T3 second run changes nothing' AS t, o.params = p.params AS ok
  FROM once o, management.thinning_parameters p WHERE p.plan_id = (SELECT plan_id FROM pl);
SELECT 'T4 no German keys anywhere' AS t, count(*) = 0 AS ok
  FROM management.thinning_parameters
 WHERE params ?| ARRAY['mean_per_z', 'max_per_z', 'ansatz_mode', 'ignore_area_forks']
    OR params->>'marketing' IN ('gut', 'schlecht')
    OR params->>'storm_risk' IN ('niedrig', 'hoch')
    OR params::text ~ '"(fi_ta_dgl|kiefer|laerche|buche|ei_es_ah)"';

ROLLBACK;
