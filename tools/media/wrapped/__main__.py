"""python -m wrapped <chase export> [photos]"""

from __future__ import annotations

import argparse
import json
import re
import sys
import tempfile
from datetime import datetime, timedelta
from pathlib import Path

from chasemedia.chase import parse_time
from chasemedia.common import VIDEO_EXTS, open_folder, pick_files, pick_folder, say
from chasemedia.external import ToolMissing
from chasemedia.settings import load_settings

from . import __version__, caption, season, slides, storm, video
from .export import Chase, Season, compute_inside, load
from .maps import STYLES, Tiles
from .photos import USABLE, find

OWN_FILE = "slides.json"


def build_parser() -> argparse.ArgumentParser:
    p = argparse.ArgumentParser(prog="wrapped", description="Turns a chase export into an Instagram carousel, a caption and a vertical video.")
    p.add_argument("inputs", nargs="*", help="the app's chase or season export (.json), and photos or a folder of photos")
    p.add_argument("--photos", action="append", default=[], help="a photo, or a folder of photos")
    p.add_argument("--cover", help="the photo for the first slide (default: the oldest photo)")
    p.add_argument("--whole-photos", action="store_true", help="show whole photos with a blurred border instead of cropping them")
    p.add_argument("--size", default="1080x1350", help="slide size: 1080x1350 (default) or 1080x1440")
    p.add_argument("--video", action="store_true", help="also make the vertical video")
    p.add_argument("--intro", help="your own video to put before the slides (turns --video on)")
    p.add_argument("--outro", help="your own video to put after the slides (turns --video on)")
    p.add_argument("--map", choices=sorted(STYLES), default="imagery", help="map background")
    p.add_argument("--hide-ends", type=float, default=5.0, metavar="MILES", help="keep this far around the start and end off the maps (default 5)")
    p.add_argument("--first-echo", metavar="TIME", help="when the storm first showed on radar, like 16:48 (local time)")
    p.add_argument("--notes", action="store_true", help="show the notes you typed on your marks")
    p.add_argument("--tag", action="append", default=[], help="a hashtag to put first (5 at most in all)")
    p.add_argument("--offline", action="store_true", help="don't download anything")
    p.add_argument("--storm-data", help=argparse.SUPPRESS)
    p.add_argument("--threads", type=int, default=0, help=argparse.SUPPRESS)
    p.add_argument("--out", help="folder for the results (default: next to the export)")
    p.add_argument("--settings", help="settings file (default: tools/media/settings.toml)")
    p.add_argument("--pick", action="store_true", help="show a file chooser when no files are given")
    p.add_argument("--open", action="store_true", help="open the results folder when done (Windows)")
    p.add_argument("--version", action="version", version=f"wrapped {__version__}")
    return p


def split_inputs(items: list[str]) -> tuple[list[Path], list[Path], list[Path]]:
    """(exports, photos, videos). A folder can hold exports and photos."""
    exports, photos, videos = [], [], []
    for item in items:
        p = Path(item.strip().strip('"'))
        if not p.exists():
            raise SystemExit(f"Not found: {p}")
        if p.is_dir():
            kinds = {f.suffix.lower() for f in p.iterdir()}
            if kinds & {".json", ".gpx"}:
                exports.append(p)
            if kinds & USABLE:
                photos.append(p)
        elif p.suffix.lower() in (".json", ".gpx"):
            exports.append(p)
        elif p.suffix.lower() in VIDEO_EXTS:
            videos.append(p)
        elif p.suffix.lower() != ".csv":  # the export's own tables come along when its whole folder is dragged
            photos.append(p)
    return exports, photos, videos


def place_videos(videos: list[Path], args: argparse.Namespace) -> None:
    """Dragged videos go before or after the slides."""
    if len(videos) > 2:
        raise SystemExit("Drag at most two of your own videos: the first goes before the slides, the second after them.")
    if len(videos) == 2:
        args.intro, args.outro = (str(v) for v in videos)
        say(f"{videos[0].name} goes before the slides and {videos[1].name} after them.")
    elif videos:
        try:
            answer = input(f"Put {videos[0].name} at the start or the end? Type S or E, then Enter: ")
        except EOFError:
            answer = "s"
        setattr(args, "outro" if answer.strip().lower().startswith("e") else "intro", str(videos[0]))


def parse_size(text: str) -> tuple[int, int]:
    m = re.fullmatch(r"(\d{3,4})[xX](\d{3,4})", text.strip())
    if not m or not 1.0 <= int(m[2]) / int(m[1]) <= 1.78:
        raise SystemExit("--size needs width x height like 1080x1350 (no wider than square, no taller than 9:16).")
    return int(m[1]), int(m[2])


def local_time(text: str, chase: Chase) -> datetime:
    """'16:48' on the day of the chase, or a full date and time."""
    if re.fullmatch(r"\d{1,2}:\d{2}(:\d{2})?", text.strip()):
        t = parse_time(f"{chase.local(chase.start):%Y-%m-%d} {text.strip().zfill(5)}", chase.tz)
        return t + timedelta(days=1) if t < chase.start - timedelta(hours=6) else t
    try:
        return parse_time(text, chase.tz)
    except ValueError as e:
        raise SystemExit(f"--first-echo: {e}. Use 24-hour time like 16:48.")


def clear_old(folder: Path) -> None:
    """Removes the slides of an earlier run (only files this tool listed itself)."""
    listing = folder / OWN_FILE
    if not listing.is_file():
        return
    try:
        names = [s["file"] for s in json.loads(listing.read_text(encoding="utf-8"))["slides"]]
    except (ValueError, KeyError, TypeError):
        return
    for n in names:
        if re.fullmatch(r"\d\d_[a-z_]+\.jpg", str(n)):
            (folder / n).unlink(missing_ok=True)


