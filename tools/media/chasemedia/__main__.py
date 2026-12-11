"""python -m chasemedia <tool> [files...]"""

from __future__ import annotations

import argparse
import sys

from . import __version__, audio, casekit, flashes, geotag, marksync, sprites
from .external import ToolMissing
from .settings import load_settings

TOOLS = {
    "flashes": (flashes, "Find lightning flashes in videos (timecodes, top 10, stills, Premiere markers)"),
    "sprites": (sprites, "Find possible sprites (brief red flashes above storms) in night videos"),
    "audio": (audio, "Find thunder, hail and loud moments in the sound"),
    "marksync": (marksync, "Line up the app's marks with your video clips"),
    "geotag": (geotag, "Write GPS from the chase track into photos / Lightroom sidecars"),
    "casekit": (casekit, "Download radar, soundings and reports for a chase day"),
}


def build_parser() -> argparse.ArgumentParser:
    p = argparse.ArgumentParser(prog="chasemedia", description="Storm chase media tools.")
    p.add_argument("--version", action="version", version=f"chasemedia {__version__}")
    sub = p.add_subparsers(dest="tool", metavar="TOOL")

    def common(sp: argparse.ArgumentParser) -> None:
        sp.add_argument("--out", help="folder for the results (default: next to the input)")
        sp.add_argument("--settings", help="settings file (default: tools/media/settings.toml)")
        sp.add_argument("--pick", action="store_true", help="show a file chooser when no files are given")
        sp.add_argument("--open", action="store_true", help="open the results folder when done (Windows)")

    for name, (mod, helptext) in TOOLS.items():
        sp = sub.add_parser(name, help=helptext, description=helptext)
        mod.add_arguments(sp)
        common(sp)
    sp = sub.add_parser("check", help="Check that Python packages, ffmpeg and exiftool are ready",
                        description="Check that Python packages, ffmpeg and exiftool are ready")
    sp.add_argument("--settings", help="settings file")
    sp = sub.add_parser("clockoffset", help="Work out a camera's clock offset", description="Work out a camera's clock offset")
    marksync.add_offset_arguments(sp)
    common(sp)
    return p


def check(settings: dict) -> int:
    """Report what's installed. Exit code 0 if everything needed is there."""
    import subprocess

    from .external import HOW_TO_INSTALL, find_tool
    from .settings import default_settings_path

    ok = True
    print(f"Python {sys.version.split()[0]}  ({sys.executable})")
    if sys.version_info < (3, 11):
        print("  Python 3.11 or newer is needed.")
        ok = False
    for mod in ("numpy", "PIL", "requests", "tzdata"):
        try:
            __import__(mod)
            print(f"  {mod}: ok")
        except ImportError:
            print(f"  {mod}: MISSING (run setup.bat again)")
            ok = False
    for name, flag in (("ffmpeg", "-version"), ("ffprobe", "-version"), ("exiftool", "-ver")):
        path = find_tool(name, settings, required=False)
        if not path:
            print(f"{name}: NOT FOUND. {HOW_TO_INSTALL[name]}")
            ok = False
            continue
        try:
            out = subprocess.run([path, flag], capture_output=True, timeout=30).stdout.decode("utf-8", "replace")
            first = out.strip().splitlines()[0] if out.strip() else "?"
        except (OSError, subprocess.SubprocessError) as e:
            first = f"could not run ({e})"
            ok = False
        print(f"{name}: {first[:70]}  ({path})")
    sp = default_settings_path()
    print(f"Settings: {sp}" + ("" if sp.is_file() else "  (not created yet; using defaults)"))
    print("\nAll set." if ok else "\nSomething is missing (see above).")
    return 0 if ok else 1


def main(argv: list[str] | None = None) -> int:
    for stream in (sys.stdout, sys.stderr):
        try:
            stream.reconfigure(errors="replace")  # type: ignore[attr-defined]
        except (AttributeError, ValueError):
            pass
    parser = build_parser()
    args = parser.parse_args(argv)
    if not args.tool:
        parser.print_help()
        return 1
    settings = load_settings(args.settings)
    try:
        if args.tool == "check":
            return check(settings)
        if args.tool == "clockoffset":
            return marksync.offset_main(args, settings)
        return TOOLS[args.tool][0].main(args, settings)
    except ToolMissing as e:
        print(f"\n{e}", file=sys.stderr)
        return 2
    except KeyboardInterrupt:
        print("\nStopped.", file=sys.stderr)
        return 130


if __name__ == "__main__":
    sys.exit(main())
