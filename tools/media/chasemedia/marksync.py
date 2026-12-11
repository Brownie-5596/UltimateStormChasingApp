"""Mark sync: turn each mark from the app into a timecode in the right video clip.

For every clip we work out when recording started (true time):
1. iPhone clips carry "com.apple.quicktime.creationdate" with the time zone: used as is.
2. Otherwise the "creation_time" tag. The camera's settings say if that's real UTC ("utc") or the
   camera's local wall-clock time stored as if it were UTC ("local").
3. If neither exists: the file's modified time minus the clip length (marked "guessed").
Then the camera's clock offset is added. A mark lands in a clip if it falls between the clip's
start and end.
"""

from __future__ import annotations

import argparse
import csv
import os
from dataclasses import dataclass
from datetime import datetime, timedelta, timezone
from pathlib import Path

from . import external
from .chase import Mark, fmt_local, parse_offset, parse_time, read_export, zone
from .common import VIDEO_EXTS, expand_inputs, ext_patterns, open_folder, pick_files, say
from .markers import Marker, write_csv, write_premiere_xml
from .timecode import add_timecode, readable, seconds_to_frame, seconds_to_timecode

MODEL_TAGS = ("com.apple.quicktime.model", "model", "com.apple.quicktime.make", "make", "encoder", "comment", "handler_name")


def camera_for(path: Path, tags: dict, settings: dict) -> tuple[str, dict]:
    text = " ".join([str(tags.get(k, "")) for k in MODEL_TAGS] + [path.name, path.parent.name]).lower()
    for name, cam in settings["cameras"].items():
        for word in cam.get("match", []):
            if word and str(word).lower() in text:
                return name, cam
    return "unknown", {"offset_seconds": 0.0, "clock": "utc", "timezone": ""}


@dataclass
class Clip:
    path: Path
    info: external.MediaInfo
    camera: str
    start: datetime
    how: str
    offset: float

    @property
    def end(self) -> datetime:
        return self.start + timedelta(seconds=self.info.duration)


def clip_start(path: Path, info: external.MediaInfo, cam: dict, settings: dict) -> tuple[datetime, str]:
    tags = info.tags
    tz = cam.get("timezone") or settings["timezone"]
    apple = tags.get("com.apple.quicktime.creationdate")
    if apple:
        return parse_time(apple, tz), "iPhone creation date"
    ct = tags.get("creation_time")
    if ct:
        t = parse_time(ct)
        if cam.get("clock") == "local":
            t = t.replace(tzinfo=None).replace(tzinfo=zone(tz))
            return t, f"creation time (camera local time, {tz})"
        return t, "creation time (UTC)"
    mtime = datetime.fromtimestamp(os.path.getmtime(path), tz=timezone.utc)
    return mtime - timedelta(seconds=info.duration), "guessed from file time"


def load_overrides(path: Path | None, tz: str) -> dict[str, datetime]:
    if not path:
        return {}
    out = {}
    with open(path, newline="", encoding="utf-8-sig") as f:
        for row in csv.DictReader(f):
            row = {k.strip().lower(): (v or "").strip() for k, v in row.items() if k}
            name = row.get("file") or row.get("clip") or row.get("name")
            start = row.get("start") or row.get("start_time") or row.get("time")
            if name and start:
                out[Path(name).name.lower()] = parse_time(start, tz)
    return out


def build_clips(files: list[Path], settings: dict, overrides: dict[str, datetime], offsets: dict[str, float]) -> list[Clip]:
    clips = []
    for f in files:
        try:
            info = external.probe(f, settings)
        except Exception as e:
            say(f"  Skipped {f.name}: {e}")
            continue
        if info.duration <= 0:
            say(f"  Skipped {f.name}: unknown length")
            continue
        name, cam = camera_for(f, info.tags, settings)
        offset = offsets.get(name, float(cam.get("offset_seconds", 0.0)))
        if f.name.lower() in overrides:
            start, how = overrides[f.name.lower()], "from the start-times file"
            offset_used = 0.0
        else:
            start, how = clip_start(f, info, cam, settings)
            start = start + timedelta(seconds=offset)
            offset_used = offset
        clips.append(Clip(f, info, name, start, how, offset_used))
    clips.sort(key=lambda c: c.start)
    return clips


