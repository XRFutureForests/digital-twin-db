#!/usr/bin/env python3
"""
Fill missing tree heights from height-diameter curves fitted to this database.

For every species with at least MIN_TREES measured trees (height_source
'measured' or 'measured_tls', baseline variant, stem-1 DBH), a Naslund curve
H = 1.3 + D^2 / (a + b*D)^2 (D in cm) is fitted with pylometree, pooled over all
sites except the marteloscope plots (EXCLUDED_FROM_FIT). Species with fewer
measured trees get the curve pooled over their leaf type (broadleaf / needleleaf). The fit is redone on every run, so new
measurements improve it.

Why Naslund and not Chapman-Richards: the measured conifers have few small
trees (spruce DBH >= 18.5 cm, larch >= 40 cm), so a free Chapman-Richards fit
drifts to an unbounded power law and gives a 5 cm understory spruce 14 m.
Naslund passes through 1.3 m at D = 0 and has an asymptote 1.3 + 1/b^2, which
keeps extrapolation to small and large trees plausible.

By default only baseline trees with a DBH and no height are filled. Heights this
script wrote before (including the old generic 'allometric_pylometree' fill,
which used one unfitted curve, a=30 b=0.05 c=1, for every species) are only
rewritten with --refit N, where N is the number of them that change: the curves
move whenever measured trees are added or removed. The tree
record's data_source_type stays 'field': only the height is modelled, and
height_source says so ('allometric_fitted_species' or
'allometric_fitted_leaf_type').

A tree whose height changes loses every value derived from the old height --
age, crown width and base, volume, stem volumes, biomass, carbon -- so that the
three fill scripts recompute them. Run, in this order:
    silva-connector scripts/fill_allometry.R  (crown, volume)
    fill_missing_ages.py
    fill_missing_biomass.py

Usage:
    python fill_missing_heights.py             # fill empty heights
    python fill_missing_heights.py --dry-run   # fit and preview only
    python fill_missing_heights.py --refit 12  # also rewrite filled heights, exactly 12
"""

import argparse
import sys
from collections import defaultdict
from pathlib import Path

import numpy as np

sys.path.insert(0, str(Path(__file__).parent.parent))
from utils.canopy_heights import MEASURED, copied_groups, measured_trees
from utils.db import get_db_connection

try:
    import pylometree
    from pylometree.fitting.nonlinear import fit_model
except ImportError:
    print("pylometree not installed. Run: pip install pylometree")
    sys.exit(1)

MIN_TREES = 20
# A fitted asymptote outside this range is a failed fit, not a species trait.
PLAUSIBLE_ASYMPTOTE_M = (8.0, 75.0)
SPECIES_SOURCE = "allometric_fitted_species"
LEAF_TYPE_SOURCE = "allometric_fitted_leaf_type"
REFILLED = ("allometric_pylometree", SPECIES_SOURCE, LEAF_TYPE_SOURCE)
# Marteloscope plots stay out of the fit (owner 2026-11-18): adding them shifted silver fir
# 2.7-3.5 m and raised the held-out RMSE of the other sites' measured trees (3.82 -> 3.98 m).
EXCLUDED_FROM_FIT = ("klosterwald", "mooswald", "rosskopf")

BASELINE = """
    t.variant_type_id = (SELECT variant_type_id FROM shared.variant_types
                         WHERE variant_type_name = 'original')
"""


def fetch(conn, where: str, params: tuple) -> list:
    cur = conn.cursor()
    cur.execute(
        f"""
        SELECT t.tree_id, s.scientific_name, s.leaf_type, st.dbh_cm, t.height_m
        FROM trees.trees t
        JOIN shared.taxa s ON t.taxon_id = s.taxon_id
        JOIN trees.stems st ON st.tree_id = t.tree_id AND st.stem_number = 1
        WHERE {BASELINE} AND st.dbh_cm > 0 AND ({where})
        """,
        params,
    )
    rows = cur.fetchall()
    cur.close()
    return rows


def fetch_sources(conn, tree_ids: list) -> list:
    cur = conn.cursor()
    cur.execute(
        "SELECT tree_id, height_source, height_m FROM trees.trees WHERE tree_id = ANY(%s)",
        (tree_ids,),
    )
    rows = cur.fetchall()
    cur.close()
    return rows


def naslund(d, a, b):
    return 1.3 + d**2 / (a + b * d) ** 2


def fit(dbh: list, height: list):
    """Naslund fit, or None when it fails or its asymptote is implausible."""
    result = fit_model(
        naslund, np.asarray(dbh, float), np.asarray(height, float),
        param_names=["a", "b"], p0=[1.5, 0.18], bounds=([0.0, 0.05], [20.0, 1.0]),
        model_name="naslund",
    )
    asymptote = 1.3 + 1 / result.params["b"] ** 2
    if not result.converged or not PLAUSIBLE_ASYMPTOTE_M[0] <= asymptote <= PLAUSIBLE_ASYMPTOTE_M[1]:
        return None
    return result


