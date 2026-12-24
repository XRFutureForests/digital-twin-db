#!/usr/bin/env python3
"""
Unified tree data import for Forest Digital Twin Database

Imports tree data from any CSV file that follows the standard template format
(see data/templates/trees_import_template.csv).

Usage:
    python import_trees.py <csv_file> --variant <variant_name> [--dry-run] [--append]

Every tree belongs to one forest state (variant). --variant names it; it is
looked up within each row's location and must exist already (the baseline
seeds in scripts/seed/ create the measured one). The tree's scenario and
variant type follow from the variant.

A variant that already has trees is refused unless --append says the rows are
new trees.

Every row is checked against the trees already at its site (XRFF-728, owner
decision 2026-12-01): it is loaded as an observation of its campaign and
trees.record_observation_matches() decides matched / new / ambiguous (rule:
docs/variant-scenario-model.md, "How a decision is made"). A matched row keeps
the existing tree's tree_entity_id; a row whose tree is already in the target
variant is skipped, so a repeated import adds nothing; a new row gets a fresh
entity; an ambiguous row is held back for review unless --ambiguous-as-new.
Matching needs a campaign (column CampaignID or --campaign); only the first
import at a site with no trees yet may go without one, since there is nothing
to match against. --dry-run shows the outcome and rolls everything back.

Examples:
    python import_trees.py ../../data/imports/mathisle_trees_import.csv --variant baseline_2025
    python import_trees.py ../../data/imports/ecosense_trees_import.csv --variant baseline_2025
    python import_trees.py /path/to/new_site_import.csv --variant baseline_2025 --dry-run
"""

import argparse
import json
import logging
import sys
import time
from contextlib import contextmanager
from pathlib import Path
from typing import NamedTuple

import pandas as pd
import psycopg2
from psycopg2.extras import execute_values

# Allow importing from scripts/utils/ when running as a script
sys.path.insert(0, str(Path(__file__).parent.parent))
from utils.db import get_db_connection

STAGE_SECONDS: dict[str, float] = {}  # --profile: wall time per stage


@contextmanager
def track(stage: str):
    start = time.perf_counter()
    try:
        yield
    finally:
        STAGE_SECONDS[stage] = time.perf_counter() - start


# The 24 columns of data/templates/trees_import_template.csv.
TEMPLATE_COLUMNS = [
    "LocationName",
    "LocationID",
    "PlotID",
    "TreeNumber",
    "CampaignID",
    "SpeciesID",
    "VariantTypeID",
    "DataSourceType",
    "Latitude",
    "Longitude",
    "SourceCRS",
    "DBH_cm",
    "Height_m",
    "TreeStatusID",
    "CrownWidth_m",
    "CrownBaseHeight_m",
    "Age_years",
    "HealthScore",
    "TaperTypeID",
    "StraightnessTypeID",
    "BranchingPatternID",
    "BarkCharacteristicID",
    "FieldNotes",
    "MeasurementDate",
]

REQUIRED_COLUMNS = ["LocationID", "Latitude", "Longitude"]

# Columns accepted beyond the template but never inserted directly:
#   Easting/Northing  -> combined into position_original for provenance
#   ScenarioName      -> reported and FK-checked only. The scenario follows
#                        from --variant (Location -> Scenario -> Variant).
EXTRA_COLUMNS = ["Easting_32632", "Northing_32632", "ScenarioName"]

CREATED_BY = "import_trees"
DECIDED_BY = "import_trees.py (trees.record_observation_matches, XRFF-728)"



