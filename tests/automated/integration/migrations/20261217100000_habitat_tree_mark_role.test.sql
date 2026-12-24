-- Habitat-tree mark role (OD-089). Runs the migration inside a transaction, checks, rolls back:
--   docker cp supabase/migrations/20261217100000_habitat_tree_mark_role.sql dftdb-db:/tmp/m.sql
--   docker cp <this file> dftdb-db:/tmp/t.sql
--   docker exec dftdb-db psql -U supabase_admin -d postgres -f /tmp/t.sql
-- Expected: every row says ok = t.
\set ON_ERROR_STOP 1
\pset footer off
BEGIN;
\i /tmp/m.sql
\i /tmp/m.sql
SELECT set_config('request.jwt.claims', '{"sub":"00000000-0000-0000-0000-0000000000c1","role":"authenticated","app_metadata":{"role":"curator"}}', true);

-- Three living trees; one plan; a biotic area over all three. Tree 1 is a habitat tree,
-- tree 2 a crop tree, tree 3 unmarked: only tree 3 may be harvested.
CREATE TEMP TABLE tt AS
SELECT row_number() OVER (ORDER BY tree_entity_id) AS n, c.*
  FROM trees.v_trees_current c
 WHERE location_name = 'mathisle' AND NOT is_harvested
 ORDER BY tree_entity_id LIMIT 3;
INSERT INTO management.areas (location_id, geom, description)
SELECT min(location_id), extensions.st_buffer(extensions.st_collect("position")::extensions.geography, 30)::extensions.geometry, 'Test OD-089'
  FROM tt;
INSERT INTO management.plans (area_id, base_variant_id, description)
SELECT (SELECT max(area_id) FROM management.areas), variant_id, 'Test OD-089' FROM tt WHERE n = 1;
CREATE TEMP TABLE pl AS SELECT max(plan_id) AS plan_id FROM management.plans;
INSERT INTO management.features (plan_id, feature_type_id, geom)
SELECT (SELECT plan_id FROM pl), 3,
       extensions.st_buffer(extensions.st_collect("position")::extensions.geography, 5)::extensions.geometry FROM tt;
INSERT INTO management.tree_marks (plan_id, tree_entity_id, role)
SELECT (SELECT plan_id FROM pl), tree_entity_id, CASE n WHEN 1 THEN 'habitat_tree' ELSE 'crop_tree' END
  FROM tt WHERE n IN (1, 2);
CREATE TEMP TABLE res AS
SELECT * FROM management.apply_plan((SELECT plan_id FROM pl), DATE '2026-12-17', 'tester');

SELECT 'three trees picked' AS check, (SELECT count(*) FROM tt) = 3 AS ok
UNION ALL
SELECT 'habitat_tree accepted',
       EXISTS (SELECT 1 FROM management.tree_marks WHERE role = 'habitat_tree')
UNION ALL
SELECT 'only the unmarked tree harvested',
       (SELECT array_agg(n ORDER BY n) FROM tt
         WHERE tree_entity_id IN (SELECT t.tree_entity_id FROM shared.management_events_trees met
                                   JOIN trees.trees t USING (tree_id)
                                  WHERE met.plan_id = (SELECT plan_id FROM pl))) = ARRAY[3::bigint]
UNION ALL
SELECT 'the constraint lists three roles', pg_get_constraintdef((SELECT oid FROM pg_constraint WHERE conname = 'tree_marks_role_check'))
       = 'CHECK ((role = ANY (ARRAY[''crop_tree''::text, ''removal''::text, ''habitat_tree''::text])))'
;
DO $$ BEGIN
  INSERT INTO management.tree_marks (plan_id, tree_entity_id, role)
  SELECT (SELECT plan_id FROM pl), tree_entity_id, 'keep' FROM tt WHERE n = 3;
  RAISE EXCEPTION 'role keep was accepted';
EXCEPTION WHEN check_violation THEN RAISE NOTICE 'ok: role keep refused';
END $$;
ROLLBACK;
