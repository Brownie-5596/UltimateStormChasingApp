"""Small helpers shared by the tools: file lists, output folders, progress, file pickers."""

from __future__ import annotations

import os
import sys
import time
from pathlib import Path
from typing import Iterable

VIDEO_EXTS = {".mp4", ".mov", ".m4v", ".insv", ".mts", ".m2ts", ".avi", ".mkv", ".lrv", ".360"}
AUDIO_EXTS = {".wav", ".m4a", ".mp3", ".aac", ".flac", ".ogg"}
PHOTO_EXTS = {".arw", ".jpg", ".jpeg", ".tif", ".tiff", ".dng", ".heic", ".hif", ".cr2", ".nef", ".png"}
RAW_EXTS = {".arw", ".cr2", ".cr3", ".nef", ".orf", ".raf", ".rw2", ".dng"}


def say(msg: str = "") -> None:
    """Print without crashing on consoles that can't show some characters."""
    try:
        print(msg, flush=True)
    except UnicodeEncodeError:
        print(msg.encode("ascii", "replace").decode("ascii"), flush=True)


def expand_inputs(items: Iterable[str], exts: set[str], recursive: bool = True) -> list[Path]:
    """Files from a mix of files and folders, filtered by extension, in a stable order."""
    out: list[Path] = []
    seen: set[Path] = set()
    for item in items:
        p = Path(item.strip().strip('"'))
        if p.is_dir():
            it = p.rglob("*") if recursive else p.glob("*")
            files = sorted(f for f in it if f.is_file() and f.suffix.lower() in exts)
        elif p.is_file():
            files = [p] if p.suffix.lower() in exts else []
        else:
            say(f"Not found: {p}")
            files = []
        for f in files:
            r = f.resolve()
            if r not in seen and not f.name.startswith("._"):
                seen.add(r)
                out.append(f)
    return out


def output_dir(source: Path, suffix: str, out: str | None) -> Path:
    """Where a tool's results go: --out if given, else next to the source file."""
    if out:
        d = Path(out)
        if d.exists() and not d.is_dir():
            raise SystemExit(f"--out must be a folder: {d}")
        d = d / f"{source.stem}_{suffix}"
    else:
        d = source.parent / f"{source.stem}_{suffix}"
    d.mkdir(parents=True, exist_ok=True)
    return d


class Progress:
    """Prints 'label: 42%' at most every couple of seconds."""

    def __init__(self, label: str, total: float, every: float = 2.0):
        self.label = label
        self.total = total
        self.every = every
        self.last = 0.0
        self.start = time.monotonic()

    def update(self, done: float) -> None:
        now = time.monotonic()
        if now - self.last < self.every or self.total <= 0:
            return
        self.last = now
        pct = min(100.0, 100.0 * done / self.total)
        elapsed = now - self.start
        eta = ""
        if pct > 1:
            remaining = elapsed * (100 - pct) / pct
            eta = f", about {int(remaining // 60)}m {int(remaining % 60)}s left"
        sys.stdout.write(f"\r  {self.label}: {pct:5.1f}%{eta}      ")
        sys.stdout.flush()

    def done(self) -> None:
        elapsed = time.monotonic() - self.start
        sys.stdout.write(f"\r  {self.label}: done in {int(elapsed // 60)}m {int(elapsed % 60)}s            \n")
        sys.stdout.flush()


def pick_files(title: str, patterns: list[tuple[str, str]], multiple: bool = True) -> list[str]:
    """Show a Windows 'open file' dialog. Returns [] if cancelled or no display."""
    try:
        import tkinter as tk
        from tkinter import filedialog
    except ImportError:
        return []
    try:
        root = tk.Tk()
    except Exception:
        return []
    root.withdraw()
    root.attributes("-topmost", True)
    try:
        if multiple:
            chosen = filedialog.askopenfilenames(title=title, filetypes=patterns)
        else:
            one = filedialog.askopenfilename(title=title, filetypes=patterns)
            chosen = (one,) if one else ()
    finally:
        root.destroy()
    return list(chosen)


def pick_folder(title: str) -> str | None:
    try:
        import tkinter as tk
        from tkinter import filedialog
    except ImportError:
        return None
    try:
        root = tk.Tk()
    except Exception:
        return None
    root.withdraw()
    root.attributes("-topmost", True)
    try:
        chosen = filedialog.askdirectory(title=title)
    finally:
        root.destroy()
    return chosen or None


def ext_patterns(label: str, exts: set[str]) -> list[tuple[str, str]]:
    pats = " ".join(sorted(f"*{e}" for e in exts))
    return [(label, pats), ("All files", "*.*")]


def open_folder(path: Path) -> None:
    """Open a folder in Explorer (Windows only; silently does nothing elsewhere)."""
    if os.name == "nt":
        try:
            os.startfile(str(path))  # type: ignore[attr-defined]
        except OSError:
            pass
