-- Stands offered in the planning app (owner decision 2026-12-08).
--
-- The app listed every location that has trees, so test and teaching stands
-- (PathFinder, marteloscopes, synthetic demo stands) appeared next to the two
-- planning sites. This table names the stands the app offers; the app filters
-- its stand list and its all-stands queries on it. A new stand is one row here,
-- no app change. Curators manage the rows; everyone can read them, like the
-- stands themselves.

CREATE TABLE IF NOT EXISTS management.planning_locations (
    location_id integer PRIMARY KEY
                REFERENCES shared.locations(location_id) ON DELETE CASCADE,
    created_at  timestamptz NOT NULL DEFAULT now(),
    created_by  text DEFAULT auth.uid()::text
);

COMMENT ON TABLE management.planning_locations IS
    'Stands offered in the planning app; the app shows only these. One row per stand, managed by curators.';
COMMENT ON COLUMN management.planning_locations.location_id IS 'Stand offered in the planning app';
COMMENT ON COLUMN management.planning_locations.created_at IS 'When the stand was added to the app';
COMMENT ON COLUMN management.planning_locations.created_by IS 'User who added the stand (auth.uid)';

ALTER TABLE management.planning_locations ENABLE ROW LEVEL SECURITY;

DO $$
BEGIN
    IF NOT EXISTS (SELECT 1 FROM pg_policies WHERE schemaname = 'management'
                   AND tablename = 'planning_locations' AND policyname = 'Everyone can read planning locations') THEN
        CREATE POLICY "Everyone can read planning locations"
            ON management.planning_locations FOR SELECT USING (true);
    END IF;
    IF NOT EXISTS (SELECT 1 FROM pg_policies WHERE schemaname = 'management'
                   AND tablename = 'planning_locations' AND policyname = 'Curators can add planning locations') THEN
        CREATE POLICY "Curators can add planning locations"
            ON management.planning_locations FOR INSERT TO authenticated WITH CHECK (shared.is_curator());
    END IF;
    IF NOT EXISTS (SELECT 1 FROM pg_policies WHERE schemaname = 'management'
                   AND tablename = 'planning_locations' AND policyname = 'Curators can remove planning locations') THEN
        CREATE POLICY "Curators can remove planning locations"
            ON management.planning_locations FOR DELETE TO authenticated USING (shared.is_curator());
    END IF;
    IF NOT EXISTS (SELECT 1 FROM pg_policies WHERE schemaname = 'management'
                   AND tablename = 'planning_locations' AND policyname = 'Service role can manage all planning locations') THEN
        CREATE POLICY "Service role can manage all planning locations"
            ON management.planning_locations TO service_role USING (true) WITH CHECK (true);
    END IF;
END $$;

GRANT SELECT ON TABLE management.planning_locations TO anon, authenticated;
GRANT INSERT, DELETE ON TABLE management.planning_locations TO authenticated;
GRANT ALL ON TABLE management.planning_locations TO service_role;

INSERT INTO management.planning_locations (location_id, created_by)
SELECT location_id, 'migration'
  FROM shared.locations
 WHERE location_name IN ('ecosense', 'mathisle')
ON CONFLICT (location_id) DO NOTHING;
