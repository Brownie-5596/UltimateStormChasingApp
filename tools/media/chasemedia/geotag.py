"""Geotag photos (Sony a57 .ARW and others) from the chase GPS track.

For each photo: read its capture time with exiftool, turn it into true time (camera time zone and
clock offset from settings), find where the truck was at that moment on the GPX track, and write
the GPS position:
- Raw files (.ARW etc.): into an XMP sidecar next to the photo (DSC01234.ARW -> DSC01234.xmp), which
  Lightroom reads on import. An existing sidecar is updated, not replaced.
- JPEG, TIFF, DNG, HEIC: into the file itself (exiftool keeps a *_original backup unless turned off).
"""

from __future__ import annotations

import argparse
from dataclasses import dataclass
from datetime import datetime, timedelta, timezone
from pathlib import Path

from . import external
from .chase import Point, Track, fmt_local, parse_offset, parse_time, read_export
from .common import PHOTO_EXTS, RAW_EXTS, expand_inputs, open_folder, pick_files, pick_folder, say
from .markers import write_csv
from .marksync import camera_for


@dataclass
class Photo:
    path: Path
    camera_time: str = ""
    true_time: datetime | None = None
    camera: str = ""
    position: Point | None = None
    how: str = ""
    had_gps: bool = False
    written: str = ""


def sidecar_for(path: Path) -> Path:
    return path.with_suffix(".xmp")


def read_photos(files: list[Path], settings: dict, offset_override: float | None) -> list[Photo]:
    tz_default = settings["timezone"]
    sidecars = [sidecar_for(f) for f in files if f.suffix.lower() in RAW_EXTS and sidecar_for(f).is_file()]
    data = external.exiftool_json(
        files + sidecars,
        ["DateTimeOriginal", "SubSecTimeOriginal", "OffsetTimeOriginal", "CreateDate", "Model", "Make", "GPSLatitude#"],
        settings,
    )
    by_path = {Path(d.get("SourceFile", "")).resolve(): d for d in data}
    photos = []
    for f in files:
        d = by_path.get(f.resolve(), {})
        side = by_path.get(sidecar_for(f).resolve(), {}) if f.suffix.lower() in RAW_EXTS else {}
        p = Photo(f)
        p.had_gps = "GPSLatitude" in d or "GPSLatitude" in side
        raw_time = d.get("DateTimeOriginal") or d.get("CreateDate")
        if not raw_time or str(raw_time).startswith("0000"):
            p.how = "no capture time in the photo"
            photos.append(p)
            continue
        name, cam = camera_for(f, {"model": d.get("Model", ""), "make": d.get("Make", "")}, settings)
        p.camera = name
        sub = d.get("SubSecTimeOriginal")
        text = str(raw_time) + (f".{str(sub).strip()}" if sub not in (None, "") and "." not in str(raw_time) else "")
        p.camera_time = text
        tz = cam.get("timezone") or tz_default
        off_tag = d.get("OffsetTimeOriginal")
        if off_tag:
            t = parse_time(f"{text}{off_tag}")
        elif cam.get("clock") == "utc":
            t = parse_time(text, "UTC")
        else:
            t = parse_time(text, tz)
        offset = offset_override if offset_override is not None else float(cam.get("offset_seconds", 0.0))
        p.true_time = t + timedelta(seconds=offset)
        photos.append(p)
    return photos


def locate(photos: list[Photo], track: Track, settings: dict) -> None:
    g = settings["geotag"]
    for p in photos:
        if p.true_time is None:
            continue
        pos, how = track.position(p.true_time, g["max_gap_minutes"] * 60, g["max_outside_minutes"] * 60)
        p.position, p.how = pos, how


def _gps_args(pos: Point, xmp: bool) -> list[str]:
    if xmp:
        args = [f"-XMP-exif:GPSLatitude={pos.lat:.7f}", f"-XMP-exif:GPSLongitude={pos.lon:.7f}"]
        if pos.ele is not None:
            args += [f"-XMP-exif:GPSAltitude={abs(pos.ele):.1f}", f"-XMP-exif:GPSAltitudeRef={0 if pos.ele >= 0 else 1}"]
        args.append(f"-XMP-exif:GPSDateTime={pos.time.astimezone(timezone.utc).strftime('%Y:%m:%d %H:%M:%SZ')}")
        return args
    args = [
        f"-GPSLatitude={abs(pos.lat):.7f}", f"-GPSLatitudeRef={'N' if pos.lat >= 0 else 'S'}",
        f"-GPSLongitude={abs(pos.lon):.7f}", f"-GPSLongitudeRef={'E' if pos.lon >= 0 else 'W'}",
    ]
    if pos.ele is not None:
        args += [f"-GPSAltitude={abs(pos.ele):.1f}", f"-GPSAltitudeRef={0 if pos.ele >= 0 else 1}"]
    return args


