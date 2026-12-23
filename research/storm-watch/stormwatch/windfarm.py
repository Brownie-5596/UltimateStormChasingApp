"""Wind turbines from the U.S. Wind Turbine Database (U S G S, public domain). Spinning blades look like debris."""
from __future__ import annotations

from pathlib import Path

import numpy as np
from scipy.spatial import cKDTree

from . import geo, net

URL = "https://energy.usgs.gov/api/uswtdb/v1/turbines"


class Turbines:
    def __init__(self, lonlat, flat: geo.Flat):
        self.flat = flat
        p = np.array(lonlat, float).reshape(-1, 2)
        self.tree = cKDTree(np.column_stack(flat.xy(p[:, 0], p[:, 1]))) if len(p) else None

    def near(self, lat, lon, km=2.0) -> int:
        if self.tree is None:
            return 0
        return len(self.tree.query_ball_point([float(q) for q in self.flat.xy(lon, lat)], km))


def turbines(box, year: int, cache: Path | None = None) -> Turbines:
    """Turbines in the area that were running by the end of that year (unknown year counts)."""
    w, s, e, n = box
    rows, page = [], 0
    while True:
        d = net.get_json(URL, {"select": "xlong,ylat,p_year", "ylat": [f"gte.{s:.2f}", f"lte.{n:.2f}"],
                               "xlong": [f"gte.{w:.2f}", f"lte.{e:.2f}"], "order": "case_id", "limit": 5000,
                               "offset": page * 5000},
                         cache / "turbines" / f"{w:.2f}_{s:.2f}-{page}.json" if cache else None)
        rows += d
        page += 1
        if len(d) < 5000:
            break
    return Turbines([(r["xlong"], r["ylat"]) for r in rows if (r["p_year"] or 0) <= year], geo.Flat((s + n) / 2, (w + e) / 2))
