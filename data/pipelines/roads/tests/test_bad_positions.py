"""Federal inventories have typos in some coordinates; those rows must not stretch a state's map file."""
from types import SimpleNamespace

from factory import states
from pipelines.roads import bridges, rail


def _ctx(code):
    return SimpleNamespace(state=states.get(code), cache=lambda name: None)


def test_near():
    ks = states.get("KS")
    assert ks.near(-97.3, 37.7)
    assert not ks.near(-123.186, 44.86)


def test_rail_crossing_far_outside_state_is_left_out(monkeypatch):
    rows = [{"crossingid": "good", "latitude": "37.7", "longitude": "-97.3"},
            {"crossingid": "typo", "latitude": "44.86", "longitude": "-123.186"}]
    monkeypatch.setattr(rail.socrata, "rows", lambda *a, **k: iter(rows))
    assert [c["id"] for c in rail.crossings(_ctx("KS"))] == ["good"]


def test_bridge_far_outside_state_is_left_out(monkeypatch):
    feats = [{"properties": {"STRUCTURE_NUMBER_008": n, "LATDD": lat, "LONGDD": lon}}
             for n, lat, lon in (("good", 37.7, -97.3), ("typo", 44.86, -123.186))]
    monkeypatch.setattr(bridges.arcgis, "features", lambda *a, **k: iter(feats))
    assert [b["id"] for b in bridges.fetch(_ctx("KS"))] == ["good"]
