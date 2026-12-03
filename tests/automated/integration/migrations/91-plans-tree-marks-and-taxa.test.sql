-- Migration 91 (plans, tree marks, taxa). Runs against a database with 91
-- applied, inside a transaction it rolls back:
--   docker cp <this file> dftdb-db:/tmp/t91.sql
--   docker exec dftdb-db psql -U supabase_admin -d postgres -f /tmp/t91.sql
-- Expected: every row and NOTICE says "ok" / ok = t.
\set ON_ERROR_STOP 1
\pset footer off
BEGIN;

-- Old names are gone, new ones exist
SELECT 'B1 renamed' AS t,
       to_regclass('management.forks') IS NULL AND to_regclass('management.thinning_trees') IS NULL
   AND to_regclass('management.thinning_runs') IS NULL AND to_regclass('management.fork_locks') IS NULL
   AND to_regclass('shared.species') IS NULL
   AND to_regclass('management.plans') IS NOT NULL AND to_regclass('management.tree_marks') IS NOT NULL
   AND to_regclass('management.thinning_parameters') IS NOT NULL AND to_regclass('management.plan_locks') IS NOT NULL
   AND to_regclass('shared.taxa') IS NOT NULL AS ok;
SELECT 'B2 no fork columns' AS t, count(*) = 0 AS ok
  FROM information_schema.columns
 WHERE table_schema IN ('management', 'shared', 'trees', 'public')
   AND column_name ~ '(fork|z_tree|is_committed)';
SELECT 'B3 public views prefixed' AS t, count(*) = 5 AS ok
  FROM pg_views
 WHERE schemaname = 'public'
   AND viewname IN ('management_plans', 'management_tree_marks', 'management_thinning_parameters',
                    'management_thinning_open', 'management_plan_locks');
SELECT 'B3a thinning parameters with English keys' AS t, count(*) = 0 AS ok
  FROM management.thinning_parameters
 WHERE params ?| ARRAY['mean_per_z', 'max_per_z', 'ansatz_mode', 'ignore_area_forks']
    OR params->>'marketing' IN ('gut', 'schlecht')
    OR params->>'storm_risk' IN ('niedrig', 'hoch')
    OR params::text ~ '"(fi_ta_dgl|kiefer|laerche|buche|ei_es_ah)"';
SELECT 'B3b df24 groups English' AS t, count(*) = 0 AS ok
  FROM management.tree_marks
 WHERE df24_group IN ('fi_ta_dgl', 'kiefer', 'laerche', 'buche', 'ei_es_ah');
SELECT 'B4 public.species reads shared.taxa' AS t,
       (SELECT count(*) FROM public.species) = (SELECT count(*) FROM shared.taxa) AS ok;
SELECT 'B5 status values' AS t, bool_and(status IN ('open', 'applied')) AS ok FROM management.plans;
SELECT 'B6 role values' AS t, bool_and(role IN ('crop_tree', 'removal')) AS ok FROM management.tree_marks;
DO $$ BEGIN
  UPDATE management.tree_marks SET role = 'z' WHERE ctid = (SELECT ctid FROM management.tree_marks LIMIT 1);
  RAISE NOTICE 'B7 FEHLER: role z accepted';
EXCEPTION WHEN check_violation THEN RAISE NOTICE 'B7 ok: %', SQLERRM;
END $$;

-- A contributor plans, locks, marks and applies
CREATE TEMP TABLE me AS SELECT id::text AS uid FROM auth.users WHERE deleted_at IS NULL ORDER BY created_at LIMIT 1;
GRANT SELECT ON me TO authenticated;
SELECT set_config('request.jwt.claims',
       json_build_object('sub', uid, 'role', 'authenticated', 'app_metadata', json_build_object('role', 'contributor'))::text, true)
  FROM me;
SET LOCAL ROLE authenticated;
SELECT set_config('app.change_reason', 'Test 91', true);

