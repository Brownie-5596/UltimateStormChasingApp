"""Lightning flash finder.

How it works, in short:
1. ffmpeg decodes the video at a small size (256 pixels wide) in grey.
2. For every frame we keep the average brightness of the whole frame and of a grid of cells
   (4 rows x 8 columns, or 4 x 16 for 360 video so each column is a 22.5 degree slice).
3. A flash is a *sudden* jump: a frame much brighter than the darkest of the few frames just
   before it. Headlights fade in over many frames, so they make small sudden jumps.
4. Jumps above the noise level (how much the brightness normally wobbles in this video) are
   grouped into events. Each event gets a peak frame, a brightness, a duration, where in the frame
   it was, and (for 360 video) which direction.
5. Events that stay bright too long, or that only light up a small patch low in the frame, are
   marked "likely car" and left out of the top 10 and the Premiere markers.
"""

from __future__ import annotations

import argparse
import math
from dataclasses import dataclass, field
from pathlib import Path

import numpy as np

from . import external
from .common import (
    VIDEO_EXTS, Progress, expand_inputs, ext_patterns, open_folder, output_dir, pick_files, say,
)
from .contact import contact_sheet
from .markers import Marker, write_csv, write_premiere_xml
from .timecode import add_timecode, frame_to_timecode, readable

SENSITIVITY = {
    # name: (noise multiplier, minimum jump in brightness levels 0-255)
    "low": (10.0, 8.0),
    "normal": (6.0, 4.0),
    "high": (4.0, 2.0),
}

ANALYSIS_WIDTH = 256


@dataclass
class Series:
    """Per-frame brightness measurements for one video."""

    fps: float
    means: np.ndarray  # (N,)
    cells: np.ndarray  # (N, rows, cols)
    layout: str = "flat"  # flat, equirect, dualfisheye


@dataclass
class Flash:
    start: int
    end: int
    peak: int
    brightness: float
    duration: float
    spread: float
    low_share: float
    kind: str = "lightning"
    reason: str = ""
    direction_deg: float | None = None
    direction: str = ""
    rank: int | None = None
    number: int = 0
    still: str = ""
    extra: dict = field(default_factory=dict)

    def time(self, fps: float) -> float:
        return self.peak / fps


def grid_shape(layout: str) -> tuple[int, int]:
    return (4, 16) if layout in ("equirect", "dualfisheye") else (4, 8)


def cell_means(frame: np.ndarray, rows: int, cols: int) -> np.ndarray:
    h, w = frame.shape[:2]
    ch, cw = h // rows, w // cols
    f = frame[: ch * rows, : cw * cols].astype(np.float32)
    return f.reshape(rows, ch, cols, cw).mean(axis=(1, 3))


def measure(frames, fps: float, layout: str, total_frames: int = 0, label: str = "Scanning") -> Series:
    rows, cols = grid_shape(layout)
    means: list[float] = []
    cells: list[np.ndarray] = []
    prog = Progress(label, total_frames)
    for i, frame in enumerate(frames):
        c = cell_means(frame, rows, cols)
        cells.append(c)
        means.append(float(frame.mean()))
        if i % 50 == 0:
            prog.update(i)
    prog.done()
    if not cells:
        return Series(fps, np.zeros(0, np.float32), np.zeros((0, rows, cols), np.float32), layout)
    return Series(fps, np.asarray(means, np.float32), np.stack(cells).astype(np.float32), layout)


def _sudden_jump(x: np.ndarray, k: int) -> np.ndarray:
    """x[t] - min(x[t-1] ... x[t-k]), along the first axis. 0 for the first frame."""
    out = np.zeros_like(x)
    if len(x) < 2:
        return out
    prev_min = np.full_like(x, np.inf)
    for s in range(1, k + 1):
        if s >= len(x):
            break
        prev_min[s:] = np.minimum(prev_min[s:], x[:-s])
    valid = np.isfinite(prev_min)
    out[valid] = x[valid] - prev_min[valid]
    return out


def _robust_sigma(x: np.ndarray) -> float:
    if len(x) == 0:
        return 0.0
    med = float(np.median(x))
    return 1.4826 * float(np.median(np.abs(x - med)))


