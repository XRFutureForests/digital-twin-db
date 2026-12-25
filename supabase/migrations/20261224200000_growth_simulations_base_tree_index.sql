-- Index for the foreign key growth_simulations.base_tree_id -> trees.trees (ON DELETE SET NULL).
-- Without it every deleted tree scans the whole table. Replacing one stored SILVA forecast (14,950 trees, 782,100 rows
-- in growth_simulations) spent 9 min 38 s of 10 min 30 s on that delete (measured 2026-12-15).
CREATE INDEX IF NOT EXISTS idx_growthsim_base_tree ON trees.growth_simulations USING btree (base_tree_id);
