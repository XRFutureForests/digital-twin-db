-- shared.user_display_name(): a name is shown only to people who work with its owner (XRFF-836).
--
-- Until now any signed-in user could turn any user id into a name, and an account without a display
-- name gave away the part of its e-mail address before the @.
-- Now: the account itself, members of a common team, curators and admins, and service_role.
-- Everyone else, and every account without a display name, gives 'unbekannt'.
CREATE OR REPLACE FUNCTION shared.user_display_name(p_user_id text) RETURNS text
LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path = '' AS $$
DECLARE
    v_name text;
BEGIN
    IF p_user_id IS NULL THEN
        RETURN NULL;
    END IF;
    IF p_user_id !~* '^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$' THEN
        RETURN p_user_id;
    END IF;
    -- Only signed-in users learn names
    IF auth.uid() IS NULL AND COALESCE(auth.role(), '') <> 'service_role' THEN
        RETURN NULL;
    END IF;
    SELECT NULLIF(btrim(u.raw_user_meta_data ->> 'display_name'), '')
      INTO v_name
      FROM auth.users u
     WHERE u.id = p_user_id::uuid
       AND (u.id = auth.uid()
            OR COALESCE(auth.role(), '') = 'service_role'
            OR shared.is_curator()
            OR EXISTS (SELECT 1 FROM shared.team_members tm
                        WHERE tm.user_id = u.id
                          AND tm.team_id IN (SELECT shared.my_team_ids())));
    RETURN COALESCE(v_name, 'unbekannt');
END;
$$;

COMMENT ON FUNCTION shared.user_display_name(text) IS
    'Display name (user_metadata.display_name) for a user id as stored in created_by / locked_by / resolved_by. Only for the account itself, members of a common team, curators, admins and service_role; otherwise, or without a display name, ''unbekannt''. Never any part of the e-mail address. Non-uuid values are returned unchanged. NULL for anonymous callers.';
