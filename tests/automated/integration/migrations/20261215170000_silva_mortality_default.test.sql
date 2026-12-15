-- SILVA mortality default. Runs the migration inside a transaction, checks, rolls back.
--   docker cp supabase/migrations/20261215170000_silva_mortality_default.sql dftdb-db:/tmp/m.sql
--   docker cp <this file> dftdb-db:/tmp/t.sql
--   docker exec dftdb-db psql -U supabase_admin -d postgres -f /tmp/t.sql
-- Expected: every row says ok = t.
\set ON_ERROR_STOP 1
\pset footer off
BEGIN;

CREATE TEMP TABLE before AS
SELECT process_id, param_schema FROM shared.processes;

\i /tmp/m.sql
\i /tmp/m.sql

SELECT 'default is true' AS check,
       (SELECT param_schema #> '{properties,mortality,default}' FROM shared.processes
         WHERE workflow_key = 'silva') = 'true'::jsonb AS ok
UNION ALL
SELECT 'mortality still a boolean',
       (SELECT param_schema #>> '{properties,mortality,type}' FROM shared.processes
         WHERE workflow_key = 'silva') = 'boolean'
UNION ALL
SELECT 'only the silva mortality entry changed',
       (SELECT count(*) FROM shared.processes p JOIN before b USING (process_id)
         WHERE p.param_schema IS DISTINCT FROM b.param_schema) = 1
   AND (SELECT (p.param_schema #- '{properties,mortality}') = (b.param_schema #- '{properties,mortality}')
          FROM shared.processes p JOIN before b USING (process_id) WHERE p.workflow_key = 'silva')
;

-- A menu request with mortality true still validates (the validator raises otherwise)
DO $$ BEGIN
    PERFORM shared.validate_against_param_schema(param_schema, '{"location": "ecosense", "mortality": true}'::jsonb)
       FROM shared.processes WHERE workflow_key = 'silva';
END $$;
SELECT 'a menu request with mortality true validates' AS check, true AS ok;

ROLLBACK;
