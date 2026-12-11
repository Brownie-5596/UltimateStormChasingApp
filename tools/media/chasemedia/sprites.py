"""Sprite frame finder.

Sprites are brief (a few milliseconds to about a tenth of a second) red flashes high above distant
thunderstorms. In a night video pointed above the storm they show up in one to a few frames as a
small patch that gets redder, while lightning lights things up white (red, green and blue together).

How it works:
1. ffmpeg decodes the video at 480 pixels wide in colour.
2. The frame is split into 8x8 pixel blocks. Each block is compared with the median of the same
   block over the previous half second.
3. "Redness" of a block = how much its red rose minus how much its green rose. White light (lightning,
   headlights) raises both, so it scores near zero. The frame's score is its reddest block.
4. Frames well above the video's normal noise are grouped into events. Events that last too long
   (tail lights, red tower lights) or that keep repeating in the same place are flagged.
"""

from __future__ import annotations

import argparse
from collections import deque
from dataclasses import dataclass
from pathlib import Path

import numpy as np
from PIL import Image

from . import external
from .common import (
    VIDEO_EXTS, Progress, expand_inputs, ext_patterns, open_folder, output_dir, pick_files, say,
)
from .contact import contact_sheet
from .markers import Marker, write_csv, write_premiere_xml
from .timecode import add_timecode, frame_to_timecode, readable

SENSITIVITY = {
    # name: (noise multiplier, minimum redness in levels 0-255)
    "low": (10.0, 6.0),
    "normal": (7.0, 3.0),
    "high": (5.0, 2.0),
}
ANALYSIS_WIDTH = 480
BLOCK = 8
DARK_SKY = 70  # blocks brighter than this (0-255) aren't night sky


@dataclass
class RedSeries:
    fps: float
    score: np.ndarray  # (N,) reddest block's redness
    loc_y: np.ndarray  # (N,) block row of the reddest block
    loc_x: np.ndarray  # (N,) block column
    white: np.ndarray  # (N,) whole-frame brightness rise (lightning at the same time)
    blocks: tuple[int, int]  # block grid (rows, cols) of the searched area
    frame_size: tuple[int, int]  # analysis frame (width, height)


@dataclass
class Sprite:
    start: int
    end: int
    peak: int
    redness: float
    y: int
    x: int
    with_lightning: bool
    kind: str = "sprite"
    reason: str = ""
    number: int = 0
    rank: int | None = None
    still: str = ""
    crop: str = ""


def block_means(frame: np.ndarray, block: int = BLOCK) -> np.ndarray:
    h, w = frame.shape[:2]
    by, bx = h // block, w // block
    f = frame[: by * block, : bx * block].astype(np.float32)
    return f.reshape(by, block, bx, block, 3).mean(axis=(1, 3))


def measure(frames, fps: float, top_fraction: float = 1.0, total_frames: int = 0, label: str = "Scanning",
            hold_level: float = 4.0) -> RedSeries:
    hist: deque[np.ndarray] = deque(maxlen=max(3, round(0.5 * fps)))
    max_hold = max(1, round(2.0 * fps))
    hold: np.ndarray | None = None
    score, ly, lx, white = [], [], [], []
    blocks = (0, 0)
    size = (0, 0)
    prog = Progress(label, total_frames)
    for i, frame in enumerate(frames):
        h = frame.shape[0]
        rows = max(BLOCK, int(round(h * top_fraction)))
        b = block_means(frame[:rows])
        blocks = b.shape[:2]
        size = (frame.shape[1], frame.shape[0])
        keep = b
        if len(hist) >= 2:
            base = np.median(np.stack(hist), axis=0)
            d = b - base
            red = d[..., 0] - np.maximum(d[..., 1], 0.0)
            red[d[..., 0] <= 0] = 0.0
            red[base.mean(axis=2) > DARK_SKY] = 0.0  # sprites only show against a dark sky
            idx = int(np.argmax(red))
            y, x = divmod(idx, red.shape[1])
            score.append(float(red.flat[idx]))
            ly.append(y)
            lx.append(x)
            white.append(float(d.mean()))
            # Blocks that just turned red keep their old background for up to 2 s, so a light
            # that stays on keeps scoring (and is then rejected as too long) instead of fading
            # into the background.
            if hold is None or hold.shape != red.shape:
                hold = np.zeros(red.shape, np.int32)
            # hold > 0: frames held so far; hold < 0: cooling down (taking new values in again).
            hot = (red > hold_level) & (hold >= 0) & (hold < max_hold)
            hold = np.where(hot, hold + 1, np.where(hold >= max_hold, -len(hist), np.minimum(hold + 1, 0)))
            if hot.any():
                keep = np.where(hot[..., None], base, b)
        else:
            score.append(0.0)
            ly.append(0)
            lx.append(0)
            white.append(0.0)
        hist.append(keep)
        if i % 50 == 0:
            prog.update(i)
    prog.done()
    return RedSeries(
        fps, np.asarray(score, np.float32), np.asarray(ly, np.int32), np.asarray(lx, np.int32),
        np.asarray(white, np.float32), blocks, size,
    )


