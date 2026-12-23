"""python -m hud <chase export> <video clips>"""

from __future__ import annotations

import argparse
import re
import sys
import tempfile
from datetime import datetime, timedelta
from fractions import Fraction
from pathlib import Path

from PIL import Image

from chasemedia import external
from chasemedia.chase import parse_offset, parse_time
from chasemedia.common import VIDEO_EXTS, Progress, expand_inputs, ext_patterns, open_folder, pick_files, say
from chasemedia.external import ToolMissing
from chasemedia.marksync import build_clips
from chasemedia.settings import load_settings
from wrapped.export import Chase, load

from . import __version__
from .draw import CORNERS, render
from .state import Hud, State

RATES = [Fraction(24000, 1001), Fraction(24), Fraction(25), Fraction(30000, 1001), Fraction(30), Fraction(48), Fraction(50),
         Fraction(60000, 1001), Fraction(60), Fraction(120000, 1001), Fraction(120)]


def build_parser() -> argparse.ArgumentParser:
    p = argparse.ArgumentParser(prog="hud", description="Makes a see-through overlay video (ProRes 4444) timed to each clip, to stack above it in Premiere.")
    p.add_argument("inputs", nargs="*", help="the app's chase export (.json) and one or more video clips or folders of clips")
    p.add_argument("--corner", choices=CORNERS, default="bottom-left", help="where the panel goes")
    p.add_argument("--start", help="when the clip starts, local time like '2026-06-09 18:40:00' (default: read from the clip)")
    p.add_argument("--offset", metavar="SECONDS", help="seconds to add to the clip's own start time, like -12 or +0:01:30")
    p.add_argument("--size", help="overlay size like 1920x1080 (default: the clip's; 1920x1080 for 360 video)")
    p.add_argument("--fps", help="frames per second, like 29.97 (default: the clip's)")
    p.add_argument("--duration", type=float, metavar="SECONDS", help="length (default: the clip's)")
    p.add_argument("--png", action="store_true", help="a folder of numbered PNG pictures instead of a .mov")
    p.add_argument("--no-speed", action="store_true", help="leave out speed and heading")
    p.add_argument("--no-place", action="store_true", help="leave out the nearest town")
    p.add_argument("--hide-ends", type=float, default=5.0, metavar="MILES", help="no town name this close to where the chase started or ended (default 5)")
    p.add_argument("--preview", action="store_true", help="only make the preview picture")
    p.add_argument("--threads", type=int, default=0, help=argparse.SUPPRESS)
    p.add_argument("--out", help="folder for the results (default: next to the clip)")
    p.add_argument("--settings", help="settings file (default: tools/media/settings.toml)")
    p.add_argument("--pick", action="store_true", help="show a file chooser when no files are given")
    p.add_argument("--open", action="store_true", help="open the results folder when done (Windows)")
    p.add_argument("--version", action="version", version=f"hud {__version__}")
    return p


def standard_rate(rate: Fraction) -> Fraction:
    """The usual frame rate nearest to ``rate``: phones record 29.98 or 59.96 and Premiere treats those as 29.97 and 59.94."""
    if rate <= 0:
        return Fraction(30)
    near = min(RATES, key=lambda r: abs(r - rate))
    return near if abs(near - rate) / rate < 0.004 else rate.limit_denominator(1001)


def parse_size(text: str) -> tuple[int, int]:
    m = re.fullmatch(r"(\d{3,5})[xX](\d{3,5})", text.strip())
    if not m:
        raise SystemExit("--size needs width x height, like 1920x1080.")
    return int(m[1]) // 2 * 2, int(m[2]) // 2 * 2


class Frames:
    """The picture for each frame. A picture is only drawn when something on it changed."""

    def __init__(self, hud: Hud, start: datetime, fps: Fraction, size: tuple[int, int], corner: str, sample: bool):
        self.hud, self.start, self.fps, self.size, self.corner, self.sample = hud, start, fps, size, corner, sample
        self._second: int | None = None
        self._state: State | None = None
        self._image: Image.Image | None = None

    def image(self, n: int) -> tuple[Image.Image, bool]:
        """(picture, whether it's different from the last one)"""
        t = self.start + timedelta(seconds=float(n / self.fps))
        second = int(t.timestamp() + 1e-6)
        changed = False
        if second != self._second:
            self._second = second
            state = self.hud.at(datetime.fromtimestamp(second, tz=self.start.tzinfo))
            if state != self._state:
                self._state = state
                self._image = render(state, self.size, self.corner, self.hud.speed, self.sample)
                changed = True
        assert self._image is not None
        return self._image, changed


