"""The road network: OSM ways cut into edges at every junction, then everything that needs topology:
intersection control (stop / uncontrolled / T), surface transitions (pavement ends), dead-end branches and gates.

Each finding becomes an `AheadRecord` (a point plus the direction of travel it applies to) for the app's driving
alerts, and most also become map points.
"""
from __future__ import annotations

import itertools
import math
from collections import defaultdict
from dataclasses import dataclass, field

from . import classify as C
from .geo import Coord, angle_diff, approach_bearing, bearing, leave_bearing, length, meters, split_at
from .osm import SpecialNode, Way

# Flag bits of an ahead record (the app reads the same bits: RoadsCore/AheadIndex.swift).
PAVED_APPROACH = 1     # the road you're on is paved
PAVED_CROSS = 2        # the road you meet is paved
BOTH_WAYS = 4          # applies to travel in either direction along `bearing`
POSTED = 8             # from mapped/official data, not assumed
BUSY = 16              # railroad: busy line
WARNING_SHIFT = 5      # railroad: 2 bits, 0 none · 1 signs · 2 lights · 3 gates

KINDS = ["stop", "stop_assumed", "all_way_stop", "yield", "uncontrolled", "t_end", "pavement_ends", "minmaint",
         "dead_end_road", "dead_end", "gate", "rail", "seasonal", "closed", "wet"]

STRAIGHT = 35.0        # degrees: "straight ahead" at a junction
OPPOSITE = 140.0       # degrees: two arms form a through road


@dataclass(slots=True)
class Edge:
    id: int
    way: int
    a: int
    b: int
    coords: list[Coord]
    node_ids: list[int]
    tags: dict
    cls: str = C.UNKNOWN
    conf: str = C.LOW
    src: str = "OSM"
    why: str = ""
    speed: int | None = None
    speed_src: str | None = None
    dead: bool = False
    seasonal: bool = False
    closed: bool = False
    wet: bool = False
    corrected: str | None = None
    length: float = 0.0

    @property
    def hw(self) -> str:
        return self.tags.get("highway", "")

    @property
    def label(self) -> str:
        ref, name = self.tags.get("ref"), self.tags.get("name")
        if ref and name and ref not in name:
            return f"{name} ({ref})"
        return name or ref or ""

    @property
    def rank(self) -> int:
        return C.road_rank(self.hw, self.cls)

    @property
    def oneway(self) -> int:
        """1 = only a→b, -1 = only b→a, 0 = both."""
        o = self.tags.get("oneway")
        if o in ("yes", "true", "1") or (self.tags.get("junction") == "roundabout") or self.hw in ("motorway",):
            return 1 if o != "-1" else -1
        return -1 if o == "-1" else 0


@dataclass(slots=True)
class Arm:
    """An edge seen from one of its ends (the junction)."""
    edge: Edge
    at_a: bool

    @property
    def away(self) -> list[Coord]:
        return self.edge.coords if self.at_a else self.edge.coords[::-1]

    @property
    def approach(self) -> float:
        """Direction of travel arriving at the junction along this arm."""
        return approach_bearing(self.away[::-1])

    @property
    def leave(self) -> float:
        return leave_bearing(self.away)

    @property
    def can_arrive(self) -> bool:
        o = self.edge.oneway
        return o == 0 or (o == 1 and not self.at_a) or (o == -1 and self.at_a)

    @property
    def can_leave(self) -> bool:
        o = self.edge.oneway
        return o == 0 or (o == 1 and self.at_a) or (o == -1 and not self.at_a)

    @property
    def other_node(self) -> int:
        return self.edge.b if self.at_a else self.edge.a


@dataclass(slots=True)
class AheadRecord:
    kind: str
    lon: float
    lat: float
    bearing: float | None
    flags: int = 0
    value: int = 0
    text: str | None = None


@dataclass
class Junction:
    """For the map: one point per controlled/uncontrolled intersection."""
    node: int
    lon: float
    lat: float
    kind: str                  # stop, stop_assumed, all_way_stop, uncontrolled, t_end, yield
    posted: bool
    detail: str


