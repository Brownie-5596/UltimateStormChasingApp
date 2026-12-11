"""Timecodes: seconds <-> HH:MM:SS:FF and readable times."""

from __future__ import annotations

import math


def nominal_timebase(fps: float) -> tuple[int, bool]:
    """Premiere-style timebase: (whole frames per second, is NTSC 1000/1001 rate)."""
    if fps <= 0:
        return 30, False
    rounded = round(fps)
    ntsc = abs(fps - rounded * 1000 / 1001) < 0.005 and abs(fps - rounded) > 0.005
    return max(1, rounded), ntsc


def seconds_to_frame(seconds: float, fps: float) -> int:
    return max(0, int(math.floor(seconds * fps + 1e-6)))


def frame_to_timecode(frame: int, fps: float) -> str:
    """Non-drop-frame SMPTE timecode HH:MM:SS:FF using the nominal timebase (as Premiere shows)."""
    tb, _ = nominal_timebase(fps)
    ff = frame % tb
    total = frame // tb
    return f"{total // 3600:02d}:{total // 60 % 60:02d}:{total % 60:02d}:{ff:02d}"


def seconds_to_timecode(seconds: float, fps: float) -> str:
    return frame_to_timecode(seconds_to_frame(seconds, fps), fps)


def timecode_to_frames(tc: str, fps: float) -> int:
    """Parse HH:MM:SS:FF (or HH:MM:SS;FF) into a frame count at the nominal timebase."""
    tb, _ = nominal_timebase(fps)
    parts = tc.replace(";", ":").replace(".", ":").split(":")
    if len(parts) != 4:
        raise ValueError(f"not a timecode: {tc!r}")
    h, m, s, f = (int(p) for p in parts)
    return ((h * 60 + m) * 60 + s) * tb + f


def add_timecode(start_tc: str | None, frame: int, fps: float) -> str | None:
    """Source timecode of ``frame`` for a clip whose first frame is ``start_tc``."""
    if not start_tc:
        return None
    try:
        base = timecode_to_frames(start_tc, fps)
    except ValueError:
        return None
    tb, _ = nominal_timebase(fps)
    return frame_to_timecode((base + frame) % (24 * 3600 * tb), fps)


def readable(seconds: float) -> str:
    """H:MM:SS.s, or M:SS.s for under an hour."""
    seconds = max(0.0, seconds)
    h = int(seconds // 3600)
    m = int(seconds // 60 % 60)
    s = seconds - h * 3600 - m * 60
    if h:
        return f"{h}:{m:02d}:{s:04.1f}"
    return f"{m}:{s:04.1f}"