INSERT INTO public.management_areas (location_id, geom, description)
SELECT location_id, extensions.st_buffer(extensions.st_setsrid(extensions.st_makepoint(longitude, latitude), 4326)::extensions.geography, 15)::extensions.geometry, 'Test 91'
  FROM trees.v_trees_latest WHERE location_name = 'mathisle' LIMIT 1;
INSERT INTO public.management_plans (area_id, base_variant_id, description)
SELECT max(area_id), (SELECT max(variant_id) FROM trees.v_trees_latest WHERE location_name = 'mathisle'), 'Test 91'
  FROM management.areas WHERE description = 'Test 91';
CREATE TEMP TABLE pl AS SELECT max(plan_id) AS plan_id FROM management.plans WHERE description = 'Test 91';
GRANT SELECT ON pl TO authenticated;

SELECT 'B8 new plan is open' AS t, status = 'open' AS ok FROM management.plans WHERE plan_id = (SELECT plan_id FROM pl);
SELECT 'B9 lock' AS t, plan_id = (SELECT plan_id FROM pl) AS ok
  FROM public.plan_lock_acquire((SELECT plan_id FROM pl), 'test-91');

-- One removal next to one crop tree, both inside the area
INSERT INTO public.management_tree_marks (plan_id, tree_entity_id, role)
SELECT (SELECT plan_id FROM pl), c.tree_entity_id, 'crop_tree'
  FROM trees.trees c JOIN management.areas a ON a.description = 'Test 91'
 WHERE extensions.st_within(c."position", a.geom) AND c.variant_id = (SELECT base_variant_id FROM management.plans WHERE plan_id = (SELECT plan_id FROM pl))
 ORDER BY c.tree_id LIMIT 1;
INSERT INTO public.management_tree_marks (plan_id, tree_entity_id, role, crop_tree_entity_id)
SELECT (SELECT plan_id FROM pl), c.tree_entity_id, 'removal',
       (SELECT tree_entity_id FROM management.tree_marks WHERE plan_id = (SELECT plan_id FROM pl) AND role = 'crop_tree')
  FROM trees.trees c JOIN management.areas a ON a.description = 'Test 91'
 WHERE extensions.st_within(c."position", a.geom) AND c.variant_id = (SELECT base_variant_id FROM management.plans WHERE plan_id = (SELECT plan_id FROM pl))
   AND c.tree_entity_id NOT IN (SELECT tree_entity_id FROM management.tree_marks WHERE plan_id = (SELECT plan_id FROM pl))
 ORDER BY c.tree_id LIMIT 1;
SELECT 'B10 open marks visible' AS t, count(*) = 2 AS ok
  FROM public.management_thinning_open WHERE plan_id = (SELECT plan_id FROM pl);

SELECT 'B11 apply' AS t, harvest_cause = 'planned' AND n_trees = 1 AS ok
  FROM management.apply_plan((SELECT plan_id FROM pl), CURRENT_DATE);
SELECT 'B12 plan applied' AS t, status = 'applied' AS ok FROM management.plans WHERE plan_id = (SELECT plan_id FROM pl);
SELECT 'B13 harvest linked to plan' AS t, count(*) = 1 AS ok
  FROM trees.tree_changes WHERE plan_id = (SELECT plan_id FROM pl) AND kind = 'harvest';
SELECT 'B14 no open marks left' AS t, count(*) = 0 AS ok
  FROM public.management_thinning_open WHERE plan_id = (SELECT plan_id FROM pl);
SELECT 'B15 release' AS t, public.plan_lock_release((SELECT plan_id FROM pl), 'test-91') AS ok;
RESET ROLE;

SELECT 'B16 audit keyed by plan' AS t, count(*) > 0 AS ok
  FROM shared.audit_log_management l JOIN shared.audit_log a USING (audit_log_id)
 WHERE a.change_reason = 'Test 91' AND l.table_name = 'management.plans' AND l.plan_id = (SELECT plan_id FROM pl);

ROLLBACK;
