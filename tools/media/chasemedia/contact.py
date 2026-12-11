"""Contact sheets: a grid of stills with a caption under each."""

from __future__ import annotations

import math
from pathlib import Path

from PIL import Image, ImageDraw, ImageFont


def _font(size: int) -> ImageFont.ImageFont:
    for name in ("arial.ttf", "segoeui.ttf", "DejaVuSans.ttf"):
        try:
            return ImageFont.truetype(name, size)
        except OSError:
            continue
    try:
        return ImageFont.load_default(size=size)
    except TypeError:
        return ImageFont.load_default()


def contact_sheet(
    images: list[tuple[Path, str]],
    out_path: Path,
    title: str = "",
    thumb_width: int = 480,
    columns: int | None = None,
) -> Path | None:
    """Make a grid image from (image path, caption) pairs. Returns None if no images could be read."""
    thumbs: list[tuple[Image.Image, str]] = []
    for path, caption in images:
        try:
            with Image.open(path) as im:
                im = im.convert("RGB")
                h = max(1, round(im.height * thumb_width / im.width))
                thumbs.append((im.resize((thumb_width, h), Image.LANCZOS), caption))
        except (OSError, ValueError):
            continue
    if not thumbs:
        return None
    n = len(thumbs)
    cols = columns or min(5 if thumbs[0][0].width / max(1, thumbs[0][0].height) < 1.9 else 3, n)
    cols = max(1, min(cols, n))
    rows = math.ceil(n / cols)
    cap_h = 34
    title_h = 50 if title else 0
    pad = 8
    cell_h = max(t.height for t, _ in thumbs) + cap_h
    sheet = Image.new("RGB", (cols * (thumb_width + pad) + pad, title_h + rows * (cell_h + pad) + pad), (18, 18, 22))
    draw = ImageDraw.Draw(sheet)
    if title:
        draw.text((pad + 4, 12), title, fill=(235, 235, 235), font=_font(24))
    font = _font(18)
    for i, (thumb, caption) in enumerate(thumbs):
        r, c = divmod(i, cols)
        x = pad + c * (thumb_width + pad)
        y = title_h + pad + r * (cell_h + pad)
        sheet.paste(thumb, (x, y))
        draw.text((x + 4, y + thumb.height + 6), caption, fill=(255, 220, 120), font=font)
    sheet.save(out_path, quality=90)
    return out_path
