import json
from datetime import datetime

from conftest import FakeNtfy
from stormengine.pings import NtfyBudget, Pinger, in_quiet_hours
from stormengine.position import parse_position_message
from stormengine.publish import NTFY_LIMIT, Publisher, pack
from stormengine.store import Store

PING_CFG = {"enabled": True, "quiet_hours": {"start": "", "end": "", "let_through_priority": 5}, "daily_limit": 3,
            "types": {"lightning": {"on": False}, "local-urgent": {"on": True}, "module": {"on": True}}}


def test_quiet_hours_across_midnight():
    assert in_quiet_hours(datetime(2026, 6, 1, 23, 30), "23:00", "07:00")
    assert in_quiet_hours(datetime(2026, 6, 1, 3, 0), "23:00", "07:00")
    assert not in_quiet_hours(datetime(2026, 6, 1, 12, 0), "23:00", "07:00")
    assert not in_quiet_hours(datetime(2026, 6, 1, 12, 0), "", "")


async def test_pinger_rules(tmp_path):
    store = Store(tmp_path)
    ntfy = FakeNtfy()
    p = Pinger(PING_CFG, ntfy, store, NtfyBudget(store, 220, 40), "pings-topic")
    assert (await p.send("local-urgent", "Trapped", "text", priority=5, key="a")).sent
    assert not (await p.send("local-urgent", "Trapped", "text", priority=5, key="a")).sent  # once per event
    r = await p.send("lightning", "Lightning", "x")
    assert not r.sent and "turned off" in r.reason
    assert (await p.send("first-storm", "Tower going up", "x")).sent  # unknown type → "module" settings
    assert (await p.send("module", "Third", "x")).sent
    r = await p.send("module", "Fourth", "x")
    assert not r.sent and "limit" in r.reason
    assert (await p.send("module", "Life safety", "x", priority=5)).sent  # priority 5 ignores the daily limit
    assert ntfy.sent[0]["topic"] == "pings-topic" and ntfy.sent[0]["priority"] == 5
    assert [x["title"] for x in store.state["pings"] if x["sent"]][0] == "Trapped"


async def test_quiet_hours_hold_pings(tmp_path):
    store = Store(tmp_path)
    ntfy = FakeNtfy()
    cfg = dict(PING_CFG, quiet_hours={"start": "00:00", "end": "23:59", "let_through_priority": 5})
    p = Pinger(cfg, ntfy, store, NtfyBudget(store, 220, 40), "t")
    r = await p.send("module", "Not urgent", "x", priority=3)
    assert not r.sent and r.reason == "quiet hours"
    assert (await p.send("module", "Urgent", "x", priority=5)).sent


def test_budget_keeps_a_reserve_for_pings(tmp_path):
    store = Store(tmp_path)
    b = NtfyBudget(store, daily_budget=10, reserve_for_pings=4)
    for _ in range(6):
        assert b.can_send(for_ping=False)
        b.used()
    assert not b.can_send(for_ping=False) and b.can_send(for_ping=True)
    b.server_remaining = 0
    assert not b.can_send(for_ping=True)


def test_pack_fits_ntfy_messages():
    items = [{"id": f"x:{i}", "text": "word " * 150, "postedAt": f"2026-12-11T20:{i:02d}:00Z"} for i in range(20)]
    items.append({"id": "huge", "text": "y" * 9000, "postedAt": "2026-12-11T20:59:00Z"})
    msgs = pack("local-reports", items)
    assert len(msgs) > 1
    seen = []
    for m in msgs:
        assert len(m.encode("utf-8")) <= NTFY_LIMIT
        env = json.loads(m)
        assert env["format"] == "ultimate-chase-feed" and env["version"] == 1 and env["feed"] == "local-reports"
        assert env["generated"].endswith("Z")
        seen += [i["id"] for i in env["items"]]
    assert sorted(seen) == sorted(i["id"] for i in items)
    huge = next(i for m in msgs for i in json.loads(m)["items"] if i["id"] == "huge")
    assert huge["text"].endswith("…")


async def test_publisher_flushes_and_respects_budget(tmp_path):
    store = Store(tmp_path)
    ntfy = FakeNtfy()
    budget = NtfyBudget(store, daily_budget=5, reserve_for_pings=4)
    pub = Publisher({"ntfy_feed": True, "min_seconds_between_ntfy": 60}, tmp_path, ntfy, budget, "feed-topic")
    pub.queue("local-reports", [{"id": "a", "text": "hi"}], urgent=True)
    assert await pub.flush() == 1
    pub.queue("local-reports", [{"id": "b", "text": "hi"}], urgent=True)
    assert await pub.flush() == 0 and pub.pending  # only the reserve is left: waits
    pub.write_feed("local-reports", [{"id": "a"}])
    env = json.loads((tmp_path / "feeds" / "local-reports.json").read_text())
    assert env["items"] == [{"id": "a"}] and env["feed"] == "local-reports"


def test_position_messages():
    p = parse_position_message('{"lat": 41.2627, "lon": -96.0535, "chasing": true}')
    assert (p.lat, p.lon, p.chasing) == (41.26, -96.05, True)
    p = parse_position_message("47.91,-97.63")
    assert (p.lat, p.lon) == (47.91, -97.63)
    assert parse_position_message("hello") is None
    assert parse_position_message('{"lat": 200, "lon": 0}') is None
