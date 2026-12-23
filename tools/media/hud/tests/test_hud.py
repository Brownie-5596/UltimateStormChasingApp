import subprocess
from datetime import datetime, timedelta, timezone
from fractions import Fraction
from pathlib import Path

import pytest
from PIL import Image

from chasemedia.external import find_tool, probe
from hud.__main__ import Frames, main, standard_rate
from hud.draw import CORNERS, render
from hud.state import Hud, State, Warning, bearing, compass, place_name
from wrapped.export import Chase, Fix, Warned, load

SAMPLE = Path(__file__).resolve().parents[2] / "wrapped" / "sample" / "chase" / "chase-2026-06-09-sample-pingree-supercell.json"
FFMPEG = find_tool("ffmpeg", required=False)
needs_ffmpeg = pytest.mark.skipif(FFMPEG is None or find_tool("ffprobe", required=False) is None, reason="ffmpeg not installed")
T0 = datetime(2026, 6, 1, 20, tzinfo=timezone.utc)


def drive(seconds=1200, skip=(), speed=True, stop_after=None, **more):
    """East along 47 N at 60 mph (26.8 m/s), a fix every 10 seconds."""
    pts, lon = [], -98.0
    for s in range(0, seconds + 1, 10):
        moving = stop_after is None or s <= stop_after
        if not any(a <= s <= b for a, b in skip):
            pts.append(Fix(T0 + timedelta(seconds=s), 47.0, lon, mph=(60.0 if moving else 0.0) if speed else None,
                           course=(90.0 if moving else None) if speed else None))
        lon += 26.82 * 10 / 75900 if moving else 0
    return Chase("t", pts[0].time, pts[-1].time, "America/Chicago", pts, **more)


def at(c, s, **kw):
    return Hud(c, hide_miles=0, **kw).at(T0 + timedelta(seconds=s))


def test_speed_heading_time():
    s = at(drive(), 605)
    assert (s.mph, s.heading, s.time) == (60, 90, "3:10:05 PM CDT")


def test_gpx_without_speed_works_it_out():
    s = at(drive(speed=False), 605)
    assert s.mph == pytest.approx(60, abs=1) and s.heading == pytest.approx(90, abs=1)


def test_stopped_keeps_the_last_heading():
    s = at(drive(stop_after=300), 500)
    assert s.mph == 0 and s.heading == 90


def test_no_gps_shows_nothing_instead_of_old_values():
    s = at(drive(skip=[(300, 700)]), 500)
    assert not s.gps and s.mph is None and s.heading is None and s.place == "" and s.warnings == ()


def test_weather_is_never_from_the_future_or_too_old():
    k = [{"time": T0 + timedelta(seconds=300), "tempF": 78.0, "dewpointF": 70.6, "pressureInHg": 29.3}]
    c = drive(3000, kestrel=k)
    assert at(c, 299).weather == ()
    s = at(c, 725)
    assert s.weather == (("TEMP", "78°F"), ("DEWPOINT", "71°F"), ("PRESSURE", "29.30 inHg")) and s.weather_age == "Measured 7 min ago"
    assert at(c, 300 + 1801).weather == ()


def test_only_warnings_the_truck_is_in():
    box = [([(46.9, -98.1), (46.9, -97.9), (47.1, -97.9), (47.1, -98.1)], [])]
    away = [([(45, -98.1), (45, -97.9), (45.1, -97.9), (45.1, -98.1)], [])]
    end = T0 + timedelta(minutes=9)
    c = drive(warnings=[Warned("a", "Tornado Warning", T0, end, None, box, detection="OBSERVED"), Warned("b", "Tornado Warning", T0, end, None, away)])
    assert at(c, 120).warnings == (Warning("Tornado Warning", "3:09 PM", "Observed"),)
    assert at(c, 541).warnings == ()  # ended


def test_place_names():
    assert place_name(47.1638, -98.9086) == "Pingree, ND"
    assert place_name(47.1938, -98.9086) == "2 mi N of Pingree, ND"
    assert compass(bearing(47, -98, 47.1, -98)) == "N" and compass(359) == "N"


