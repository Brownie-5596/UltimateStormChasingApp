import csv
import xml.etree.ElementTree as ET

import numpy as np

from chasemedia import audio, external
from conftest import needs_ffmpeg


def _events(path, settings):
    feats = audio.features(external.read_audio(path, audio.RATE, settings))
    return audio.detect(feats, settings)


def _overlaps(e, lo, hi):
    return e.start < hi and e.end > lo


@needs_ffmpeg
def test_thunder_hail_loud(samples, settings):
    ev = _events(samples["wav"], settings)
    truth = samples["audio_truth"]
    kinds = {e.kind for e in ev}
    assert any(e.kind.startswith("thunder") and _overlaps(e, *truth["thunder"]) for e in ev), ev
    assert any(e.kind == "hail" and _overlaps(e, *truth["hail"]) for e in ev), ev
    assert any(e.kind == "loud" and abs(e.start - truth["loud"]) < 1 for e in ev), ev
    # Nothing in the quiet parts.
    quiet = [e for e in ev if e.end < 9 or 15 < e.start < 21 or 28 < e.start < 32.5 or e.start > 35]
    assert quiet == [], quiet
    assert kinds


@needs_ffmpeg
def test_audio_from_video_writes_markers(samples, settings, tmp_path):
    path = samples["audio_video"]
    info = external.probe(path, settings)
    ev = _events(path, settings)
    res = audio.write_outputs(path, info, ev, tmp_path)
    assert res["xml"] is not None
    root = ET.parse(res["xml"]).getroot()
    names = [m.findtext("name") for m in root.findall("./sequence/marker")]
    assert any(n.startswith("Hail") for n in names)
    rows = list(csv.DictReader(open(tmp_path / "audio_events.csv", encoding="utf-8-sig")))
    assert len(rows) == len(ev)


def test_steady_noise_has_no_events(settings):
    rng = np.random.default_rng(3)
    x = rng.normal(0, 0.05, audio.RATE * 30).astype(np.float32)
    feats = audio.features([x[i : i + audio.RATE * 5] for i in range(0, len(x), audio.RATE * 5)])
    assert audio.detect(feats, settings) == []
