-- Remove the five PathFinder superplots (owner 2026-12-16: "delete everything on PathFinder").
--
-- They came in 2026-11-03 (XRFF-641) from the open Zenodo release (doi 10.5281/zenodo.20623034)
-- for testing. dt.unr dropped their rows 2026-12-08; the baseline snapshot
-- (20261109120001_reference_data.sql) still seeds the five locations on a fresh init, so this
-- migration removes them everywhere. It is idempotent: a database without them is unchanged.
--
-- Order: the locations first. Trees (and through them stems, audit links, microhabitats),
-- plots, scenarios, variants, deadwood and regeneration hang off shared.locations with
-- ON DELETE CASCADE. Campaigns only set their location to NULL, so they go by name next,
-- then the sampling design nothing else uses, then the one species no other site has
-- (a foreign key without cascade stops this step loudly if anything still uses it).
--
-- Down: none. Restore from the dev backup data/output/pfclean_2026-12-16/ or re-import
-- with import_pathfinder.py from git history (removed in the same change).

DELETE FROM shared.locations
 WHERE location_name IN ('tratice', 'krucmanove', 'goettingen2', 'valsain', 'vallombrosa_douglas');

DELETE FROM shared.campaigns
 WHERE campaign_name IN ('pathfinder_tratice', 'pathfinder_krucmanove', 'pathfinder_goettingen2',
                         'pathfinder_valsain', 'pathfinder_vallombrosa_douglas');

DELETE FROM shared.sampling_designs WHERE design_name = 'pathfinder_superplot';

DELETE FROM shared.taxa WHERE scientific_name = 'Chamaecyparis lawsoniana';
