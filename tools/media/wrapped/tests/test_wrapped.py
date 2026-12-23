"""Tests against the sample exports, which the app's own export code wrote (see sample/make_sample)."""

import json
import shutil
from datetime import datetime, timedelta, timezone
from pathlib import Path

import pytest
from PIL import Image

from chasemedia.external import find_tool, probe
from wrapped import caption, slides, storm
from wrapped.__main__ import main, place_videos, split_inputs
from wrapped.export import Chase, Fix, Report, Season, compute_inside, load, miles_between
from wrapped.maps import Hidden, Map, Tiles, places

SAMPLE = Path(__file__).resolve().parent.parent / "sample"
CHASE = SAMPLE / "chase" / "chase-2026-06-09-sample-pingree-supercell.json"
WINTER = next((SAMPLE / "winter").glob("*.json"))
SEASON = SAMPLE / "season" / "chase-season-2026.json"
STORM = SAMPLE / "sample_storm_data.json"
needs_ffmpeg = pytest.mark.skipif(find_tool("ffmpeg", required=False) is None, reason="ffmpeg not installed")


@pytest.fixture(scope="module")
def chase() -> Chase:
    return load([CHASE])


@pytest.fixture
def none_toml(tmp_path, monkeypatch):
    monkeypatch.setenv("LOCALAPPDATA", str(tmp_path / "cache"))  # no map tiles saved by an earlier run
    return ["--settings", str(tmp_path / "none.toml"), "--offline"]


def utc(*a):
    return datetime(*a, tzinfo=timezone.utc)


def test_reads_the_apps_export(chase):
    raw = json.loads(CHASE.read_text(encoding="utf-8"))
    log = raw["extras"]["chaselog"]
    assert len(chase.points) == len(raw["track"]) == 3788
    assert len(chase.marks) == len(raw["marks"]) == 7
    assert chase.miles == pytest.approx(log["summary"]["miles"])
    assert chase.sample and chase.tz == "America/Chicago" and chase.tornadoes == 1


def test_whole_export_folder_counts_things_once():
    got = load([CHASE.parent])
    assert len(got.points) == 3788 and len(got.marks) == 7


def test_time_inside_warnings_matches_the_app(chase):
    app = {w["key"]: w for w in json.loads(CHASE.read_text(encoding="utf-8"))["extras"]["chaselog"]["summary"]["warningsInside"]}
    ours = {w.key: w for w in compute_inside(chase.points, chase.warnings)}
    given = {w.key: w for w in chase.inside}
    assert ours.keys() == app.keys() == given.keys()
    for k in ours:
        assert ours[k].seconds == pytest.approx(given[k].seconds, abs=1)
        assert ours[k].detection == given[k].detection


def test_overlapping_warnings_count_once(chase):
    assert 0 < chase.warned_seconds < sum(i.seconds for i in chase.inside)


def test_gpx_only(tmp_path, chase):
    gpx = CHASE.with_suffix(".gpx")
    assert load([gpx]).has_log  # the full export next to it is used when it's there
    got = load([Path(shutil.copy(gpx, tmp_path))])
    i = next(i for i, p in enumerate(chase.points) if (p.mph or 0) > 40)
    assert got.points[i].mph == pytest.approx(chase.points[i].mph, abs=0.1) and got.points[i].course == pytest.approx(chase.points[i].course, abs=0.1)
    assert len(got.points) == 3788 and got.miles == pytest.approx(296, abs=3)
    assert not got.inside


def test_season():
    s = load([SEASON])
    assert isinstance(s, Season) and s.year == 2026 and len(s.chases) == 4
    assert s.totals["miles"] == pytest.approx(sum(c.miles for c in s.chases))


def test_not_an_export(tmp_path):
    bad = tmp_path / "x.json"
    bad.write_text("{}")
    with pytest.raises(SystemExit):
        load([bad])


