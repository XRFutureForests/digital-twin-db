"""Shared DB-script helpers: process upsert, SQL literals, import_trees row layout."""

import sys
from pathlib import Path

import pytest

SCRIPTS = Path(__file__).parents[3] / "scripts"
sys.path.insert(0, str(SCRIPTS))
sys.path.insert(0, str(SCRIPTS / "import"))
from utils.processes import PROCESS_FIELDS, upsert_process  # noqa: E402
from utils.sqlgen import jlit, lit, num  # noqa: E402

SPEC = {
    "process_name": "P",
    "algorithm_name": "A",
    "description": "D",
    "author": "U",
    "citation": "C",
    "category": "analysis",
}


class FakeCursor:
    """Records statements; `existing` is the process_id a SELECT finds (None = no row)."""

    def __init__(self, existing=None):
        self.existing = existing
        self.calls = []
        self._last = None

    def execute(self, sql, params=()):
        self.calls.append((" ".join(sql.split()), tuple(params)))
        self._last = sql

    def fetchone(self):
        if self._last.lstrip().startswith("SELECT"):
            return None if self.existing is None else (self.existing,)
        return (99,)


def test_upsert_inserts_when_absent():
    cur = FakeCursor()
    assert upsert_process(cur, SPEC, "1.0") == 99
    sql, params = cur.calls[-1]
    assert sql.startswith("INSERT INTO shared.processes (process_name, version, algorithm_name")
    assert params == ("P", "1.0", "A", "D", "U", "C", "analysis")


def test_upsert_refreshes_a_stale_row_instead_of_leaving_it():
    cur = FakeCursor(existing=7)
    assert upsert_process(cur, SPEC, "1.0") == 7
    sql, params = cur.calls[-1]
    assert sql.startswith("UPDATE shared.processes SET algorithm_name = %s")
    assert params == ("A", "D", "U", "C", "analysis", 7)


def test_upsert_rejects_incomplete_spec():
    with pytest.raises(ValueError, match="citation"):
        upsert_process(FakeCursor(), {k: v for k, v in SPEC.items() if k != "citation"}, "1")


def test_every_importer_spec_is_complete():
    import ast

    for name in ("fill_missing_biomass", "predict_microhabitats"):
        tree = ast.parse((SCRIPTS / "import" / f"{name}.py").read_text(encoding="utf-8"))
        spec = next(
            n.value
            for n in tree.body
            if isinstance(n, ast.Assign) and getattr(n.targets[0], "id", "") == "PROCESS"
        )
        keys = {k.value for k in spec.keys}
        assert {"process_name", *PROCESS_FIELDS} <= keys, name


def test_biomass_skips_below_and_flags_above_the_fitted_range():
    # Forrester 2017 Table A.5: Abies alba was fitted on 5.7-57.7 cm.
    from fill_missing_biomass import estimate

    filled, skipped, extrapolated = estimate(
        [(1, "Abies alba", 5.0, 5.0), (2, "Abies alba", 30.0, 20.0), (3, "Abies alba", 60.0, 30.0)]
    )
    assert [row_id for row_id, _, _ in filled] == [2, 3]
    assert list(skipped.values()) == [1] and list(extrapolated.values()) == [1]


def test_lit():
    assert lit(None) == "NULL"
    assert lit(True) == "true" and lit(False) == "false"
    assert lit(3) == "3" and lit(2.5) == "2.5"
    assert lit("it's") == "'it''s'"


def test_jlit_drops_none_and_goes_null_when_empty():
    assert jlit({"a": 1, "b": None}) == "'{\"a\": 1}'::jsonb"
    assert jlit({"a": None}) == "NULL"


def test_num():
    assert num(" 1.5 ") == 1.5
    assert num(None) is None and num("x") is None


def test_tree_row_columns_match_the_insert():
    pytest.importorskip("pandas")
    pytest.importorskip("psycopg2")
    import import_trees as it

    cols = [
        c.strip()
        for c in it.INSERT_TREES.split("trees.Trees (")[1].split(")")[0].split(",")
        if c.strip()
    ]
    # the INSERT lists the Trees columns, then tree_entity_id (supplied by the matcher)
    assert cols[-1] == "tree_entity_id"
    assert len(cols) == it.N_TREE_COLUMNS + 1
    assert it.TreeRow._fields[it.N_TREE_COLUMNS:] == (
        "dbh_cm", "taper_type_id", "straightness_type_id")
    fields = ["position" if f == "position_wkt" else f for f in it.TreeRow._fields[: it.N_TREE_COLUMNS]]
    assert cols[:-1] == fields


def test_insert_trees_template_has_one_placeholder_per_column(monkeypatch):
    pytest.importorskip("pandas")
    pytest.importorskip("psycopg2")
    import import_trees as it

    seen = {}
    monkeypatch.setattr(
        it, "execute_values", lambda cur, sql, values, template, fetch: seen.update(t=template, v=values)
    )
    row = it.TreeRow(*range(len(it.TreeRow._fields)))
    it.insert_trees(None, [row], ["ent"], has_position_original=True)
    assert seen["t"].count("%s") == it.N_TREE_COLUMNS + 1
    assert "ST_GeomFromText(%s, 4326), ST_GeomFromText(%s, 32632)" in seen["t"]
    assert seen["v"] == [tuple(range(it.N_TREE_COLUMNS)) + ("ent",)]
    it.insert_trees(None, [row], [None], has_position_original=False)
    assert "32632" not in seen["t"] and seen["t"].count("%s") == it.N_TREE_COLUMNS + 1
