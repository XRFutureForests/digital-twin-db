#!/usr/bin/env python3
"""
Give projected trees their age: baseline age_years plus the elapsed years.

The second job of this script, estimating a missing baseline age from height, is
suspended: the parameters it used were not the ones of the paper it cited
(Pretzsch et al. 2025). It comes back with pylometree's
age_from_height_pretzsch2025, which needs a site index and a stand density index
per tree. Ages already stored from the old parameters are to be recomputed then
(shared.processes "Tree Age Estimation" marks the runs).

Usage:
    python fill_missing_ages.py             # apply
    python fill_missing_ages.py --dry-run   # count only
"""

from __future__ import annotations

import argparse
import sys
from pathlib import Path

sys.path.insert(0, str(Path(__file__).parent.parent))
from utils.db import get_db_connection


def main() -> None:
    ap = argparse.ArgumentParser(description=__doc__)
    ap.add_argument("--dry-run", action="store_true", help="Count, write nothing")
    args = ap.parse_args()

    conn = get_db_connection()
    cur = conn.cursor()

    # A projected tree's age is its baseline age plus the elapsed years -- exact,
    # and it avoids inverting a modelled height through a modelled curve.
    cur.execute(
        """UPDATE trees.trees sim
           SET age_years = base.age_years + COALESCE(sim.time_delta_yrs, 0)::int
           FROM trees.trees base
           WHERE sim.tree_entity_id = base.tree_entity_id
             AND base.variant_id IN (SELECT variant_id FROM shared.variants
                                     WHERE variant_type_id = (SELECT variant_type_id
                                       FROM shared.variant_types WHERE variant_type_name = 'original'))
             AND base.age_years IS NOT NULL
             AND sim.age_years IS NULL
             AND sim.tree_id <> base.tree_id"""
    )
    n_sim = cur.rowcount

    print("Baseline ages from height: suspended, none estimated")
    if args.dry_run:
        conn.rollback()
        print(f"[dry-run] {n_sim} projected trees would get an age; nothing written")
        return
    conn.commit()
    print(f"Updated {n_sim} projected trees")


if __name__ == "__main__":
    main()
