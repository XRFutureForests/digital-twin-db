"""growth_session contract (XRFF-805): examples fit the schema, names are the database's."""

import copy
import csv
import json
import re
from pathlib import Path

import pytest
from jsonschema import Draft7Validator

ROOT = Path(__file__).parents[3]
CONTRACT = ROOT / "contracts" / "growth_session"
SCHEMA = json.loads((CONTRACT / "growth_session.schema.json").read_text(encoding="utf-8"))
EXAMPLES = {p.stem: json.loads(p.read_text(encoding="utf-8")) for p in (CONTRACT / "examples").glob("*.json")}
SNAPSHOT = ROOT / "supabase" / "migrations" / "20261109120000_baseline_snapshot.sql"


def errors(message: str, doc) -> list[str]:
    entry = message.removesuffix("_ingrowth")
    v = Draft7Validator({"$ref": f"#/definitions/{entry}", "definitions": SCHEMA["definitions"]})
    return [e.message for e in v.iter_errors(doc)]


def ue_trees_columns() -> set[str]:
    sql = SNAPSHOT.read_text(encoding="utf-8")
    body = re.search(r"CREATE VIEW public\.ue_trees .*? SELECT (.*?)\n   FROM", sql, re.S).group(1)
    return {re.search(r"(\w+),?$", line).group(1) for line in body.splitlines()}


def test_schema_is_valid():
    Draft7Validator.check_schema(SCHEMA)


@pytest.mark.parametrize("name", sorted(EXAMPLES))
def test_example_fits_the_schema(name):
    assert errors(name, EXAMPLES[name]) == []


def test_every_message_has_an_example():
    messages = {d for d in SCHEMA["definitions"] if d.endswith(("_request", "_reply"))} - {"tree_status_reply"}
    assert messages == {n.removesuffix("_ingrowth") for n in EXAMPLES}


def test_tree_columns_are_ue_trees_columns():
    cols = ue_trees_columns()
    assert {"tree_entity_id", "tree_status_name", "crown_width_m", "leaf_type"} <= cols  # the view was read
    d = SCHEMA["definitions"]
    assert set(d["request_tree"]["properties"]) - cols == {"x_m", "y_m"}  # local metres, not original_x/y
    assert set(d["reply_tree"]["properties"]) - cols == {"volume_m3", "crown_radius_m"}  # base table; refused name


def test_no_later_migration_redefines_ue_trees():
    """Then ue_trees_columns() must read that migration instead of the snapshot."""
    later = [p for p in SNAPSHOT.parent.glob("*.sql") if p.name > SNAPSHOT.name]
    assert later and not [p.name for p in later if re.search(r"VIEW\s+(public\.)?ue_trees\b", p.read_text(encoding="utf-8"))]


def test_status_and_role_names_are_the_databases():
    with open(ROOT / "data" / "lookups" / "tree_status.csv", encoding="utf-8") as f:
        db = [r["TreeStatusName"] for r in csv.DictReader(f)]
    d = SCHEMA["definitions"]
    assert d["tree_status_db"]["enum"] == db
    assert d["tree_status_reply"]["enum"] == db + ["ingrowth"]
    sql = (SNAPSHOT.parent / "20261217100000_habitat_tree_mark_role.sql").read_text(encoding="utf-8")
    roles = re.findall(r"'(\w+)'", re.search(r"CHECK \(role IN \((.*?)\)\)", sql).group(1))
    assert d["mark"]["properties"]["role"]["enum"] == roles


def test_counts_of_the_start_example():
    req, rep = EXAMPLES["start_request"], EXAMPLES["start_reply"]
    assert rep["simulated"] + rep["harvested"] + len(rep["carried"]) + len(rep["dropped"]) == len(req["trees"])


def test_period_example_lists_every_growing_tree():
    req, start, rep = EXAMPLES["start_request"], EXAMPLES["start_reply"], EXAMPLES["period_reply"]
    gone = set(req["interventions"][0]["tree_entity_ids"]) | {t["tree_entity_id"] for t in start["carried"]}
    assert {t["tree_entity_id"] for t in rep["trees"]} == {t["tree_entity_id"] for t in req["trees"]} - gone


def broken(name, change):
    doc = copy.deepcopy(EXAMPLES[name])
    change(doc)
    return errors(name, doc)


@pytest.mark.parametrize(
    ("name", "change"),
    [
        ("start_request", lambda d: d.update(climate_pathway_name="ssp370")),  # unknown setting
        ("start_request", lambda d: d["trees"][0].pop("dbh_cm")),
        ("start_request", lambda d: d["trees"][0].update(tree_status_name="living")),
        ("start_request", lambda d: d["interventions"][0].pop("tree_entity_ids")),
        ("period_reply", lambda d: d["trees"][0].update(crown_radius_m=3.3)),
        ("period_reply", lambda d: d["trees"][0].update(tree_status_name="living")),
        ("period_reply", lambda d: d["trees"][0].update(tree_status_name="removed")),  # a cut tree is harvested
        ("period_reply", lambda d: d.pop("year")),
        ("period_reply_ingrowth", lambda d: d["trees"][2].pop("x_m")),  # a new tree without a place
        ("start_reply", lambda d: d.update(removed=d.pop("harvested"))),
        ("suggest_request", lambda d: d.pop("management_regime_name")),
        ("suggest_reply", lambda d: d["marks"][0].update(role="z_tree")),
        ("health_reply", lambda d: d.pop("model_version")),
    ],
)
def test_a_broken_message_is_refused(name, change):
    assert broken(name, change)
