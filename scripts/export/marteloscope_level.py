#!/usr/bin/env python3
"""
Export a marteloscope as a static tree table for an Unreal teaching level (XRFF-797, lab book E256).

Reads one marteloscope location from the database (read-only), adds the stem volume per tree from
pylometree, checks the stand totals against the producer's published plot sheet and writes

    <out>/rows_level.json      ST_Tree rows of the plot, then of the surround (the plot's own trees tiled once
                               around it, location_name '<plot>_surround'); engine cm relative to the plot centre
    <out>/level.json           origin, border, sign, species registry, stand totals, per-tree facts
                               (number, volume, microhabitats) for the editor build and the checks

    python scripts/export/marteloscope_level.py mooswald data/output/e256_mooswald

The rows have the layout of the demo-stands export (sandbox Tools/EditorScripts/2026-12-02_demo_stands/
export_rows.sql), which the sandbox's BP_ScenarioManager reads through DT_Trees_<Site>_Static.
Positions: the trees' local frame (x east, y north, metres) as measured; the plot centre is the GBIF
centroid (about 500 m uncertain), see import_marteloscopes.py.
"""

from __future__ import annotations

import argparse
import json
import math
import sys
from dataclasses import asdict, dataclass
from pathlib import Path

from pylometree.models.volume import volume_form_factor
from pyproj import Transformer

sys.path.insert(0, str(Path(__file__).parent.parent))
from utils.db import get_db_connection  # noqa: E402

PLOT_SIDE_M = 100.0
PLOT_AREA_HA = 1.0
# pylometree's generic stem volume (V = f * pi/4 * d^2 * h). The producer's volume function is not
# published; on Mooswald (broadleaves only) f = 0.5 and the TapeS merchantable volume over bark agree
# within 0.1 % on the stand total (E256), so the simplest function is taken.
FORM_FACTOR = 0.5
# border line this far outside the outermost stem surface (the nominal 100 m edge cuts stems)
BORDER_CLEAR_M = 0.3
# surround: copies of the plot's trees in the eight neighbouring tiles, kept from GAP to BAND outside the
# border, none within SIGN_CLEAR of the sign
SURROUND_GAP_M = 2.0
SURROUND_BAND_M = 40.0
SIGN_OUTSIDE_M = 4.0
SIGN_CLEAR_M = 6.0
SURROUND_ID_OFFSET = 10_000_000  # surround tree_id = offset * tile + plot tree_id, never a DB id


@dataclass(frozen=True)
class DrawnAs:
    """How a species is drawn: by the rows of a tree-library species or by a MegaPlants stand-in.

    Dead trees are drawn as the leafless static twin of their library mesh; a MegaPlants stand-in has no static
    twin, so its dead trees borrow dead_as (a library species) under the name '<species> (dead)'."""

    library_species: str | None
    megaplants: str | None  # /Game/Megaplant_Library/<folder>, meshes <name>_A.._D
    reason: str
    dead_as: str | None = None

    def __post_init__(self):
        if (self.library_species is None) == (self.megaplants is None):
            raise ValueError("DrawnAs needs exactly one of library_species and megaplants")
        if (self.megaplants is None) != (self.dead_as is None):
            raise ValueError("a MegaPlants stand-in needs dead_as, a library species needs none")
        if not self.reason:
            raise ValueError("DrawnAs needs a reason")


def drawn_species_name(species: str, living: bool) -> str:
    """species_name the level's catalog joins on (the dead stand-in alias, else the species itself)."""
    return species if living or SPECIES_DRAWN_AS[species].dead_as is None else species + " (dead)"


_OWNER = "owner decision 2026-12-15 (hub decisions.md, XRFF-794)"
# Keyed by ue_trees.species_name, the name the plot's catalog join uses. Library names = DT_TreeLibrary.Species.
SPECIES_DRAWN_AS: dict[str, DrawnAs] = {
    "European Oak": DrawnAs("European Oak", None, "library species"),
    "Common Ash": DrawnAs("Common Ash", None, "library species"),
    "Sycamore Maple": DrawnAs("Sycamore Maple", None, "library species"),
    "Small-leaved Linden": DrawnAs("Small-leaved Linden", None, "library species"),
    "Black Cherry": DrawnAs("Wild Cherry", None, "not in the library; wild cherry, same genus, " + _OWNER),
    "Northern Red Oak": DrawnAs("European Oak", None, "not in the library; European oak, same genus, " + _OWNER),
    # dead_as European Beech: smooth grey bark like hornbeam, alder and hazel; only the leafless stem shows
    "European Hornbeam": DrawnAs(None, "Tree_Hornbeam/Tree_Hornbeam_01", "MegaPlants stand-in, " + _OWNER,
                                 "European Beech"),
    "Black Alder": DrawnAs(None, "Tree_Black_Alder/Tree_Black_Alder_01", "MegaPlants stand-in, " + _OWNER,
                           "European Beech"),
    "Common Hazel": DrawnAs(None, "Tree_Common_Hazel/Tree_Common_Hazel_01", "MegaPlants stand-in, " + _OWNER,
                            "European Beech"),
    "European White Elm": DrawnAs(None, "Tree_Hornbeam/Tree_Hornbeam_01", "elm takes the hornbeam stand-in, " + _OWNER,
                                  "European Beech"),
}


