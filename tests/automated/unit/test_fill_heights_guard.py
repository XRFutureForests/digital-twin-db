"""Heights filled before are not rewritten by accident after the training trees change (XRFF-831)."""

import sys
from pathlib import Path

import pytest

SCRIPTS = Path(__file__).parents[3] / "scripts"
sys.path.insert(0, str(SCRIPTS))
sys.path.insert(0, str(SCRIPTS / "import"))

pytest.importorskip("pylometree")
from fill_missing_heights import select_updates  # noqa: E402

# Tree 1 was filled from a curve whose measured trees have since been removed; tree 2 has no height.
CURRENT = {1: (20.0, "allometric_fitted_species"), 2: (None, None)}
SPECIES = {1: "Picea abies", 2: "Picea abies"}
UPDATES = [(24.8, "allometric_fitted_species", 1), (15.0, "allometric_fitted_species", 2)]


def test_default_fills_only_empty_heights_and_names_what_it_keeps():
    updates, report = select_updates(UPDATES, CURRENT, SPECIES, None)
    assert updates == UPDATES[1:]
    assert "Picea abies: 1 trees, median +4.8 m" in report


def test_refit_needs_the_right_count():
    with pytest.raises(ValueError, match="1 filled heights would change"):
        select_updates(UPDATES, CURRENT, SPECIES, 913)
    assert select_updates(UPDATES, CURRENT, SPECIES, 1)[0] == UPDATES
