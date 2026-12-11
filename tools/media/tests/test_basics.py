import xml.etree.ElementTree as ET
from pathlib import Path

from chasemedia import timecode
from chasemedia.external import MediaInfo
from chasemedia.markers import Marker, path_to_url, premiere_xml
from chasemedia.settings import load_settings


def test_timecodes():
    assert timecode.nominal_timebase(29.97002997) == (30, True)
    assert timecode.nominal_timebase(59.94) == (60, True)
    assert timecode.nominal_timebase(30) == (30, False)
    assert timecode.nominal_timebase(23.976) == (24, True)
    assert timecode.frame_to_timecode(45, 30) == "00:00:01:15"
    assert timecode.seconds_to_timecode(3725.5, 30) == "01:02:05:15"
    assert timecode.add_timecode("18:00:00:00", 45, 30) == "18:00:01:15"
    assert timecode.add_timecode("23:59:59:29", 1, 30) == "00:00:00:00"
    assert timecode.readable(75.25) == "1:15.2"


def test_premiere_xml_structure():
    info = MediaInfo(path=Path("C:/Users/me/Chase Videos/clip 1.mp4"), duration=10.0, width=3840, height=2160,
                     fps=29.97002997, has_audio=True, audio_rate=48000, audio_channels=2, video_streams=1)
    xml = premiere_xml(info, [Marker(1.5, "Flash 1 (top 1)", "a & b"), Marker(4.0, "Hail", duration=2.0)], "clip flashes")
    root = ET.fromstring(xml.split("\n", 2)[2])  # skip the XML declaration and DOCTYPE
    assert root.tag == "xmeml" and root.get("version") == "4"
    seq = root.find("sequence")
    assert seq.findtext("rate/timebase") == "30" and seq.findtext("rate/ntsc") == "TRUE"
    markers = seq.findall("marker")
    assert [m.findtext("in") for m in markers] == ["44", "119"]
    assert [m.findtext("out") for m in markers] == ["-1", "179"]
    assert markers[0].findtext("comment") == "a & b"
    clip = seq.find("media/video/track/clipitem")
    assert clip.find("file").findtext("pathurl").startswith("file://localhost/")
    assert "%20" in clip.find("file").findtext("pathurl")
    assert len(clip.findall("marker")) == 2
    assert seq.find("media/audio/track/clipitem/file").get("id") == "file-1"


def test_path_url():
    url = path_to_url(Path("/home/me/a b.mp4"))
    # On Windows this gets a drive letter: file://localhost/C%3A/home/me/a%20b.mp4
    assert url.startswith("file://localhost/") and url.endswith("/home/me/a%20b.mp4")


def test_settings_lenient(tmp_path):
    p = tmp_path / "settings.toml"
    p.write_text('timezone = "America/Denver"\nunknown = 1\n[flashes]\nmax_stills = "lots"\nsensitivity = "high"\n'
                 '[cameras.gopro]\nmatch = ["GoPro"]\noffset_seconds = 5\n')
    s = load_settings(p, quiet=True)
    assert s["timezone"] == "America/Denver"
    assert s["flashes"]["max_stills"] == 40  # wrong type -> default
    assert s["flashes"]["sensitivity"] == "high"
    assert list(s["cameras"]) == ["gopro"] and s["cameras"]["gopro"]["offset_seconds"] == 5.0
    assert s["cameras"]["gopro"]["clock"] == "utc"


def test_settings_bad_file(tmp_path):
    p = tmp_path / "settings.toml"
    p.write_text("this is = = not toml")
    s = load_settings(p, quiet=True)
    assert s["timezone"] == "America/Chicago"


def test_example_settings_match_defaults():
    from chasemedia.settings import DEFAULTS, TOOLS_DIR

    s = load_settings(TOOLS_DIR / "settings.example.toml", quiet=True)
    for section in ("flashes", "sprites", "audio", "geotag", "casekit", "programs"):
        assert s[section] == DEFAULTS[section], section
    assert s["cameras"] == load_settings(Path("/nonexistent"), quiet=True)["cameras"]
