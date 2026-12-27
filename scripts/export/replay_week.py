#!/usr/bin/env python3
"""
Export a recorded week of sensor readings as one baked file for the Unreal scene (XRFF-660, lab book E321).

Read-only on the database. The file is the only hand-over: ``ReplayWeek.load``/``save`` is its one reader
and writer (stdlib only, so editor Python can import this module). One value per hour and series;
``null`` means no usable reading and the scene must show it as such, never as zero.

    python scripts/export/replay_week.py 2025-07-01T00:00:00+02:00 data/output/replay/ecosense_2025-07-01.json

Trees: every tree of the site with a sap flow sensor. Weather: the site's Open-Meteo series (modelled
ERA5, not measured on site). Rain measured on the tower replaces the modelled one with ``--rain-from`` and a
folder of ``aquarius_connector.pull`` that covers the week; ``--update`` does that on an existing file
without the database. Stem radial variation is left out: the database holds it as raw millivolts.
"""

from __future__ import annotations

import argparse
import gzip
import json
import statistics
import sys
from collections import defaultdict
from collections.abc import Sequence
from dataclasses import asdict, dataclass, fields, replace
from datetime import datetime, timedelta
from pathlib import Path

Series = list[float | None]

FORMAT, VERSION = "xrff-replay-week", 1
RINGS = ("stem", "middle", "edge")  # soil probe rings around a tree, from the probe label
SWP_MIN_MPA, SWP_MAX_MPA = -5.0, 0.05  # assumption: outside this a beech or Douglas fir probe is faulty
SWP_FLAT_MPA = -0.1  # assumption: a probe whose typical daily minimum stays above this reads nothing
WEATHER = {  # field of ReplayWeek -> sensor type of the site's Open-Meteo series
    "rain_mm": "precipitation",
    "radiation_w_m2": "solar_radiation",
    "air_temp_c": "temperature",
    "humidity_pct": "humidity",
}


def _check(name: str, series: Sequence, hours: int, low: float, high: float) -> None:
    if len(series) != hours:
        raise ValueError(f"{name}: {len(series)} values for {hours} hours")
    bad = [v for v in series if v is not None and not low <= v <= high]
    if bad:
        raise ValueError(f"{name}: {len(bad)} values outside {low}..{high}, first {bad[0]}")


@dataclass
class ReplayTree:
    tree_id: int
    tree_entity_id: str  # the key the scene's sensor stacks carry
    species: str
    x_utm: float
    y_utm: float
    height_m: float
    dbh_cm: float
    crown_width_m: float
    sap_l_h: Series
    swp_mpa: Series
    soil_stem_pct: Series
    soil_middle_pct: Series
    soil_edge_pct: Series

    @property
    def complete(self) -> bool:
        """True when sap flow, water potential and at least one soil ring carry readings."""
        soil = (self.soil_stem_pct, self.soil_middle_pct, self.soil_edge_pct)
        return all(any(v is not None for v in s) for s in (self.sap_l_h, self.swp_mpa)) and any(
            v is not None for ring in soil for v in ring
        )


@dataclass
class ReplayWeek:
    site: str
    start: str  # ISO 8601 with UTC offset: local time of hour 0
    hours: int
    epsg: int  # of x_utm / y_utm
    weather_source: str
    rain_mm: Series
    radiation_w_m2: Series
    air_temp_c: Series
    humidity_pct: Series
    trees: list[ReplayTree]

    def __post_init__(self) -> None:
        if datetime.fromisoformat(self.start).utcoffset() is None:
            raise ValueError(f"start {self.start} has no UTC offset")
        for name, low, high in (("rain_mm", 0, 200), ("radiation_w_m2", 0, 1400),
                                ("air_temp_c", -40, 50), ("humidity_pct", 0, 100)):
            _check(name, getattr(self, name), self.hours, low, high)
        for tree in self.trees:
            for name, low, high in (("sap_l_h", 0, 200), ("swp_mpa", SWP_MIN_MPA, SWP_MAX_MPA),
                                    *((f"soil_{ring}_pct", 0, 100) for ring in RINGS)):
                _check(f"tree {tree.tree_id} {name}", getattr(tree, name), self.hours, low, high)

    @property
    def sap_ref_l_h(self) -> float:
        """Largest sap flow of the week over all trees: full animation speed."""
        return max((v for t in self.trees for v in t.sap_l_h if v is not None), default=0.0)

    def save(self, path: Path) -> None:
        path.parent.mkdir(parents=True, exist_ok=True)
        doc = {"format": FORMAT, "version": VERSION, **asdict(self)}
        path.write_text(json.dumps(doc, separators=(",", ":")), encoding="utf-8")

    @classmethod
    def load(cls, path: Path) -> ReplayWeek:
        doc = json.loads(Path(path).read_text(encoding="utf-8"))
        head = doc.pop("format", None), doc.pop("version", None)
        if head != (FORMAT, VERSION):
            raise ValueError(f"{path}: {head} is not {(FORMAT, VERSION)}")
        if set(doc) != {f.name for f in fields(cls)}:
            raise ValueError(f"{path}: unexpected keys {sorted(doc)}")
        doc["trees"] = [ReplayTree(**t) for t in doc["trees"]]
        return cls(**doc)


