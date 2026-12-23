"""Closures, reopenings, votes, repeats, edits, restarts and a lot of other posts in random order: a closure younger than its
age limit is always there and always closed. The same runs, as the engine sends them, are saved for the app's own test
(EngineFeedTests.swift testClosuresNeverVanish): UPDATE_ENGINE_OUTPUT=1 writes them again.
"""
import json
import os
import random
from datetime import timedelta

import pytest

from conftest import FIXTURES, FakeNtfy, make_config
from stormengine.engine import Engine
from stormengine.models import Item, is_closure, is_open
from stormengine.registry import SourceRegistry
from stormengine.store import closures_first
from stormengine.util import iso, parse_iso
from test_engine_output import clock  # noqa: F401  (the fixture)

OUT = FIXTURES / "engine_output" / "closures.json"
SAVED = 8       # runs kept for the app
RUNS = int(os.environ.get("CLOSURE_RUNS", 25))
CFG = """
home: {places: ["Grand Forks, ND"]}
publish: {max_items: 25}
sources:
  - {kind: bluesky, name: Test, accounts: [x.example], area: {states: [ND]}}
"""
ROADS = ["I-29", "Interstate 29", "Highway 29", "I-94", "US 2", "Highway 2", "ND 200"]
TOWNS = ["Fargo", "Hillsboro", "Grand Forks", "Jamestown", "Devils Lake", "Mayville"]
CLOSED = ["{r} is closed at {t} due to blizzard conditions.", "{r} closed from {t} to {u}, zero visibility", "{r} shut down at {t}, big pileup",
          "No travel advised on {r} from {t} to {u} tonight", "{r} reopened at {t}, then closed again", "{r} is open again at {t}? Nope. Still shut.",
          "{r} blocked by semis at {t}", "{r} closed at {t}, worst since January 5, 2022 (file photo)", "Road closed at {t}, drifts",
          "Crews working to get {r} back open near {t}", "{r} reopened at {t} for plows only"]
OPEN = ["{r} has reopened from {t} to {u}.", "{r} is open again at {t}", "The closure on {r} at {t} has been lifted", "Road has reopened at {t}"]
OTHER = ["Trees down near {t}", "Heavy snow at {t} tonight, 8 inches so far", "Power outage in {t}, crews on the way", "People trapped in a car near {t}",
         "Basketball at {t} is moved to Friday", "Photo of the sunset in {t}", "Whiteout near {t} on {r}"]


async def run(seed: int, tmp_path, clock) -> dict:  # noqa: F811
    rnd = random.Random(seed)
    start = parse_iso("2026-12-20T12:00:00Z")
    clock["t"] = start

    async def engine():
        e = Engine(make_config(CFG, {"NTFY_PING_TOPIC": "p", "NTFY_FEED_TOPIC": ""}), data_dir=tmp_path / str(seed))
        e.trust.registry = SourceRegistry()
        await e.start()
        for t in e.tasks:
            t.cancel()
        e.ntfy = e.pinger.ntfy = e.publisher.ntfy = FakeNtfy()
        return e

    eng = await engine()
    said: dict[str, str] = {}      # post → its words, as last written
    false: set[str] = set()

    def words(kind):
        t, u = rnd.sample(TOWNS, 2)
        return rnd.choice(kind).format(r=rnd.choice(ROADS), t=t, u=u)

    def expected() -> list[Item]:
        since = clock["t"] - timedelta(hours=24)
        return [i for i in made if i.posted_at >= since]

    made: list[Item] = []          # every closure that went in
    try:
        for step in range(70):
            clock["t"] += timedelta(minutes=rnd.choice([0, 1, 5, 20, 45, 90]))
            what = rnd.random()
            if what < 0.08 and eng.store.items:
                i = rnd.choice(list(eng.store.items.values()))
                answer = rnd.choice(["false", "false", "true", ""])
                eng.vote(i.id, answer)
                (false.add if answer == "false" else false.discard)(i.id)
                continue
            if what < 0.13:
                eng.store.prune(), eng.trust.prune(), eng.store.save()
                continue
            if what < 0.16:
                eng.store.save()
                await eng.stop()
                eng = await engine()
                continue
            batch = []
            for n in range(rnd.choice([1, 1, 2, 6])):
                now = clock["t"]
                late = timedelta(minutes=rnd.choice([0, 0, 2, 30, 200]))
                kind = rnd.choices([CLOSED, OPEN, OTHER], [3, 2, 4])[0]
                text = rnd.choice(list(said.values())) if said and rnd.random() < 0.25 else words(kind)      # a repeat
                key = f"x:{step}-{n}"
                if said and rnd.random() < 0.12:                                                                # an edit
                    key, late = rnd.choice(list(said)), timedelta(0)
                said[key] = text
                who = rnd.choice(["dot", "guy", "tv", "a", "b", "c"])
                it = Item(id=key, source=who, source_kind="x", source_id="test", author=f"@{who}", text=text, posted_at=now - late,
                          fetched_at=now, url=f"https://x.com/{who}/status/{step}{n}", time_unknown=rnd.random() < 0.05,
                          trust=rnd.choice(["official", "known", "unconfirmed"]))
                if rnd.random() < 0.3:
                    it.media, it.has_photo = [{"id": f"x:pic{rnd.randrange(3)}"}], True
                if rnd.random() < 0.1:
                    it.origin = {"key": "x:dot", "kind": "quotes", "postedAt": iso(now - timedelta(hours=30))}
                batch.append(it)
            fresh = [b for b in batch if not eng.store.seen(b.id)]
            made += [i for i in await eng.ingest(eng.sources[0], batch) if is_closure(i)]
            for b in {b.id: b for b in reversed(fresh)}.values():      # what the test calls a closure is read as one
                if any(b.text == t.format(r=r, t=a, u=c) for t in CLOSED for r in ROADS for a in TOWNS for c in TOWNS):
                    assert is_closure(b), (seed, b.text, b.road)
            have = {i.id: i for i in eng.store.recent()}
            for i in expected():
                assert i.id in have and is_closure(have[i.id]) and not have[i.id].old, (seed, step, i.text, i.id in have, have.get(i.id))
            roads: dict[str, set] = {}
            for i in have.values():
                if i.road:
                    roads.setdefault(i.cluster_id, set()).add(i.road.get("routeKey"))
            assert all(len(k) == 1 for k in roads.values()), (seed, step, "two roads in one group")
            page = closures_first(eng.store.recent(), 10)
            assert {i.id for i in expected()} <= {i.id for i in page}
            for n, o in enumerate(page):
                assert not (is_open(o) and any(is_closure(c) and not c.old and c.road.get("routeKey") == o.road.get("routeKey") for c in page[n:])), seed
        eng.store.prune()
        have = {i.id: i for i in eng.store.recent()}
        assert all(i.id in have for i in expected())
        return {"now": iso(clock["t"]), "items": [i.to_feed() for i in have.values()], "closures": sorted(i.id for i in expected()),
                "false": sorted(k for k in false if k in have)}
    finally:
        await eng.stop()


@pytest.mark.parametrize("seed", range(RUNS))
async def test_a_live_closure_is_always_shown(seed, tmp_path, clock):  # noqa: F811
    out = await run(seed, tmp_path, clock)
    if os.environ.get("UPDATE_ENGINE_OUTPUT") and seed < SAVED:
        runs = json.loads(OUT.read_text(encoding="utf-8")) if seed and OUT.exists() else []
        OUT.write_text(json.dumps([*runs, out], ensure_ascii=False, separators=(",", ":"), sort_keys=True) + "\n", encoding="utf-8")
