-- Planning app role. Runs against a database with the migration applied,
-- inside a transaction it rolls back:
--   docker cp <this file> dftdb-db:/tmp/tp.sql
--   docker exec dftdb-db psql -U supabase_admin -d postgres -f /tmp/tp.sql
-- Expected: every NOTICE says "ok".
\set ON_ERROR_STOP 1
BEGIN;

SET LOCAL ROLE planning_app;

-- P1: no rights of its own before the switch (NOINHERIT)
DO $$
BEGIN
    PERFORM count(*) FROM public.trees;
    RAISE EXCEPTION 'P1 FEHLER: planning_app read public.trees without SET ROLE';
EXCEPTION WHEN insufficient_privilege THEN
    RAISE NOTICE 'P1 no own rights: ok';
END $$;

-- P2: member of anon and authenticated only. SET ROLE checks the session
-- user, a superuser here, so membership is tested instead of the switch.
DO $$
BEGIN
    IF pg_has_role('planning_app', 'anon', 'MEMBER') AND pg_has_role('planning_app', 'authenticated', 'MEMBER')
       AND NOT pg_has_role('planning_app', 'service_role', 'MEMBER')
       AND NOT EXISTS (SELECT 1 FROM pg_roles WHERE rolname = 'planning_app' AND (rolsuper OR rolbypassrls OR rolinherit)) THEN
        RAISE NOTICE 'P2 anon + authenticated only, no service_role: ok';
    ELSE
        RAISE EXCEPTION 'P2 FEHLER: planning_app memberships or attributes wrong';
    END IF;
END $$;

-- P3: anon reads, P4: authenticated reads
SET LOCAL ROLE anon;
DO $$ BEGIN PERFORM count(*) FROM public.management_plans; RAISE NOTICE 'P3 anon reads: ok'; END $$;
RESET ROLE;
SET LOCAL ROLE planning_app;
SET LOCAL ROLE authenticated;
DO $$ BEGIN PERFORM count(*) FROM public.management_plans; RAISE NOTICE 'P4 authenticated reads: ok'; END $$;

ROLLBACK;