def detect(
    s: RedSeries,
    sensitivity: str = "normal",
    max_seconds: float = 0.4,
    repeat_count: int = 6,
) -> list[Sprite]:
    n = len(s.score)
    if n < 3:
        return []
    k, min_red = SENSITIVITY.get(sensitivity, SENSITIVITY["normal"])
    med = float(np.median(s.score))
    sigma = 1.4826 * float(np.median(np.abs(s.score - med)))
    threshold = max(min_red, med + k * sigma)
    white_sigma = 1.4826 * float(np.median(np.abs(s.white - np.median(s.white))))
    hits = np.flatnonzero(s.score > threshold)
    if len(hits) == 0:
        return []
    groups: list[tuple[int, int]] = []
    a = b = int(hits[0])
    for h in hits[1:]:
        h = int(h)
        if h - b <= 2:
            b = h
        else:
            groups.append((a, b))
            a = b = h
    groups.append((a, b))

    sprites: list[Sprite] = []
    for a, b in groups:
        peak = a + int(np.argmax(s.score[a : b + 1]))
        sp = Sprite(
            start=a, end=b, peak=peak, redness=round(float(s.score[peak]), 1),
            y=int(s.loc_y[peak]), x=int(s.loc_x[peak]),
            with_lightning=bool(s.white[a : b + 1].max() > max(2.0, 6 * white_sigma)),
        )
        duration = (b - a + 1) / s.fps
        if duration > max_seconds:
            sp.kind, sp.reason = "not a sprite", f"red for {duration:.1f} s (a light?)"
        sprites.append(sp)

    # Red lights that blink in the same spot over and over (towers, tail lights).
    short = [sp for sp in sprites if sp.kind == "sprite"]
    for sp in short:
        same = [o for o in short if abs(o.y - sp.y) <= 1 and abs(o.x - sp.x) <= 1]
        if len(same) >= repeat_count:
            gaps = np.diff(sorted(o.peak for o in same)) / s.fps
            if len(gaps) and float(np.median(gaps)) < 10.0:
                sp.kind, sp.reason = "not a sprite", f"red light blinking in the same spot ({len(same)} times)"
    for i, sp in enumerate(sprites, 1):
        sp.number = i
    for r, sp in enumerate(sorted((x for x in sprites if x.kind == "sprite"), key=lambda x: -x.redness), 1):
        sp.rank = r
    return sprites


def _crop(still: Path, sp: Sprite, s: RedSeries, info: external.MediaInfo, out: Path) -> bool:
    try:
        with Image.open(still) as im:
            W, H = im.size
            aw, ah = s.frame_size
            cx = (sp.x + 0.5) * BLOCK * W / aw
            cy = (sp.y + 0.5) * BLOCK * H / ah
            half = max(32, int(W * 0.12))
            box = (
                int(max(0, min(W - 2 * half, cx - half))), int(max(0, min(H - 2 * half, cy - half))),
            )
            crop = im.crop((box[0], box[1], box[0] + 2 * half, box[1] + 2 * half))
            crop = crop.resize((crop.width * 2, crop.height * 2), Image.LANCZOS)
            crop.save(out, quality=92)
        return True
    except OSError:
        return False