def clean_sap(series: Series) -> Series:
    """Night noise below zero is zero; a series that does not add up to any flow is a faulty sensor."""
    if sum(v for v in series if v is not None) <= 0:
        return [None] * len(series)
    return [None if v is None else max(v, 0.0) for v in series]


def clean_swp(series: Series) -> Series:
    """Drop a water potential series whole when it shows impossible values or never moves below zero."""
    values = [v for v in series if v is not None]
    days = [[v for v in series[i:i + 24] if v is not None] for i in range(0, len(series), 24)]
    minima = [min(d) for d in days if d]
    faulty = (
        not values
        or max(values) > SWP_MAX_MPA
        or min(values) < SWP_MIN_MPA
        or statistics.median(minima) > SWP_FLAT_MPA
    )
    return [None] * len(series) if faulty else list(series)


def ring_mean(channels: list[Series], hours: int) -> Series:
    """Hourly mean of one ring's probes; a probe that stays constant all week (0, 96.5) is dead."""
    live = [c for c in channels if len({v for v in c if v is not None}) > 1]
    out: Series = []
    for i in range(hours):
        now = [c[i] for c in live if c[i] is not None]
        out.append(round(statistics.fmean(now), 2) if now else None)
    return out


def _hourly(cur, sensor_ids: list[int], start: datetime, hours: int, how: str) -> dict[int, Series]:
    """Good readings per sensor and hour since ``start``; ``how`` is avg or sum."""
    out: dict[int, Series] = defaultdict(lambda: [None] * hours)
    cur.execute(
        f"""SELECT sensor_id, floor(extract(epoch FROM timestamp - %s) / 3600)::int, {how}(value)
              FROM sensor.sensor_readings
             WHERE sensor_id = ANY(%s) AND quality = 'good' AND timestamp >= %s AND timestamp < %s
             GROUP BY 1, 2""",  # noqa: S608 - how is one of two literals below
        (start, sensor_ids, start, start + timedelta(hours=hours)),
    )
    for sensor_id, hour, value in cur.fetchall():
        out[sensor_id][hour] = round(float(value), 3)
    return out


RAIN_SERIES = ("Ecosense_MainTower", "PrecipIncrem", "+47m")  # above the canopy, raw 1-minute increments, mm


def measured_rain(pull_dir: Path, start: datetime, hours: int) -> Series:
    """Hourly sums of the tower rain gauge from an archive pull folder; every hour must have a reading."""
    catalogue = json.loads((pull_dir / "catalogue.json").read_text(encoding="utf-8"))
    (uid,) = [u for u, t in catalogue.items()
              if (t["LocationIdentifier"], t["Parameter"], t["Label"]) == RAIN_SERIES]
    sums: Series = [None] * hours
    for chunk in sorted((pull_dir / "data" / uid).glob("*.csv.gz")):
        for line in gzip.decompress(chunk.read_bytes()).decode("ascii").splitlines():
            stamp, value = line.split(",", 1)
            hour = (datetime.fromisoformat(stamp) - start) // timedelta(hours=1)
            if value and 0 <= hour < hours:
                sums[hour] = (sums[hour] or 0.0) + float(value)
    if None in sums:
        raise RuntimeError(f"measured rain: {sums.count(None)} of {hours} hours without a reading")
    return [round(v, 3) for v in sums]