def write(photos: list[Photo], settings: dict, overwrite: bool = False) -> tuple[int, str]:
    g = settings["geotag"]
    commands = []
    todo = []
    for p in photos:
        if p.position is None:
            continue
        if p.had_gps and not overwrite:
            p.written = "skipped (already has GPS)"
            continue
        is_raw = p.path.suffix.lower() in RAW_EXTS
        if is_raw and g["sidecars"]:
            side = sidecar_for(p.path)
            if side.is_file():
                commands.append(["-overwrite_original", *_gps_args(p.position, True), str(side)])
                p.written = f"updated {side.name}"
            else:
                commands.append(["-o", str(side), *_gps_args(p.position, True), str(p.path)])
                p.written = f"created {side.name}"
        else:
            backup = [] if g["keep_backups"] else ["-overwrite_original"]
            commands.append([*backup, *_gps_args(p.position, False), str(p.path)])
            p.written = "written into the file"
        todo.append(p)
    if not commands:
        return 0, ""
    code, text = external.exiftool_batch(commands, settings)
    return len(todo), text


def report(photos: list[Photo], out: Path, settings: dict) -> Path:
    tz = settings["timezone"]
    rows = [{
        "photo": p.path.name,
        "camera": p.camera,
        "camera_time": p.camera_time,
        "true_time_local": fmt_local(p.true_time, tz) if p.true_time else "",
        "lat": round(p.position.lat, 7) if p.position else "",
        "lon": round(p.position.lon, 7) if p.position else "",
        "how": p.how,
        "result": p.written or ("not placed" if p.position is None else "dry run"),
        "folder": str(p.path.parent),
    } for p in photos]
    return write_csv(out, rows)


def add_arguments(p: argparse.ArgumentParser) -> None:
    p.add_argument("inputs", nargs="*", help="photos or folders of photos, plus the GPX track (or chase export folder)")
    p.add_argument("--track", action="append", default=[], help="GPX track or chase export (if not among inputs)")
    p.add_argument("--offset", help="camera clock offset to add, in seconds or h:mm:ss (overrides settings)")
    p.add_argument("--dry-run", action="store_true", help="show what would happen without writing anything")
    p.add_argument("--overwrite", action="store_true", help="also re-tag photos that already have GPS")


def main(args: argparse.Namespace, settings: dict) -> int:
    inputs = list(args.inputs)
    track_paths = [Path(t) for t in args.track]
    if not inputs and args.pick:
        folder = pick_folder("Choose the folder of photos")
        if folder:
            inputs.append(folder)
        inputs += pick_files("Choose the GPX track from the app", [("GPS track", "*.gpx *.json *.csv")], multiple=False)
    photo_inputs = []
    for item in inputs:
        p = Path(item.strip('"'))
        if p.is_file() and p.suffix.lower() in (".gpx", ".json", ".csv"):
            track_paths.append(p)
        else:
            photo_inputs.append(item)
    if not track_paths:
        say("No GPX track given. Drag the photos (or their folder) AND the .gpx file onto 'Geotag Photos.bat'.")
        return 1
    export = read_export(track_paths, settings["timezone"])
    if not len(export.track):
        say("No track points found in the GPX/export.")
        return 1
    files = expand_inputs(photo_inputs, PHOTO_EXTS, recursive=False)
    if not files:
        say("No photos given.")
        return 1
    tz = settings["timezone"]
    say(f"Track: {len(export.track)} points, {fmt_local(export.track.start, tz)} to {fmt_local(export.track.end, tz)}")
    offset = parse_offset(args.offset) if args.offset else None
    photos = read_photos(files, settings, offset)
    locate(photos, export.track, settings)
    placed = [p for p in photos if p.position]
    say(f"{len(files)} photos, {len(placed)} placed on the track.")
    if not placed and photos and photos[0].true_time:
        first = min(p.true_time for p in photos if p.true_time)
        say(f"  First photo is at {fmt_local(first, tz)}. If that's off from the track times, set the camera's")
        say("  clock offset (settings.toml, or --offset) or check its time zone.")
    if not args.dry_run:
        n, text = write(photos, settings, args.overwrite)
        if text.strip():
            errors = [ln for ln in text.splitlines() if "error" in ln.lower() or "warning" in ln.lower()]
            for ln in errors[:10]:
                say(f"  exiftool: {ln}")
        say(f"Wrote GPS for {n} photos.")
    out = report(photos, files[0].parent / "geotag_report.csv", settings)
    say(f"Report: {out}")
    if args.open:
        open_folder(files[0].parent)
    return 0
