"""Marteloscope level export: stand totals, published plot sheet, species registry, surround (E256)."""

import json
import math
import sys
from pathlib import Path

import pytest

SCRIPTS = Path(__file__).parents[3] / "scripts"
sys.path.insert(0, str(SCRIPTS))
sys.path.insert(0, str(SCRIPTS / "import"))
sys.path.insert(0, str(SCRIPTS / "export"))
import marteloscope_level as ml  # noqa: E402
from import_marteloscopes import INPUT_DIR, parse_tree  # noqa: E402


def test_stand_totals_hand_worked():
    # 40 cm living: G = pi/4 * 0.4^2 = 0.12566 m2, V = 0.5 * 0.12566 * 30 = 1.885 m3; the dead tree counts in N only
    trees = [dict(dbh_cm=40.0, height_m=30.0, living=True), dict(dbh_cm=20.0, height_m=15.0, living=False)]
    t = ml.stand_totals(trees, 0.5)
    assert t["n_ha"] == 4 and t["n_dead"] == 1
    assert t["g_m2ha"] == pytest.approx(0.125664 * 2, rel=1e-4)
    assert t["v_m3ha"] == pytest.approx(1.884956 * 2, rel=1e-4)


def test_published_mooswald_sheet():
    """The GBIF records of Mooswald give the producer's published totals (info sheet 587 / 26.7 / 310.2)."""
    path = INPUT_DIR / "mooswald.json"
    if not path.exists():
        pytest.skip("fetch first: python scripts/import/import_marteloscopes.py fetch (not committed)")
    trees = [parse_tree(t) for t in json.loads(path.read_text(encoding="utf-8"))["trees"]]
    rows = [dict(dbh_cm=t["dbh"], height_m=t["height"], living=t["living"]) for t in trees]
    totals = ml.stand_totals(rows, ml.PLOT_AREA_HA)
    assert ml.check_published(totals, ml.PUBLISHED["mooswald"]) == []
    # the booklet's printing too: G 26.6 m2/ha, V 319.4 m3/ha
    assert abs(totals["g_m2ha"] - 26.6) <= 0.15 and abs(totals["v_m3ha"] / 319.4 - 1) <= 0.05


def test_check_published_reports_a_miss():
    sheet = ml.PUBLISHED["mooswald"]
    assert len(ml.check_published(dict(n_ha=586, g_m2ha=27.0, v_m3ha=340.0), sheet)) == 3


def test_drawn_as_needs_exactly_one_source():
    with pytest.raises(ValueError):
        ml.DrawnAs("European Oak", "Tree_Hornbeam/Tree_Hornbeam_01", "both")
    with pytest.raises(ValueError):
        ml.DrawnAs(None, None, "none")


def test_owner_stand_ins():
    # owner decision 2026-12-15: elm takes hornbeam, black cherry wild cherry, red oak oak
    d = ml.SPECIES_DRAWN_AS
    assert d["European White Elm"].megaplants == d["European Hornbeam"].megaplants
    assert d["Black Cherry"].library_species == "Wild Cherry"
    assert d["Northern Red Oak"].library_species == "European Oak"


def test_dead_stand_ins_borrow_a_library_twin():
    # a dead tree is drawn as its mesh's leafless static twin; MegaPlants meshes have none
    assert ml.drawn_species_name("European Hornbeam", living=False) == "European Hornbeam (dead)"
    assert ml.drawn_species_name("European Hornbeam", living=True) == "European Hornbeam"
    assert ml.drawn_species_name("Black Cherry", living=False) == "Black Cherry"
    with pytest.raises(ValueError):
        ml.DrawnAs(None, "Tree_Hornbeam/Tree_Hornbeam_01", "no dead_as")


def test_surround_keeps_the_band_and_clears_the_sign():
    trees = [dict(tree_id=i, x=x, y=y, dbh_cm=20.0) for i, (x, y) in enumerate([(1, 50), (99, 50), (50, 1), (50, 60)])]
    border = (0.0, 0.0, 100.0, 100.0)
    ring = ml.surround(trees, border, (50.0, -4.0))
    for t in ring:
        outside = max(border[0] - t["x"], 0, t["x"] - border[2], border[1] - t["y"], t["y"] - border[3])
        assert ml.SURROUND_GAP_M <= outside <= ml.SURROUND_BAND_M
        assert math.hypot(t["x"] - 50, t["y"] + 4) >= ml.SIGN_CLEAR_M
    # (1, 50) copied east lands at 101: 1 m outside, inside the gap, so dropped; (99, 50) copied west at -1: dropped
    assert not [t for t in ring if abs(t["y"] - 50) < 1e-9 and abs(abs(t["x"] - 50) - 51) < 1e-9]
    # (50, 60) copied south lands at (50, -40): 40 m outside, kept
    assert [t for t in ring if t["x"] == 50 and t["y"] == -40]
