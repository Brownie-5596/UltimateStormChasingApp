"""The real source lists (engine/sources) and the example settings."""
from pathlib import Path

from stormengine.config import parse_config_text
from stormengine.models import Item
from stormengine.registry import SourceRegistry
from stormengine.store import Store
from stormengine.trust import Trust
from stormengine.util import utcnow

ENGINE = Path(__file__).resolve().parent.parent


def test_lists_load_and_say_where_each_link_was_confirmed(gaz):
    reg = SourceRegistry.load(gaz)
    assert reg.warnings == []
    assert all(e.verified and e.confirmed.startswith("https://") or e.confirmed.startswith("http://") for e in reg.entries)
    keys = [e.key for e in reg.entries if e.key]
    assert len(keys) == len(set((k, e.state) for k, e in zip(keys, [e for e in reg.entries if e.key])))


def test_every_nd_and_ne_county_has_a_source_or_is_listed_as_none_found(gaz):
    import yaml
    own = {"sheriff", "emergency", "police", "fire", "county", "city"}
    for st, n in (("ND", 53), ("NE", 93)):
        data = yaml.safe_load((ENGINE / "sources" / f"{st}.yaml").read_text(encoding="utf-8"))
        have = {c for e in data["sources"] if e["type"] in own for c in e.get("counties", [])}
        none = set(data["no_source_found"])
        names = {c.name for l in gaz.counties.values() for c in l if c.state == st}
        assert len(names) == n and have | none == names and not have & none, (have | none) ^ names


def test_agencies_are_official_and_media_known(gaz):
    reg = SourceRegistry.load(gaz)
    by = {(e.name, e.platform): e for e in reg.entries}
    assert by["Sarpy County Sheriff", "facebook"].trust == "official"
    assert by["Omaha Scanner", "x"].trust == "known" and by["KETV", "x"].trust == "known"
    assert reg.find("x:nwsgrandforks").name == "NWS Grand Forks"


def test_example_settings_are_clean_and_new_pings_are_off():
    data, warnings = parse_config_text((ENGINE / "config.example.yaml").read_text(encoding="utf-8"))
    assert warnings == []
    types = data["pings"]["types"]
    assert not any(types[t]["on"] for t in ("trusted-urgent", "trusted-damage", "road-closed"))
    assert data["web"]["host"] == "127.0.0.1"
    assert any(s["kind"] == "trusted" for s in data["sources"])


def test_weather_service_text_from_older_settings_is_labelled(gaz, tmp_path):
    trust = Trust(SourceRegistry([]), Store(tmp_path))
    def label(cfg, **kw):
        it = Item(id="a", source="s", source_kind=kw.get("kind", "rss"), source_id="i", text="Hail", posted_at=utcnow(),
                  fetched_at=utcnow(), author=kw.get("author"))
        trust.label(it, cfg)
        return it.trust
    assert label({"url": "https://weather.im/iembot-rss/wfo/oaxchat.xml"}) == "official"
    assert label({}, kind="bluesky", author="oax.nws-bot.us") == "known"
    assert label({}, kind="bluesky", author="someone.bsky.social") == "unconfirmed"