def direction_label(yaw: float) -> str:
    names = ["front", "front-right", "right", "back-right", "back", "back-left", "left", "front-left"]
    return names[int(((yaw + 22.5) % 360) // 45)]


def _direction(jump: np.ndarray, layout: str) -> tuple[float | None, str]:
    """Direction of the brightest part of a 360 frame from the cell jumps (rows x cols)."""
    if layout == "flat":
        return None, ""
    rows, cols = jump.shape
    col = np.clip(jump[: max(1, rows - 1)], 0, None).sum(axis=0)  # skip the bottom row (ground, truck)
    if col.sum() <= 0:
        return None, ""
    if layout == "dualfisheye":
        half = cols // 2
        left, right = col[:half].sum(), col[half:].sum()
        return None, "lens on left half of .insv" if left >= right else "lens on right half of .insv"
    best = int(np.argmax(col))
    idx = [(best + d) % cols for d in (-2, -1, 0, 1, 2)]
    angles = np.array([(i + 0.5) / cols * 2 * math.pi - math.pi for i in idx])
    weights = col[idx]
    yaw = math.degrees(math.atan2((weights * np.sin(angles)).sum(), (weights * np.cos(angles)).sum()))
    yaw = round(yaw, 1)
    return yaw, direction_label(yaw)


def detect(
    series: Series,
    sensitivity: str = "normal",
    max_flash_seconds: float = 1.5,
    noise_k: float | None = None,
    min_jump: float | None = None,
) -> list[Flash]:
    """Find flashes in a brightness series. Pure numpy, no video needed."""
    fps = series.fps or 30.0
    n = len(series.means)
    if n < 3:
        return []
    k_default, jump_default = SENSITIVITY.get(sensitivity, SENSITIVITY["normal"])
    noise_k = k_default if noise_k is None else noise_k
    min_jump = jump_default if min_jump is None else min_jump

    rows, cols = series.cells.shape[1:]
    k = max(2, round(0.1 * fps))
    j_mean = _sudden_jump(series.means, k)
    j_cells = _sudden_jump(series.cells.reshape(n, -1), k).max(axis=1)
    # A flash that lights the whole sky raises the frame average; one that lights a patch of sky
    # raises a few cells a lot. Cell jumps are divided by 4 to put both on a similar scale.
    score = np.maximum(j_mean, j_cells / 4.0)
    sigma = _robust_sigma(score)
    threshold = max(min_jump, float(np.median(score)) + noise_k * sigma)
    hits = np.flatnonzero(score > threshold)
    if len(hits) == 0:
        return []

    # Group hits closer than 0.35 s into one event (lightning often has several strokes).
    gap = max(1, round(0.35 * fps))
    groups: list[tuple[int, int]] = []
    s = e = int(hits[0])
    for h in hits[1:]:
        h = int(h)
        if h - e <= gap:
            e = h
        else:
            groups.append((s, e))
            s = e = h
    groups.append((s, e))

    base_win = max(3, round(1.0 * fps))
    flashes: list[Flash] = []
    for s, e in groups:
        pre_lo = max(0, s - base_win)
        pre_hi = max(1, s)
        pre_mean = float(np.median(series.means[pre_lo:pre_hi])) if s > 0 else float(series.means[0])
        pre_cells = np.median(series.cells[pre_lo:pre_hi], axis=0) if s > 0 else series.cells[0]
        seg = slice(s, e + 1)
        mean_up = series.means[seg] - pre_mean
        cell_up = (series.cells[seg] - pre_cells).reshape(e - s + 1, -1).max(axis=1)
        strength = np.maximum(mean_up, cell_up / 4.0)
        peak = s + int(np.argmax(strength))
        brightness = float(strength.max())

        # How long it stays lit: frames after the start still clearly above the pre-flash level.
        lit_level = max(threshold / 2.0, 0.3 * brightness)
        limit = min(n, s + round((max_flash_seconds + 2.0) * fps))
        after_mean = series.means[s:limit] - pre_mean
        after_cells = (series.cells[s:limit] - pre_cells).reshape(limit - s, -1).max(axis=1) / 4.0
        lit = np.maximum(after_mean, after_cells) > lit_level
        last = s
        dark_run = 0
        for i, v in enumerate(lit):
            if v:
                last = s + i
                dark_run = 0
            else:
                dark_run += 1
                if dark_run > gap:
                    break
        duration = (last - s + 1) / fps

        jump = series.cells[peak] - pre_cells
        pos = np.clip(jump, 0, None)
        total = float(pos.sum())
        low_share = float(pos[rows // 2 :].sum() / total) if total > 0 else 0.0
        spread = float((pos > 0.25 * pos.max()).mean()) if total > 0 else 0.0

        kind, reason = "lightning", ""
        if duration > max_flash_seconds:
            kind, reason = "likely car", f"stayed bright {duration:.1f} s"
        elif low_share > 0.75 and spread < 0.35:
            kind, reason = "likely car", "small bright patch low in the frame"
        yaw, label = _direction(jump, series.layout)
        flashes.append(
            Flash(
                start=s, end=e, peak=peak, brightness=round(brightness, 1), duration=round(duration, 2),
                spread=round(spread, 2), low_share=round(low_share, 2), kind=kind, reason=reason,
                direction_deg=yaw, direction=label,
            )
        )
    for i, f in enumerate(flashes, 1):
        f.number = i
    ranked = sorted((f for f in flashes if f.kind == "lightning"), key=lambda f: -f.brightness)
    for r, f in enumerate(ranked, 1):
        f.rank = r
    return flashes


def layout_for(info: external.MediaInfo, mode: str = "auto") -> str:
    if mode == "flat":
        return "flat"
    if info.is_insv:
        return "dualfisheye"
    if mode == "360" or (mode == "auto" and (info.spherical or info.is_equirect)):
        return "equirect"
    return "flat"


def scan_video(path: Path, settings: dict, mode: str = "auto") -> tuple[external.MediaInfo, Series]:
    info = external.probe(path, settings)
    if not info.video_streams:
        raise RuntimeError(f"{path.name} has no video")
    layout = layout_for(info, mode)
    w, h = external.analysis_size(info, ANALYSIS_WIDTH)
    if info.is_insv and info.video_streams >= 2:
        h = max(2, (w // 2) // 2 * 2)  # two square lenses side by side
    total = int(info.duration * (info.fps or 30))
    frames = external.read_frames(path, info, w, h, "gray", settings)
    series = measure(frames, info.fps or 30.0, layout, total, f"Scanning {path.name}")
    return info, series


def _still_name(prefix: str, number: int, tc: str) -> str:
    return f"{prefix}_{number:03d}_{tc.replace(':', '-')}.jpg"


def write_outputs(
    path: Path, info: external.MediaInfo, flashes: list[Flash], out_dir: Path, settings: dict, keep_cars: bool
) -> dict:
    cfg = settings["flashes"]
    fps = info.fps or 30.0
    lightning = [f for f in flashes if f.kind == "lightning"]
    cars = [f for f in flashes if f.kind != "lightning"]
    ranked = sorted(lightning, key=lambda f: f.rank or 0)

    stills_dir = out_dir / "stills"
    stills_dir.mkdir(exist_ok=True)
    for f in ranked[: int(cfg["max_stills"])]:
        tc = frame_to_timecode(f.peak, fps)
        name = _still_name("flash", f.number, tc)
        if external.extract_still(path, info, f.peak, stills_dir / name, settings):
            f.still = f"stills/{name}"

    rows = []
    for f in flashes:
        tc = frame_to_timecode(f.peak, fps)
        rows.append({
            "number": f.number,
            "rank_by_brightness": f.rank or "",
            "time_seconds": round(f.peak / fps, 3),
            "time": readable(f.peak / fps),
            "timecode": tc,
            "camera_timecode": add_timecode(info.timecode, f.peak, fps) or "",
            "frame": f.peak,
            "kind": f.kind,
            "why_not_lightning": f.reason,
            "brightness": f.brightness,
            "lasted_seconds": f.duration,
            "spread": f.spread,
            "share_low_in_frame": f.low_share,
            "direction_degrees": "" if f.direction_deg is None else f.direction_deg,
            "direction": f.direction,
            "still": f.still,
        })
    write_csv(out_dir / "flashes.csv", rows)

    top_n = int(cfg["contact_sheet_count"])
    sheet_items = [
        (out_dir / f.still, f"#{f.rank}  {frame_to_timecode(f.peak, fps)}  {f.direction}".strip())
        for f in ranked[:top_n] if f.still
    ]
    sheet = contact_sheet(sheet_items, out_dir / "contact_sheet.jpg", f"{path.name}: brightest flashes")

    marker_flashes = flashes if keep_cars else lightning
    markers = []
    for f in marker_flashes:
        top = f" (top {f.rank})" if f.rank and f.rank <= 10 else ""
        name = f"Flash {f.number}{top}" if f.kind == "lightning" else f"Car? {f.number}"
        comment = f"brightness {f.brightness}, lasted {f.duration} s"
        if f.direction:
            comment += f", {f.direction}"
            if f.direction_deg is not None:
                comment += f" ({f.direction_deg:+.0f} deg)"
        markers.append(Marker(f.peak / fps, name, comment))
    xml = write_premiere_xml(out_dir / f"{path.stem}_flash_markers.xml", info, markers, f"{path.stem} flashes")

    lines = [
        f"Lightning flashes in {path.name}",
        f"Length {readable(info.duration)}, {fps:.3f} fps, {info.width}x{info.height}",
        f"Found {len(lightning)} flashes" + (f" (and ignored {len(cars)} that looked like car lights)" if cars else ""),
        "",
    ]
    if ranked:
        lines.append(f"TOP {min(10, len(ranked))} BRIGHTEST")
        for f in ranked[:10]:
            d = f"  {f.direction}" if f.direction else ""
            lines.append(f"  #{f.rank:<3} {frame_to_timecode(f.peak, fps)}  ({readable(f.peak / fps)})  brightness {f.brightness}{d}")
        lines.append("")
        lines.append("ALL FLASHES IN ORDER")
        for f in lightning:
            d = f"  {f.direction}" if f.direction else ""
            lines.append(f"  {f.number:<4} {frame_to_timecode(f.peak, fps)}  ({readable(f.peak / fps)})  brightness {f.brightness}  lasted {f.duration}s{d}")
    if cars:
        lines.append("")
        lines.append("IGNORED (looked like car lights; listed in flashes.csv)")
        for f in cars:
            lines.append(f"  {f.number:<4} {frame_to_timecode(f.peak, fps)}  {f.reason}")
    lines += [
        "",
        "Timecodes are HH:MM:SS:FF from the start of the clip.",
        f"Premiere: File > Import > {xml.name}, then open the sequence it adds. Markers are on the timeline.",
    ]
    (out_dir / "flashes.txt").write_text("\n".join(lines) + "\n", encoding="utf-8")
    return {"flashes": len(lightning), "cars": len(cars), "sheet": sheet, "xml": xml}


def add_arguments(p: argparse.ArgumentParser) -> None:
    p.add_argument("inputs", nargs="*", help="video files or folders")
    p.add_argument("--sensitivity", choices=list(SENSITIVITY), help="low, normal or high (default from settings)")
    p.add_argument("--max-flash-seconds", type=float, help="longer than this counts as car lights")
    p.add_argument("--keep-cars", action="store_true", help="put car-like events in the Premiere markers too")
    p.add_argument("--video-type", choices=["auto", "360", "flat"], default="auto",
                   help="treat as 360 (equirectangular) or normal video; auto guesses from the shape")


def main(args: argparse.Namespace, settings: dict) -> int:
    inputs = list(args.inputs)
    if not inputs and args.pick:
        inputs = pick_files("Choose videos to scan for lightning", ext_patterns("Videos", VIDEO_EXTS))
    files = expand_inputs(inputs, VIDEO_EXTS)
    if not files:
        say("No video files given. Drag videos (or a folder) onto 'Find Lightning Flashes.bat'.")
        return 1
    cfg = settings["flashes"]
    sensitivity = args.sensitivity or cfg["sensitivity"]
    max_s = args.max_flash_seconds or cfg["max_flash_seconds"]
    keep_cars = args.keep_cars or cfg["keep_cars"]
    last_dir = None
    for path in files:
        say(f"\n{path}")
        try:
            info, series = scan_video(path, settings, args.video_type)
        except Exception as e:  # keep going with the other files
            say(f"  Skipped: {e}")
            continue
        flashes = detect(series, sensitivity, max_s)
        out_dir = output_dir(path, "flashes", args.out)
        res = write_outputs(path, info, flashes, out_dir, settings, keep_cars)
        say(f"  {res['flashes']} flashes ({res['cars']} car-like ignored). Results: {out_dir}")
        last_dir = out_dir
    if args.open and last_dir:
        open_folder(last_dir)
    return 0