def validate_csv(df, csv_path):
    """Validate that the CSV matches the expected template format."""
    errors = []
    warnings = []

    # Check required columns exist
    for col in REQUIRED_COLUMNS:
        if col not in df.columns:
            errors.append(f"Missing required column: {col}")

    # Check for unknown columns
    known = set(TEMPLATE_COLUMNS + EXTRA_COLUMNS)
    unknown = set(df.columns) - known
    if unknown:
        warnings.append(f"Extra columns will be ignored: {sorted(unknown)}")

    # Check required data is present
    if "LocationID" in df.columns:
        missing_loc = df["LocationID"].isna().sum()
        if missing_loc > 0:
            errors.append(f"{missing_loc} rows have missing LocationID")

    if "Latitude" in df.columns and "Longitude" in df.columns:
        missing_coords = (df["Latitude"].isna() | df["Longitude"].isna()).sum()
        if missing_coords > 0:
            errors.append(f"{missing_coords} rows have missing Latitude or Longitude")

    # Validate coordinate ranges
    if "Latitude" in df.columns:
        out_of_range = (
            (df["Latitude"].dropna() < -90) | (df["Latitude"].dropna() > 90)
        ).sum()
        if out_of_range > 0:
            errors.append(f"{out_of_range} rows have Latitude outside [-90, 90]")

    if "Longitude" in df.columns:
        out_of_range = (
            (df["Longitude"].dropna() < -180) | (df["Longitude"].dropna() > 180)
        ).sum()
        if out_of_range > 0:
            errors.append(f"{out_of_range} rows have Longitude outside [-180, 180]")

    # Validate DBH range
    if "DBH_cm" in df.columns:
        bad_dbh = (df["DBH_cm"].dropna() <= 0).sum()
        if bad_dbh > 0:
            warnings.append(
                f"{bad_dbh} rows have DBH_cm <= 0 (will be skipped for stems)"
            )

    # Validate HealthScore range
    if "HealthScore" in df.columns:
        bad_health = (
            (df["HealthScore"].dropna() < 0) | (df["HealthScore"].dropna() > 1)
        ).sum()
        if bad_health > 0:
            errors.append(f"{bad_health} rows have HealthScore outside [0, 1]")

    # DataSourceType string values are validated against the database in validate_foreign_keys()

    return errors, warnings


def validate_foreign_keys(df, conn):
    """Validate that foreign key references exist in the database."""
    cur = conn.cursor()
    warnings = []

    # Check locations exist — resolved BY NAME (LocationName), robust to reset re-IDing.
    cur.execute("SELECT location_name FROM shared.Locations")
    valid_location_names = {row[0] for row in cur.fetchall()}
    if "LocationName" in df.columns:
        names = df["LocationName"].dropna().unique()
        invalid = [n for n in names if n not in valid_location_names]
        if invalid:
            warnings.append(f"LocationNames not found in database: {invalid}")
            print(f"  Available locations: {', '.join(sorted(valid_location_names))}")
        else:
            print(f"  Locations: {', '.join(names)}")
    else:
        warnings.append("No LocationName column — cannot resolve locations by name")

    # Check SpeciesIDs exist
    if "SpeciesID" in df.columns:
        species_ids = df["SpeciesID"].dropna().unique()
        if len(species_ids) > 0:
            cur.execute("SELECT taxon_id FROM shared.taxa")
            valid_species = {row[0] for row in cur.fetchall()}
            invalid_sp = [
                int(sid) for sid in species_ids if int(sid) not in valid_species
            ]
            if invalid_sp:
                warnings.append(f"SpeciesIDs not found in database: {invalid_sp}")

    # Check PlotIDs exist
    if "PlotID" in df.columns:
        plot_ids = df["PlotID"].dropna().unique()
        if len(plot_ids) > 0:
            cur.execute("SELECT plot_number, plot_name FROM shared.Plots WHERE plot_number IS NOT NULL")
            valid_plots = {row[0]: row[1] for row in cur.fetchall()}
            invalid_plots = [
                int(pid) for pid in plot_ids if int(pid) not in valid_plots
            ]
            if invalid_plots:
                warnings.append(f"Plot numbers not found in database: {invalid_plots}")
            else:
                plot_names = [f"{int(pid)}={valid_plots[int(pid)]}" for pid in plot_ids]
                print(f"  Plots: {', '.join(plot_names)}")

    # Check DataSourceType values exist in trees.data_source_types (warn only)
    if "DataSourceType" in df.columns:
        ds_values = df["DataSourceType"].dropna().unique()
        if len(ds_values) > 0:
            cur.execute(
                "SELECT data_source_type_name FROM trees.data_source_types"
            )
            valid_ds_names = {row[0].lower() for row in cur.fetchall()}
            unknown_ds = [
                s for s in ds_values if str(s).lower() not in valid_ds_names
            ]
            if unknown_ds:
                warnings.append(
                    f"DataSourceType values not found in trees.data_source_types: {unknown_ds}"
                )

    # Check ScenarioNames exist (warn only — unknown scenarios will be created on import)
    if "ScenarioName" in df.columns:
        scenario_names = df["ScenarioName"].dropna().unique()
        if len(scenario_names) > 0:
            cur.execute("SELECT scenario_name FROM shared.Scenarios")
            valid_scenarios = {row[0] for row in cur.fetchall()}
            unknown_scenarios = [s for s in scenario_names if s not in valid_scenarios]
            if unknown_scenarios:
                warnings.append(
                    f"ScenarioNames not found in database (will be created): {unknown_scenarios}"
                )
            else:
                print(f"  Scenarios: {', '.join(sorted(scenario_names))}")

    return warnings


