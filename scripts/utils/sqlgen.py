"""SQL literal helpers for the importers that emit a .sql file.

`num`, `lit` and `jlit` were copied word for word into import_pathfinder and
import_marteloscopes.
"""

import json


def num(v) -> float | None:
    """Parse a number from text; None for missing or unparseable values."""
    try:
        return float(str(v).strip())
    except (TypeError, ValueError):
        return None


def lit(v) -> str:
    """SQL literal for None, bool, int/float or text (quotes doubled)."""
    if v is None:
        return "NULL"
    if isinstance(v, bool):
        return "true" if v else "false"
    if isinstance(v, (int, float)):
        return repr(v)
    return "'" + str(v).replace("'", "''") + "'"


def jlit(d: dict) -> str:
    """jsonb literal of ``d`` without its None values; NULL when nothing is left."""
    d = {k: v for k, v in d.items() if v is not None}
    return "NULL" if not d else lit(json.dumps(d, ensure_ascii=False)) + "::jsonb"
