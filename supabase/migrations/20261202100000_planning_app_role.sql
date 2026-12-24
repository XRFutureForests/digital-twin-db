-- Login role for the forest management planning app (the partner Shiny app).
-- The app connects once per session and switches between anon and
-- authenticated with SET ROLE, setting request.jwt.claims from the user's
-- Supabase login, so row-level security applies as through PostgREST. Unlike
-- PostgREST's authenticator it cannot become service_role, and NOINHERIT
-- leaves it no rights of its own before the switch. Created without a login;
-- each host sets a password (RUNBOOK, "The planning app's database role").
BEGIN;

DO $$
BEGIN
    IF NOT EXISTS (SELECT 1 FROM pg_roles WHERE rolname = 'planning_app') THEN
        CREATE ROLE planning_app NOLOGIN NOINHERIT;
    END IF;
END $$;
ALTER ROLE planning_app NOINHERIT;
GRANT anon, authenticated TO planning_app;
ALTER ROLE planning_app SET statement_timeout = '60s';
COMMENT ON ROLE planning_app IS
    'Login of the forest management planning app: may only SET ROLE anon or authenticated (with the user''s JWT claims), never service_role. No login here; each host sets a password (RUNBOOK).';

COMMIT;