def build_position_original(row):
    """Build PositionOriginal WKT from extra provenance columns if available."""
    easting = row.get("Easting_32632")
    northing = row.get("Northing_32632")
    if pd.notna(easting) and pd.notna(northing):
        return f"POINT({easting} {northing})"
    return None


def clean(val):
    """Convert NaN/None to Python None for psycopg2."""
    if val is None:
        return None
    if isinstance(val, float) and pd.isna(val):
        return None
    return val


class TreeRow(NamedTuple):
    """One CSV row ready for insert.

    The first ``N_TREE_COLUMNS`` fields are the ``trees.Trees`` columns in the order of
    ``INSERT_TREES``; the last three feed ``trees.Stems`` after the tree row exists.
    """

    location_id: int
    plot_id: int | None
    tree_number: int | None
    campaign_id: int | None
    variant_id: int
    variant_type_id: int | None
    taxon_id: int | None
    tree_status_id: int | None
    branching_pattern_id: int | None
    bark_characteristic_id: int | None
    measurement_date: str | None
    data_source_type_id: int | str | None
    height_m: float | None
    height_source: str | None
    crown_width_m: float | None
    crown_base_height_m: float | None
    position_wkt: str
    position_original: str | None
    source_crs: int | None
    age_years: int | None
    health_score: float | None
    field_notes: str | None
    created_by: str
    dbh_cm: float | None
    taper_type_id: int | None
    straightness_type_id: int | None

    def tree_values(self) -> tuple:
        return tuple(self[:N_TREE_COLUMNS])


N_TREE_COLUMNS = len(TreeRow._fields) - 3

INSERT_TREES = """
    INSERT INTO trees.Trees (
        location_id, plot_id, tree_number, campaign_id, variant_id, variant_type_id, taxon_id,
        tree_status_id, branching_pattern_id, bark_characteristic_id,
        measurement_date, data_source_type_id,
        height_m, height_source, crown_width_m, crown_base_height_m,
        position, position_original, source_crs,
        age_years, health_score, field_notes, created_by, tree_entity_id
    )
    VALUES %s
    RETURNING tree_id
"""


