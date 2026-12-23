"""Draws the stand-in photos in sample/photos (simple painted skies, clearly marked as samples). Run: python make_photos.py"""

import math
import random
import sys
from datetime import datetime
from pathlib import Path

from PIL import Image, ImageDraw, ImageFilter

HERE = Path(__file__).resolve().parent
sys.path.insert(0, str(HERE.parent.parent))
from wrapped import theme  # noqa: E402

SKIES = [((38, 52, 74), (232, 170, 96)), ((24, 40, 44), (150, 176, 150)), ((14, 16, 34), (110, 84, 128))]
TIMES = ["2026:06:09 17:42:00", "2026:06:09 18:44:00", "2026:06:09 19:34:30"]
SIZES = [(1600, 1200), (1200, 1600), (1600, 1067)]


def main() -> None:
    (HERE / "photos").mkdir(exist_ok=True)
    for i, ((top, low), when, (w, h)) in enumerate(zip(SKIES, TIMES, SIZES), 1):
        rnd = random.Random(i)
        im = Image.new("RGB", (w, h))
        d = ImageDraw.Draw(im)
        for y in range(h):
            f = min(1, y / (h * 0.78)) ** 2
            d.line((0, y, w, y), fill=tuple(round(a + (b - a) * f) for a, b in zip(top, low)))
        cloud = Image.new("L", (w, h))
        cd = ImageDraw.Draw(cloud)
        for _ in range(160):
            x, y, r = rnd.gauss(w * 0.5, w * 0.2), rnd.gauss(h * 0.34, h * 0.1), rnd.uniform(40, 150)
            cd.ellipse((x - r * 1.6, y - r * 0.6, x + r * 1.6, y + r * 0.6), fill=rnd.randint(120, 235))
        im.paste(tuple(c // 2 for c in top), (0, 0), cloud.filter(ImageFilter.GaussianBlur(26)))
        d = ImageDraw.Draw(im)
        ground = [(0, h)] + [(x, h * 0.8 + 8 * math.sin(x / 190 + i)) for x in range(0, w + 40, 40)] + [(w, h)]
        d.polygon(ground, fill=(22, 26, 20))
        d.text((w / 2, h * 0.9), f"SAMPLE PHOTO {i}", font=theme.font(64, "Bold"), fill=(230, 230, 230), anchor="mm")
        exif = Image.Exif()
        exif[306] = when
        exif.get_ifd(0x8769)[36867] = when
        exif.get_ifd(0x8769)[36881] = "-05:00"
        assert datetime.strptime(when, "%Y:%m:%d %H:%M:%S")
        im.save(HERE / "photos" / f"sample_photo_{i}.jpg", quality=82, exif=exif)


if __name__ == "__main__":
    main()