def match(marks: list[Mark], clips: list[Clip], tolerance: float = 0.5) -> list[tuple[Mark, Clip | None, float]]:
    """Each (mark, clip, seconds into clip). Marks with no footage get (mark, None, gap seconds)."""
    out = []
    for m in marks:
        hits = []
        for c in clips:
            into = (m.time - c.start).total_seconds()
            if -tolerance <= into <= c.info.duration + tolerance:
                hits.append((m, c, min(max(0.0, into), c.info.duration)))
        if hits:
            out += hits
        else:
            gaps = [min(abs((m.time - c.start).total_seconds()), abs((m.time - c.end).total_seconds())) for c in clips]
            out.append((m, None, min(gaps) if gaps else 0.0))
    return out


def run(marks: list[Mark], clips: list[Clip], out_dir: Path, settings: dict) -> dict:
    tz = settings["timezone"]
    out_dir.mkdir(parents=True, exist_ok=True)
    rows, lines = [], []
    per_clip: dict[Path, list[Marker]] = {}
    matched = match(marks, clips)
    numbers = {id(m): i for i, m in enumerate(marks, 1)}
    for m, c, into in matched:
        n = numbers[id(m)]
        what = " ".join(x for x in (m.label, m.note) if x)
        row = {
            "mark": n,
            "mark_time_local": fmt_local(m.time, tz),
            "mark_time_utc": m.time.astimezone(timezone.utc).strftime("%Y-%m-%dT%H:%M:%SZ"),
            "label": m.label,
            "note": m.note,
            "lat": "" if m.lat is None else round(m.lat, 6),
            "lon": "" if m.lon is None else round(m.lon, 6),
            "heading": "" if m.heading is None else round(m.heading),
            "clip": "",
            "camera": "",
            "seconds_into_clip": "",
            "time_into_clip": "",
            "timecode": "",
            "camera_timecode": "",
        }
        if c is None:
            row["clip"] = "(no footage)"
            row["time_into_clip"] = f"nearest clip {readable(into)} away" if clips else ""
            lines.append(f"  Mark {n:<3} {fmt_local(m.time, tz)}  {what[:40]:<40}  no footage")
        else:
            fps = c.info.fps or 30.0
            tc = seconds_to_timecode(into, fps)
            row.update({
                "clip": c.path.name,
                "camera": c.camera,
                "seconds_into_clip": round(into, 2),
                "time_into_clip": readable(into),
                "timecode": tc,
                "camera_timecode": add_timecode(c.info.timecode, seconds_to_frame(into, fps), fps) or "",
            })
            lines.append(f"  Mark {n:<3} {fmt_local(m.time, tz)}  {what[:40]:<40}  {c.path.name} at {tc} ({readable(into)})")
            comment = "; ".join(x for x in (m.note, fmt_local(m.time, tz),
                                            f"{m.lat:.4f}, {m.lon:.4f}" if m.lat is not None and m.lon is not None else "") if x)
            per_clip.setdefault(c.path, []).append(Marker(into, f"Mark {n}" + (f": {m.label}" if m.label else ""), comment))
        rows.append(row)
    write_csv(out_dir / "marks_synced.csv", rows)

    clip_rows = [{
        "clip": c.path.name,
        "camera": c.camera,
        "start_local": fmt_local(c.start, tz),
        "end_local": fmt_local(c.end, tz),
        "length": readable(c.info.duration),
        "start_found_from": c.how,
        "clock_offset_added_seconds": c.offset,
        "folder": str(c.path.parent),
    } for c in clips]
    write_csv(out_dir / "clips.csv", clip_rows)

    xml_dir = out_dir / "premiere"
    xml_dir.mkdir(exist_ok=True)
    for path, mk in per_clip.items():
        info = next(c.info for c in clips if c.path == path)
        write_premiere_xml(xml_dir / f"{path.stem}_marks.xml", info, mk, f"{path.stem} marks")

    found = sum(1 for _, c, _ in matched if c is not None)
    no_footage = len({id(m) for m, c, _ in matched if c is None})
    text = [
        f"{len(marks)} marks, {len(clips)} clips. {no_footage} marks have no footage.",
        "",
        "CLIPS (check the start times look right)",
        *[f"  {c.path.name:<32} {c.camera:<10} {fmt_local(c.start, tz)} to {c.end.astimezone(zone(tz)).strftime('%H:%M:%S')}  ({c.how})" for c in clips],
        "",
        "MARKS",
        *lines,
        "",
        "Timecodes count from the start of each clip (HH:MM:SS:FF).",
        "If every mark is off by the same amount for one camera, set that camera's offset_seconds",
        "in settings.toml (or use the 'clock offset' helper) and run this again.",
        "Premiere: File > Import > the .xml files in the premiere folder.",
    ]
    (out_dir / "marks_synced.txt").write_text("\n".join(text) + "\n", encoding="utf-8")
    return {"matched": found, "no_footage": no_footage, "xml_files": len(per_clip)}