def main(argv: list[str] | None = None) -> int:
    for stream in (sys.stdout, sys.stderr):
        try:
            stream.reconfigure(errors="replace")  # type: ignore[attr-defined]
        except (AttributeError, ValueError):
            pass
    args = build_parser().parse_args(argv)
    settings = load_settings(args.settings)
    if not args.inputs and args.pick:
        args.inputs = pick_files("Choose the chase export (.json)", [("Chase export", "*.json *.gpx")])
        if args.inputs and not args.photos and (folder := pick_folder("Choose the folder of photos (Cancel for none)")):
            args.photos = [folder]
    if not args.inputs:
        say("Drag the app's chase export (the .json file) and your photos onto the .bat file. See README.md.")
        return 1
    exports, photo_items, videos = split_inputs(args.inputs)
    if not exports:
        say("No chase export among those files. It's the chase-....json file from the app.")
        return 1
    place_videos(videos, args)
    try:
        return make(args, settings, exports, photo_items + [Path(p.strip('"')) for p in args.photos])
    except ToolMissing as e:
        print(f"\n{e}", file=sys.stderr)
        return 2
    except KeyboardInterrupt:
        print("\nStopped.", file=sys.stderr)
        return 130


def make(args: argparse.Namespace, settings: dict, exports: list[Path], photo_items: list[Path]) -> int:
    got = load(exports, settings["timezone"])
    for name in ("intro", "outro", "cover"):
        if (v := getattr(args, name)) and not Path(v).is_file():
            raise SystemExit(f"--{name}: not found: {v}")
    if missing := next((p for p in photo_items if not p.exists()), None):
        raise SystemExit(f"Not found: {missing}")
    opt = slides.Options(size=parse_size(args.size), hide_miles=max(0.0, args.hide_ends), notes=args.notes, whole_photos=args.whole_photos,
                         tiles=Tiles(args.map, args.offline), sample=got.sample)
    tz = got.tz if isinstance(got, Chase) else got.chases[0].tz
    photos = find(photo_items, tz, got.photos if isinstance(got, Chase) else None)
    cover = next(iter(find([Path(args.cover)], tz)), None) if args.cover else None

    if isinstance(got, Season):
        say(f"{got.year} season: {len(got.chases)} chases, {got.totals['miles']:,.0f} miles, {len(photos)} photos")
        write = lambda: caption.for_season(got, args.tag, opt.tiles.used > 0)  # noqa: E731
        draw = lambda o: season.build(got, o, photos, cover)  # noqa: E731
        name = f"chase-season-{got.year}"
    else:
        say(f"{got.title}: {got.miles:,.0f} miles, {len(got.marks)} marks, {len(got.inside)} warnings, {len(photos)} photos")
        opt.first_echo = local_time(args.first_echo, got) if args.first_echo else None
        if args.storm_data:
            data = storm.from_file(Path(args.storm_data))
        elif args.offline or got.sample:
            data = storm.StormData()
        else:
            say("Looking up the storm: NWS survey, warning positions, storm reports...")
            data = storm.download(got)
            if data.survey_checked is None:
                say("  Couldn't reach the NWS survey server, so the recap has no survey result. Run this again later.")
        if data.warnings and not got.warnings:
            got.warnings = data.warnings
            got.inside = compute_inside(got.points, got.warnings)
        facts = slides.gather(got, data, opt)
        write = lambda: caption.for_chase(facts, args.tag, opt.tiles.used > 0)  # noqa: E731
        draw = lambda o: slides.build(facts, o, photos, cover)  # noqa: E731
        name = got.path.stem if got.path else "chase"

    base = Path(args.out) if args.out else (got.path.parent if got.path else Path.cwd())
    folder = base / f"{name}_wrapped"
    folder.mkdir(parents=True, exist_ok=True)
    clear_old(folder)
    say("Drawing the slides...")
    made = draw(opt)
    listing = []
    for i, s in enumerate(made, 1):
        file = f"{i:02d}_{s.kind.replace(' ', '_')}.jpg"
        s.image.save(folder / file, quality=93, subsampling=0)
        listing.append({"file": file, "kind": s.kind, "alt_text": s.alt})
    shown = sum(s.kind == "photo" for s in made)
    if len(photos) > 1 and shown < len(photos):
        say(f"  Instagram allows {slides.MAX_SLIDES} slides, so only the first {shown} of {len(photos)} photos are in.")
    if opt.tiles and opt.tiles.service and not opt.tiles.used:
        say("  No map background (offline, or the USGS map server didn't answer): plain maps instead.")
    (folder / "caption.txt").write_text(write(), encoding="utf-8")
    (folder / OWN_FILE).write_text(json.dumps({"title": got.title if isinstance(got, Chase) else f"{got.year} season", "sample": got.sample,
                                               "size": list(opt.size), "slides": listing}, indent=2, ensure_ascii=False), encoding="utf-8")
    if args.video or args.intro or args.outro:
        say("Making the vertical video (a few minutes)...")
        opt.size = video.SIZE
        with tempfile.TemporaryDirectory() as tmp:
            video.make(draw(opt), folder / "vertical.mp4", Path(tmp), settings, Path(args.intro) if args.intro else None,
                       Path(args.outro) if args.outro else None, args.threads)
    say(f"\nDone: {len(made)} slides and caption.txt in {folder}")
    if args.open:
        open_folder(folder)
    return 0


if __name__ == "__main__":
    sys.exit(main())