def build_tree_rows(df, variant_map, datasource_type_id_map, has_position_original):
    """One TreeRow per CSV row; ``datasource_type_id_map`` None means the legacy string column."""
    tree_values = []
    for _, row in df.iterrows():
        lat = row.get("Latitude")
        lon = row.get("Longitude")
        position_wkt = f"POINT({lon} {lat})"
        position_original = (
            build_position_original(row) if has_position_original else None
        )
        source_crs = clean(row.get("SourceCRS"))
        if source_crs is not None:
            source_crs = int(source_crs)

        # Resolve DataSourceTypeID from string name
        ds_name = row.get("DataSourceType")
        if datasource_type_id_map is not None:
            datasource_type_id = None
            if pd.notna(ds_name) and ds_name:
                datasource_type_id = datasource_type_id_map.get(str(ds_name).lower())
        else:
            # Legacy fallback: pass the string directly
            datasource_type_id = str(ds_name).lower() if pd.notna(ds_name) and ds_name else None

        # HeightSource states how Height_m was arrived at. It has no default any
        # more (XRFF-400): a row that does not say is NULL, not 'measured'. An
        # explicit CSV column wins; otherwise the only claim this importer is
        # entitled to make is that a height collected in the field was measured.
        height_m = float(row["Height_m"]) if pd.notna(row.get("Height_m")) else None
        height_source = clean(row.get("HeightSource"))
        if height_source is None and height_m is not None:
            if pd.notna(ds_name) and str(ds_name).lower() == "field":
                height_source = "measured"

        tree_values.append(
            TreeRow(
                int(row["_LocationID"]),
                int(row["_PlotID"]) if pd.notna(row.get("_PlotID")) else None,
                int(row["TreeNumber"]) if pd.notna(row.get("TreeNumber")) else None,
                int(row["CampaignID"]) if pd.notna(row.get("CampaignID")) else None,
                variant_map[int(row["_LocationID"])],
                # Left out, the type is filled from the variant; given, it must match it.
                int(row["VariantTypeID"]) if pd.notna(row.get("VariantTypeID")) else None,
                int(row["SpeciesID"]) if pd.notna(row.get("SpeciesID")) else None,
                int(row["TreeStatusID"]) if pd.notna(row.get("TreeStatusID")) else None,
                (
                    int(row["BranchingPatternID"])
                    if pd.notna(row.get("BranchingPatternID"))
                    else None
                ),
                (
                    int(row["BarkCharacteristicID"])
                    if pd.notna(row.get("BarkCharacteristicID"))
                    else None
                ),
                (
                    str(row["MeasurementDate"])
                    if pd.notna(row.get("MeasurementDate"))
                    else None
                ),
                datasource_type_id,
                height_m,
                height_source,
                (
                    float(row["CrownWidth_m"])
                    if pd.notna(row.get("CrownWidth_m"))
                    else None
                ),
                (
                    float(row["CrownBaseHeight_m"])
                    if pd.notna(row.get("CrownBaseHeight_m"))
                    else None
                ),
                position_wkt,
                position_original,
                source_crs,
                int(row["Age_years"]) if pd.notna(row.get("Age_years")) else None,
                float(row["HealthScore"]) if pd.notna(row.get("HealthScore")) else None,
                str(row["FieldNotes"]) if pd.notna(row.get("FieldNotes")) else None,
                CREATED_BY,
                # Stem data (not inserted into Trees, used after)
                (
                    float(row["DBH_cm"])
                    if pd.notna(row.get("DBH_cm")) and float(row.get("DBH_cm", 0)) > 0
                    else None
                ),
                int(row["TaperTypeID"]) if pd.notna(row.get("TaperTypeID")) else None,
                (
                    int(row["StraightnessTypeID"])
                    if pd.notna(row.get("StraightnessTypeID"))
                    else None
                ),
            )
        )
    return tree_values


def insert_trees(cur, tree_rows, entities, has_position_original):
    """Insert trees.Trees rows (``entities[i]`` None = fresh entity); returns [(tree_id,), ...]."""
    entity_sql = "COALESCE(%s::uuid, gen_random_uuid())"
    position_original_sql = "ST_GeomFromText(%s, 32632)" if has_position_original else "%s"
    placeholders = ["%s"] * (N_TREE_COLUMNS + 1)
    placeholders[TreeRow._fields.index("position_wkt")] = "ST_GeomFromText(%s, 4326)"
    placeholders[TreeRow._fields.index("position_original")] = position_original_sql
    placeholders[-1] = entity_sql
    values = [r.tree_values() + (e,) for r, e in zip(tree_rows, entities)]
    return execute_values(
        cur, INSERT_TREES, values, template="(" + ", ".join(placeholders) + ")", fetch=True
    )


def insert_stems(cur, tree_ids, tree_rows):
    """One stem (number 1) per tree that has a DBH; returns the number inserted."""
    stems = [
        (tree_id, 1, r.dbh_cm, r.taper_type_id, r.straightness_type_id)
        for (tree_id,), r in zip(tree_ids, tree_rows)
        if r.dbh_cm is not None
    ]
    if stems:
        execute_values(
            cur,
            "INSERT INTO trees.Stems (tree_id, stem_number, dbh_cm, taper_type_id, straightness_type_id) "
            "VALUES %s",
            stems,
        )
    return len(stems)