def write_mov(frames: Frames, count: int, out: Path, settings: dict, threads: int = 0) -> None:
    """A ProRes 4444 movie with transparency.

    The picture only changes about once a second and every ProRes frame stands alone, so each different picture is
    encoded once and its frame is then repeated without encoding it again. That's about 25 times faster.
    """
    ffmpeg = external.find_tool("ffmpeg", settings)
    assert ffmpeg
    limit = ["-threads", str(threads)] if threads else []
    rate = frames.fps
    color = ["-color_primaries", "bt709", "-color_trc", "bt709", "-colorspace", "bt709"]
    progress = Progress(out.name, count)
    tmp = out.with_name(out.stem + ".part.mov")
    with tempfile.TemporaryDirectory() as work:
        folder = Path(work)
        lines = ["ffconcat version 1.0"]
        pictures = 0
        for n in range(count):
            image, changed = frames.image(n)
            if changed or not pictures:
                pictures += 1
                res = external.run([ffmpeg, "-v", "error", "-y", "-f", "rawvideo", "-pix_fmt", "rgba", "-s", f"{image.width}x{image.height}",
                                    "-framerate", str(rate), "-i", "-", "-vf", "scale=in_range=full:out_range=tv:out_color_matrix=bt709,format=yuva444p10le",
                                    "-c:v", "prores_ks", "-profile:v", "4444", "-vendor", "apl0", "-alpha_bits", "8", "-q:v", "4", *color, *limit,
                                    "-video_track_timescale", str(rate.numerator), str(folder / f"{pictures}.mov")], input=image.tobytes(), capture_output=True)
                if res.returncode:
                    raise SystemExit(f"ffmpeg could not write the overlay: {res.stderr.decode('utf-8', 'replace').strip()[-500:]}")
            lines += [f"file {pictures}.mov", f"duration {float(1 / rate):.9f}"]
            progress.update(n)
        listing = folder / "frames.txt"
        listing.write_text("\n".join(lines) + "\n", encoding="utf-8")
        # Exact, even frame times: adding up rounded ones would make a slightly uneven frame rate.
        ticks = rate.denominator
        res = external.run([ffmpeg, "-v", "error", "-nostdin", "-y", "-f", "concat", "-i", str(listing), "-c", "copy", "-bsf:v",
                            f"setts=pts=N*{ticks}:dts=N*{ticks}:duration={ticks}:time_base=1/{rate.numerator}", *color,
                            "-video_track_timescale", str(rate.numerator), str(tmp)], capture_output=True)
        if res.returncode:
            tmp.unlink(missing_ok=True)
            raise SystemExit(f"ffmpeg could not write the overlay: {res.stderr.decode('utf-8', 'replace').strip()[-500:]}")
    progress.done()
    tmp.replace(out)


def write_pngs(frames: Frames, count: int, folder: Path) -> None:
    import io

    folder.mkdir(parents=True, exist_ok=True)
    for old in folder.glob("hud_[0-9][0-9][0-9][0-9][0-9][0-9].png"):
        old.unlink()
    progress = Progress(folder.name, count)
    data = b""
    for n in range(count):
        image, changed = frames.image(n)
        if changed or not data:
            buf = io.BytesIO()
            image.save(buf, "PNG", compress_level=3)
            data = buf.getvalue()
        (folder / f"hud_{n:06d}.png").write_bytes(data)
        progress.update(n)
    progress.done()


def write_preview(frames: Frames, count: int, out: Path, clip, settings: dict) -> None:
    """The HUD over a frame from the middle of the clip, to check before importing anything."""
    n = count // 2
    back = None
    if clip:
        still = out.with_suffix(".tmp.jpg")
        if external.extract_still(clip.path, clip.info, int(clip.info.fps * clip.info.duration / 2), still, settings):
            with Image.open(still) as im:
                back = im.convert("RGB").resize(frames.size)
        still.unlink(missing_ok=True)
    back = back or Image.new("RGB", frames.size, (70, 84, 98))
    overlay, _ = frames.image(n)
    back.paste(overlay, (0, 0), overlay)
    back.save(out, quality=90)


def check_times(chase: Chase, start: datetime, seconds: float, name: str) -> None:
    end = start + timedelta(seconds=seconds)
    if end < chase.start or start > chase.end:
        fmt = lambda t: chase.local(t).strftime("%Y-%m-%d %H:%M:%S")  # noqa: E731
        raise SystemExit(f"{name} starts at {fmt(start)}, but the chase ran from {fmt(chase.start)} to {fmt(chase.end)}, so there's nothing to show.\n"
                         "If the clip's clock is wrong, give the real start with --start \"YYYY-MM-DD HH:MM:SS\" (local time), or set that "
                         "camera's offset in settings.toml.")


