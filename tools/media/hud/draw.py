"""Drawing one HUD picture (transparent everywhere except the panel)."""

from __future__ import annotations

import math

from PIL import Image, ImageDraw

from wrapped import theme
from wrapped.theme import ACCENT, MUTED, TEXT, draw_text, font, ink_on, readable, wrap

from .state import State, compass

CORNERS = ("bottom-left", "bottom-right", "top-left", "top-right")
PANEL = (8, 12, 18, 178)
WIDTH = 600  # at 1080 lines


def render(s: State, size: tuple[int, int], corner: str = "bottom-left", speed: bool = True, sample: bool = False) -> Image.Image:
    k = min(size) / 1080
    u = lambda v: round(v * k)  # noqa: E731
    img = Image.new("RGBA", size, (0, 0, 0, 0))
    d = ImageDraw.Draw(img)
    w = min(u(WIDTH), size[0] - u(80))
    pad = u(28)
    inner = w - 2 * pad

    # Work out each block's height first, then draw from the top.
    bar = u(66)
    blocks = [("time", u(62))]
    if s.place or not s.gps:
        blocks.append(("place", u(44)))
    if speed and s.gps:
        blocks.append(("speed", u(136)))
    if s.weather:
        blocks.append(("weather", u(118)))
    body = sum(h for _, h in blocks) + pad
    total = body + len(s.warnings) * (bar + u(10)) + (u(46) if sample else 0)
    margin = u(48)
    x = margin if corner.endswith("left") else size[0] - margin - w
    y = margin if corner.startswith("top") else size[1] - margin - total

    if sample:
        f = font(u(26), "Bold")
        d.rounded_rectangle((x, y, x + theme.width("SAMPLE DATA", f) + u(28), y + u(36)), u(8), fill=(255, 255, 255, 235))
        draw_text(d, (x + u(14), y + u(18)), "SAMPLE DATA", f, (0, 0, 0), "lm")
        y += u(46)
    for a in s.warnings:
        color = readable(theme.event_color(a.event))
        ink = ink_on(color)
        d.rounded_rectangle((x, y, x + w, y + bar), u(12), fill=(*color, 240))
        right = " · ".join(t for t in (a.tag, f"until {a.until}" if a.until else "") if t)
        rf = font(u(26), "SemiBold")
        rw = theme.width(right, rf)
        name = a.event.replace("Severe Thunderstorm", "Severe T-Storm").upper()
        nf = theme.fit(name, u(42), inner - rw - u(14), "ExtraBold", 8)
        draw_text(d, (x + pad, y + bar / 2), name, nf, ink, "lm")
        draw_text(d, (x + w - pad, y + bar / 2), right, rf, ink, "rm")
        y += bar + u(10)

    d.rounded_rectangle((x, y, x + w, y + body), u(18), fill=PANEL)
    y += pad // 2
    left = x + pad
    for name, h in blocks:
        if name == "time":
            draw_text(d, (left, y + h / 2), s.time, font(u(46), "Bold"), TEXT, "lm")
            draw_text(d, (x + w - pad, y + h / 2), s.date, font(u(28), "SemiBold"), MUTED, "rm")
        elif name == "place":
            f = font(u(34), "SemiBold")
            draw_text(d, (left, y + h / 2), wrap(s.place, f, inner, 1)[0] if s.gps else "No GPS", f, ACCENT if s.gps else MUTED, "lm")
        elif name == "speed":
            base = y + h - u(22)
            vf = font(u(132), "ExtraBold")
            value = "--" if s.mph is None else str(s.mph)
            # Right-aligned in room for two digits, so nothing jumps around as the speed changes.
            end = left + max(theme.width("88", vf), theme.width(value, vf))
            draw_text(d, (end, base), value, vf, TEXT, "rs")
            draw_text(d, (end + u(14), base), "mph", font(u(44), "Bold"), MUTED, "ls")
            if s.heading is not None:
                r = u(44)
                cx, cy = x + w - pad - r, y + h / 2 + u(2)
                d.ellipse((cx - r, cy - r, cx + r, cy + r), outline=(*MUTED, 255), width=max(2, u(4)))
                a = math.radians(s.heading)
                tip = lambda ang, q: (cx + math.sin(a + ang) * q, cy - math.cos(a + ang) * q)  # noqa: E731
                d.polygon([tip(0, r * 0.74), tip(2.5, r * 0.62), tip(math.pi, r * 0.25), tip(-2.5, r * 0.62)], fill=(*ACCENT, 255))
                draw_text(d, (cx - r - u(18), base - u(38)), compass(s.heading), font(u(54), "ExtraBold"), TEXT, "rs")
                draw_text(d, (cx - r - u(18), base), f"{s.heading}°", font(u(34), "SemiBold"), MUTED, "rs")
        elif name == "weather":
            d.line((left, y + u(4), x + w - pad, y + u(4)), fill=(255, 255, 255, 60), width=max(1, u(2)))
            col = inner / 3
            for i, (label, value) in enumerate(s.weather[:3]):
                draw_text(d, (left + i * col, y + u(16)), label, font(u(23), "Bold"), MUTED)
                draw_text(d, (left + i * col, y + u(40)), value, theme.fit(value, u(42), col - u(10), "Bold", 8), TEXT)
            draw_text(d, (left, y + h - u(8)), s.weather_age, font(u(22), "Medium"), MUTED, "ls")
        y += h
    return img