@dataclass(frozen=True)
class PublishedSheet:
    """Stand totals the producer published, with the tolerance the export accepts."""

    n_ha: int
    g_m2ha: float
    v_m3ha: float
    g_tol_m2ha: float
    v_tol_rel: float
    source: str

    def __post_init__(self):
        if self.n_ha <= 0 or self.g_m2ha <= 0 or self.v_m3ha <= 0:
            raise ValueError("published totals must be positive")
        if not 0 < self.v_tol_rel < 0.2 or not 0 < self.g_tol_m2ha < 1:
            raise ValueError("tolerance out of range")


# Integrate+ info sheet DE_InfoSheet_Mooswald_en (read 2026-12-15): 587 / 26.7 / 310.2. The field guide
# (Integrate+ Technical Paper 8, 2016) prints 26.6 / 319.4: the two sources differ by 3 % in volume.
# Tolerances: G covers both printings; V +-5 % of the sheet covers the booklet and the gap between volume
# functions (the producer's is not named).
PUBLISHED = {
    "mooswald": PublishedSheet(587, 26.7, 310.2, 0.15, 0.05,
                               "Integrate+ info sheet Mooswald (2014 survey); booklet 26.6 m2/ha, 319.4 m3/ha"),
}


def basal_area_m2(dbh_cm: float) -> float:
    return math.pi / 4.0 * (dbh_cm / 100.0) ** 2


def stem_volume_m3(dbh_cm, height_m):
    return volume_form_factor(dbh_cm, height_m, FORM_FACTOR)


def stand_totals(trees: list[dict], area_ha: float) -> dict:
    """N (all stems), G and V (living stems) per hectare. trees: dicts with dbh_cm, height_m, living."""
    live = [t for t in trees if t["living"]]
    return dict(
        n_ha=len(trees) / area_ha,
        n_dead=len(trees) - len(live),
        g_m2ha=sum(basal_area_m2(t["dbh_cm"]) for t in live) / area_ha,
        v_m3ha=float(sum(stem_volume_m3(t["dbh_cm"], t["height_m"]) for t in live)) / area_ha,
    )


def check_published(totals: dict, sheet: PublishedSheet) -> list[str]:
    """Differences against the published sheet beyond its tolerance (empty = pass)."""
    errors = []
    if round(totals["n_ha"]) != sheet.n_ha:
        errors.append(f"N {totals['n_ha']:.0f}/ha, published {sheet.n_ha}")
    if abs(totals["g_m2ha"] - sheet.g_m2ha) > sheet.g_tol_m2ha:
        errors.append(f"G {totals['g_m2ha']:.2f} m2/ha, published {sheet.g_m2ha} +- {sheet.g_tol_m2ha}")
    if abs(totals["v_m3ha"] / sheet.v_m3ha - 1) > sheet.v_tol_rel:
        errors.append(f"V {totals['v_m3ha']:.1f} m3/ha, published {sheet.v_m3ha} +- {sheet.v_tol_rel:.0%}")
    return errors


def border_rect(trees: list[dict]) -> tuple[float, float, float, float]:
    """(x0, y0, x1, y1) local metres: the stems' extent plus BORDER_CLEAR_M."""
    r = [t["dbh_cm"] / 200.0 for t in trees]
    return (min(t["x"] - ri for t, ri in zip(trees, r)) - BORDER_CLEAR_M,
            min(t["y"] - ri for t, ri in zip(trees, r)) - BORDER_CLEAR_M,
            max(t["x"] + ri for t, ri in zip(trees, r)) + BORDER_CLEAR_M,
            max(t["y"] + ri for t, ri in zip(trees, r)) + BORDER_CLEAR_M)


