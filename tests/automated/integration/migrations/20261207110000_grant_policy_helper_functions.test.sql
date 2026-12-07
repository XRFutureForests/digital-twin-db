-- EXECUTE for the helper functions of the management policies and the review list.
--   docker cp <this file> dftdb-db:/tmp/t.sql
--   docker exec dftdb-db psql -U supabase_admin -d postgres -f /tmp/t.sql
-- Expected: every row says ok = t.
\set ON_ERROR_STOP 1
\pset footer off
BEGIN;

-- T1: no function called by an RLS policy or a view in our schemas is closed to authenticated
SELECT 'T1 policy and view helpers executable' AS test, count(*) = 0 AS ok
  FROM (SELECT d.refobjid AS fn
          FROM pg_depend d JOIN pg_policy p ON d.classid = 'pg_policy'::regclass AND d.objid = p.oid
         WHERE d.refclassid = 'pg_proc'::regclass
        UNION
        SELECT d.refobjid
          FROM pg_depend d JOIN pg_rewrite r ON d.classid = 'pg_rewrite'::regclass AND d.objid = r.oid
         WHERE d.refclassid = 'pg_proc'::regclass) f
  JOIN pg_proc p ON p.oid = f.fn
  JOIN pg_namespace n ON n.oid = p.pronamespace
 WHERE n.nspname IN ('shared', 'trees', 'management', 'field', 'imagery', 'sensor', 'public')
   AND NOT has_function_privilege('authenticated', p.oid, 'EXECUTE');

-- T2: the review list reads as authenticated and as anon
SET LOCAL ROLE authenticated;
SELECT 'T2 review list as authenticated' AS test, count(*) >= 0 AS ok FROM trees.v_tree_change_conflicts;
RESET ROLE;
SET LOCAL ROLE anon;
SELECT 'T3 review list as anon' AS test, count(*) >= 0 AS ok FROM trees.v_tree_change_conflicts;
RESET ROLE;

-- T4: the edit check itself runs as authenticated (false without a plan or a user)
SET LOCAL ROLE authenticated;
SELECT 'T4 can_edit_plan as authenticated' AS test,
       management.can_edit_plan(-1) IS NOT DISTINCT FROM false AS ok;
RESET ROLE;

ROLLBACK;
