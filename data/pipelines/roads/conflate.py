"""Puts state DOT / 911 attributes (surface, speed) onto OSM edges by geometry: points every `spacing` meters along
each edge look for the nearest DOT line within `max_dist` meters; the edge takes the majority value, or is cut where
the value clearly changes along it (pavement ending part way down a road)."""
from __future__ import annotations

import logging
from collections import Counter
from typing import Callable, Hashable, Iterable, Sequence

import numpy as np
import shapely

from .geo import Coord, Flat, length, point_at
from .network import Edge, Network

log = logging.getLogger("pipeline")


class LineIndex:
    """DOT lines (in a flat projection) with one value each, searchable by nearest line."""

    def __init__(self, flat: Flat, lines: Iterable[tuple[Sequence[Coord], Hashable]]):
        self.flat = flat
        geoms, values = [], []
        for coords, value in lines:
            if value is None or len(coords) < 2:
                continue
            geoms.append(shapely.linestrings(flat.line(coords)))
            values.append(value)
        self.values = values
        self.tree = shapely.STRtree(geoms) if geoms else None
        log.info("Line index: %d lines", len(values))

    def __len__(self) -> int:
        return len(self.values)

    def sample(self, edges: list[Edge], spacing: float = 40.0, max_dist: float = 20.0) -> dict[int, list[tuple[float, Hashable | None]]]:
        """For each edge: [(meters along, value or None)] at points every `spacing` m (at least 3 per edge)."""
        if self.tree is None:
            return {}
        pts, owners, along = [], [], []
        for e in edges:
            n = max(3, int(e.length // spacing))
            step = e.length / n
            for k in range(n):
                d = step * (k + 0.5)
                pts.append(self.flat.xy(point_at(e.coords, d)))
                owners.append(e.id)
                along.append(d)
        out: dict[int, list[tuple[float, Hashable | None]]] = {}
        if not pts:
            return out
        geoms = shapely.points(np.asarray(pts))
        idx = self.tree.query_nearest(geoms, max_distance=max_dist, all_matches=False)
        hit: dict[int, int] = {int(i): int(t) for i, t in zip(idx[0], idx[1])}
        for i, owner in enumerate(owners):
            v = self.values[hit[i]] if i in hit else None
            out.setdefault(owner, []).append((along[i], v))
        return out


def runs(samples: list[tuple[float, Hashable | None]], min_samples: int = 2) -> list[tuple[float, float, Hashable]] | None:
    """Turns samples along an edge into runs of one value [(start m, end m, value)], or None when too few matched.
    Short blips (fewer than `min_samples` in a row) are absorbed by their neighbours."""
    matched = [(d, v) for d, v in samples if v is not None]
    if len(matched) < max(2, 0.5 * len(samples)):
        return None
    # Group consecutive equal values.
    groups: list[list] = []
    for d, v in matched:
        if groups and groups[-1][2] == v:
            groups[-1][1] = d
            groups[-1][3] += 1
        else:
            groups.append([d, d, v, 1])
    # Absorb blips into the larger neighbour.
    changed = True
    while changed and len(groups) > 1:
        changed = False
        for i, g in enumerate(groups):
            if g[3] < min_samples:
                j = i - 1 if i > 0 and (i == len(groups) - 1 or groups[i - 1][3] >= groups[i + 1][3]) else i + 1
                groups[j][3] += g[3]
                groups[j][0] = min(groups[j][0], g[0])
                groups[j][1] = max(groups[j][1], g[1])
                del groups[i]
                changed = True
                break
        # Merge neighbours that now have the same value.
        merged: list[list] = []
        for g in groups:
            if merged and merged[-1][2] == g[2]:
                merged[-1][1] = g[1]
                merged[-1][3] += g[3]
            else:
                merged.append(g)
        groups = merged
    out = []
    for i, g in enumerate(groups):
        start = 0.0 if i == 0 else (groups[i - 1][1] + g[0]) / 2
        out.append((start, 0.0, g[2]))
    for i in range(len(out)):
        end = out[i + 1][0] if i + 1 < len(out) else float("inf")
        out[i] = (out[i][0], end, out[i][2])
    return out


def apply(net: Network, index: LineIndex, assign: Callable[[Edge, Hashable], dict], *,
          only: Callable[[Edge], bool] = lambda e: True, split: bool = True, spacing: float = 40.0,
          max_dist: float = 20.0) -> tuple[int, int]:
    """Matches `index` onto the network's edges; `assign(edge, value)` gives the attributes to set.
    Returns (edges matched, edges cut)."""
    targets = [e for e in net.edges if only(e)]
    samples = index.sample(targets, spacing, max_dist)
    new_edges: list[Edge] = []
    matched = cut = 0
    by_id = {e.id: e for e in targets}
    for e in net.edges:
        r = runs(samples[e.id]) if e.id in by_id and e.id in samples else None
        if not r:
            new_edges.append(e)
            continue
        matched += 1
        if len(r) == 1 or not split or e.length < 150:
            top = Counter(v for _, v in samples[e.id] if v is not None).most_common(1)[0][0] if len(r) > 1 else r[0][2]
            for k, v in assign(e, top).items():
                setattr(e, k, v)
            new_edges.append(e)
            continue
        cut += 1
        cuts = [(s, min(t, e.length), assign(e, v)) for s, t, v in r]
        new_edges.extend(net.split_edge(e, cuts))
    net.edges = new_edges
    net.rebuild_arms()
    return matched, cut


def total_length(edges: list[Edge]) -> float:
    return sum(length(e.coords) for e in edges)