def surround(trees: list[dict], border, sign_xy) -> list[dict]:
    """The plot's trees copied into the eight neighbouring tiles, kept between SURROUND_GAP_M and
    SURROUND_BAND_M outside the border and away from the sign. Copies keep species and size."""
    x0, y0, x1, y1 = border
    out = []
    tiles = [(i, j) for i in (-1, 0, 1) for j in (-1, 0, 1) if (i, j) != (0, 0)]
    for k, (i, j) in enumerate(tiles, 1):
        for t in trees:
            x, y = t["x"] + i * PLOT_SIDE_M, t["y"] + j * PLOT_SIDE_M
            dx = max(x0 - x, 0.0, x - x1)
            dy = max(y0 - y, 0.0, y - y1)
            outside = max(dx, dy)
            if not SURROUND_GAP_M <= outside <= SURROUND_BAND_M:
                continue
            if math.hypot(x - sign_xy[0], y - sign_xy[1]) < SIGN_CLEAR_M:
                continue
            out.append(dict(t, x=x, y=y, tree_id=SURROUND_ID_OFFSET * k + t["tree_id"], tile=k))
    return out


QUERY = """
select u.tree_id, u.tree_entity_id, u.location_id, u.scenario_id, u.variant_id, u.location_name,
       u.scenario_name, u.variant_name, u.species_name, u.scientific_name, u.height_m::float, u.dbh_cm::float,
       u.age_years, u.has_competition, u.has_sensors, u.latitude::float, u.longitude::float, u.simulation_year,
       u.variant_type_name, u.health_score::float, u.sensor_ref, u.sort_order, u.time_delta_yrs::float,
       u.variant_type_id, u.scenario_code, u.management_regime_id, u.management_regime_name,
       u.climate_pathway_id, u.climate_pathway_name, u.tree_status_id, u.tree_status_name, u.leaf_type,
       t.tree_number, (t.source_attributes->>'local_x_m')::float as x, (t.source_attributes->>'local_y_m')::float as y,
       coalesce((select json_agg(json_build_object('type', m.type_name, 'group', m.type_group, 'count', m.count)
                                 order by m.type_number)
                 from public.tree_microhabitats m where m.tree_id = u.tree_id), '[]') as microhabitats
from public.ue_trees u join trees.trees t using (tree_id)
where u.location_name = %s
order by t.tree_number
"""


def fetch(location_name: str) -> list[dict]:
    with get_db_connection() as conn, conn.cursor() as cur:
        cur.execute(QUERY, (location_name,))
        cols = [c.name for c in cur.description]
        rows = [dict(zip(cols, r)) for r in cur.fetchall()]
    if not rows:
        raise SystemExit(f"no trees for location {location_name!r}")
    if any(r["x"] is None or r["y"] is None for r in rows):
        raise SystemExit("trees without local_x_m/local_y_m in source_attributes")
    for r in rows:
        r["living"] = r["tree_status_name"] != "dead"
    return rows


def st_tree_row(i: int, t: dict) -> dict:
    """One ST_Tree row (export_rows.sql layout); original_x/y in engine cm, centre of the plot = 0."""
    h = PLOT_SIDE_M / 2
    return {
        "Name": str(i), "tree_id": t["tree_id"], "tree_entity_id": str(t["tree_entity_id"]),
        "location_id": t["location_id"], "scenario_id": t["scenario_id"], "variant_id": t["variant_id"],
        "location_name": t["location_name"], "scenario_name": t["scenario_name"], "variant_name": t["variant_name"],
        "species_name": drawn_species_name(t["species_name"], t["living"]),
        "height_m": t["height_m"], "dbh_cm": t["dbh_cm"],
        "crown_width_m": 0, "crown_base_height_m": 0, "age_years": t["age_years"] or 0,
        "has_competition": t["has_competition"], "has_sensors": t["has_sensors"],
        "latitude": t["latitude"], "longitude": t["longitude"],
        "original_x": round((t["x"] - h) * 100, 1), "original_y": round(-(t["y"] - h) * 100, 1),
        "source_crs": "", "simulation_year": t["simulation_year"], "variant_type_name": t["variant_type_name"],
        "scientific_name": t["scientific_name"], "health_score": t["health_score"] or 0,
        "sensor_ref": t["sensor_ref"] or "", "sort_order": t["sort_order"], "time_delta_yrs": t["time_delta_yrs"],
        "variant_type_id": t["variant_type_id"], "scenario_code": t["scenario_code"],
        "management_regime_id": t["management_regime_id"], "management_regime_name": t["management_regime_name"],
        "climate_pathway_id": t["climate_pathway_id"], "climate_pathway_name": t["climate_pathway_name"],
        "tree_status_id": t["tree_status_id"] or 0, "tree_status_name": t["tree_status_name"] or "",
        "leaf_type": t["leaf_type"],
    }


