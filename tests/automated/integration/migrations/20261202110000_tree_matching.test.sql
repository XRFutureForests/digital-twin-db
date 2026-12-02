-- Tree matching on import (XRFF-728). Runs against a database with the
-- migration applied and the ECOSENSE leaf-on TLS observations loaded
-- (scripts/import/import_tls_observations.py), inside a transaction it rolls back:
--   docker cp <this file> dftdb-db:/tmp/tm.sql
--   docker exec dftdb-db psql -U supabase_admin -d postgres -f /tmp/tm.sql
-- Expected: every NOTICE says "ok".
\set ON_ERROR_STOP 1
BEGIN;

CREATE TEMP TABLE tls AS
SELECT o.* FROM trees.observations o JOIN shared.campaigns c USING (campaign_id)
 WHERE c.campaign_name = 'ecosense_tls_2024_leaf_on';
CREATE TEMP TABLE ref AS
SELECT m.observation_id, m.decision, m.tree_entity_id FROM public.current_entity_matches m
 WHERE m.observation_id IN (SELECT observation_id FROM tls);

-- Copies shifted by +0.6 / -0.4 m (UTM 32N), one far off (new), and DBH-less copies
CREATE TEMP TABLE s1 (src bigint, obs bigint);
WITH ins AS (
    INSERT INTO trees.observations (location_id, campaign_id, observed_on, position, dbh_cm, height_m, source_attributes)
    SELECT location_id, campaign_id, observed_on,
           ST_Transform(ST_Translate(ST_Transform(position, 32632), 0.6, -0.4), 4326),
           dbh_cm, height_m, jsonb_build_object('src', observation_id)
      FROM tls RETURNING observation_id, (source_attributes ->> 'src')::bigint AS src)
INSERT INTO s1 SELECT src, observation_id FROM ins;
WITH far AS (
    INSERT INTO trees.observations (location_id, campaign_id, observed_on, position, dbh_cm)
    SELECT location_id, campaign_id, observed_on,
           ST_Transform(ST_Translate(ST_Transform(position, 32632), 500, 500), 4326), 30
      FROM tls LIMIT 1 RETURNING observation_id)
INSERT INTO s1 SELECT NULL, observation_id FROM far;

CREATE TEMP TABLE s2 (src bigint, obs bigint);
WITH ins AS (
    INSERT INTO trees.observations (location_id, campaign_id, observed_on, position, height_m, source_attributes)
    SELECT location_id, campaign_id, observed_on, position, height_m, jsonb_build_object('src', observation_id)
      FROM tls WHERE height_m IS NOT NULL RETURNING observation_id, (source_attributes ->> 'src')::bigint AS src)
INSERT INTO s2 SELECT src, observation_id FROM ins;

CREATE TEMP TABLE r1 AS SELECT * FROM trees.match_observations(ARRAY(SELECT obs FROM s1));
CREATE TEMP TABLE r2 AS SELECT * FROM trees.match_observations(ARRAY(SELECT obs FROM s2));

DO $$
DECLARE n_tls integer; n_ref integer; n_same integer; n_wrong integer; dx numeric; dy numeric;
BEGIN
    SELECT count(*) INTO n_tls FROM tls;
    IF n_tls < 1000 THEN
        RAISE EXCEPTION 'TM0 FEHLER: only % TLS observations; load them first', n_tls;
    END IF;

    SELECT max(offset_dx_m), max(offset_dy_m) INTO dx, dy FROM r1;
    IF abs(dx - 0.6) <= 0.01 AND abs(dy + 0.4) <= 0.01 THEN
        RAISE NOTICE 'TM1 offset found (% / % m): ok', dx, dy;
    ELSE
        RAISE EXCEPTION 'TM1 FEHLER: offset % / %, expected 0.6 / -0.4', dx, dy;
    END IF;

    SELECT count(*), count(*) FILTER (WHERE r.decision = 'matched' AND r.tree_entity_id = ref.tree_entity_id)
      INTO n_ref, n_same
      FROM r1 r JOIN s1 ON s1.obs = r.observation_id JOIN ref ON ref.observation_id = s1.src
     WHERE ref.decision = 'matched';
    IF n_same = n_ref THEN
        RAISE NOTICE 'TM2 all % reference matches on the same tree after the shift: ok', n_ref;
    ELSE
        RAISE EXCEPTION 'TM2 FEHLER: % of % reference matches reproduced', n_same, n_ref;
    END IF;

    IF (SELECT r.decision FROM r1 r JOIN s1 ON s1.obs = r.observation_id WHERE s1.src IS NULL) = 'new' THEN
        RAISE NOTICE 'TM3 an observation 700 m off is new: ok';
    ELSE
        RAISE EXCEPTION 'TM3 FEHLER: the far observation is not new';
    END IF;

    SELECT count(*) INTO n_wrong
      FROM r2 r JOIN s2 ON s2.obs = r.observation_id JOIN ref ON ref.observation_id = s2.src
     WHERE r.decision = 'matched' AND ref.decision = 'matched' AND r.tree_entity_id <> ref.tree_entity_id;
    IF n_wrong = 0 AND (SELECT count(*) FROM r2 WHERE decision = 'matched' AND attribute = 'height') > 500 THEN
        RAISE NOTICE 'TM4 height-only matching links no observation to a wrong tree: ok';
    ELSE
        RAISE EXCEPTION 'TM4 FEHLER: % height-only matches on a wrong tree', n_wrong;
    END IF;