def test_town_hidden_near_the_start():
    c = drive()
    assert Hud(c).at(T0).place == "" and Hud(c, hide_miles=0).at(T0).place


def test_frame_rates():
    assert standard_rate(Fraction(2997, 100)) == Fraction(30000, 1001)
    assert standard_rate(Fraction(5996, 100)) == Fraction(60000, 1001)
    assert standard_rate(Fraction(30)) == 30 and standard_rate(Fraction(15)) == 15


@pytest.mark.parametrize("size", [(1920, 1080), (1080, 1920), (3840, 2160), (640, 360)])
@pytest.mark.parametrize("corner", CORNERS)
def test_picture_is_transparent_outside_its_corner(size, corner):
    s = State("6:41:01 PM CDT", "Tue Jun 9, 2026", True, 104, 251, "12 mi WNW of Bowman-Haley Something, ND",
              (Warning("Severe Thunderstorm Warning", "10:45 PM", "Radar confirmed"),) * 3, (("TEMP", "101°F"), ("DEWPOINT", "71°F"), ("PRESSURE", "29.27 inHg")),
              "Measured 8 min ago")
    im = render(s, size, corner, sample=True)
    x1, y1, x2, y2 = im.getchannel("A").getbbox()
    k = min(size) / 1080
    assert x1 >= 40 * k and y1 >= 40 * k and x2 <= size[0] - 40 * k and y2 <= size[1] - 40 * k
    assert (x1 < size[0] / 2 - 1) if "left" in corner else (x2 > size[0] / 2)


def test_same_second_is_drawn_once():
    f = Frames(Hud(drive()), T0, Fraction(30), (640, 360), "bottom-left", False)
    assert sum(f.image(n)[1] for n in range(90)) == 3


@needs_ffmpeg
def test_overlay_matches_the_clip(tmp_path):
    clip = tmp_path / "clip.mp4"
    subprocess.run([FFMPEG, "-v", "error", "-f", "lavfi", "-i", "color=gray:s=640x360:r=30000/1001:d=2.5", "-c:v", "libx264", "-pix_fmt", "yuv420p",
                    "-metadata", "creation_time=2026-06-09T23:50:57Z", str(clip)], check=True)
    assert main([str(SAMPLE), str(clip), "--settings", str(tmp_path / "none.toml"), "--threads", "1"]) == 0
    out = tmp_path / "clip_hud.mov"
    a, b = probe(clip, None), probe(out, None)
    assert (b.width, b.height, b.fps_fraction) == (640, 360, Fraction(30000, 1001)) and b.duration == pytest.approx(a.duration, abs=0.04)
    still = tmp_path / "f.png"
    subprocess.run([FFMPEG, "-v", "error", "-ss", "2", "-i", str(out), "-frames:v", "1", "-pix_fmt", "rgba", str(still)], check=True)
    with Image.open(still) as im:
        assert im.getpixel((630, 10))[3] == 0
        panel = im.getpixel((30, 250))
    assert panel[3] == pytest.approx(178, abs=4) and max(panel[:3]) < 40
    assert not list(tmp_path.glob("*.part.mov"))


def test_png_sequence_without_a_clip(tmp_path):
    assert main([str(SAMPLE), "--start", "2026-06-09 18:50:57", "--duration", "0.5", "--fps", "10", "--size", "640x360", "--png",
                 "--out", str(tmp_path), "--settings", str(tmp_path / "none.toml")]) == 0
    assert len(list(tmp_path.glob("*_hud_png/hud_*.png"))) == 5


def test_clip_from_another_day(tmp_path, capsys):
    assert main([str(SAMPLE), "--start", "2026-06-11 18:50:57", "--duration", "1", "--out", str(tmp_path), "--settings", str(tmp_path / "none.toml")]) == 1
    assert "nothing to show" in capsys.readouterr().out


def test_sample_export_is_labelled():
    assert load([SAMPLE]).sample
