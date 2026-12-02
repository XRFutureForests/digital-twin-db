-- Tree matching tie-break by tree number and species. Runs against a database
-- with both matching migrations applied and the ECOSENSE baseline trees loaded,
-- inside a transaction it rolls back:
--   docker cp <this file> dftdb-db:/tmp/tt.sql
--   docker exec dftdb-db psql -U supabase_admin -d postgres -f /tmp/tt.sql
-- Expected: every NOTICE says "ok". The 20261202110000 test must still pass too.
\set ON_ERROR_STOP 1
BEGIN;

-- The ECOSENSE baseline trees as observations at their own field positions
CREATE TEMP TABLE src AS
SELECT t.tree_entity_id AS own, t.position_original AS g, s.dbh_cm, t.height_m, t.taxon_id, t.tree_number
  FROM trees.trees t JOIN shared.variants v USING (variant_id)
  JOIN shared.locations l ON l.location_id = t.location_id
  LEFT JOIN trees.stems s ON s.tree_id = t.tree_id AND s.stem_number = 1
 WHERE v.variant_name = 'baseline_2025' AND l.location_name = 'ecosense' AND t.position_original IS NOT NULL;
CREATE TEMP TABLE ob AS
WITH ins AS (
  INSERT INTO trees.observations (location_id, campaign_id, position, dbh_cm, height_m, taxon_id, source_attributes)
  SELECT (SELECT location_id FROM shared.locations WHERE location_name = 'ecosense'),
         (SELECT campaign_id FROM shared.campaigns WHERE campaign_name = 'ecosense_inventory_2024'),
         ST_Transform(g, 4326), dbh_cm, height_m, taxon_id, jsonb_build_object('own', own, 'tree_number', tree_number)
    FROM src RETURNING observation_id, (source_attributes ->> 'own')::uuid AS own)
SELECT * FROM ins;

CREATE TEMP TABLE with_keys AS SELECT * FROM trees.match_observations(ARRAY(SELECT observation_id FROM ob));
UPDATE trees.observations SET source_attributes = source_attributes - 'tree_number', taxon_id = NULL
 WHERE observation_id IN (SELECT observation_id FROM ob);
CREATE TEMP TABLE without_keys AS SELECT * FROM trees.match_observations(ARRAY(SELECT observation_id FROM ob));

DO $$
DECLARE n integer; n_own integer; n_wrong integer; n_tie integer; n_amb0 integer;
BEGIN
    SELECT count(*), count(*) FILTER (WHERE m.decision = 'matched' AND m.tree_entity_id = ob.own),
           count(*) FILTER (WHERE m.decision = 'matched' AND m.tree_entity_id <> ob.own),
           count(*) FILTER (WHERE m.note LIKE 'tie broken%')
      INTO n, n_own, n_wrong, n_tie
      FROM with_keys m JOIN ob USING (observation_id);
    SELECT count(*) FILTER (WHERE decision = 'ambiguous') INTO n_amb0 FROM without_keys;
    IF n_amb0 >= 20 THEN
        RAISE NOTICE 'TT1 without number and species % trees stay ambiguous (same-spot trees): ok', n_amb0;
    ELSE
        RAISE EXCEPTION 'TT1 FEHLER: only % ambiguous without keys; the test data no longer has same-spot trees', n_amb0;
    END IF;
    IF n_wrong = 0 AND n_tie >= n_amb0 * 0.9 THEN
        RAISE NOTICE 'TT2 tree number and species break % ties, % of % on their own tree, none on another: ok', n_tie, n_own, n;
    ELSE
        RAISE EXCEPTION 'TT2 FEHLER: % ties broken, % on another tree', n_tie, n_wrong;
    END IF;
    IF (SELECT count(*) FROM (SELECT tree_entity_id FROM with_keys WHERE decision = 'matched'
                              GROUP BY 1 HAVING count(*) > 1) d) = 0 THEN
        RAISE NOTICE 'TT3 no tree has two matches: ok';
    ELSE
        RAISE EXCEPTION 'TT3 FEHLER: a tree got two matches';
    END IF;
END $$;

-- TT4: a different tree number never vetoes a clear match
CREATE TEMP TABLE lone AS
SELECT s.* FROM src s
 WHERE NOT EXISTS (SELECT 1 FROM src x WHERE x.own <> s.own AND ST_DWithin(x.g, s.g, 3)) LIMIT 1;
CREATE TEMP TABLE lone_ob AS
WITH ins AS (
  INSERT INTO trees.observations (location_id, campaign_id, position, dbh_cm, taxon_id, source_attributes)
  SELECT (SELECT location_id FROM shared.locations WHERE location_name = 'ecosense'),
         (SELECT campaign_id FROM shared.campaigns WHERE campaign_name = 'ecosense_inventory_2024'),
         ST_Transform(g, 4326), dbh_cm, NULL, jsonb_build_object('tree_number', 99999)
    FROM lone RETURNING observation_id)
SELECT * FROM ins;
DO $$
BEGIN
    IF (SELECT m.decision = 'matched' AND m.tree_entity_id = (SELECT own FROM lone)
          FROM trees.match_observations(ARRAY(SELECT observation_id FROM lone_ob)) m) THEN
        RAISE NOTICE 'TT4 a different tree number does not veto a clear match: ok';
    ELSE
        RAISE EXCEPTION 'TT4 FEHLER: the lone tree was not matched';
    END IF;
END $$;

ROLLBACK;