def import_trees(df, variant_name, dry_run=False, append=False, campaign=None, ambiguous_as_new=False):
    """Import tree data from a validated DataFrame."""
    conn = get_db_connection()
    cur = conn.cursor()

    # --- Resolve location & plot references BY NAME (robust to reset re-IDing) ---
    # Import CSVs carry a LocationName (e.g. 'ecosense') and a PlotID that is really
    # the plot NUMBER within that location; both are resolved to current DB ids here
    # so a clean rebuild (which re-assigns serial ids) still imports correctly.
    cur.execute("SELECT location_name, location_id FROM shared.Locations")
    location_name_map = {name: lid for name, lid in cur.fetchall()}
    cur.execute(
        "SELECT location_id, plot_number, plot_id FROM shared.Plots WHERE plot_number IS NOT NULL"
    )
    plot_number_map = {(lid, num): pid for lid, num, pid in cur.fetchall()}

    def resolve_location(row):
        name = row.get("LocationName")
        if pd.notna(name) and str(name).strip():
            lid = location_name_map.get(str(name).strip())
            if lid is None:
                raise SystemExit(
                    f"LocationName '{name}' not found in shared.Locations — "
                    f"known: {sorted(location_name_map)}"
                )
            return lid
        return int(row["LocationID"]) if pd.notna(row.get("LocationID")) else None

    df["_LocationID"] = df.apply(resolve_location, axis=1)

    def resolve_plot(row):
        num = row.get("PlotID")  # CSV 'PlotID' == plot number within the location
        if pd.isna(num) or pd.isna(row.get("_LocationID")):
            return None
        pid = plot_number_map.get((int(row["_LocationID"]), int(num)))
        if pid is None:
            # Plot numbers repeat across sites; a number that exists elsewhere
            # must not quietly become a tree without a plot here.
            raise SystemExit(
                f"PlotID {int(num)} does not exist at LocationID={int(row['_LocationID'])}"
            )
        return pid

    df["_PlotID"] = df.apply(resolve_plot, axis=1)

    # The forest state the trees belong to, per location.
    location_ids = [int(x) for x in df["_LocationID"].dropna().unique()]
    cur.execute(
        "SELECT location_id, variant_id FROM shared.variants "
        "WHERE variant_name = %s AND location_id = ANY(%s)",
        (variant_name, location_ids),
    )
    variant_map = dict(cur.fetchall())
    missing = sorted(set(location_ids) - set(variant_map))
    if missing:
        conn.close()
        raise SystemExit(
            f"No variant '{variant_name}' at LocationID {missing}. Create it first "
            "(scripts/seed/<site>_baseline_variant.sql shows how)."
        )

    # Trees have no natural key, so a second run of the same CSV would insert
    # every tree again. Refuse unless the caller says the rows are new.
    occupied = []
    for loc_id, variant_id in variant_map.items():
        cur.execute("SELECT count(*) FROM trees.trees WHERE variant_id = %s", (variant_id,))
        existing = cur.fetchone()[0]
        if existing > 0:
            print(f"  Note: {existing} trees already exist in variant {variant_id} (LocationID={loc_id})")
            occupied.append(loc_id)
    if occupied and not append and not dry_run:
        conn.close()
        raise SystemExit(
            f"Variant '{variant_name}' already has trees at locations {occupied}; "
            "re-importing would duplicate them. Pass --append if these rows are new trees."
        )

    # Build datasource_type_id_map (new schema); fall back to None if table missing
    datasource_type_id_map: dict[str, int] | None = None
    try:
        cur.execute(
            "SELECT data_source_type_name, data_source_type_id FROM trees.data_source_types"
        )
        datasource_type_id_map = {
            row[0].lower(): row[1] for row in cur.fetchall()
        }
    except psycopg2.errors.UndefinedTable:
        conn.rollback()
        print("  Warning: trees.data_source_types not found — using legacy DataSourceType string column")

    has_position_original = (
        "Easting_32632" in df.columns and "Northing_32632" in df.columns
    )

    tree_values = build_tree_rows(df, variant_map, datasource_type_id_map, has_position_original)

    print(f"  Prepared {len(tree_values)} trees for import")

    # --- Match every row against the trees already at its site (XRFF-728) ---
    campaign_id = None
    if campaign:
        cur.execute("SELECT campaign_id FROM shared.campaigns WHERE campaign_name = %s", (campaign,))
        found = cur.fetchone()
        if found is None:
            conn.close()
            raise SystemExit(f"Campaign '{campaign}' not found in shared.campaigns")
        campaign_id = found[0]
    row_campaign = [v.campaign_id if v.campaign_id is not None else campaign_id for v in tree_values]
    row_location = [v.location_id for v in tree_values]

    match_locations = []
    for loc_id in sorted(set(row_location)):
        cur.execute("SELECT EXISTS (SELECT 1 FROM trees.v_trees_latest WHERE location_id = %s)", (loc_id,))
        has_trees = cur.fetchone()[0]
        lacks_campaign = any(c is None for c, loc in zip(row_campaign, row_location) if loc == loc_id)
        if has_trees and lacks_campaign:
            conn.close()
            raise SystemExit(
                f"LocationID={loc_id} already has trees, so every row must be matched against them, "
                "which needs a campaign: fill CampaignID or pass --campaign <name>."
            )
        if lacks_campaign:
            print(f"  LocationID={loc_id}: no trees there yet and no campaign: nothing to match, all rows new")
        else:
            match_locations.append(loc_id)

    entities = [None] * len(tree_values)  # None = a fresh entity (the column default)
    keep = [True] * len(tree_values)
    observation_of = {}  # row index -> observation_id
    outcome = {"matched": 0, "new": 0, "ambiguous": 0, "skipped (already in the variant)": 0,
               "held back (ambiguous)": 0, "ambiguous imported as new": 0}
    if match_locations:
        obs_rows = [
            (v.location_id, row_campaign[i], v.measurement_date, v.position_wkt, v.dbh_cm,
             v.height_m if v.height_m and 0 < v.height_m <= 200 else None, v.taxon_id,
             json.dumps({"source": "import_trees.py", "row": i, "tree_number": v.tree_number}))  # breaks same-spot ties
            for i, v in enumerate(tree_values) if v.location_id in match_locations
        ]
        returned = execute_values(
            cur,
            """INSERT INTO trees.observations (location_id, campaign_id, observed_on, position, dbh_cm,
                                              height_m, taxon_id, source_attributes)
               VALUES %s RETURNING observation_id, (source_attributes ->> 'row')::int""",
            obs_rows,
            template="(%s, %s, %s::date, ST_GeomFromText(%s, 4326), %s, %s, %s, %s::jsonb)",
            fetch=True,
        )
        observation_of = {row: obs for obs, row in returned}
        cur.execute(
            "SELECT tree_entity_id FROM trees.trees WHERE variant_id = ANY(%s)", (list(variant_map.values()),)
        )
        in_variant = {str(r[0]) for r in cur.fetchall()}
        row_of = {obs: row for row, obs in observation_of.items()}
        for loc_id in match_locations:
            ids = [obs for row, obs in observation_of.items() if row_location[row] == loc_id]
            cur.execute(
                "SELECT observation_id, tree_entity_id::text, decision, entity_match_id "
                "FROM trees.record_observation_matches(%s::bigint[], NULL, %s)",
                (ids, DECIDED_BY),
            )
            for obs, entity, decision, match_id in cur.fetchall():
                row = row_of[obs]
                outcome[decision] += 1
                if decision == "ambiguous":
                    if not ambiguous_as_new:
                        keep[row] = False
                        outcome["held back (ambiguous)"] += 1
                        continue
                    cur.execute(
                        """INSERT INTO trees.entity_matches (observation_id, tree_entity_id, decision, method,
                                                             decided_by, supersedes_entity_match_id, notes)
                           VALUES (%s, gen_random_uuid(), 'new', 'spatial', %s, %s,
                                   'ambiguous match imported as a new tree (--ambiguous-as-new)')
                           RETURNING tree_entity_id::text""",
                        (obs, DECIDED_BY + " --ambiguous-as-new", match_id),
                    )
                    entity = cur.fetchone()[0]
                    outcome["ambiguous imported as new"] += 1
                elif decision == "matched" and entity in in_variant:
                    keep[row] = False
                    outcome["skipped (already in the variant)"] += 1
                    continue
                entities[row] = entity
        print("  Matching against the trees already there:")
        for label, n in outcome.items():
            if n:
                print(f"    {label:<34} {n:>6}")

    rows = [i for i in range(len(tree_values)) if keep[i]]
    with_dbh = sum(1 for i in rows if tree_values[i].dbh_cm is not None)
    print(f"  {'Would insert' if dry_run else 'Inserting'} {len(rows)} trees and {with_dbh} stem measurements")
    if not rows:
        if dry_run:
            conn.rollback()
        else:
            conn.commit()
        conn.close()
        return

    tree_ids = insert_trees(cur, [tree_values[i] for i in rows], [entities[i] for i in rows], has_position_original)
    print(f"  Inserted {len(tree_ids)} trees")

    # Field observations point at the tree row they produced
    links = [(tree_id, observation_of[i]) for (tree_id,), i in zip(tree_ids, rows) if i in observation_of]
    if links:
        execute_values(
            cur,
            "UPDATE trees.observations o SET tree_id = v.tree_id FROM (VALUES %s) v (tree_id, observation_id) "
            "WHERE o.observation_id = v.observation_id",
            links,
        )

    n_stems = insert_stems(cur, tree_ids, [tree_values[i] for i in rows])
    print(f"  Inserted {n_stems} stem measurements" if n_stems else "  No DBH measurements to insert")

    if dry_run:
        conn.rollback()
        print("\n  [DRY RUN] Rolled back: nothing was written.")
    else:
        # One commit for observations, decisions, trees and stems.
        conn.commit()
    conn.close()


