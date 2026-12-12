"""Big rivers with few crossings: the river lines (cut into pieces that each know the nearest crossing upstream and
downstream) and the crossing points, from OpenStreetMap."""
from __future__ import annotations

import logging
from collections import defaultdict

import numpy as np
import shapely
from shapely.ops import linemerge

from .classify import ROUGH
from .geo import Flat, bearing, compass
from .network import Network
from .osm import Way

log = logging.getLogger("pipeline")

# Always shown when present in the state (research list + the owner's chase area); any other named river longer
# than MIN_KM in the state is added too.
BIG_RIVERS = {
    "Missouri River", "Red River of the North", "Red River", "James River", "Sheyenne River", "Platte River",
    "North Platte River", "South Platte River", "Loup River", "North Loup River", "Middle Loup River",
    "South Loup River", "Niobrara River", "Elkhorn River", "Big Sioux River", "Minnesota River", "Mississippi River",
    "Des Moines River", "Republican River", "Kansas River", "Arkansas River", "Smoky Hill River", "Souris River",
    "Little Missouri River", "Heart River", "Cannonball River", "Knife River", "Pembina River", "Cheyenne River",
    "White River", "Grand River", "Moreau River", "Big Blue River", "Vermillion River",
}
MIN_KM = 150
CHUNK_M = 3000
MERGE_M = 400


def build(rivers: list[Way], net: Network, flat: Flat) -> tuple[list[tuple[list, dict]], list[dict]]:
    by_name: dict[str, list] = defaultdict(list)
    for w in rivers:
        name = w.tags.get("name", "")
        if name:
            by_name[name].append(shapely.linestrings(flat.line(w.coords)))
    keep = {}
    for name, geoms in by_name.items():
        total = sum(g.length for g in geoms)
        if name in BIG_RIVERS or total >= MIN_KM * 1000:
            keep[name] = geoms
    if not keep:
        return [], []
    # Road edges that can carry you across (no trails).
    road_edges = [e for e in net.edges if e.cls not in ROUGH and e.hw != "track"]
    road_geoms = [shapely.linestrings(flat.line(e.coords)) for e in road_edges]
    road_tree = shapely.STRtree(road_geoms)

    pieces: list[tuple[list, dict]] = []
    crossings: list[dict] = []
    for name, geoms in sorted(keep.items()):
        merged = linemerge(shapely.MultiLineString([g for g in geoms if g.length > 0]), directed=True)
        parts = list(merged.geoms) if hasattr(merged, "geoms") else [merged]
        parts.sort(key=lambda g: -g.length)
        whole = shapely.union_all(parts)
        # Crossings: road edges that cross the river.
        hits = road_tree.query(whole, predicate="intersects")
        pts: list[tuple[float, float, str, bool]] = []
        for i in np.atleast_1d(hits):
            e = road_edges[int(i)]
            inter = shapely.intersection(road_geoms[int(i)], whole)
            for p in _points(inter):
                pts.append((p.x, p.y, e.label or "a road", e.tags.get("bridge") == "yes" or e.tags.get("ford") != "yes"))
        merged_pts: list[list] = []
        for x, y, label, bridge in sorted(pts, key=lambda t: (t[0], t[1])):
            for m in merged_pts:
                if (m[0] - x) ** 2 + (m[1] - y) ** 2 < MERGE_M ** 2:
                    if label not in m[2]:
                        m[2].append(label)
                    break
            else:
                merged_pts.append([x, y, [label], bridge])
        # Order along the river: project onto the longest part (braids and side channels project onto it).
        main = parts[0]
        cross = []
        for x, y, labels, bridge in merged_pts:
            along = main.project(shapely.Point(x, y))
            lon, lat = flat.lonlat(x, y)
            cross.append({"lon": lon, "lat": lat, "along": along, "road": " / ".join(labels[:2]), "bridge": bridge,
                          "river": name})
        cross.sort(key=lambda c: c["along"])
        for k, c in enumerate(cross):
            up = cross[k - 1] if k > 0 else None
            down = cross[k + 1] if k + 1 < len(cross) else None
            c["gap_up_mi"] = round((c["along"] - up["along"]) / 1609.344, 1) if up else None
            c["gap_down_mi"] = round((down["along"] - c["along"]) / 1609.344, 1) if down else None
        crossings.extend(cross)
        alongs = np.array([c["along"] for c in cross]) if cross else np.array([])
        # River pieces with their nearest crossings.
        for part in parts:
            if part.length < 200:
                continue
            n = max(1, int(part.length // CHUNK_M))
            for k in range(n):
                s, t = part.length * k / n, part.length * (k + 1) / n
                seg = shapely.ops.substring(part, s, t)
                if seg.is_empty or seg.length == 0:
                    continue
                mid = part.interpolate((s + t) / 2)
                m_along = main.project(mid)
                props = {"name": name, "crossings": len(cross)}
                if len(alongs):
                    i = int(np.searchsorted(alongs, m_along))
                    mlon, mlat = flat.lonlat(mid.x, mid.y)
                    if i > 0:
                        c = cross[i - 1]
                        props.update(up=c["road"], up_mi=round((m_along - c["along"]) / 1609.344, 1),
                                     up_dir=compass(bearing((mlon, mlat), (c["lon"], c["lat"])), short=True))
                    if i < len(cross):
                        c = cross[i]
                        props.update(down=c["road"], down_mi=round((c["along"] - m_along) / 1609.344, 1),
                                     down_dir=compass(bearing((mlon, mlat), (c["lon"], c["lat"])), short=True))
                coords = [flat.lonlat(x, y) for x, y in seg.coords]
                pieces.append((coords, props))
    log.info("Rivers: %d big rivers, %d pieces, %d crossings", len(keep), len(pieces), len(crossings))
    return pieces, crossings


def _points(geom):
    if geom.is_empty:
        return []
    t = geom.geom_type
    if t == "Point":
        return [geom]
    if t in ("MultiPoint", "GeometryCollection"):
        out = []
        for g in geom.geoms:
            out.extend(_points(g))
        return out
    if t in ("LineString", "MultiLineString"):
        return [geom.representative_point()]
    return []