END $$;

-- Recording: new gets a fresh entity, a rerun writes nothing
CREATE TEMP TABLE w1 AS SELECT * FROM trees.record_observation_matches(ARRAY(SELECT obs FROM s1), NULL, 'test 728');
CREATE TEMP TABLE n1 AS SELECT count(*) AS n FROM trees.entity_matches WHERE observation_id IN (SELECT obs FROM s1);
CREATE TEMP TABLE w2 AS SELECT * FROM trees.record_observation_matches(ARRAY(SELECT obs FROM s1), NULL, 'test 728');

DO $$
BEGIN
    IF (SELECT count(*) FROM w1 WHERE decision = 'new' AND tree_entity_id IS NOT NULL) = 1
       AND (SELECT count(*) FROM w1 WHERE decision = 'ambiguous' AND tree_entity_id IS NOT NULL) = 0 THEN
        RAISE NOTICE 'TM5 new gets a fresh entity, ambiguous none: ok';
    ELSE
        RAISE EXCEPTION 'TM5 FEHLER: entities on new/ambiguous rows wrong';
    END IF;
    IF (SELECT count(*) FROM trees.entity_matches WHERE observation_id IN (SELECT obs FROM s1)) = (SELECT n FROM n1)
       AND (SELECT count(*) FROM w2) = (SELECT count(*) FROM w1)
       AND (SELECT count(*) FROM w2 x JOIN w1 y USING (observation_id) WHERE x.entity_match_id <> y.entity_match_id) = 0 THEN
        RAISE NOTICE 'TM6 a rerun keeps the decisions and writes nothing: ok';
    ELSE
        RAISE EXCEPTION 'TM6 FEHLER: the rerun wrote rows';
    END IF;
END $$;

-- A changed answer supersedes: move one matched copy 3 m away, rerun
UPDATE trees.observations o SET position = ST_Transform(ST_Translate(ST_Transform(o.position, 32632), 3, 0), 4326)
 WHERE o.observation_id = (SELECT min(observation_id) FROM w1 WHERE decision = 'matched');
CREATE TEMP TABLE w3 AS SELECT * FROM trees.record_observation_matches(ARRAY(SELECT obs FROM s1), NULL, 'test 728');
DO $$
DECLARE moved bigint := (SELECT min(observation_id) FROM w1 WHERE decision = 'matched');
BEGIN
    IF (SELECT count(*) FROM trees.entity_matches WHERE observation_id = moved) = 2
       AND (SELECT decision FROM public.current_entity_matches WHERE observation_id = moved) IN ('new', 'ambiguous')
       AND (SELECT e.supersedes_entity_match_id FROM trees.entity_matches e
              JOIN public.current_entity_matches c USING (entity_match_id) WHERE c.observation_id = moved)
           = (SELECT entity_match_id FROM w1 WHERE observation_id = moved) THEN
        RAISE NOTICE 'TM7 a changed decision supersedes the old one: ok';
    ELSE
        RAISE EXCEPTION 'TM7 FEHLER: the changed decision did not supersede';
    END IF;
END $$;

ROLLBACK;