def print_summary(df, csv_path):
    """Print a summary of what will be imported."""
    print(f"\n  File: {csv_path.name}")
    print(f"  Rows: {len(df)}")

    locations = df["LocationID"].dropna().unique()
    print(f"  Location IDs: {sorted([int(x) for x in locations])}")

    if "SpeciesID" in df.columns:
        species_count = df["SpeciesID"].notna().sum()
        species_null = df["SpeciesID"].isna().sum()
        print(f"  With species: {species_count}, unknown: {species_null}")

    if "DBH_cm" in df.columns:
        dbh_count = df["DBH_cm"].notna().sum()
        print(f"  With DBH: {dbh_count}")

    if "Height_m" in df.columns:
        height_count = df["Height_m"].notna().sum()
        print(f"  With height: {height_count}")

    if "MeasurementDate" in df.columns:
        dates = df["MeasurementDate"].dropna().unique()
        if len(dates) <= 5:
            print(f"  Measurement dates: {sorted(dates)}")
        else:
            print(f"  Measurement dates: {len(dates)} unique dates")

    if "ScenarioName" in df.columns:
        scenario_count = df["ScenarioName"].notna().sum()
        scenario_null = df["ScenarioName"].isna().sum()
        scenarios = df["ScenarioName"].dropna().unique()
        if len(scenarios) <= 5:
            print(f"  With scenario: {scenario_count} ({', '.join(sorted(scenarios))}), without: {scenario_null}")
        else:
            print(f"  With scenario: {scenario_count}, without: {scenario_null}")


