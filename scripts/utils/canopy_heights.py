"""Finds thin trees whose "measured" height is the canopy above them, not their own.

A height read off a canopy surface gives a 10 cm beech the height of its 50 cm neighbour. No single
such value is impossible for its DBH; the group gives it away: the thin trees are as tall as the
thick ones. ECOSENSE (E309): thin beeches with copied heights reach 0.95 of the thick beeches'
median height, scanned ones 0.48; every other site and species with enough trees stays below 0.70.
"""

from collections import defaultdict
from dataclasses import dataclass
from statistics import median

THIN_BELOW_CM = 20.0
THICK_FROM_CM = 30.0
MIN_THIN = 10
MIN_THICK = 5
MAX_THIN_TO_THICK = 0.85
MEASURED = ("measured", "measured_tls")


@dataclass(frozen=True)
class MeasuredTree:
    tree_id: int
    site: str
    species: str
    height_source: str
    dbh_cm: float
    height_m: float


@dataclass(frozen=True)
class CopiedGroup:
    site: str
    species: str
    height_source: str
    trees: tuple[MeasuredTree, ...]
    ratio: float

    def __str__(self):
        return (f"{self.site}, {self.species}, '{self.height_source}': {len(self.trees)} trees below "
                f"{THIN_BELOW_CM:.0f} cm DBH reach {self.ratio:.2f} of the thick trees' median height "
                f"(limit {MAX_THIN_TO_THICK})")


def measured_trees(conn) -> list[MeasuredTree]:
    """Every baseline tree with a DBH and a measured height."""
    with conn.cursor() as cur:
        cur.execute(
            """SELECT t.tree_id, l.location_name, s.scientific_name, t.height_source, st.dbh_cm, t.height_m
                 FROM trees.trees t
                 JOIN shared.locations l ON l.location_id = t.location_id
                 JOIN shared.taxa s ON s.taxon_id = t.taxon_id
                 JOIN trees.stems st ON st.tree_id = t.tree_id AND st.stem_number = 1
                WHERE t.variant_type_id = (SELECT variant_type_id FROM shared.variant_types
                                            WHERE variant_type_name = 'original')
                  AND st.dbh_cm > 0 AND t.height_m > 1.3 AND t.height_source IN %s
                ORDER BY t.tree_id""",
            (MEASURED,),
        )
        return [MeasuredTree(*row[:4], float(row[4]), float(row[5])) for row in cur.fetchall()]


def copied_groups(trees: list[MeasuredTree]) -> list[CopiedGroup]:
    """Site x species x source groups whose thin trees are as tall as the canopy."""
    thin, thick = defaultdict(list), defaultdict(list)
    for t in trees:
        if t.dbh_cm < THIN_BELOW_CM:
            thin[t.site, t.species, t.height_source].append(t)
        elif t.dbh_cm >= THICK_FROM_CM:
            thick[t.site, t.species].append(t.height_m)
    found = []
    for (site, species, source), group in sorted(thin.items()):
        canopy = thick[site, species]
        if len(group) < MIN_THIN or len(canopy) < MIN_THICK:
            continue
        ratio = median(t.height_m for t in group) / median(canopy)
        if ratio > MAX_THIN_TO_THICK:
            found.append(CopiedGroup(site, species, source, tuple(group), ratio))
    return found