def test_motion_line():
    (p,) = storm.parse_motion("TIME...MOT...LOC 2359Z 245DEG 24KT 4708 9914 \n", utc(2026, 6, 10, 0, 1), "k")
    assert p.time == utc(2026, 6, 9, 23, 59)  # just before midnight UTC
    assert (p.lat, p.lon, p.toward) == (47.08, -99.14, 65) and p.mph == pytest.approx(27.6, abs=0.1)
    (west,) = storm.parse_motion("TIME...MOT...LOC 0001Z 245DEG 24KT 4708 0072\n", utc(2026, 6, 10, 0, 1))
    assert west.lon == pytest.approx(-100.72)
    assert storm.parse_motion("TIME...MOT...LOC 0001Z 245DEG 24KT 4708 9914 4720 9920\n", utc(2026, 6, 10)) == []


def _straight(seconds=600):
    t0 = utc(2026, 6, 1, 20)
    pts = [Fix(t0 + timedelta(seconds=10 * i), 47.0, -98.0 + 0.001 * i) for i in range(seconds // 10 + 1)]
    return Chase("t", pts[0].time, pts[-1].time, "America/Chicago", pts)


def test_closest_approach_is_at_the_same_moment():
    c = _straight()
    # The tornado crosses the road where the truck was at the start, but only at the very end.
    s = storm.Survey("EF1", [(47.2, -98.0), (47.0, -98.0)], c.start, c.end)
    a = storm.closest_tornado(c, [s], [])
    truck = c.points[-1]
    assert a.surveyed and a.miles == pytest.approx(miles_between(truck.lat, truck.lon, 47.0, -98.0), abs=0.1)


def test_closest_approach_from_a_report_and_none():
    c = _straight()
    a = storm.closest_tornado(c, [], [Report(c.start, 47.1, -98.0, "tornado", "tornado")])
    assert not a.surveyed and a.miles == pytest.approx(6.9, abs=0.1)
    assert storm.closest_tornado(c, [], [Report(c.end + timedelta(hours=2), 47, -98, "tornado", "")]) is None


def test_download_asks_with_a_rough_area_and_finds_positions_for_gpx_only():
    urls = []
    c = _straight()
    ring = [[-98.5, 46.5], [-97.5, 46.5], [-97.5, 47.5], [-98.5, 47.5], [-98.5, 46.5]]
    warn = {"wfo": "FGF", "phenomena": "TO", "significance": "W", "eventid": 7, "ps": "Tornado Warning",
            "polygon_begin": "2026-06-01T19:50:00Z", "polygon_end": "2026-06-01T20:30:00Z"}

    class Fake:
        def text(self, url):
            urls.append(url)
            if "sbw" in url:
                return json.dumps({"features": [{"geometry": {"type": "Polygon", "coordinates": [ring]}, "properties": warn}]})
            if "vtec_event" in url:
                return json.dumps({"report": {"valid": "2026-06-01T19:50:00Z", "text": "TIME...MOT...LOC 1950Z 245DEG 24KT 4708 9814\n"}, "svs": []})
            return json.dumps({"features": []})

    d = storm.download(c, Fake())
    assert len(d.warnings) == 1 and len(d.storm) == 1 and d.survey_checked
    w, s, e, n = storm.rough_box(c.path_points)
    assert all(v * 2 == int(v * 2) for v in (w, s, e, n))
    assert not any("47.0000" in u or "-97.94" in u for u in urls)


def test_home_is_never_on_the_map():
    route = [(47.0 + 0.001 * i, -98.013) for i in range(500)]
    h = Hidden([route], 5)
    shown = [p for piece in h.split(route) for p in piece]
    assert shown and min(miles_between(*p, *route[0]) for p in shown) >= 5
    assert min(miles_between(*p, *route[-1]) for p in shown) >= 5
    assert route[0] not in h.spots
    assert Hidden([route], 0).split(route) == [route]


def test_slides_and_caption(chase):
    opt = slides.Options(tiles=Tiles("plain", True), sample=True)
    f = slides.gather(chase, storm.from_file(STORM), opt)
    made = slides.build(f, opt, [])
    assert [s.kind for s in made] == ["cover", "route", "storm", "stats", "timeline"]
    assert all(s.image.size == (1080, 1350) and s.alt for s in made)
    titles = [e.title for e in f.events]
    assert "First echo" in titles and "EF2 tornado begins" in titles
    text = caption.for_chase(f, ["my tag", "a", "b", "c", "d", "e"])
    assert text.startswith("SAMPLE DATA") and len(text) <= 2200 and text.count("#") == 5
    stats = {s.label: s.value + s.unit for s in slides.chase_stats(f)}
    assert stats["inside warnings"] == "2 h1 min" and stats["largest hail I logged"] == "1.75in"


def test_twenty_slides_at_most(chase, tmp_path):
    from wrapped.photos import find

    for i in range(25):
        Image.new("RGB", (60, 80), (i * 9, 90, 90)).save(tmp_path / f"p{i:02d}.jpg")
    opt = slides.Options(tiles=Tiles("plain", True))
    made = slides.build(slides.gather(chase, storm.StormData(), opt), opt, find([tmp_path], chase.tz))
    assert len(made) == 20


def test_notes_stay_private_unless_asked(chase):
    note = next(m.note for m in chase.marks if m.note)
    quiet, loud = (slides.gather(chase, storm.StormData(), slides.Options(notes=n)) for n in (False, True))
    assert not any(note in e.title + e.detail for e in quiet.events)
    assert any(note in e.title + e.detail for e in loud.events)


@pytest.mark.parametrize("source,count", [(WINTER, 4), (SEASON, 5)])
def test_command_line(source, count, tmp_path, none_toml):
    assert main([str(source), "--out", str(tmp_path), *none_toml]) == 0
    (folder,) = tmp_path.glob("*_wrapped")
    listing = json.loads((folder / "slides.json").read_text(encoding="utf-8"))
    assert len(listing["slides"]) == count == len(list(folder.glob("*.jpg"))) and listing["sample"]
    assert "USGS" not in (folder / "caption.txt").read_text(encoding="utf-8")


def test_dragged_videos(tmp_path, monkeypatch):
    v = [tmp_path / "a.mp4", tmp_path / "b.mov"]
    for p in v:
        p.touch()
    exports, photos, videos = split_inputs([str(CHASE), str(SAMPLE / "photos"), *map(str, v)])
    assert exports == [CHASE] and photos == [SAMPLE / "photos"] and videos == v

    class Args:
        intro = outro = None

    place_videos(videos, Args)
    assert (Args.intro, Args.outro) == tuple(map(str, v))
    monkeypatch.setattr("builtins.input", lambda _: "E")
    one = Args()
    one.outro = None
    place_videos(v[:1], one)
    assert one.outro == str(v[0])


@needs_ffmpeg
def test_video(tmp_path, monkeypatch):
    from wrapped import video

    monkeypatch.setattr(video, "lengths", lambda s: [0.6] * len(s))
    monkeypatch.setattr(video, "FADE", 0.2)
    made = [slides.Slide(k, Image.new("RGB", video.SIZE, c), "") for k, c in (("cover", "red"), ("photo", "blue"))]
    out = video.make(made, tmp_path / "v.mp4", tmp_path, threads=1)
    info = probe(out, None)
    assert (info.width, info.height) == (1080, 1920) and info.duration == pytest.approx(1.0, abs=0.1)


def test_places_and_offline_map():
    assert len(places()) > 10000
    m = Map((200, 250), [(47, -98), (47.2, -98.3)], tiles=Tiles("imagery", True, lambda u: None))
    m.towns()
    assert m.finish().size == (200, 250)


def test_bat_files_have_windows_line_ends():
    for f in SAMPLE.parent.parent.glob("*/Make*.bat"):
        data = f.read_bytes()
        assert data.count(b"\n") == data.count(b"\r\n") > 5
