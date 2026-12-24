-- EXECUTE for two helper functions that RLS policies and a view call as the client role.
--
-- New functions of supabase_admin get no EXECUTE for other roles (default privileges of the
-- baseline). Policies and security_invoker views run their function calls as the querying
-- role, so without these grants:
--   - management.can_edit_plan(): every INSERT, UPDATE and DELETE by `authenticated` on
--     management.features, tree_marks, thinning_parameters and plan_locks fails with
--     "permission denied for function can_edit_plan";
--   - field.survey_attr(): every read of trees.v_tree_change_conflicts (the review list)
--     fails with "permission denied for function survey_attr".
-- Both functions only read; neither is SECURITY DEFINER.

GRANT EXECUTE ON FUNCTION management.can_edit_plan(integer) TO authenticated, service_role;
GRANT EXECUTE ON FUNCTION field.survey_attr(field.tree_surveys, text, boolean)
    TO anon, authenticated, service_role;
