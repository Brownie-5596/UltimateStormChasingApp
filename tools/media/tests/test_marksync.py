import csv
import json
import subprocess
import xml.etree.ElementTree as ET
from datetime import datetime, timezone

from chasemedia import marksync
from chasemedia.chase import parse_time, read_export
from conftest import _ffmpeg, needs_ffmpeg


def _clip(path, meta, seconds=3, timecode=None):
    args = [_ffmpeg(), "-v", "error", "-y", "-f", "lavfi", "-i", "color=gray:s=64x64:r=30", "-t", str(seconds),
            "-c:v", "libx264", "-pix_fmt", "yuv420p"]
    for k, v in meta.items():
        args += ["-metadata", f"{k}={v}"]
    if timecode:
        args += ["-timecode", timecode]
    if path.suffix.lower() == ".mov":
        args += ["-movflags", "use_metadata_tags"]
    subprocess.run(args + [str(path)], check=True)
    return path


def _marks(path):
    path.write_text(json.dumps({"marks": [
        {"time": "2025-05-20T23:00:01.5Z", "lat": 41.26, "lon": -96.01, "heading": 270, "label": "tornado", "note": "rope out"},
        {"time": "2025-05-20T18:00:09-05:00", "lat": 41.27, "lon": -96.02, "label": "lightning"},
        {"time": "2025-05-20T23:00:10.5Z", "label": "hail"},
        {"time": "2025-05-20T23:30:00Z", "label": "structure"},
    ]}), encoding="utf-8")
    return path


@needs_ffmpeg
def test_marks_land_in_the_right_clips(tmp_path, settings):
    iphone = _clip(tmp_path / "IMG_0001.MOV", {
        "com.apple.quicktime.creationdate": "2025-05-20T18:00:00-0500",
        "com.apple.quicktime.model": "iPhone 16 Pro",
        "creation_time": "2025-05-20T23:00:00Z",
    }, timecode="18:00:00:00")
    # Insta360 clip; its clock is 2 s fast, so the real start is 23:00:08Z.
    insta = _clip(tmp_path / "VID_20250520_230010_00_001.mp4", {"creation_time": "2025-05-20T23:00:10Z"})
    settings["cameras"]["insta360"]["offset_seconds"] = -2.0
    marks_file = _marks(tmp_path / "marks.json")

    export = read_export(marks_file, settings["timezone"])
    clips = marksync.build_clips([iphone, insta], settings, {}, {})
    assert [c.camera for c in clips] == ["iphone", "insta360"]
    assert clips[1].start == datetime(2025, 5, 20, 23, 0, 8, tzinfo=timezone.utc)

    out = tmp_path / "out"
    res = marksync.run(export.marks, clips, out, settings)
    assert res == {"matched": 3, "no_footage": 1, "xml_files": 2}
    rows = list(csv.DictReader(open(out / "marks_synced.csv", encoding="utf-8-sig")))
    by_mark = {r["mark"]: r for r in rows}
    assert by_mark["1"]["clip"] == "IMG_0001.MOV"
    assert by_mark["1"]["timecode"] == "00:00:01:15"
    assert by_mark["1"]["camera_timecode"] == "18:00:01:15"
    assert by_mark["2"]["clip"].startswith("VID_") and float(by_mark["2"]["seconds_into_clip"]) == 1.0
    assert float(by_mark["3"]["seconds_into_clip"]) == 2.5
    assert by_mark["4"]["clip"] == "(no footage)"
    xml = out / "premiere" / "IMG_0001_marks.xml"
    names = [m.findtext("name") for m in ET.parse(xml).getroot().findall("./sequence/marker")]
    assert names == ["Mark 1: tornado"]


@needs_ffmpeg
def test_local_clock_camera_and_override(tmp_path, settings):
    # A camera that writes local wall-clock time into creation_time.
    clip = _clip(tmp_path / "C0001.MP4", {"creation_time": "2025-05-20T18:00:00Z"})
    settings["cameras"]["sony"] = {"match": ["C0001"], "offset_seconds": 0.0, "clock": "local", "timezone": ""}
    clips = marksync.build_clips([clip], settings, {}, {})
    assert clips[0].start == parse_time("2025-05-20T23:00:00Z")
    # Start time set by hand wins.
    clips = marksync.build_clips([clip], settings, {"c0001.mp4": parse_time("2025-05-20T23:05:00Z")}, {})
    assert clips[0].start == parse_time("2025-05-20T23:05:00Z")


def test_clock_offset_helper(capsys, settings):
    from argparse import Namespace

    marksync.offset_main(Namespace(camera_time="2025-05-20 18:22:41", true_time="2025-05-20 18:22:11"), settings)
    assert "offset_seconds = -30" in capsys.readouterr().out