@dataclass
class Network:
    edges: list[Edge]
    node_coord: dict[int, Coord]
    arms: dict[int, list[Arm]] = field(default_factory=dict)
    next_synthetic: int = -1

    # ---- building ---------------------------------------------------------------------------------------------

    @classmethod
    def from_ways(cls, ways: list[Way]) -> "Network":
        uses: dict[int, int] = defaultdict(int)
        for w in ways:
            for i, n in enumerate(w.nodes):
                uses[n] += 2 if i in (0, len(w.nodes) - 1) else 1
        node_coord: dict[int, Coord] = {}
        edges: list[Edge] = []
        for w in ways:
            start = 0
            seen: set[int] = set()
            for i, n in enumerate(w.nodes):
                node_coord.setdefault(n, w.coords[i])
                cut = i == len(w.nodes) - 1 or (i > 0 and (uses[n] >= 2 or n in seen))
                seen.add(n)
                if cut and i > start:
                    coords = w.coords[start:i + 1]
                    edges.append(Edge(len(edges), w.id, w.nodes[start], n, coords, w.nodes[start:i + 1], w.tags,
                                      length=length(coords)))
                    start = i
                    seen = {n}
        net = cls(edges, node_coord)
        net.rebuild_arms()
        return net

    def rebuild_arms(self) -> None:
        arms: dict[int, list[Arm]] = defaultdict(list)
        for i, e in enumerate(self.edges):
            e.id = i
            arms[e.a].append(Arm(e, True))
            arms[e.b].append(Arm(e, False))
        self.arms = arms

    def split_edge(self, e: Edge, cuts: list[tuple[float, float, dict]]) -> list[Edge]:
        """Cuts edge `e` into runs [(start_m, end_m, attrs)] (attrs set on each piece). Returns the pieces."""
        pieces: list[Edge] = []
        rest = e.coords
        rest_ids = e.node_ids
        offset = 0.0
        a = e.a
        for k, (s, t, attrs) in enumerate(cuts):
            last = k == len(cuts) - 1
            if last:
                coords, b = rest, e.b
                ids = rest_ids
            else:
                coords, rest = split_at(rest, t - offset)
                offset = t
                b = self.next_synthetic
                self.next_synthetic -= 1
                self.node_coord[b] = coords[-1]
                ids = [a, b]
                rest_ids = [b, e.b]
            p = Edge(0, e.way, a, b, coords, ids, e.tags, e.cls, e.conf, e.src, e.why, e.speed, e.speed_src,
                     length=length(coords))
            for key, v in attrs.items():
                setattr(p, key, v)
            pieces.append(p)
            a = b
        return pieces

    # ---- analysis ---------------------------------------------------------------------------------------------

    def degree(self, n: int) -> int:
        return len(self.arms.get(n, ()))

    def density(self, radius: float = 250.0) -> dict[int, int]:
        """For every junction (3+ arms): how many other junctions are within `radius` meters (town grids)."""
        cell = radius / 111_000
        grid: dict[tuple[int, int], list[int]] = defaultdict(list)
        js = [n for n, a in self.arms.items() if len(a) >= 3]
        def key(lon: float, lat: float) -> tuple[int, int]:
            # Cells at least `radius` wide in both directions (longitude degrees shrink by cos(latitude)).
            return int(math.floor(lat / cell)), int(math.floor(lon * math.cos(math.radians(lat)) / cell))

        for n in js:
            grid[key(*self.node_coord[n])].append(n)
        out = {}
        for n in js:
            lon, lat = self.node_coord[n]
            gy, gx = key(lon, lat)
            c = 0
            for dy in (-1, 0, 1):
                for dx in (-1, 0, 1):
                    for m in grid.get((gy + dy, gx + dx), ()):
                        if m != n and meters(self.node_coord[m], (lon, lat)) <= radius:
                            c += 1
            out[n] = c
        return out

    def intersections(self, special: dict[int, SpecialNode], node_edges: dict[int, Edge] | None = None,
                      town_threshold: int = 2) -> tuple[list[AheadRecord], list[Junction]]:
        """Stop / yield / uncontrolled / T records for every rural intersection."""
        node_edges = node_edges if node_edges is not None else self.node_to_edge()
        dens = self.density()
        # Signals and posted stops near junctions.
        signal_junctions: set[int] = set()
        posted_arms: dict[tuple[int, int, bool], str] = {}      # (node, edge id, at_a) → stop/yield
        posted_junction: dict[int, SpecialNode] = {}
        for s in special.values():
            if s.kind not in ("stop", "yield", "signals"):
                continue
            if s.id in self.arms and self.degree(s.id) >= 3:
                if s.kind == "signals":
                    signal_junctions.add(s.id)
                else:
                    posted_junction[s.id] = s
                continue
            e = node_edges.get(s.id)
            if e is None:
                continue
            i = e.node_ids.index(s.id) if s.id in e.node_ids else -1
            if i < 0:
                continue
            da = length(e.coords[: i + 1]) if i < len(e.coords) else 0
            db = e.length - da
            at_a, d = (True, da) if da <= db else (False, db)
            j = e.a if at_a else e.b
            if d > 60 or self.degree(j) < 3:
                continue
            if s.kind == "signals":
                signal_junctions.add(j)
            else:
                direction = (s.tags.get("direction") or "").lower()
                # direction=forward means it faces traffic travelling along the way: that traffic arrives at b.
                if direction == "forward" and at_a:
                    continue
                if direction == "backward" and not at_a:
                    continue
                posted_arms[(j, e.id, at_a)] = s.kind

        records: list[AheadRecord] = []
        junctions: list[Junction] = []
        for n, arms in self.arms.items():
            if len(arms) < 3 or n in signal_junctions:
                continue
            if any(a.edge.hw in ("motorway", "motorway_link") for a in arms):
                continue
            if dens.get(n, 0) >= town_threshold:
                continue
            lon, lat = self.node_coord[n]
            ranks = [a.edge.rank for a in arms]
            paved = [a.edge.cls == C.PAVED for a in arms]

            def rec(kind: str, i: int, posted: bool, cross: list[int]) -> None:
                arm = arms[i]
                if not arm.can_arrive:
                    return
                flags = (PAVED_APPROACH if paved[i] else 0) | (POSTED if posted else 0)
                if any(paved[j] for j in cross):
                    flags |= PAVED_CROSS
                names = [arms[j].edge.label for j in cross if arms[j].edge.label and arms[j].edge.label != arm.edge.label]
                records.append(AheadRecord(kind, lon, lat, round(arm.approach, 1), flags, len(arms),
                                           names[0] if names else None))

            here = [(i, posted_arms[(n, a.edge.id, a.at_a)]) for i, a in enumerate(arms)
                    if (n, a.edge.id, a.at_a) in posted_arms]
            pj = posted_junction.get(n)
            if pj is not None or here:
                # Mapped stop signs: trust them; other arms are through roads.
                if pj is not None and (pj.tags.get("stop") == "all" or len(set(ranks)) == 1):
                    for i in range(len(arms)):
                        rec("all_way_stop", i, True, [j for j in range(len(arms)) if j != i])
                    junctions.append(Junction(n, lon, lat, "all_way_stop", True, "All-way stop (mapped)"))
                    continue
                stopping = {i: k for i, k in here}
                if pj is not None:
                    top = max(ranks)
                    for i, r in enumerate(ranks):
                        if r < top:
                            stopping.setdefault(i, pj.kind)
                through = [j for j in range(len(arms)) if j not in stopping]
                for i, k in stopping.items():
                    rec("yield" if k == "yield" else "stop", i, True, through or [j for j in range(len(arms)) if j != i])
                kinds = set(stopping.values())
                kind = "yield" if kinds == {"yield"} else "stop"
                junctions.append(Junction(n, lon, lat, kind, True, self._detail(arms, stopping.keys(), through, kind, True)))
                continue

            pair = self._through_pair(arms)
            if pair is not None:
                p_rank = min(ranks[pair[0]], ranks[pair[1]])
                others = [i for i in range(len(arms)) if i not in pair]
                if all(ranks[i] < p_rank for i in others):
                    kind = "t_end" if len(arms) == 3 else "stop_assumed"
                    for i in others:
                        rec(kind, i, False, list(pair))
                    junctions.append(Junction(n, lon, lat, kind, False, self._detail(arms, others, list(pair), kind, False)))
                    continue
                if len(arms) == 3 and all(ranks[i] <= p_rank for i in others):
                    # Equal-class T: the road that ends yields.
                    rec("t_end", others[0], False, list(pair))
                    junctions.append(Junction(n, lon, lat, "t_end", False, self._detail(arms, others, list(pair), "t_end", False)))
                    continue
                if all(ranks[i] <= p_rank for i in others):
                    for i in range(len(arms)):
                        rec("uncontrolled", i, False, [j for j in range(len(arms)) if j != i])
                    junctions.append(Junction(n, lon, lat, "uncontrolled", False,
                                              "No stop sign known on any road (treat as uncontrolled)"))
                    continue
            # No clear through road: every approach is a judgment call.
            for i in range(len(arms)):
                rec("uncontrolled", i, False, [j for j in range(len(arms)) if j != i])
            junctions.append(Junction(n, lon, lat, "uncontrolled", False, "No stop sign known on any road (treat as uncontrolled)"))
        return records, junctions

    @staticmethod
    def _through_pair(arms: list[Arm]) -> tuple[int, int] | None:
        best = None
        best_key = None
        leaves = [a.leave for a in arms]
        for i, j in itertools.combinations(range(len(arms)), 2):
            ang = angle_diff(leaves[i], leaves[j])
            if ang < OPPOSITE:
                continue
            key = (min(arms[i].edge.rank, arms[j].edge.rank), arms[i].edge.way == arms[j].edge.way, ang)
            if best_key is None or key > best_key:
                best, best_key = (i, j), key
        return best

    @staticmethod
    def _detail(arms: list[Arm], stopping, through, kind: str, posted: bool) -> str:
        def names(idx):
            out = []
            for i in idx:
                lab = arms[i].edge.label or C_ROAD_WORD.get(arms[i].edge.cls, "road")
                if lab not in out:
                    out.append(lab)
            return ", ".join(out)
        s, t = names(stopping), names(through)
        how = "mapped" if posted else "assumed from road classes"
        if kind == "t_end":
            return f"T intersection: {s} ends at {t} ({how})"
        if kind == "yield":
            return f"Yield: {s}. Through: {t} ({how})"
        return f"Stop: {s}. Through: {t} ({how})"

    def node_to_edge(self) -> dict[int, Edge]:
        """Every OSM node id on an edge (inner nodes and ends) → an edge."""
        out: dict[int, Edge] = {}
        for e in self.edges:
            for n in e.node_ids:
                out.setdefault(n, e)
        return out

    def transitions(self) -> tuple[list[AheadRecord], list[tuple[float, float, str, str, str]]]:
        """Where the road straight ahead changes: pavement ends, minimum maintenance / trail starts, seasonal, closed,
        impassable when wet. Returns ahead records and map points (lon, lat, from, to, label)."""
        records: list[AheadRecord] = []
        points: dict[int, tuple[float, float, str, str, str]] = {}
        for n, arms in self.arms.items():
            if len(arms) < 2:
                continue
            lon, lat = self.node_coord[n]
            leaves = [a.leave for a in arms]
            for i, a in enumerate(arms):
                if not a.can_arrive:
                    continue
                appr = a.approach
                best, best_d = None, STRAIGHT
                for j, b in enumerate(arms):
                    if j == i or b.edge is a.edge and len(arms) > 2 or not b.can_leave:
                        continue
                    d = angle_diff(appr, leaves[j])
                    if d <= best_d:
                        best, best_d = j, d
                if best is None:
                    continue
                ea, eb = a.edge, arms[best].edge
                ca, cb = ea.cls, eb.cls
                flags = (PAVED_APPROACH if ca == C.PAVED else 0) | (POSTED if eb.conf == C.HIGH else 0)
                name = eb.label or ea.label or None
                kind, label = None, ""
                if eb.closed and not ea.closed:
                    kind, label = "closed", "Road closed"
                elif eb.wet and not ea.wet:
                    kind, label = "wet", "Impassable when wet"
                elif ca == C.PAVED and cb in (C.GRAVEL, C.DIRT):
                    kind, label = "pavement_ends", "Pavement ends"
                elif ca not in C.ROUGH and cb in C.ROUGH:
                    kind, label = "minmaint", "Minimum maintenance" if cb == C.MINMAINT else "4WD trail"
                elif eb.seasonal and not ea.seasonal:
                    kind, label = "seasonal", "Seasonal road"
                if kind is None:
                    continue
                records.append(AheadRecord(kind, lon, lat, round(appr, 1), flags, C.CLASSES.index(cb), name))
                points.setdefault(n, (lon, lat, ca, cb, label))
        return records, list(points.values())

    def dead_ends(self, bbox: tuple[float, float, float, float], special: dict[int, SpecialNode],
                  border_m: float = 2500.0) -> tuple[list[AheadRecord], list[tuple[float, float, str, float]]]:
        """Dead-end branches: from each road end walk back to the first junction. Marks the edges `dead`.
        Returns ahead records and map points (lon, lat, name, length m) at the dead ends."""
        w, s, e, n_ = bbox
        dens = self.density(500.0)
        records: list[AheadRecord] = []
        points: list[tuple[float, float, str, float]] = []

        def near_border(c: Coord) -> bool:
            lon, lat = c
            dx = min(lon - w, e - lon) * 111_320 * math.cos(math.radians(lat))
            dy = min(lat - s, n_ - lat) * 110_574
            return min(dx, dy) < border_m

        for end, arms in list(self.arms.items()):
            if len(arms) != 1:
                continue
            c = self.node_coord[end]
            if near_border(c):
                continue
            first = arms[0].edge
            if first.hw in ("motorway", "trunk", "motorway_link", "trunk_link", "primary_link", "secondary_link",
                            "tertiary_link"):
                continue
            chain: list[Edge] = []
            in_chain: set[int] = set()
            node, arm = end, arms[0]
            total = 0.0
            junction = None
            while True:
                chain.append(arm.edge)
                in_chain.add(arm.edge.id)
                total += arm.edge.length
                node = arm.other_node
                nxt = [x for x in self.arms.get(node, ()) if x.edge is not arm.edge]
                if len(nxt) == 1 and len(chain) < 500:
                    arm = nxt[0]
                    if arm.edge.id in in_chain:
                        break  # a loop
                    continue
                if len(nxt) >= 2:
                    junction = node
                break
            if junction is None:
                continue  # an isolated road, or a loop
            if total < 300:
                continue
            if first.hw == "track" and total < 800:
                continue
            if first.hw in ("residential", "living_street") and dens.get(junction, 0) >= 4:
                continue  # town cul-de-sac
            for ch in chain:
                ch.dead = True
            name = first.label or None
            # At the dead end itself.
            entry = arms[0]
            records.append(AheadRecord("dead_end", c[0], c[1], round(entry.approach, 1),
                                       (PAVED_APPROACH if first.cls == C.PAVED else 0)
                                       | (POSTED if end in special and special[end].kind == "noexit" else 0),
                                       int(total), name))
            points.append((c[0], c[1], name or "", total))
            # Where it starts, if it's the straight continuation of another road.
            branch = next(x for x in self.arms[junction] if x.edge is chain[-1])
            out_b = branch.leave
            for x in self.arms[junction]:
                if x.edge is chain[-1] or not x.can_arrive:
                    continue
                if angle_diff(x.approach, out_b) <= STRAIGHT:
                    jl, jt = self.node_coord[junction]
                    records.append(AheadRecord("dead_end_road", jl, jt, round(x.approach, 1),
                                               PAVED_APPROACH if x.edge.cls == C.PAVED else 0, int(total), name))
        return records, points

    def gates(self, special: dict[int, SpecialNode], node_edges: dict[int, Edge]) -> list[AheadRecord]:
        out = []
        for s in special.values():
            if s.kind != "gate":
                continue
            e = node_edges.get(s.id)
            if e is None:
                continue
            i = e.node_ids.index(s.id) if s.id in e.node_ids else 0
            i = min(i, len(e.coords) - 1)
            a = e.coords[max(0, i - 1)]
            b = e.coords[min(len(e.coords) - 1, i + 1)]
            if a == b:
                continue
            what = s.tags.get("barrier", "gate").replace("_", " ")
            access = s.tags.get("access")
            text = what + (f" ({access})" if access else "")
            out.append(AheadRecord("gate", s.lon, s.lat, round(bearing(a, b), 1), BOTH_WAYS | POSTED, 0, text))
        return out


C_ROAD_WORD = {C.PAVED: "paved road", C.GRAVEL: "gravel road", C.DIRT: "dirt road", C.TRAIL: "trail",
               C.MINMAINT: "minimum maintenance road", C.UNKNOWN: "road"}
