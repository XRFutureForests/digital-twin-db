#!/usr/bin/env python3
"""
Replace canopy heights that thin trees carry as their own (E309, OD-128).

Finds the groups with utils/canopy_heights.py and gives each of their trees the height of a Naslund
curve fitted to the laser-scanned trees ('measured_tls') of the same site and species below
FIT_BELOW_CM. Thicker trees stay out of the fit: they pull the curve up for the thinnest trees and
down at 15 to 20 cm.

Limit: the heights are estimates, marked as such in height_source. They are right on average, not
per tree: hold-out error of a single tree 3.3 m (RMSE, 324 scanned ECOSENSE beeches below 20 cm
DBH), and at 15 to 20 cm the curve is about 1 m too low on average.

Run after import_tls_heights.py, which gives every tree with a sure scan its own height, and before
fill_missing_heights.py, which refuses to fit while such a group is left.

Per tree: height_m, height_source := 'allometric_fitted_site_scan', field_notes += the old value as
'tls_canopy_height_m' (as in scripts/seed/ecosense_canopy_height_fix.sql). Values derived from the
old height are cleared; refill them with silva-connector scripts/fill_allometry.R and
fill_missing_biomass.py. The old rows go to data/output/canopy_heights/ first.
A second run finds nothing to do.

Usage:
    python replace_canopy_heights.py            # list and preview
    python replace_canopy_heights.py --apply    # write
"""

import argparse
import csv
import sys
from datetime import datetime
from pathlib import Path

sys.path.insert(0, str(Path(__file__).parent.parent))
sys.path.insert(0, str(Path(__file__).parent))
from fill_missing_heights import MIN_TREES, fit
from utils.canopy_heights import CopiedGroup, MeasuredTree, copied_groups, measured_trees
from utils.db import REPO_ROOT, get_db_connection

FIT_BELOW_CM = 30.0
HEIGHT_SOURCE = "allometric_fitted_site_scan"
BACKUP_DIR = REPO_ROOT / "data" / "output" / "canopy_heights"


def new_heights(group: CopiedGroup, trees: list[MeasuredTree]) -> dict[int, float]:
    """tree_id -> height from the scanned trees of the group's site and species."""
    scans = [t for t in trees if t.height_source == "measured_tls" and t.dbh_cm < FIT_BELOW_CM
             and (t.site, t.species) == (group.site, group.species)]
    curve = fit([t.dbh_cm for t in scans], [t.height_m for t in scans]) if len(scans) >= MIN_TREES else None
    if curve is None:
        raise ValueError(f"no usable curve from {len(scans)} scanned trees for {group}")
    return {t.tree_id: round(float(curve.predict(t.dbh_cm)), 2) for t in group.trees}


def write_backup(trees: list[MeasuredTree], heights: dict[int, float]) -> Path:
    BACKUP_DIR.mkdir(parents=True, exist_ok=True)
    path = BACKUP_DIR / f"backup_{datetime.now():%Y%m%d_%H%M%S}.csv"
    with path.open("w", newline="", encoding="utf-8") as fh:
        writer = csv.writer(fh)
        writer.writerow(["tree_id", "site", "species", "dbh_cm", "old_height_m", "old_height_source", "new_height_m"])
        writer.writerows([t.tree_id, t.site, t.species, t.dbh_cm, t.height_m, t.height_source, heights[t.tree_id]]
                         for t in trees)
    return path


def apply(conn, heights: dict[int, float]) -> None:
    ids = list(heights)
    with conn.cursor() as cur:
        cur.execute("SET LOCAL app.change_reason = %s",
                    ("Canopy height of a thin tree replaced by the site's scan height curve (E309, OD-128)",))
        cur.execute(
            """UPDATE trees.trees t
                  SET height_m = n.height_m, height_source = %s,
                      field_notes = coalesce(t.field_notes || ' | ', '') || 'tls_canopy_height_m: ' || t.height_m,
                      age_years = NULL, crown_width_m = NULL, crown_base_height_m = NULL,
                      volume_m3 = NULL, biomass_kg = NULL, carbon_content_kg = NULL,
                      updated_at = NOW(), updated_by = 'replace_canopy_heights'
                 FROM unnest(%s::int[], %s::numeric[]) AS n(tree_id, height_m)
                WHERE t.tree_id = n.tree_id""",
            (HEIGHT_SOURCE, ids, [heights[i] for i in ids]),
        )
        if cur.rowcount != len(ids):
            raise RuntimeError(f"{cur.rowcount} rows updated, {len(ids)} expected")
        cur.execute("UPDATE trees.stems SET stem_volume_m3 = NULL WHERE tree_id = ANY(%s)", (ids,))


def main() -> int:
    parser = argparse.ArgumentParser(description="Replace canopy heights carried by thin trees")
    parser.add_argument("--apply", action="store_true", help="write (default: preview)")
    args = parser.parse_args()

    conn = get_db_connection()
    trees = measured_trees(conn)
    groups = copied_groups(trees)
    if not groups:
        print("No thin trees with canopy heights.")
        return 0
    heights = {}
    for group in groups:
        print(group)
        heights |= new_heights(group, trees)
    targets = sorted((t for g in groups for t in g.trees), key=lambda t: t.dbh_cm)
    for t in targets:
        print(f"  tree {t.tree_id}: DBH {t.dbh_cm:5.2f} cm  {t.height_m:5.2f} -> {heights[t.tree_id]:5.2f} m")
    print(f"Trees to change: {len(targets)}")
    if not args.apply:
        print("Preview only, nothing written.")
        return 0
    print(f"Backup: {write_backup(targets, heights)}")
    apply(conn, heights)
    conn.commit()
    print(f"Updated {len(targets)} trees. Refill the cleared values next (see the module docstring).")
    return 0


if __name__ == "__main__":
    sys.exit(main())
