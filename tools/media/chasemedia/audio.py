"""Audio events: thunder, hail on the truck, and loud moments.

How it works:
1. ffmpeg pulls the sound out as mono, 16,000 samples a second.
2. Every 50 ms we measure the overall loudness, the low rumble (20-160 Hz), and count sharp "hits"
   (very short clicks or bangs, 15 dB above the background of that second).
3. Each is compared with the background of the previous 30 seconds, so steady engine, rain or wind
   noise doesn't count.
   - Hail: at least 2.5 hits a second for at least 2 seconds (settings).
   - Thunder: low rumble at least 10 dB above the background for at least 0.7 s, with most of the
     sound in the low end. Strong wind gusts can look like thunder; the list says "thunder (or wind)"
     when the rumble lasts very long.
   - Loud: anything else at least 12 dB louder than the background.
"""

from __future__ import annotations

import argparse
from dataclasses import dataclass
from pathlib import Path

import numpy as np

from . import external
from .common import AUDIO_EXTS, VIDEO_EXTS, Progress, expand_inputs, ext_patterns, open_folder, output_dir, pick_files, say
from .markers import Marker, write_csv, write_premiere_xml
from .timecode import seconds_to_timecode, readable

RATE = 16000
HOP = 800  # 50 ms
SUB = 32  # 2 ms, for hits
HOP_S = HOP / RATE


@dataclass
class AudioFeatures:
    rms_db: np.ndarray
    low_db: np.ndarray
    low_share: np.ndarray
    hits: np.ndarray  # sharp hits starting in each 50 ms frame


@dataclass
class AudioEvent:
    kind: str
    start: float
    end: float
    peak: float
    above_db: float
    hits_per_second: float = 0.0
    number: int = 0


def _db(x: np.ndarray) -> np.ndarray:
    return 10.0 * np.log10(np.maximum(x, 1e-12))


