"""One writer for the provenance row in `shared.processes`.

`shared.processes` is UNIQUE on (process_name, version), not on algorithm_name,
so a changed algorithm at the same version has to update the existing row
rather than insert beside it. Three importers had their own copy of this and the
ages copy only inserted, so its provenance could go stale unnoticed.
"""

PROCESS_FIELDS = ("algorithm_name", "description", "author", "citation", "category")


def upsert_process(cur, spec: dict, version: str) -> int:
    """Return the process id for ``spec`` at ``version``, creating or refreshing the row.

    ``spec`` carries ``process_name`` plus every key in ``PROCESS_FIELDS``.
    """
    missing = [k for k in ("process_name", *PROCESS_FIELDS) if k not in spec]
    if missing:
        raise ValueError(f"process spec lacks {missing}")
    values = [spec[k] for k in PROCESS_FIELDS]
    cur.execute(
        "SELECT process_id FROM shared.processes WHERE process_name = %s AND version = %s",
        (spec["process_name"], version),
    )
    row = cur.fetchone()
    if row:
        sets = ", ".join(f"{k} = %s" for k in PROCESS_FIELDS)
        cur.execute(
            f"UPDATE shared.processes SET {sets}, updated_at = now() WHERE process_id = %s",
            (*values, row[0]),
        )
        return row[0]
    cols = ", ".join(PROCESS_FIELDS)
    marks = ", ".join(["%s"] * (len(PROCESS_FIELDS) + 2))
    cur.execute(
        f"INSERT INTO shared.processes (process_name, version, {cols}) "
        f"VALUES ({marks}) RETURNING process_id",
        (spec["process_name"], version, *values),
    )
    return cur.fetchone()[0]