def fit_curves(training: list) -> tuple[dict, dict]:
    """Curves per species and per leaf type from the measured trees; prints the table."""
    by_species, by_leaf = defaultdict(lambda: ([], [])), defaultdict(lambda: ([], []))
    for _, species, leaf_type, dbh, h in training:
        for group in (by_species[species], by_leaf[leaf_type]):
            group[0].append(float(dbh))
            group[1].append(float(h))

    leaf_fits = {k: fit(*v) for k, v in by_leaf.items() if len(v[0]) >= MIN_TREES}
    species_fits = {}
    def row(label, n, result):
        a, b = result.params["a"], result.params["b"]
        print(f"{label:<28} {n:>5} {a:6.3f} {b:7.4f} {1.3 + 1 / b**2:7.1f} {result.metrics['rmse']:7.2f}")

    print(f"\n{'curve':<28} {'n':>5} {'a':>6} {'b':>7} {'asym m':>7} {'RMSE m':>7}")
    for name, (dbh, h) in sorted(by_species.items()):
        if len(dbh) >= MIN_TREES and (result := fit(dbh, h)):
            species_fits[name] = result
            row(name, len(dbh), result)
    for name, result in sorted(leaf_fits.items()):
        if result:
            row(f"[{name}]", len(by_leaf[name][0]), result)
    return species_fits, leaf_fits


def select_updates(updates: list, current: dict, species: dict, refit: int | None) -> tuple[list, str]:
    """The (height, source, tree_id) updates a run may write, and the filled heights it would change.

    current: tree_id -> (height_m, height_source). Raises ValueError when refit names another count.
    """
    filled = [u for u in updates if current[u[2]][0] is not None]
    deltas = defaultdict(list)
    for height, _, tid in filled:
        deltas[species[tid]].append(height - float(current[tid][0]))
    report = "\n".join(
        f"  {name}: {len(d)} trees, median {np.median(d):+.1f} m ({min(d):+.1f} to {max(d):+.1f})"
        for name, d in sorted(deltas.items()))
    if refit is None:
        return [u for u in updates if current[u[2]][0] is None], report
    if refit != len(filled):
        raise ValueError(f"--refit {refit}, but {len(filled)} filled heights would change:\n{report}")
    return updates, report


def write(conn, updates: list) -> None:
    cur = conn.cursor()
    cur.execute(
        "SET LOCAL app.change_reason = %s",
        (f"Naslund H-D fitted to measured trees (pylometree {pylometree.__version__})",),
    )
    cur.executemany(
        """
        UPDATE trees.trees
        SET height_m = %s,
            height_source = %s,
            data_source_type_id = (SELECT data_source_type_id FROM trees.data_source_types
                                   WHERE data_source_type_name = 'field'),
            age_years = NULL, crown_width_m = NULL, crown_base_height_m = NULL,
            volume_m3 = NULL, biomass_kg = NULL, carbon_content_kg = NULL,
            updated_at = NOW(),
            updated_by = 'fill_missing_heights'
        WHERE tree_id = %s
        """,
        updates,
    )
    cur.execute(
        "UPDATE trees.stems SET stem_volume_m3 = NULL WHERE tree_id = ANY(%s)",
        ([tid for _, _, tid in updates],),
    )


def main():
    parser = argparse.ArgumentParser(description="Fill missing tree heights via fitted H-D curves")
    parser.add_argument("--dry-run", action="store_true", help="Fit and preview without updating")
    parser.add_argument("--refit", type=int, metavar="N",
                        help="also rewrite heights filled before; N = how many of them change")
    args = parser.parse_args()

    conn = get_db_connection()
    if copied := copied_groups(measured_trees(conn)):
        print("ERROR: thin trees carry canopy heights and would bend the curves; "
              "run replace_canopy_heights.py --apply first:")
        for group in copied:
            print(f"  {group}")
        return 1
    training = fetch(
        conn,
        "t.height_source IN %s AND t.height_m > 1.3 AND t.location_id NOT IN "
        "(SELECT location_id FROM shared.locations WHERE location_name IN %s)",
        (MEASURED, EXCLUDED_FROM_FIT),
    )
    targets = fetch(conn, "t.height_m IS NULL OR t.height_source IN %s", (REFILLED,))
    print(f"Measured trees for fitting: {len(training)}; trees to fill: {len(targets)}")

    species_fits, leaf_fits = fit_curves(training)

    updates, unfitted = [], defaultdict(int)
    current = {tid: (h, src) for tid, src, h in fetch_sources(conn, [t[0] for t in targets])}
    for tree_id, species, leaf_type, dbh, _ in targets:
        if species in species_fits:
            curve, source = species_fits[species], SPECIES_SOURCE
        elif leaf_fits.get(leaf_type):
            curve, source = leaf_fits[leaf_type], LEAF_TYPE_SOURCE
        else:
            unfitted[species] += 1
            continue
        height = round(float(curve.predict(float(dbh))), 2)
        old_h, old_src = current[tree_id]
        if old_src == source and old_h is not None and abs(float(old_h) - height) < 0.005:
            continue  # unchanged: keep its derived values
        updates.append((height, source, tree_id))

    try:
        updates, report = select_updates(
            updates, current, {t[0]: t[1] for t in targets}, args.refit)
    except ValueError as e:
        print(f"ERROR: {e}")
        return 1
    if report:
        kept = "rewritten" if args.refit is not None else "kept; --refit N rewrites them"
        print(f"\nFilled heights the curves would now change ({kept}):\n{report}")
    print(f"\nHeights to write: {len(updates)} of {len(targets)}; no curve: {dict(unfitted) or 0}")
    if args.dry_run:
        for h, source, tid in updates[:10]:
            print(f"  tree {tid}: {h:.2f} m ({source})")
        print("[dry-run] nothing written")
        return 0

    write(conn, updates)
    conn.commit()
    print(f"Updated {len(updates)} trees.")
    conn.close()
    return 0


if __name__ == "__main__":
    sys.exit(main())