def export_week(cur, site: str, start: str, days: int) -> ReplayWeek:
    begin, hours = datetime.fromisoformat(start), days * 24
    cur.execute(
        """SELECT sensor_id, sensor_type_name, unit, tree_id, placement_ring
             FROM public.ue_sensors WHERE location_name = %s AND source = 'aquarius' AND tree_id IS NOT NULL
              AND sensor_type_name IN ('sap_flow', 'stem_water_potential', 'soil_moisture')""",
        (site,),
    )
    sensors = cur.fetchall()
    cur.execute(
        """SELECT sensor_type_name, sensor_id FROM public.ue_sensors
            WHERE location_name = %s AND source = 'open-meteo'""",
        (site,),
    )
    weather_ids = dict(cur.fetchall())
    data = _hourly(cur, [s[0] for s in sensors], begin, hours, "avg")
    weather = {}
    for name, sensor_type in WEATHER.items():
        sensor_id = weather_ids[sensor_type]
        weather[name] = _hourly(cur, [sensor_id], begin, hours, "sum" if name == "rain_mm" else "avg")[sensor_id]

    sap_trees = sorted({tree for _, kind, _, tree, _ in sensors if kind == "sap_flow"})
    cur.execute(
        """SELECT tree_id, tree_entity_id::text, species_name, original_x, original_y, height_m, dbh_cm, crown_width_m, source_crs
             FROM public.ue_trees WHERE tree_id = ANY(%s) ORDER BY tree_id""",
        (sap_trees,),
    )
    rows = cur.fetchall()
    if len(rows) != len(sap_trees):
        raise RuntimeError(f"{len(sap_trees)} sap flow trees, {len(rows)} rows in ue_trees")
    epsg = {r[8] for r in rows}
    if len(epsg) != 1:
        raise RuntimeError(f"trees in several coordinate systems: {epsg}")

    empty: Series = [None] * hours
    trees = []
    for tree_id, entity, species, x, y, height, dbh, crown, _ in rows:
        mine = [s for s in sensors if s[3] == tree_id]
        sap = [data[s[0]] for s in mine if s[1] == "sap_flow"]
        # the MPa channel where a tree has both; the bar channel is the same probe times ten
        swp = sorted((s for s in mine if s[1] == "stem_water_potential"), key=lambda s: s[2] != "mpa")
        scale = 0.1 if swp and swp[0][2] == "bar" else 1.0
        potential = [None if v is None else round(v * scale, 3) for v in data[swp[0][0]]] if swp else empty
        soil = {
            f"soil_{ring}_pct": ring_mean(
                [data[s[0]] for s in mine if s[1] == "soil_moisture" and s[4] == ring], hours
            )
            for ring in RINGS
        }
        trees.append(ReplayTree(
            tree_id, entity, species, float(x), float(y), float(height), float(dbh), float(crown),
            sap_l_h=clean_sap(sap[0]) if sap else empty, swp_mpa=clean_swp(potential), **soil,
        ))
    return ReplayWeek(site, begin.isoformat(), hours, epsg.pop(), "open-meteo ERA5 (modelled)", trees=trees, **weather)


def main(argv: list[str] | None = None) -> int:
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument("start", help="local time of the first hour, ISO 8601 with offset")
    ap.add_argument("out", type=Path)
    ap.add_argument("--days", type=int, default=7)
    ap.add_argument("--site", default="ecosense")
    ap.add_argument("--rain-from", type=Path, help="archive pull folder; its tower rain replaces the modelled rain")
    ap.add_argument("--update", action="store_true", help="change the existing file OUT, no database")
    args = ap.parse_args(argv)

    if args.update:
        week = ReplayWeek.load(args.out)
        if week.start != datetime.fromisoformat(args.start).isoformat():
            raise RuntimeError(f"{args.out} starts {week.start}, not {args.start}")
    else:
        sys.path.insert(0, str(Path(__file__).parents[1]))
        from utils.db import get_db_connection

        conn = get_db_connection()
        try:
            conn.set_session(readonly=True)
            with conn.cursor() as cur:
                week = export_week(cur, args.site, args.start, args.days)
        finally:
            conn.close()
    if args.rain_from:
        source = "rain: measured, Ecosense tower +47 m; radiation, air temperature, humidity: Open-Meteo ERA5 (modelled)"
        rain = measured_rain(args.rain_from, datetime.fromisoformat(week.start), week.hours)
        week = replace(week, rain_mm=rain, weather_source=source)
    week.save(args.out)
    for t in week.trees:
        got = " ".join(
            f"{name}={sum(v is not None for v in getattr(t, name))}"
            for name in ("sap_l_h", "swp_mpa", "soil_stem_pct", "soil_middle_pct", "soil_edge_pct")
        )
        print(f"{t.tree_id:5d} {t.species:15s} {'complete' if t.complete else '        '} {got}")
    print(f"{len(week.trees)} trees, {sum(t.complete for t in week.trees)} complete, {week.hours} h, "
          f"rain {sum(v or 0 for v in week.rain_mm):.1f} mm, sap ref {week.sap_ref_l_h:.1f} l/h -> {args.out}")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
