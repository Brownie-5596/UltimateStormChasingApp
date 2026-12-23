import json
from pathlib import Path

import numpy as np
import pytest

from pipelines.hazards import crossings, deer, landcover, lookup, soil
from pipelines.hazards.osm import Extract, Road, Stream
from pipelines.roads.geo import Flat

FLAT = Flat(-97.0, 47.0)
# EPSG:5070 for -100, 47, from PROJ.
PROJ = (-305539.64, 2674121.84)
# The app's tests read the same file, so the two sides can't drift apart.
FIXTURE = Path(__file__).resolve().parents[4] / "Packages/HazardsCore/Tests/HazardsCoreTests/Fixtures/hazards-test-ahead.json"


def road(coords, ford_at=(), **tags):
    return Road(1, {"highway": "unclassified", "surface": "gravel", **tags}, coords, list(ford_at))


NS = [(-97.0, 46.99), (-97.0, 47.01)]
CREEK = Stream("Test Creek", "stream", False, [(-97.01, 47.0), (-96.99, 47.0)])


def test_unbridged_gravel_road_over_a_stream_is_possible():
    out = crossings.build(Extract([road(NS, name="1st Street")], [CREEK]), [], FLAT)
    assert [(c["kind"], c["cls"], c["road"], c["stream"]) for c in out] == [("possible", "gravel", "1st Street", "Test Creek")]
    assert abs(out[0]["lat"] - 47.0) < 1e-6


@pytest.mark.parametrize("tags", [{"bridge": "yes"}, {"tunnel": "culvert"}, {"surface": "asphalt"}, {"highway": "primary", "surface": "gravel"}])
def test_bridges_and_pavement_are_not_crossings(tags):
    assert crossings.build(Extract([road(NS, **tags)], [CREEK]), [], FLAT) == []


def test_a_listed_bridge_nearby_covers_it():
    data = Extract([road(NS)], [CREEK])
    assert crossings.build(data, [(-97.0005, 47.0003)], FLAT) == []
    assert len(crossings.build(data, [(-97.01, 47.0)], FLAT)) == 1


def test_a_mapped_ford_wins_even_on_pavement_or_next_to_a_bridge():
    for r in (road(NS, ford_at=[(-97.0, 47.0)], surface="asphalt"), road(NS, ford="yes")):
        out = crossings.build(Extract([r], [CREEK]), [(-97.0, 47.0)], FLAT)
        assert [c["kind"] for c in out] == ["ford"] and out[0]["stream"] == "Test Creek"


def test_ford_no_is_not_a_ford():
    assert [c["kind"] for c in crossings.build(Extract([road(NS, ford="no")], [CREEK]), [], FLAT)] == ["possible"]


def test_a_wiggly_stream_counts_once():
    s = Stream("", "stream", True, [(-97.0002, 47.0), (-96.9998, 47.00005), (-97.0002, 47.0001)])
    out = crossings.build(Extract([road(NS)], [s]), [], FLAT)
    assert len(out) == 1 and out[0]["dry"] == 1


def test_deer_levels_and_joining():
    assert [deer.level(w, x) for w, x in ((0.2, 0), (0.06, 0), (0, 0.5), (0.01, 0.1), (0.01, 0))] == [2, 1, 0, 1, 0]
    a = deer.Piece([(-97, 47), (-97, 47.007)], "primary", "ND 1", 0.2, 0, 5)
    b = deer.Piece([(-97, 47.007), (-97, 47.014)], "primary", "ND 1", 0.3, 0, 5)
    c = deer.Piece([(-97, 47.014), (-97, 47.02)], "primary", "ND 1", 0.0, 0, 5)
    z = deer.zones([a, b, c], 15, FLAT)
    assert len(z) == 1 and len(z[0].coords) == 2 and z[0].woods == 0.3


def test_which_way_a_crossing_runs_and_the_paved_highways():
    out = crossings.build(Extract([road(NS)], [CREEK]), [], FLAT)
    assert out[0]["bear"] in (0, 179)
    east = Stream("", "stream", False, [(-97.0, 46.99), (-97.0, 47.01)])
    assert crossings.build(Extract([road(CREEK.coords)], [east]), [], FLAT)[0]["bear"] in (89, 90, 91)
    roads = [road(NS, highway="motorway", surface="concrete"), road(NS, highway="primary", surface="asphalt"), road(NS, highway="trunk_link", surface="paved"), road(NS, highway="tertiary"), road(NS, surface="asphalt")]
    assert [f for f, _ in crossings.paved_highways(Extract(roads, []), FLAT)] == [True, False, False], "not gravel ones or small roads"


def test_land_cover_is_read_around_each_point(tmp_path):
    n = landcover.CELLS + 2 * landcover.MARGIN
    a = np.full((n, n), 40, np.uint8)
    a[:, n // 2 - 2:n // 2 + 3] = landcover.TREE     # a shelterbelt at -96.5
    got = landcover.LandCover(tmp_path, read=lambda x, y, cache: a).around(np.array([-96.5, -96.4]), np.array([47.5, 47.5]))
    assert got["woods"][0] > 0.15 and got["woods"][1] == 0


def test_tile_names():
    assert landcover.tile_name(-97.0, 47.9) == "N45W099"
    assert landcover.tile_name(-96.0, 48.0) == "N48W096"


def test_soil_codes_and_projection():
    assert [soil.code(c, d) for c, d in ((10, 1), (20, 8), (30, 3), (50, 7), (-9999, 8))] == ["a", "e", "i", "l", "."]
    x, y = soil.albers(np.array([-96.0, -100.0]), np.array([23.0, 47.0]))
    assert abs(x[0]) < 0.01 and abs(y[0]) < 0.01
    # From PROJ (EPSG:5070).
    assert abs(x[1] - PROJ[0]) < 1 and abs(y[1] - PROJ[1]) < 1


def sample():
    ground = {"west": -98.0, "north": 48.0, "step": 0.5, "cols": 4, "rows": 2, "cells": "aeil.ebh"}
    spots = [{"kind": "ford", "cls": "gravel", "road": "1st Street", "stream": "Test Creek", "dry": 0, "bear": 0, "lat": 47.2, "lon": -97.2},
             {"kind": "possible", "cls": "trail", "road": "", "stream": "", "dry": 1, "bear": 90, "lat": 47.4, "lon": -97.1}]
    lines = [deer.Piece([(-97.2, 47.3), (-97.2, 47.4)], "primary", "ND 1", 0.3), deer.Piece([(-97.2, 47.4), (-97.2, 47.5)], "primary", "ND 1", 0.06)]
    return lookup.encode("ND", "2026-12-23", ground, spots, lines, [(True, [(-97.3, 47.0), (-97.3, 47.5)]), (False, [(-97.5, 47.35), (-96.5, 47.35)])])


def test_lookup_matches_the_apps_fixture():
    assert json.loads(FIXTURE.read_text()) == sample()
