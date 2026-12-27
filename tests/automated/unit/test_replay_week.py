"""The baked sensor week: cleaning rules on hand-worked series, and the file as the scene reads it."""

import gzip
import json
import sys
from datetime import datetime
from pathlib import Path

import pytest

sys.path.insert(0, str(Path(__file__).parents[3] / "scripts" / "export"))
from replay_week import ReplayTree, ReplayWeek, clean_sap, clean_swp, measured_rain, ring_mean  # noqa: E402


def week(**tree) -> ReplayWeek:
    series = {"sap_l_h": [0.0, 12.5], "swp_mpa": [-0.3, -0.9], "soil_stem_pct": [12.0, 11.5],
              "soil_middle_pct": [None, None], "soil_edge_pct": [None, None]} | tree
    return ReplayWeek(
        "ecosense", "2025-07-01T00:00:00+02:00", 2, 32632, "modelled", [0.0, 1.5], [0.0, 100.0], [15.0, 16.0],
        [60.0, 65.0], [ReplayTree(766, "0b1c", "European Beech", 416758.8, 5346761.0, 29.5, 39.15, 8.6, **series)],
    )


def test_sap_night_noise_is_zero_and_a_negative_series_is_a_fault():
    assert clean_sap([-1.0, 10.0, None]) == [0.0, 10.0, None]
    assert clean_sap([-30.0, -38.0, 4.0]) == [None, None, None]


def test_water_potential_is_kept_or_dropped_whole():
    day = [-0.2] * 12 + [-0.9] * 12
    assert clean_swp(day) == day
    assert clean_swp([0.8] + day[1:]) == [None] * 24  # positive is impossible
    assert clean_swp([-7.4] + day[1:]) == [None] * 24  # beyond what the species survive
    assert clean_swp([0.0] * 24) == [None] * 24  # never moves below zero


def test_ring_mean_leaves_out_constant_probes():
    assert ring_mean([[10.0, 8.0], [14.0, None], [0.0, 0.0], [96.5, 96.5]], 2) == [10.0, 8.0]
    assert ring_mean([[0.0, 0.0]], 2) == [None, None]


def test_file_round_trip_keeps_gaps_and_the_names_the_scene_reads(tmp_path):
    written = week(swp_mpa=[None, None])
    path = tmp_path / "w.json"
    written.save(path)
    assert ReplayWeek.load(path) == written
    doc = json.loads(path.read_text(encoding="utf-8"))
    assert (doc["format"], doc["version"]) == ("xrff-replay-week", 1)
    assert doc["trees"][0]["swp_mpa"] == [None, None]
    assert set(doc["trees"][0]) == {
        "tree_id", "tree_entity_id", "species", "x_utm", "y_utm", "height_m", "dbh_cm", "crown_width_m",
        "sap_l_h", "swp_mpa", "soil_stem_pct", "soil_middle_pct", "soil_edge_pct",
    }
    assert not written.trees[0].complete and week().trees[0].complete
    assert week().sap_ref_l_h == 12.5


@pytest.mark.parametrize("bad", [{"sap_l_h": [1.0]}, {"sap_l_h": [-1.0, 2.0]}, {"swp_mpa": [-9.0, -1.0]}])
def test_values_out_of_range_or_of_the_wrong_length_fail(bad):
    with pytest.raises(ValueError):
        week(**bad)


def test_measured_rain_sums_the_tower_gauge_by_hour_and_refuses_a_gap(tmp_path):
    (tmp_path / "catalogue.json").write_text(json.dumps({"g": {
        "LocationIdentifier": "Ecosense_MainTower", "Parameter": "PrecipIncrem", "Label": "+47m"}}))
    (tmp_path / "data" / "g").mkdir(parents=True)
    rows = "2025-06-30T23:30:00+01:00,0.2\n2025-07-01T00:00:00+01:00,0.5\n2025-07-01T00:59:00+01:00,0.0\n"
    (tmp_path / "data" / "g" / "x.csv.gz").write_bytes(gzip.compress(rows.encode()))
    start = datetime.fromisoformat("2025-07-01T00:00:00+02:00")  # 23:00 at the logger's +01:00
    assert measured_rain(tmp_path, start, 2) == [0.2, 0.5]
    with pytest.raises(RuntimeError, match="1 of 3 hours"):
        measured_rain(tmp_path, start, 3)