def main(argv: list[str] | None = None) -> int:
    for stream in (sys.stdout, sys.stderr):
        try:
            stream.reconfigure(errors="replace")  # type: ignore[attr-defined]
        except (AttributeError, ValueError):
            pass
    args = build_parser().parse_args(argv)
    settings = load_settings(args.settings)
    if not args.inputs and args.pick:
        args.inputs = pick_files("Choose the chase export (.json)", [("Chase export", "*.json *.gpx")], multiple=False)
        if args.inputs:
            args.inputs += pick_files("Choose the video clips", ext_patterns("Videos", VIDEO_EXTS))
    if not args.inputs:
        say("Drag the app's chase export (the .json file) and your clips onto the .bat file. See README.md.")
        return 1
    try:
        return make(args, settings)
    except ToolMissing as e:
        print(f"\n{e}", file=sys.stderr)
        return 2
    except KeyboardInterrupt:
        print("\nStopped.", file=sys.stderr)
        return 130


def make(args: argparse.Namespace, settings: dict) -> int:
    exports, videos = [], []
    for item in args.inputs:
        p = Path(item.strip().strip('"'))
        if p.suffix.lower() in (".json", ".gpx"):
            exports.append(p)
        elif p.is_dir():
            kinds = {f.suffix.lower() for f in p.iterdir()}
            if kinds & {".json", ".gpx"}:
                exports.append(p)
            if kinds & VIDEO_EXTS:
                videos.append(str(p))
        elif p.suffix.lower() != ".csv":
            videos.append(str(p))
    if not exports:
        say("No chase export among those files. It's the chase-....json file from the app.")
        return 1
    chase = load(exports, settings["timezone"])
    if not isinstance(chase, Chase):
        raise SystemExit("Give one chase at a time (the chase-....json file, not the season file).")
    if not chase.points:
        raise SystemExit("This export has no GPS track in it, so there's nothing to show.")
    files = expand_inputs(videos, VIDEO_EXTS, recursive=False)
    hud = Hud(chase, not args.no_speed, not args.no_place, max(0.0, args.hide_ends))
    fps = standard_rate(Fraction(args.fps)) if args.fps else None
    size = parse_size(args.size) if args.size else None
    given = parse_time(args.start, chase.tz) if args.start else None

    jobs = []
    if files:
        if given and len(files) > 1:
            raise SystemExit("--start works with one clip at a time.")
        for clip in build_clips(files, settings, {files[0].name.lower(): given} if given else {}, {}):
            start = clip.start + timedelta(seconds=parse_offset(args.offset)) if args.offset else clip.start
            jobs.append((clip, start, args.duration or clip.info.duration, fps or standard_rate(clip.info.fps_fraction),
                         size or ((1920, 1080) if clip.info.is_equirect or clip.info.is_insv else (clip.info.width // 2 * 2, clip.info.height // 2 * 2))))
    elif given and args.duration:
        jobs.append((None, given, args.duration, fps or Fraction(30), size or (1920, 1080)))
    else:
        raise SystemExit("Give a video clip along with the chase export (or --start and --duration to make one without a clip).")
    if not jobs:
        raise SystemExit("None of the clips could be read.")

    folder = None
    bad = 0
    for clip, start, seconds, rate, dims in jobs:
        name = clip.path.stem if clip else f"{chase.local(start):%Y%m%d_%H%M%S}"
        try:
            check_times(chase, start, seconds, clip.path.name if clip else "That time")
        except SystemExit as e:
            say(str(e))
            bad += 1
            continue
        folder = Path(args.out) if args.out else (clip.path.parent if clip else (chase.path.parent if chase.path else Path.cwd()))
        folder.mkdir(parents=True, exist_ok=True)
        count = max(1, round(seconds * rate))
        say(f"{name}: starts {chase.local(start):%Y-%m-%d %H:%M:%S %Z}" + (f" ({clip.how})" if clip else "") + f", {seconds:.1f} s, "
            f"{dims[0]}x{dims[1]}, {float(rate):.2f} fps")
        if clip and clip.how.startswith("guessed"):
            say("  This clip doesn't say when it was filmed, so the time is a guess from the file's date. Check the preview, or use --start.")
        make_frames = lambda: Frames(hud, start, rate, dims, args.corner, chase.sample)  # noqa: B023, E731
        write_preview(make_frames(), count, folder / f"{name}_hud_preview.jpg", clip, settings)
        if args.preview:
            continue
        if args.png:
            write_pngs(make_frames(), count, folder / f"{name}_hud_png")
        else:
            write_mov(make_frames(), count, folder / f"{name}_hud.mov", settings, args.threads)
    if folder:
        say(f"\nDone. Results are in {folder}")
        if args.open:
            open_folder(folder)
    return 1 if bad else 0


if __name__ == "__main__":
    sys.exit(main())