def add_arguments(p: argparse.ArgumentParser) -> None:
    p.add_argument("inputs", nargs="*", help="the app's mark export (.json/.csv/.gpx or the export folder) and video files or folders")
    p.add_argument("--marks", action="append", default=[], help="mark export file or folder (if not given among inputs)")
    p.add_argument("--offset", action="append", default=[], metavar="CAMERA=SECONDS",
                   help="override a camera's clock offset, e.g. insta360=-12 or a57=+0:01:30")
    p.add_argument("--starts", help="CSV with columns file,start to set clip start times by hand")


def _split_inputs(inputs: list[str], marks: list[str]) -> tuple[list[Path], list[str]]:
    mark_paths = [Path(m) for m in marks]
    videos: list[str] = []
    for item in inputs:
        p = Path(item.strip('"'))
        if p.is_file() and p.suffix.lower() in (".json", ".csv", ".gpx"):
            mark_paths.append(p)
        elif p.is_dir() and any(f.suffix.lower() in (".json", ".gpx") for f in p.iterdir()) and not any(
            f.suffix.lower() in VIDEO_EXTS for f in p.iterdir()
        ):
            mark_paths.append(p)
        else:
            videos.append(item)
    return mark_paths, videos


def main(args: argparse.Namespace, settings: dict) -> int:
    inputs = list(args.inputs)
    if not inputs and args.pick:
        inputs = pick_files("Choose the mark export from the app", [("Mark export", "*.json *.csv *.gpx")], multiple=False)
        inputs += pick_files("Choose the video clips", ext_patterns("Videos", VIDEO_EXTS))
    mark_paths, video_inputs = _split_inputs(inputs, args.marks)
    if not mark_paths:
        say("No mark export given. Drag the app's mark export AND the videos onto 'Sync Marks To Video.bat'.")
        return 1
    tz = settings["timezone"]
    export = read_export(mark_paths, tz)
    if not export.marks:
        say("The export has no marks in it.")
        return 1
    files = expand_inputs(video_inputs, VIDEO_EXTS)
    if not files:
        say("No video files given.")
        return 1
    offsets = {}
    for o in args.offset:
        if "=" not in o:
            raise SystemExit(f"--offset needs CAMERA=SECONDS, got {o!r}")
        k, v = o.split("=", 1)
        offsets[k.strip()] = parse_offset(v)
    say(f"{len(export.marks)} marks; reading {len(files)} clips...")
    clips = build_clips(files, settings, load_overrides(Path(args.starts) if args.starts else None, tz), offsets)
    base = Path(args.out) if args.out else mark_paths[0].parent if mark_paths[0].is_file() else mark_paths[0]
    out_dir = base / "marks_synced"
    res = run(export.marks, clips, out_dir, settings)
    say(f"{res['matched']} mark/clip matches, {res['no_footage']} marks with no footage. Results: {out_dir}")
    if args.open:
        open_folder(out_dir)
    return 0


# --------------------------------------------------------------------------------------------
# Clock offset helper
# --------------------------------------------------------------------------------------------


def add_offset_arguments(p: argparse.ArgumentParser) -> None:
    p.add_argument("--camera-time", help="the time the camera recorded, e.g. '2025-05-20 18:22:11' (or a photo file)")
    p.add_argument("--true-time", help="the real time at that moment, e.g. '2025-05-20 18:21:41'")


def offset_main(args: argparse.Namespace, settings: dict) -> int:
    tz = settings["timezone"]
    cam = args.camera_time
    true = args.true_time
    if not cam:
        cam = input("Time the camera shows/recorded (YYYY-MM-DD HH:MM:SS), or drag a photo here: ").strip().strip('"')
    if Path(cam).is_file():
        data = external.exiftool_json([Path(cam)], ["DateTimeOriginal", "SubSecTimeOriginal"], settings)
        if not data or "DateTimeOriginal" not in data[0]:
            raise SystemExit("That photo has no capture time.")
        cam = str(data[0]["DateTimeOriginal"]) + (f".{data[0]['SubSecTimeOriginal']}" if data[0].get("SubSecTimeOriginal") else "")
        say(f"Photo capture time: {cam}")
    if not true:
        true = input("The real time at that moment (YYYY-MM-DD HH:MM:SS, e.g. from a photo of your phone's clock): ").strip()
    off = (parse_time(true, tz) - parse_time(cam, tz)).total_seconds()
    say(f"\noffset_seconds = {off:g}")
    say("Put that under the camera's section in settings.toml (camera " + ("slow" if off > 0 else "fast") + f" by {abs(off):g} s).")
    return 0
