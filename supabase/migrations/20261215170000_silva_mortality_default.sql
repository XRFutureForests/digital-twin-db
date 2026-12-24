-- SILVA job menu: mortality on by default (owner 2026-12-15, XRFF-800).
--
-- Since silva-connector f66c2bc a run must pass --mortality or --allow-no-mortality;
-- a projection in which no tree can die is asked for by name. The job page pre-checks
-- a boolean from its schema default, and the runner passes a true boolean as the bare
-- flag, so with this default a menu run gets --mortality unless the box is cleared.
-- A direct request_job('silva', ...) without the key still runs no flag and the
-- connector refuses it loudly.
--
-- Down: the same UPDATE with default false and the old description:
--   'Let SILVA kill trees. Dead trees stay in every later variant as standing dead stems
--    (tree_status dead). Off by default so existing calls keep their meaning; recommended
--    on for every new chain, and for any managed run.'

UPDATE shared.processes
   SET param_schema = jsonb_set(
         jsonb_set(param_schema, '{properties,mortality,default}', 'true'::jsonb),
         '{properties,mortality,description}',
         to_jsonb('Let SILVA kill trees (crowding and other mortality). Dead trees stay in every later variant as standing dead stems (tree_status dead). On by default; clearing it runs a projection in which no tree dies, which the connector refuses unless asked for by name (--allow-no-mortality, CLI only).'::text))
 WHERE workflow_key = 'silva'
   AND param_schema #> '{properties,mortality}' IS NOT NULL;

DO $$
BEGIN
    IF NOT EXISTS (SELECT 1 FROM shared.processes
                    WHERE workflow_key = 'silva'
                      AND param_schema #> '{properties,mortality,default}' = 'true'::jsonb) THEN
        RAISE EXCEPTION 'silva process row with a mortality parameter not found';
    END IF;
END $$;
