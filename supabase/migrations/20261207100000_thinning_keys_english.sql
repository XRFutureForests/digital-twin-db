-- =============================================================================
-- English keys in the thinning data the planning app writes
-- =============================================================================
-- The planning app (twinfrontend) keeps its code in English since 2026-12-03,
-- including the keys it stores for the Df-24 thinning aid (Durchforstungshilfe
-- 2024). Rows written before still carry the German keys:
--
--   df24 groups   fi_ta_dgl -> spruce_fir_douglas, kiefer -> pine,
--                 laerche -> larch, buche -> beech, ei_es_ah -> oak_ash_maple
--                 (management.tree_marks.df24_group and inside params)
--   params keys   mean_per_z -> mean_per_crop, max_per_z -> max_per_crop,
--                 ansatz_mode -> approach_mode,
--                 ignore_area_forks -> ignore_area_plans
--   params values marketing gut/schlecht -> good/poor,
--                 storm_risk niedrig/hoch -> low/high
--
-- Group keys occur as object keys (mean_per_crop, max_per_crop, target_dbh,
-- max_n, spacing_override) and as array elements (excluded_groups). Running
-- this twice changes nothing; on a fresh init both tables are empty.
--
-- Data only, no schema change. User triggers are off while it runs, so the
-- rewrite neither stamps updated_at nor fills the audit log with key renames.
-- =============================================================================

CREATE OR REPLACE FUNCTION pg_temp.df24_group_en(k text) RETURNS text
    LANGUAGE sql IMMUTABLE
AS $$
    SELECT CASE k
               WHEN 'fi_ta_dgl' THEN 'spruce_fir_douglas'
               WHEN 'kiefer'    THEN 'pine'
               WHEN 'laerche'   THEN 'larch'
               WHEN 'buche'     THEN 'beech'
               WHEN 'ei_es_ah'  THEN 'oak_ash_maple'
               ELSE k
           END
$$;

CREATE OR REPLACE FUNCTION pg_temp.df24_rekey(j jsonb) RETURNS jsonb
    LANGUAGE sql IMMUTABLE
AS $$
    SELECT CASE jsonb_typeof(j)
               WHEN 'object' THEN coalesce(
                   (SELECT jsonb_object_agg(pg_temp.df24_group_en(e.key), e.value)
                      FROM jsonb_each(j) e), '{}'::jsonb)
               WHEN 'array' THEN coalesce(
                   (SELECT jsonb_agg(CASE jsonb_typeof(e.value)
                                         WHEN 'string' THEN to_jsonb(pg_temp.df24_group_en(e.value #>> '{}'))
                                         ELSE e.value
                                     END ORDER BY e.ord)
                      FROM jsonb_array_elements(j) WITH ORDINALITY AS e(value, ord)), '[]'::jsonb)
               ELSE j
           END
$$;

ALTER TABLE management.thinning_parameters DISABLE TRIGGER USER;
UPDATE management.thinning_parameters tp
   SET params = (
       SELECT jsonb_object_agg(
                  CASE e.key
                      WHEN 'mean_per_z'        THEN 'mean_per_crop'
                      WHEN 'max_per_z'         THEN 'max_per_crop'
                      WHEN 'ansatz_mode'       THEN 'approach_mode'
                      WHEN 'ignore_area_forks' THEN 'ignore_area_plans'
                      ELSE e.key
                  END,
                  CASE
                      WHEN e.key IN ('mean_per_z', 'max_per_z', 'mean_per_crop', 'max_per_crop',
                                     'target_dbh', 'max_n', 'spacing_override', 'excluded_groups')
                          THEN pg_temp.df24_rekey(e.value)
                      WHEN e.key = 'marketing' AND e.value #>> '{}' IN ('gut', 'schlecht')
                          THEN to_jsonb(CASE e.value #>> '{}' WHEN 'gut' THEN 'good' ELSE 'poor' END)
                      WHEN e.key = 'storm_risk' AND e.value #>> '{}' IN ('niedrig', 'hoch')
                          THEN to_jsonb(CASE e.value #>> '{}' WHEN 'niedrig' THEN 'low' ELSE 'high' END)
                      ELSE e.value
                  END)
         FROM jsonb_each(tp.params) e)
 WHERE jsonb_typeof(tp.params) = 'object'
   AND tp.params <> '{}'::jsonb;
ALTER TABLE management.thinning_parameters ENABLE TRIGGER USER;

ALTER TABLE management.tree_marks DISABLE TRIGGER USER;
UPDATE management.tree_marks
   SET df24_group = pg_temp.df24_group_en(df24_group)
 WHERE df24_group IN ('fi_ta_dgl', 'kiefer', 'laerche', 'buche', 'ei_es_ah');
ALTER TABLE management.tree_marks ENABLE TRIGGER USER;
