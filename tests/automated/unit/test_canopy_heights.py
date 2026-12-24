"""Thin trees that carry the canopy height are found and get the scanned trees' curve (OD-128)."""

import sys
from pathlib import Path

import pytest

SCRIPTS = Path(__file__).parents[3] / "scripts"
sys.path.insert(0, str(SCRIPTS))
sys.path.insert(0, str(SCRIPTS / "import"))
from utils.canopy_heights import MeasuredTree, copied_groups  # noqa: E402

pytest.importorskip("pylometree")
from replace_canopy_heights import new_heights  # noqa: E402


def stand(heights_by_dbh, source, n=10, start=0, site="a", species="Fagus sylvatica"):
    return [MeasuredTree(start + i * n + k, site, species, source, float(d), float(h))
            for i, (d, h) in enumerate(heights_by_dbh) for k in range(n)]


# ECOSENSE medians: thick beeches 28.6 m, canopy copies 26.7 / 27.6 m, scans 10.2 / 15.3 / 21.2 m
THICK = stand([(45, 28.6)], "measured", start=1000)
COPIES = stand([(12.5, 26.7), (17.5, 27.6)], "measured", start=2000)
SCANS = stand([(8, 10.2), (12.5, 15.3), (17.5, 21.2), (25, 26.6)], "measured_tls", start=3000)


def test_copies_are_found_and_scans_are_not():
    (group,) = copied_groups(THICK + COPIES + SCANS)
    assert (group.site, group.species, group.height_source) == ("a", "Fagus sylvatica", "measured")
    assert set(group.trees) == set(COPIES)
    assert group.ratio == pytest.approx(27.15 / 28.6)


def test_other_site_or_species_is_no_reference():
    assert copied_groups(COPIES + stand([(45, 28.6)], "measured", site="b")) == []
    assert copied_groups(COPIES + stand([(45, 28.6)], "measured", species="Abies alba")) == []


@pytest.mark.parametrize("height, flagged", [(17.0, False), (17.2, True)])
def test_limit_is_085_of_the_thick_trees(height, flagged):
    trees = stand([(45, 20.0)], "measured") + stand([(12, height)], "measured", start=100)
    assert bool(copied_groups(trees)) is flagged


def test_too_few_trees_are_not_judged():
    assert copied_groups(THICK + COPIES[:9]) == []
    assert copied_groups(THICK[:4] + COPIES) == []


def test_new_heights_follow_the_scans_not_the_copies():
    trees = THICK + COPIES + SCANS
    heights = new_heights(copied_groups(trees)[0], trees)
    assert set(heights) == {t.tree_id for t in COPIES}
    assert heights[COPIES[0].tree_id] == pytest.approx(15.3, abs=1.0)
    assert heights[COPIES[-1].tree_id] == pytest.approx(21.2, abs=1.0)


def test_no_scans_is_an_error_not_a_guess():
    trees = THICK + COPIES
    with pytest.raises(ValueError, match="no usable curve"):
        new_heights(copied_groups(trees)[0], trees)