def write_outputs(path: Path, info: external.MediaInfo, s: RedSeries, sprites: list[Sprite], out_dir: Path, settings: dict) -> dict:
    fps = info.fps or 30.0
    good = [sp for sp in sprites if sp.kind == "sprite"]
    ranked = sorted(good, key=lambda x: x.rank or 0)
    (out_dir / "stills").mkdir(exist_ok=True)
    (out_dir / "crops").mkdir(exist_ok=True)
    for sp in ranked[: int(settings["sprites"]["max_stills"])]:
        tc = frame_to_timecode(sp.peak, fps).replace(":", "-")
        still = out_dir / "stills" / f"sprite_{sp.number:03d}_{tc}.jpg"
        if external.extract_still(path, info, sp.peak, still, settings):
            sp.still = f"stills/{still.name}"
            crop = out_dir / "crops" / still.name
            if _crop(still, sp, s, info, crop):
                sp.crop = f"crops/{crop.name}"

    rows = []
    for sp in sprites:
        rows.append({
            "number": sp.number,
            "rank_by_redness": sp.rank or "",
            "time_seconds": round(sp.peak / fps, 3),
            "time": readable(sp.peak / fps),
            "timecode": frame_to_timecode(sp.peak, fps),
            "camera_timecode": add_timecode(info.timecode, sp.peak, fps) or "",
            "frame": sp.peak,
            "frames_long": sp.end - sp.start + 1,
            "kind": sp.kind,
            "why_not": sp.reason,
            "redness": sp.redness,
            "with_lightning": "yes" if sp.with_lightning else "",
            "x_percent": round(100 * (sp.x + 0.5) * BLOCK / max(1, s.frame_size[0]), 1),
            "y_percent": round(100 * (sp.y + 0.5) * BLOCK / max(1, s.frame_size[1]), 1),
            "still": sp.still,
            "crop": sp.crop,
        })
    write_csv(out_dir / "sprites.csv", rows)
    sheet = contact_sheet(
        [(out_dir / sp.crop, f"#{sp.rank}  {frame_to_timecode(sp.peak, fps)}") for sp in ranked[:12] if sp.crop],
        out_dir / "contact_sheet.jpg", f"{path.name}: possible sprites (zoomed)", thumb_width=360, columns=4,
    )
    markers = [
        Marker(sp.peak / fps, f"Sprite? {sp.number}", f"redness {sp.redness}" + (", with lightning" if sp.with_lightning else ""))
        for sp in good
    ]
    xml = write_premiere_xml(out_dir / f"{path.stem}_sprite_markers.xml", info, markers, f"{path.stem} sprites")
    lines = [f"Possible sprites in {path.name}", f"Found {len(good)} candidates", ""]
    for sp in good:
        lw = "  (with lightning)" if sp.with_lightning else ""
        lines.append(f"  {sp.number:<4} {frame_to_timecode(sp.peak, fps)}  ({readable(sp.peak / fps)})  redness {sp.redness}  {sp.end - sp.start + 1} frame(s){lw}")
    skipped = [sp for sp in sprites if sp.kind != "sprite"]
    if skipped:
        lines += ["", "SKIPPED (listed in sprites.csv)"]
        lines += [f"  {sp.number:<4} {frame_to_timecode(sp.peak, fps)}  {sp.reason}" for sp in skipped]
    lines += [
        "",
        "Check each candidate frame by frame: sprites last one or two frames at 30 fps.",
        "The crops folder has a zoomed view around the red spot.",
        f"Premiere: File > Import > {xml.name}.",
    ]
    (out_dir / "sprites.txt").write_text("\n".join(lines) + "\n", encoding="utf-8")
    return {"sprites": len(good), "skipped": len(skipped), "sheet": sheet, "xml": xml}


def add_arguments(p: argparse.ArgumentParser) -> None:
    p.add_argument("inputs", nargs="*", help="video files or folders")
    p.add_argument("--sensitivity", choices=list(SENSITIVITY))
    p.add_argument("--top-fraction", type=float, help="only search the top part of the frame (0.1 to 1.0)")


def main(args: argparse.Namespace, settings: dict) -> int:
    inputs = list(args.inputs)
    if not inputs and args.pick:
        inputs = pick_files("Choose night videos to scan for sprites", ext_patterns("Videos", VIDEO_EXTS))
    files = expand_inputs(inputs, VIDEO_EXTS)
    if not files:
        say("No video files given. Drag videos (or a folder) onto 'Find Sprites.bat'.")
        return 1
    cfg = settings["sprites"]
    sens = args.sensitivity or cfg["sensitivity"]
    top = args.top_fraction or cfg["top_fraction"]
    top = min(1.0, max(0.1, float(top)))
    last = None
    for path in files:
        say(f"\n{path}")
        try:
            info = external.probe(path, settings)
            w, h = external.analysis_size(info, ANALYSIS_WIDTH)
            frames = external.read_frames(path, info, w, h, "rgb24", settings)
            s = measure(frames, info.fps or 30.0, top, int(info.duration * (info.fps or 30)), f"Scanning {path.name}")
        except Exception as e:
            say(f"  Skipped: {e}")
            continue
        sprites = detect(s, sens)
        out_dir = output_dir(path, "sprites", args.out)
        res = write_outputs(path, info, s, sprites, out_dir, settings)
        say(f"  {res['sprites']} possible sprites ({res['skipped']} skipped). Results: {out_dir}")
        last = out_dir
    if args.open and last:
        open_folder(last)
    return 0
