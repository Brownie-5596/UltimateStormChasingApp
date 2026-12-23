import json
import re
import shutil
import struct
import subprocess

import pytest

from factory import manifest as mf
from factory import pmtiles, states, tiles
from factory.pipeline import GeoJSONLines, line, point


def write_header(path, compression=2, tile_type=1, minz=5, maxz=14, bounds=(-104.05, 45.93, -96.55, 49.0)):
    b = bytearray(127)
    b[:7] = b"PMTiles"
    b[7] = 3
    struct.pack_into("<Q", b, 72, 42)
    b[98], b[99], b[100], b[101] = compression, tile_type, minz, maxz
    struct.pack_into("<iiii", b, 102, *(int(v * 10_000_000) for v in bounds))
    path.write_bytes(bytes(b) + b"\0" * 100)


def test_pmtiles_header(tmp_path):
    p = tmp_path / "x.pmtiles"
    write_header(p)
    h = pmtiles.read_header(p)
    assert h.tile_compression == "gzip" and h.tile_type == "mvt" and h.maplibre_can_read
    assert (h.min_zoom, h.max_zoom) == (5, 14)
    assert h.bounds[0] == pytest.approx(-104.05)
    write_header(p, compression=3)
    assert not pmtiles.read_header(p).maplibre_can_read
    p.write_bytes(b"nope" * 50)
    with pytest.raises(ValueError):
        pmtiles.read_header(p)


def test_manifest_merge_keeps_other_states(tmp_path):
    f = tmp_path / "roads-nd.pmtiles"
    f.write_bytes(b"x" * 10)
    nd = mf.entry_for(f, "nd", title="North Dakota roads", minzoom=5, maxzoom=14, bounds=[-104.05, 45.93, -96.55, 49.0],
                      version="2026-12-12")
    old = {"format": "ultimate-chase-layers", "version": 1, "package": "roads", "files": [
        {"name": "roads-ne.pmtiles", "region": "NE", "bytes": 5, "sha256": "a" * 64},
        {"name": "roads-nd.pmtiles", "region": "ND", "bytes": 1, "sha256": "b" * 64}]}
    m = mf.merge(old, "roads", "Roads", [nd], data_version="2026-12-12")
    assert [x["name"] for x in m["files"]] == ["roads-nd.pmtiles", "roads-ne.pmtiles"]
    assert m["files"][0]["sha256"] == nd.sha256 and m["files"][0]["states"] == ["ND"]
    assert mf.validate(m) == []
    # A manifest for another package is not merged.
    assert len(mf.merge({**old, "package": "hazards"}, "roads", "Roads", [nd], data_version="x")["files"]) == 1


def test_manifest_validate_catches_bad_names():
    m = {"format": "ultimate-chase-layers", "version": 1, "files": [
        {"name": "roads-nd.bin", "region": "ND", "bytes": 1, "sha256": "a" * 64},
        {"name": "../x.pmtiles", "region": "", "bytes": 0, "sha256": "short"}]}
    problems = mf.validate(m)
    assert any("roads-nd.bin" in p for p in problems)
    assert len(problems) >= 4


def test_manifest_matches_app_format(tmp_path):
    """The keys the app's LayerManifest / LayerFileEntry decode (Packages/MapCore/.../LayerDownloads.swift)."""
    f = tmp_path / "roads-ne-ahead.json"
    f.write_text("{}")
    e = mf.entry_for(f, "NE", title="Nebraska driving alerts", kind="json", version="v")
    m = mf.merge(None, "roads", "Roads", [e], data_version="v")
    assert set(m) >= {"format", "version", "package", "title", "built", "dataVersion", "files"}
    assert m["built"].endswith("Z")
    entry = m["files"][0]
    assert set(entry) <= {"name", "region", "states", "title", "bytes", "sha256", "kind", "minzoom", "maxzoom",
                          "bounds", "version", "layers", "notes"}


def test_states():
    assert states.get("nd").fips == "38"
    assert states.get("NE").geofabrik_url.endswith("nebraska-latest.osm.pbf")
    assert set(states.STATES) == {"ND", "SD", "NE", "MN", "IA", "KS"}
    with pytest.raises(SystemExit):
        states.get("TX")


def test_geojson_lines(tmp_path):
    p = tmp_path / "a.geojsonl"
    with GeoJSONLines(p) as w:
        w.add(point(-97.1, 47.9), {"a": 1, "b": None, "c": ""}, minzoom=11)
        w.add(line([(-97, 47), (-96, 48)]), {"x": "y"}, fid=7)
    rows = [json.loads(l) for l in p.read_text().splitlines()]
    assert rows[0]["properties"] == {"a": 1, "_minz": 11} and "tippecanoe" not in rows[0]
    assert rows[1]["id"] == 7 and rows[1]["geometry"]["type"] == "LineString"


@pytest.mark.skipif(not (shutil.which("tippecanoe") and shutil.which("tippecanoe-decode")), reason="needs tippecanoe")
def test_every_feature_stays_in_its_tile(tmp_path):
    """tippecanoe 2.49 kept one feature per tile when features had their own "minzoom"."""
    src = tmp_path / "a.geojsonl"
    with GeoJSONLines(src) as w:
        for i in range(50):
            w.add(point(-97.03 + i * 0.0002, 47.92), {"n": i}, minzoom=12 if i < 30 else 14)
    out = tmp_path / "a.pmtiles"
    tiles.build(out, [tiles.TileLayer("a", src)], tiles.TileOptions(min_zoom=11, max_zoom=14, extra=["--drop-rate=1"]))

    def seen(z):
        text = subprocess.run(["tippecanoe-decode", f"-Z{z}", f"-z{z}", str(out)], capture_output=True, text=True, check=True).stdout
        return {int(n) for n in re.findall(r'"n": (\d+)', text)}
    assert [len(seen(z)) for z in (11, 12, 13, 14)] == [0, 30, 30, 50]
