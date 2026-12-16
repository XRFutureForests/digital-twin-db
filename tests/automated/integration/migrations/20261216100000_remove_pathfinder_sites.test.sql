-- Remove the PathFinder sites. Runs the migration twice inside a transaction, checks, rolls back.
--   docker cp supabase/migrations/20261216100000_remove_pathfinder_sites.sql dftdb-db:/tmp/m.sql
--   docker cp <this file> dftdb-db:/tmp/t.sql
--   docker exec dftdb-db psql -U supabase_admin -d postgres -f /tmp/t.sql
-- Expected: every row says ok = t.
\set ON_ERROR_STOP 1
\pset footer off
BEGIN;

CREATE TEMP TABLE keep AS
SELECT (SELECT count(*) FROM trees.trees t JOIN shared.locations l USING (location_id)
         WHERE l.location_name NOT IN ('tratice', 'krucmanove', 'goettingen2', 'valsain', 'vallombrosa_douglas')) AS trees,
       (SELECT count(*) FROM shared.locations
         WHERE location_name NOT IN ('tratice', 'krucmanove', 'goettingen2', 'valsain', 'vallombrosa_douglas')) AS locations,
       (SELECT count(*) FROM shared.taxa WHERE scientific_name <> 'Chamaecyparis lawsoniana') AS taxa;

\i /tmp/m.sql
\i /tmp/m.sql

SELECT 'no PathFinder location left' AS check,
       NOT EXISTS (SELECT 1 FROM shared.locations
                    WHERE location_name IN ('tratice', 'krucmanove', 'goettingen2', 'valsain', 'vallombrosa_douglas')) AS ok
UNION ALL
SELECT 'no PathFinder campaign, design or Lawson cypress left',
       NOT EXISTS (SELECT 1 FROM shared.campaigns WHERE campaign_name LIKE 'pathfinder\_%')
   AND NOT EXISTS (SELECT 1 FROM shared.sampling_designs WHERE design_name = 'pathfinder_superplot')
   AND NOT EXISTS (SELECT 1 FROM shared.taxa WHERE scientific_name = 'Chamaecyparis lawsoniana')
UNION ALL
SELECT 'no tree, stem, deadwood or regeneration row without its location',
       NOT EXISTS (SELECT 1 FROM trees.trees t LEFT JOIN shared.locations l USING (location_id) WHERE l.location_id IS NULL)
   AND NOT EXISTS (SELECT 1 FROM trees.stems s LEFT JOIN trees.trees t USING (tree_id) WHERE t.tree_id IS NULL)
   AND NOT EXISTS (SELECT 1 FROM forest_floor.deadwood d LEFT JOIN shared.locations l USING (location_id) WHERE l.location_id IS NULL)
   AND NOT EXISTS (SELECT 1 FROM forest_floor.regeneration r LEFT JOIN shared.locations l USING (location_id) WHERE l.location_id IS NULL)
UNION ALL
SELECT 'other sites, their trees and the other taxa unchanged',
       (SELECT count(*) FROM trees.trees) = (SELECT trees FROM keep)
   AND (SELECT count(*) FROM shared.locations) = (SELECT locations FROM keep)
   AND (SELECT count(*) FROM shared.taxa) = (SELECT taxa FROM keep)
;

ROLLBACK;