def origin(trees: list[dict]) -> dict:
    """EPSG:25832 and WGS84 of the plot centre (local 50, 50) from the trees' stored positions."""
    to_utm = Transformer.from_crs(4326, 25832, always_xy=True)
    e = [to_utm.transform(t["longitude"], t["latitude"]) for t in trees]
    h = PLOT_SIDE_M / 2
    e0 = sum(ee - t["x"] for (ee, _), t in zip(e, trees)) / len(trees) + h
    n0 = sum(nn - t["y"] for (_, nn), t in zip(e, trees)) / len(trees) + h
    resid = max(math.hypot(ee - e0 - (t["x"] - h), nn - n0 - (t["y"] - h)) for (ee, nn), t in zip(e, trees))
    if resid > 0.05:
        raise SystemExit(f"stored positions do not follow the local frame (max {resid:.2f} m)")
    lon, lat = Transformer.from_crs(25832, 4326, always_xy=True).transform(e0, n0)
    return dict(easting=e0, northing=n0, latitude=lat, longitude=lon, crs="EPSG:25832")


def main() -> int:
    p = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    p.add_argument("location_name")
    p.add_argument("out", type=Path)
    a = p.parse_args()

    trees = fetch(a.location_name)
    missing = sorted({t["species_name"] for t in trees} - SPECIES_DRAWN_AS.keys())
    if missing:
        raise SystemExit(f"species without a SPECIES_DRAWN_AS entry: {missing}")
    totals = stand_totals(trees, PLOT_AREA_HA)
    sheet = PUBLISHED[a.location_name]
    errors = check_published(totals, sheet)
    print(f"stand totals: N {totals['n_ha']:.0f}/ha ({totals['n_dead']} dead), G {totals['g_m2ha']:.2f} m2/ha, "
          f"V {totals['v_m3ha']:.1f} m3/ha (living); published {sheet.n_ha} / {sheet.g_m2ha} / {sheet.v_m3ha}")
    if errors:
        print("OUTSIDE the published sheet:", *errors, sep="\n  ")
        return 1

    border = border_rect(trees)
    sign_xy = ((border[0] + border[2]) / 2, border[1] - SIGN_OUTSIDE_M)  # south edge, outside the border
    ring = surround(trees, border, sign_xy)
    h = PLOT_SIDE_M / 2
    cm = lambda x, y: (round((x - h) * 100, 1), round(-(y - h) * 100, 1))  # noqa: E731
    a.out.mkdir(parents=True, exist_ok=True)
    # one table, one plot actor: the surround rows share location and variant (the plot's filters) and are told
    # apart by location_name "<plot>_surround" and tree_id >= SURROUND_ID_OFFSET
    rows = [st_tree_row(i, t) for i, t in enumerate(trees)]
    rows += [dict(st_tree_row(len(trees) + i, t), location_name=a.location_name + "_surround") for i, t in enumerate(ring)]
    (a.out / "rows_level.json").write_text(json.dumps(rows), encoding="utf-8")
    level = dict(
        location_name=a.location_name, source="Integrate+ marteloscope data via GBIF, doi 10.15468/ocof3v, CC BY 4.0",
        origin=origin(trees), plot_side_m=PLOT_SIDE_M,
        border_cm=[*cm(border[0], border[3]), *cm(border[2], border[1])],  # (x min, y min, x max, y max) engine
        border_m=[round(v, 2) for v in border], sign_cm=cm(*sign_xy),
        surround=dict(gap_m=SURROUND_GAP_M, band_m=SURROUND_BAND_M, trees=len(ring)),
        species_drawn_as={k: asdict(v) for k, v in SPECIES_DRAWN_AS.items()},
        totals=totals, published=asdict(sheet), volume=f"pylometree volume_form_factor f={FORM_FACTOR}",
        trees=[dict(tree_id=t["tree_id"], number=t["tree_number"], species=t["species_name"], dbh_cm=t["dbh_cm"],
                    height_m=t["height_m"], living=t["living"], volume_m3=round(float(stem_volume_m3(
                        t["dbh_cm"], t["height_m"])), 3), x_cm=cm(t["x"], t["y"])[0], y_cm=cm(t["x"], t["y"])[1],
                    microhabitats=t["microhabitats"], drawn_species=drawn_species_name(t["species_name"], t["living"]))
               for t in trees],
        surround_trees=[dict(tree_id=t["tree_id"], species=t["species_name"], dbh_cm=t["dbh_cm"], height_m=t["height_m"],
                             x_cm=cm(t["x"], t["y"])[0], y_cm=cm(t["x"], t["y"])[1]) for t in ring],
    )
    (a.out / "level.json").write_text(json.dumps(level, indent=1, default=str), encoding="utf-8")
    print(f"{len(trees)} plot trees, {len(ring)} surround trees, border {border[2] - border[0]:.2f} x "
          f"{border[3] - border[1]:.2f} m -> {a.out}")
    return 0


if __name__ == "__main__":
    sys.exit(main())
