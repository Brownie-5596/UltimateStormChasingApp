import csv
import xml.etree.ElementTree as ET

import numpy as np
from PIL import Image

from chasemedia import external, flashes
from chasemedia.flashes import Series, detect, direction_label
from conftest import needs_ffmpeg


def _series(means, cells=None, fps=30.0, layout="flat"):
    means = np.asarray(means, np.float32)
    if cells is None:
        cells = np.repeat(means[:, None, None], 4, axis=1).repeat(8, axis=2)
    return Series(fps, means, np.asarray(cells, np.float32), layout)


def test_detects_sudden_flash_and_ignores_noise():
    rng = np.random.default_rng(1)
    m = 20 + rng.normal(0, 0.5, 300)
    m[100] += 60
    m[101] += 25
    found = detect(_series(m))
    assert [f.peak for f in found] == [100]
    assert found[0].kind == "lightning" and found[0].rank == 1


def test_slow_ramp_is_not_a_flash():
    m = np.full(300, 20.0)
    m[100:200] += np.linspace(0, 60, 100)  # slow brightening (headlights, dawn)
    assert detect(_series(m)) == []


def test_long_bright_event_is_car():
    m = np.full(300, 20.0)
    m[100:200] += 80  # pops on and stays for 3+ s
    found = detect(_series(m))
    assert len(found) == 1 and found[0].kind == "likely car"


def test_multi_stroke_is_one_flash():
    m = np.full(300, 20.0)
    for f in (100, 104, 108):
        m[f] += 50
    found = detect(_series(m))
    assert len(found) == 1


def test_direction_labels():
    assert direction_label(0) == "front"
    assert direction_label(90) == "right"
    assert direction_label(-90) == "left"
    assert direction_label(180) == "back"
    assert direction_label(-150) == "back-left"


@needs_ffmpeg
def test_flat_video_end_to_end(samples, settings, tmp_path):
    path = samples["flat"]
    info, series = flashes.scan_video(path, settings)
    assert len(series.means) == 240
    found = detect(series, "normal", 1.5)
    lightning = [f for f in found if f.kind == "lightning"]
    peaks = sorted(f.peak for f in lightning)
    expected = samples["flat_truth"]["lightning"]
    assert len(peaks) == len(expected)
    for got, want in zip(peaks, expected):
        assert abs(got - want) <= 1
    # The headlights are either not picked up at all or flagged as a car.
    others = [f for f in found if all(abs(f.peak - p) > 1 for p in expected)]
    assert all(f.kind == "likely car" for f in others), others

    out = tmp_path / "out"
    out.mkdir()
    res = flashes.write_outputs(path, info, found, out, settings, keep_cars=False)
    assert res["flashes"] == 3
    rows = list(csv.DictReader(open(out / "flashes.csv", encoding="utf-8-sig")))
    assert {r["kind"] for r in rows} <= {"lightning", "likely car"}
    top = [r for r in rows if r["rank_by_brightness"] == "1"][0]
    assert top["timecode"] == "00:00:01:15"  # frame 45 at 30 fps
    # Stills are full size and actually show the flash.
    still = out / top["still"]
    with Image.open(still) as im:
        assert im.size == (320, 180)
        assert np.asarray(im.convert("L")).mean() > 100
    assert (out / "contact_sheet.jpg").is_file()
    assert "TOP 3 BRIGHTEST" in (out / "flashes.txt").read_text()
    root = ET.parse(res["xml"]).getroot()
    seq_markers = root.findall("./sequence/marker")
    assert len(seq_markers) == 3
    assert sorted(int(m.find("in").text) for m in seq_markers)[0] in (44, 45, 46)


@needs_ffmpeg
def test_360_direction(samples, settings):
    info, series = flashes.scan_video(samples["equirect"], settings)
    assert series.layout == "equirect"
    found = [f for f in detect(series) if f.kind == "lightning"]
    assert len(found) == 1
    assert found[0].direction == "right"
    assert abs(found[0].direction_deg - 90) < 25


@needs_ffmpeg
def test_cli_runs(samples, settings, tmp_path, monkeypatch):
    from chasemedia.__main__ import main

    monkeypatch.setenv("CHASEMEDIA_SETTINGS", str(tmp_path / "none.toml"))
    assert main(["flashes", str(samples["flat"]), "--out", str(tmp_path)]) == 0
    assert (tmp_path / "night_drive_flashes" / "flashes.csv").is_file()


@needs_ffmpeg
def test_raw_insv_two_lens_streams(tmp_path, settings):
    """Raw .insv files can hold one video stream per lens; the flash here is in the second lens."""
    import subprocess

    from conftest import _ffmpeg, encode_video

    rng = np.random.default_rng(5)
    n, s = 90, 128
    lens_a = np.clip(15 + rng.normal(0, 1, (n, s, s, 1)), 0, 255).repeat(3, axis=3).astype(np.uint8)
    lens_b = lens_a.copy()
    lens_b[45] = np.clip(lens_b[45].astype(int) + 150, 0, 255).astype(np.uint8)
    a = encode_video(lens_a, tmp_path / "a.mp4")
    b = encode_video(lens_b, tmp_path / "b.mp4")
    insv = tmp_path / "VID_20250520_230000_00_001.insv"
    subprocess.run([_ffmpeg(), "-v", "error", "-y", "-i", str(a), "-i", str(b), "-map", "0:v", "-map", "1:v",
                    "-c", "copy", "-f", "mp4", str(insv)], check=True)
    info, series = flashes.scan_video(insv, settings)
    assert info.video_streams == 2 and series.layout == "dualfisheye"
    found = [f for f in detect(series) if f.kind == "lightning"]
    assert len(found) == 1 and abs(found[0].peak - 45) <= 1
    assert found[0].direction == "lens on right half of .insv"
    assert external.extract_still(insv, info, found[0].peak, tmp_path / "still.jpg", settings)
    with Image.open(tmp_path / "still.jpg") as im:
        assert im.size == (256, 128)
