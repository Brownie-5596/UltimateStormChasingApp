"""Fonts, colors and text drawing shared by the recap slides and the HUD."""

from __future__ import annotations

from datetime import datetime
from functools import lru_cache
from pathlib import Path

from PIL import Image, ImageDraw, ImageFont

FONTS = Path(__file__).resolve().parent / "fonts"

BG = (11, 16, 22)
PANEL = (22, 30, 40)
LINE = (58, 70, 84)
TEXT = (244, 246, 248)
MUTED = (160, 173, 187)
ACCENT = (255, 190, 60)
ROUTE = (90, 205, 255)
STORM = (255, 92, 138)

# The same colors as the app's map (NWSHazardColors), which are the N W S's own.
EVENT_COLORS = {
    "Tornado Warning": "#FF0000", "Extreme Wind Warning": "#FF8C00", "Severe Thunderstorm Warning": "#FFA500",
    "Flash Flood Warning": "#8B0000", "Snow Squall Warning": "#C71585", "Dust Storm Warning": "#FFE4C4",
    "Blizzard Warning": "#FF4500", "Winter Storm Warning": "#FF69B4", "Ice Storm Warning": "#8B008B",
    "Lake Effect Snow Warning": "#008B8B", "Extreme Cold Warning": "#0000FF", "Wind Chill Warning": "#B0C4DE",
    "High Wind Warning": "#DAA520", "Red Flag Warning": "#FF1493", "Flood Warning": "#00FF00",
    "Special Marine Warning": "#FFA500", "Freeze Warning": "#483D8B", "Hard Freeze Warning": "#9400D3",
}
REPORT_COLORS = {"tornado": (255, 60, 60), "funnelCloud": (255, 130, 130), "wallCloud": (255, 160, 160), "hail": (95, 220, 120),
                 "windGust": (120, 170, 255), "windDamage": (120, 170, 255), "flashFlood": (60, 190, 170), "flood": (60, 190, 170),
                 "heavyRain": (60, 190, 170), "snow": (190, 220, 255)}


def event_color(event: str) -> tuple[int, int, int]:
    h = EVENT_COLORS.get(event, "#FF6347")
    return int(h[1:3], 16), int(h[3:5], 16), int(h[5:7], 16)


def readable(color: tuple[int, int, int], floor: int = 120) -> tuple[int, int, int]:
    """A brighter version of a dark color, for lines and dots on the dark background."""
    lum = 0.299 * color[0] + 0.587 * color[1] + 0.114 * color[2]
    if lum >= floor * 0.62:
        return color
    f = min(0.55, (floor - lum) / 255 + 0.15)
    return tuple(round(c + (255 - c) * f) for c in color)  # type: ignore[return-value]


def ink_on(color: tuple[int, int, int]) -> tuple[int, int, int]:
    """White or black text for a colored bar: white wherever it reads well (at least 3.9 to 1, for big bold text)."""
    lin = [((c / 255 + 0.055) / 1.055) ** 2.4 if c > 10 else c / 255 / 12.92 for c in color]
    lum = 0.2126 * lin[0] + 0.7152 * lin[1] + 0.0722 * lin[2]
    return (255, 255, 255) if 1.05 / (lum + 0.05) >= 3.9 else (0, 0, 0)


@lru_cache(maxsize=128)
def font(size: int, weight: str = "SemiBold") -> ImageFont.FreeTypeFont:
    return ImageFont.truetype(str(FONTS / f"BarlowCondensed-{weight}.ttf"), max(6, int(size)))


def width(text: str, f: ImageFont.FreeTypeFont) -> float:
    return f.getlength(text)


def wrap(text: str, f: ImageFont.FreeTypeFont, max_width: float, max_lines: int = 99) -> list[str]:
    """Lines that fit ``max_width``; the last one ends in … when the text had to be cut."""
    lines: list[str] = []
    line = ""
    words = text.split()
    i = 0
    while i < len(words):
        w = words[i]
        trial = f"{line} {w}".strip()
        if width(trial, f) <= max_width:
            line = trial
        elif line:
            lines.append(line)
            line = ""
            continue
        else:  # one word wider than the line: split it
            k = len(w)
            while k > 1 and width(w[:k], f) > max_width:
                k -= 1
            lines.append(w[:k])
            words[i] = w[k:]
            continue
        i += 1
    if line:
        lines.append(line)
    if len(lines) > max_lines:
        last = lines[max_lines - 1]
        while last and width(last + "…", f) > max_width:
            last = last[:-1]
        lines = lines[: max_lines - 1] + [last.rstrip() + "…"]
    return lines


def fit(text: str, size: int, max_width: float, weight: str = "Bold", smallest: int = 18) -> ImageFont.FreeTypeFont:
    """The biggest font up to ``size`` that keeps ``text`` on one line."""
    while size > smallest and width(text, font(size, weight)) > max_width:
        size -= 2
    return font(size, weight)


def line_height(f: ImageFont.FreeTypeFont) -> int:
    return round(f.size * 1.08)


def gradient(img: Image.Image, top: int, bottom: int, start_alpha: int, end_alpha: int, color=BG) -> None:
    """Fades ``color`` in between two rows, in place."""
    top, bottom = max(0, top), min(img.height, bottom)
    if bottom <= top:
        return
    ramp = Image.new("L", (1, bottom - top))
    n = max(1, bottom - top - 1)
    ramp.putdata([round(start_alpha + (end_alpha - start_alpha) * y / n) for y in range(bottom - top)])
    img.paste(Image.new("RGB", (img.width, bottom - top), color), (0, top), ramp.resize((img.width, bottom - top)))


def clock(t: datetime, seconds: bool = False) -> str:
    """'6:42 PM' (no leading zero, on Windows too)."""
    return t.strftime("%I:%M:%S %p" if seconds else "%I:%M %p").lstrip("0")


def day(t: datetime, year: bool = True) -> str:
    return f"{t:%A}, {t:%B} {t.day}" + (f", {t.year}" if year else "")


def duration(seconds: float) -> str:
    m = round(seconds / 60)
    return f"{m} min" if m < 60 else f"{m // 60} h" if m % 60 == 0 else f"{m // 60} h {m % 60} min"


def number(v: float, digits: int = 2) -> str:
    s = f"{v:.{digits}f}"
    return s.rstrip("0").rstrip(".") if "." in s else s


def draw_text(d: ImageDraw.ImageDraw, xy: tuple[float, float], text: str, f: ImageFont.FreeTypeFont, fill=TEXT, anchor: str = "la",
              halo: int = 0, halo_fill=BG) -> None:
    d.text(xy, text, font=f, fill=fill, anchor=anchor, stroke_width=halo, stroke_fill=halo_fill if halo else None)