def main():
    parser = argparse.ArgumentParser(
        description="Import tree data from a template-format CSV into the Forest Digital Twin database.",
        epilog="CSV must follow the standard template format. See data/templates/trees_import_template.csv",
    )
    parser.add_argument("csv_file", help="Path to the CSV file to import")
    parser.add_argument(
        "--variant",
        required=True,
        help="Name of the forest state (variant) the trees belong to, e.g. baseline_2025; "
        "it must exist at every location in the CSV",
    )
    parser.add_argument(
        "--dry-run", action="store_true", help="Validate only, do not insert data"
    )
    parser.add_argument(
        "--append",
        action="store_true",
        help="Import into locations that already have trees (the rows must be new trees)",
    )
    parser.add_argument(
        "--campaign",
        help="Campaign name for rows without a CampaignID; needed wherever the site already has trees",
    )
    parser.add_argument(
        "--ambiguous-as-new",
        action="store_true",
        help="Import rows whose match is ambiguous as new trees instead of holding them back",
    )
    parser.add_argument(
        "--profile", action="store_true", help="Print per-stage timing report"
    )
    parser.add_argument(
        "--verbose", "-v", action="store_true", help="Enable debug logging"
    )
    args = parser.parse_args()

    logging.basicConfig(
        level=logging.DEBUG if args.verbose else logging.WARNING,
        format="%(levelname)s: %(message)s",
    )

    csv_path = Path(args.csv_file).resolve()

    print("=" * 70)
    print("DIGITAL FOREST TWIN — TREE DATA IMPORT")
    print("=" * 70)

    # Load CSV
    if not csv_path.exists():
        print(f"Error: file not found: {csv_path}")
        sys.exit(1)

    print(f"\nLoading {csv_path.name}...")
    with track("parse_csv"):
        df = pd.read_csv(csv_path, comment="#")

    # Summary
    print_summary(df, csv_path)

    # Validate structure
    print("\nValidating CSV format...")
    with track("validate"):
        errors, warnings = validate_csv(df, csv_path)

    for w in warnings:
        print(f"  Warning: {w}")

    if errors:
        print("\nValidation FAILED:")
        for e in errors:
            print(f"  Error: {e}")
        sys.exit(1)

    print("  CSV format OK")

    # Validate foreign keys against database
    print("\nChecking database references...")
    try:
        conn = get_db_connection()
        fk_warnings = validate_foreign_keys(df, conn)
        conn.close()
        for w in fk_warnings:
            print(f"  Warning: {w}")
        if fk_warnings:
            response = input("\nContinue despite warnings? (y/N): ").strip().lower()
            if response != "y":
                print("Aborted.")
                sys.exit(0)
    except psycopg2.OperationalError as e:
        print(f"  Could not connect to database: {e}")
        if args.dry_run:
            print("  (Skipping FK validation in dry-run mode)")
        else:
            sys.exit(1)

    # Import
    if args.dry_run:
        print("\n[DRY RUN] Validating import...")
    else:
        print("\nImporting trees...")

    with track("insert_rows"):
        import_trees(df, args.variant, dry_run=args.dry_run, append=args.append,
                     campaign=args.campaign, ambiguous_as_new=args.ambiguous_as_new)

    # Final verification
    if not args.dry_run:
        conn = get_db_connection()
        cur = conn.cursor()
        location_ids = df["LocationID"].dropna().unique()
        print("\nVerification:")
        for loc_id in location_ids:
            cur.execute(
                "SELECT count(*) FROM trees.trees WHERE location_id = %s", (int(loc_id),)
            )
            total_trees = cur.fetchone()[0]
            cur.execute(
                "SELECT count(*) FROM trees.stems s JOIN trees.trees t ON s.tree_id = t.tree_id WHERE t.location_id = %s",
                (int(loc_id),),
            )
            total_stems = cur.fetchone()[0]
            cur.execute(
                "SELECT location_name FROM shared.locations WHERE location_id = %s",
                (int(loc_id),),
            )
            loc_name = cur.fetchone()
            loc_name = loc_name[0] if loc_name else f"LocationID={int(loc_id)}"
            print(f"  {loc_name}: {total_trees} trees, {total_stems} stems")
        conn.close()

    if args.profile:
        total = sum(STAGE_SECONDS.values())
        rows_per_sec = len(df) / total if total > 0 else 0
        print(f"Rows: {len(df)} | {rows_per_sec:.0f} rows/s", file=sys.stderr)
        for stage, seconds in STAGE_SECONDS.items():
            print(f"  {stage:<12} {seconds:8.2f} s", file=sys.stderr)

    print("\nDone.")

if __name__ == "__main__":
    main()