def features(chunks, duration: float = 0.0) -> AudioFeatures:
    """Compute per-50 ms features from a stream of mono float chunks."""
    rms, low, share, hits = [], [], [], []
    carry = np.zeros(0, np.float32)
    window = np.hanning(HOP).astype(np.float32)
    freqs = np.fft.rfftfreq(HOP, 1.0 / RATE)
    low_band = (freqs >= 20) & (freqs <= 160)
    prog = Progress("Listening", duration)
    done = 0.0
    last_hit = -1_000_000
    sub_index = 0
    for chunk in chunks:
        data = np.concatenate([carry, chunk])
        n = len(data) // HOP
        carry = data[n * HOP :]
        if n == 0:
            continue
        frames = data[: n * HOP].reshape(n, HOP)
        power = (frames ** 2).mean(axis=1)
        spec = np.abs(np.fft.rfft(frames * window, axis=1)) ** 2
        total = spec[:, 1:].sum(axis=1) + 1e-12
        low_e = spec[:, low_band].sum(axis=1)
        rms.append(_db(power))
        low.append(_db(low_e / HOP))
        share.append(low_e / total)

        # Sharp hits: high-passed signal (first difference), 2 ms energy envelope.
        hp = np.diff(data[: n * HOP], prepend=data[0])
        env = (hp.reshape(-1, SUB) ** 2).mean(axis=1)
        per_sec = RATE // SUB
        floor = np.empty_like(env)
        for i in range(0, len(env), per_sec):
            seg = env[i : i + per_sec]
            floor[i : i + per_sec] = np.median(seg) if len(seg) else 0
        loud = env > np.maximum(floor, 1e-9) * 10 ** (15 / 10)
        peaks = loud & (env >= np.roll(env, 1)) & (env >= np.roll(env, -1))
        counts = np.zeros(n, np.int32)
        min_gap = int(0.010 * RATE / SUB)
        for idx in np.flatnonzero(peaks):
            g = sub_index + int(idx)
            if g - last_hit >= min_gap:
                counts[int(idx) * SUB // HOP] += 1
                last_hit = g
        sub_index += len(env)
        hits.append(counts)
        done += n * HOP_S
        prog.update(done)
    prog.done()
    cat = lambda xs, dt: np.concatenate(xs).astype(dt) if xs else np.zeros(0, dt)  # noqa: E731
    return AudioFeatures(cat(rms, np.float32), cat(low, np.float32), cat(share, np.float32), cat(hits, np.int32))


def _baseline(x: np.ndarray, seconds: float = 30.0, pct: float = 30.0) -> np.ndarray:
    """Background level: a low percentile of the previous ``seconds``, per one-second block."""
    per = int(round(1 / HOP_S))
    nb = int(np.ceil(len(x) / per))
    if nb == 0:
        return np.zeros(0, np.float32)
    blocks = np.array([np.percentile(x[i * per : (i + 1) * per], pct) for i in range(nb)], np.float32)
    span = int(seconds)
    base = np.empty(nb, np.float32)
    for b in range(nb):
        lo = max(0, b - span)
        prev = blocks[lo:b]
        if len(prev) < 5:  # start of the file: use the first stretch instead
            prev = blocks[: max(5, min(nb, span))]
        base[b] = np.percentile(prev, 50)
    return np.repeat(base, per)[: len(x)]


def _runs(mask: np.ndarray, max_gap: int, min_len: int) -> list[tuple[int, int]]:
    idx = np.flatnonzero(mask)
    if len(idx) == 0:
        return []
    out = []
    a = b = int(idx[0])
    for i in idx[1:]:
        i = int(i)
        if i - b <= max_gap:
            b = i
        else:
            out.append((a, b))
            a = b = i
    out.append((a, b))
    return [(a, b) for a, b in out if b - a + 1 >= min_len]


def detect(f: AudioFeatures, settings: dict) -> list[AudioEvent]:
    cfg = settings["audio"]
    n = len(f.rms_db)
    if n == 0:
        return []
    per = int(round(1 / HOP_S))
    events: list[AudioEvent] = []
    taken = np.zeros(n, bool)

    # Hail: hits per second over a sliding one-second window.
    rate = np.convolve(f.hits.astype(np.float32), np.ones(per, np.float32), mode="same")
    for a, b in _runs(rate >= cfg["hail_hits_per_second"], per, int(cfg["hail_min_seconds"] / HOP_S)):
        peak = a + int(np.argmax(rate[a : b + 1]))
        events.append(AudioEvent("hail", a * HOP_S, (b + 1) * HOP_S, peak * HOP_S, 0.0, round(float(rate[a : b + 1].mean()), 1)))
        taken[a : b + 1] = True

    low_up = f.low_db - _baseline(f.low_db)
    thunder = (low_up >= cfg["thunder_db"]) & (f.low_share >= 0.4) & ~taken
    for a, b in _runs(thunder, int(1.5 / HOP_S), int(0.7 / HOP_S)):
        peak = a + int(np.argmax(low_up[a : b + 1]))
        dur = (b - a + 1) * HOP_S
        kind = "thunder" if dur <= 25 else "thunder (or wind)"
        events.append(AudioEvent(kind, a * HOP_S, (b + 1) * HOP_S, peak * HOP_S, round(float(low_up[peak]), 1)))
        taken[max(0, a - per) : b + 1 + per] = True

    loud_up = f.rms_db - _baseline(f.rms_db)
    for a, b in _runs((loud_up >= cfg["loud_db"]) & ~taken, int(0.5 / HOP_S), max(1, int(0.2 / HOP_S))):
        peak = a + int(np.argmax(loud_up[a : b + 1]))
        events.append(AudioEvent("loud", a * HOP_S, (b + 1) * HOP_S, peak * HOP_S, round(float(loud_up[peak]), 1)))

    events.sort(key=lambda e: e.start)
    for i, e in enumerate(events, 1):
        e.number = i
    return events


def write_outputs(path: Path, info: external.MediaInfo, events: list[AudioEvent], out_dir: Path) -> dict:
    fps = info.fps or 30.0
    rows = [{
        "number": e.number,
        "type": e.kind,
        "start_seconds": round(e.start, 2),
        "end_seconds": round(e.end, 2),
        "start": readable(e.start),
        "timecode": seconds_to_timecode(e.start, fps),
        "lasted_seconds": round(e.end - e.start, 2),
        "peak_seconds": round(e.peak, 2),
        "db_above_background": e.above_db if e.kind != "hail" else "",
        "hail_hits_per_second": e.hits_per_second if e.kind == "hail" else "",
    } for e in events]
    write_csv(out_dir / "audio_events.csv", rows)
    xml = None
    if info.video_streams:
        markers = [
            Marker(e.start, f"{e.kind.capitalize()} {e.number}",
                   f"{e.hits_per_second} hits/s" if e.kind == "hail" else f"{e.above_db} dB above background",
                   duration=e.end - e.start)
            for e in events
        ]
        xml = write_premiere_xml(out_dir / f"{path.stem}_audio_markers.xml", info, markers, f"{path.stem} audio")
    counts = {k: sum(1 for e in events if e.kind.startswith(k)) for k in ("thunder", "hail", "loud")}
    lines = [
        f"Audio events in {path.name}",
        f"Thunder: {counts['thunder']}   Hail: {counts['hail']}   Loud moments: {counts['loud']}",
        "",
    ]
    for e in events:
        extra = f"{e.hits_per_second} hits/s" if e.kind == "hail" else f"+{e.above_db} dB"
        lines.append(f"  {e.number:<4} {seconds_to_timecode(e.start, fps)}  ({readable(e.start)})  {e.kind:<18} {e.end - e.start:5.1f} s  {extra}")
    lines.append("")
    lines.append(f"Premiere: File > Import > {xml.name}." if xml else "Audio-only file: use the times above.")
    (out_dir / "audio_events.txt").write_text("\n".join(lines) + "\n", encoding="utf-8")
    return {**counts, "xml": xml}


def add_arguments(p: argparse.ArgumentParser) -> None:
    p.add_argument("inputs", nargs="*", help="video or audio files, or folders")


def main(args: argparse.Namespace, settings: dict) -> int:
    exts = VIDEO_EXTS | AUDIO_EXTS
    inputs = list(args.inputs)
    if not inputs and args.pick:
        inputs = pick_files("Choose videos or recordings", ext_patterns("Video and audio", exts))
    files = expand_inputs(inputs, exts)
    if not files:
        say("No files given. Drag videos or recordings onto 'Find Audio Events.bat'.")
        return 1
    last = None
    for path in files:
        say(f"\n{path}")
        try:
            info = external.probe(path, settings)
            if not info.has_audio:
                say("  Skipped: no sound in this file")
                continue
            feats = features(external.read_audio(path, RATE, settings), info.duration)
        except Exception as e:
            say(f"  Skipped: {e}")
            continue
        events = detect(feats, settings)
        out_dir = output_dir(path, "audio", args.out)
        res = write_outputs(path, info, events, out_dir)
        say(f"  thunder {res['thunder']}, hail {res['hail']}, loud {res['loud']}. Results: {out_dir}")
        last = out_dir
    if args.open and last:
        open_folder(last)
    return 0
