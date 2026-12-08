-- Stands offered in the planning app.
--   docker cp <this file> dftdb-db:/tmp/t.sql
--   docker exec dftdb-db psql -U supabase_admin -d postgres -f /tmp/t.sql
-- Expected: every row says ok = t.
\set ON_ERROR_STOP 1
\pset footer off
BEGIN;

-- T1: the two planning sites are in, nothing else
SELECT 'T1 seeded with ecosense and mathisle' AS test,
       array_agg(l.location_name ORDER BY l.location_name) = ARRAY['ecosense', 'mathisle']::varchar[] AS ok
  FROM management.planning_locations p JOIN shared.locations l USING (location_id);

-- T2/T3: anon and authenticated read the list
SET LOCAL ROLE anon;
SELECT 'T2 anon reads' AS test, count(*) = 2 AS ok FROM management.planning_locations;
RESET ROLE;
SET LOCAL ROLE authenticated;
SELECT 'T3 authenticated reads' AS test, count(*) = 2 AS ok FROM management.planning_locations;

-- T4: a user without curator role cannot add a stand
SELECT set_config('request.jwt.claims', '{"sub":"00000000-0000-0000-0000-000000000001","role":"authenticated","app_metadata":{"role":"contributor"}}', true);
SAVEPOINT s4;
DO $$
BEGIN
    INSERT INTO management.planning_locations (location_id)
    SELECT location_id FROM shared.locations WHERE location_id NOT IN (SELECT location_id FROM management.planning_locations) LIMIT 1;
    RAISE EXCEPTION 'insert passed';
EXCEPTION WHEN insufficient_privilege THEN NULL;
END $$;
SELECT 'T4 contributor cannot add' AS test, true AS ok;
ROLLBACK TO SAVEPOINT s4;

-- T5: an admin (curator) can add one
SELECT set_config('request.jwt.claims', '{"sub":"00000000-0000-0000-0000-000000000002","role":"authenticated","app_metadata":{"role":"admin"}}', true);
WITH ins AS (
    INSERT INTO management.planning_locations (location_id)
    SELECT location_id FROM shared.locations WHERE location_id NOT IN (SELECT location_id FROM management.planning_locations) LIMIT 1
    RETURNING location_id)
SELECT 'T5 curator can add' AS test, count(*) = 1 AS ok FROM ins;
RESET ROLE;

ROLLBACK;
