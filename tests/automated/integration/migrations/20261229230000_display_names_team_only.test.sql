-- Display names only within a team (XRFF-836). Makes its own accounts, inside a transaction it rolls back:
--   docker cp <this file> dftdb-db:/tmp/t.sql
--   docker exec dftdb-db psql -U supabase_admin -d postgres -f /tmp/t.sql
-- Expected: "display names: all ok"; the first wrong answer raises an error.
\set ON_ERROR_STOP 1
BEGIN;
INSERT INTO auth.users (id, email, raw_user_meta_data) VALUES
    ('00000000-0000-4000-8000-0000000000a1', 'anna.secret@example.com',  '{"display_name": "Anna"}'),
    ('00000000-0000-4000-8000-0000000000b2', 'ben.secret@example.com',   '{"display_name": "Ben"}'),
    ('00000000-0000-4000-8000-0000000000c3', 'carla.secret@example.com', '{"display_name": "Carla"}'),
    ('00000000-0000-4000-8000-0000000000d4', 'dora.secret@example.com',  '{}');
INSERT INTO shared.teams (team_name) VALUES ('display name test');
INSERT INTO shared.team_members (team_id, user_id)
SELECT t.team_id, u.id FROM shared.teams t, auth.users u
 WHERE t.team_name = 'display name test'
   AND u.email IN ('anna.secret@example.com', 'ben.secret@example.com', 'dora.secret@example.com');

CREATE FUNCTION pg_temp.expect(p_who text, p_tier text, p_target text, p_want text) RETURNS void
LANGUAGE plpgsql AS $$
DECLARE v_got text;
BEGIN
    PERFORM set_config('request.jwt.claims', json_build_object(
        'sub', '00000000-0000-4000-8000-0000000000' || p_who, 'role', 'authenticated',
        'app_metadata', json_build_object('role', p_tier))::text, true);
    v_got := shared.user_display_name('00000000-0000-4000-8000-0000000000' || p_target);
    IF v_got IS DISTINCT FROM p_want THEN
        RAISE EXCEPTION '% (%) asks for %: got %, want %', p_who, p_tier, p_target, v_got, p_want;
    END IF;
END $$;
GRANT EXECUTE ON FUNCTION pg_temp.expect(text, text, text, text) TO authenticated;

SET LOCAL ROLE authenticated;
SELECT pg_temp.expect('a1', 'contributor', 'a1', 'Anna');       -- oneself
SELECT pg_temp.expect('a1', 'contributor', 'b2', 'Ben');        -- same team
SELECT pg_temp.expect('a1', 'contributor', 'c3', 'unbekannt');  -- no common team
SELECT pg_temp.expect('c3', 'contributor', 'a1', 'unbekannt');  -- the other way round, in no team
SELECT pg_temp.expect('a1', 'contributor', 'd4', 'unbekannt');  -- same team, no display name: no e-mail part
SELECT pg_temp.expect('c3', 'curator',     'a1', 'Anna');       -- curator
SELECT pg_temp.expect('c3', 'admin',       'd4', 'unbekannt');  -- admin, still no e-mail part
RESET ROLE;
DO $$ BEGIN RAISE NOTICE 'display names: all ok'; END $$;
ROLLBACK;
