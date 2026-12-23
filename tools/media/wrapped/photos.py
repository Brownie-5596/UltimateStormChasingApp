"""Choosing and cropping the photos."""

from __future__ import annotations

from dataclasses import dataclass
from datetime import datetime
from pathlib import Path

from PIL import Image, ImageFilter, ImageOps

from chasemedia.chase import parse_time
from chasemedia.common import RAW_EXTS, say

USABLE = {".jpg", ".jpeg", ".png", ".tif", ".tiff", ".webp", ".heic", ".heif", ".hif"}

try:  # iPhone photos (.heic); the tool still works without it
    from pillow_heif import register_heif_opener

    register_heif_opener()
    HEIC = True
except ImportError:
    HEIC = False


@dataclass
class Photo:
    path: Path
    time: datetime | None
    caption: str = ""


def _taken(im: Image.Image, tz: str) -> datetime | None:
    exif = im.getexif()
    sub = exif.get_ifd(0x8769)
    value = sub.get(36867) or exif.get(306)
    if not value:
        return None
    try:
        return parse_time(str(value).strip("\x00 ") + str(sub.get(36881) or ""), tz)
    except (ValueError, SystemExit):
        return None


def find(items: list[Path], tz: str, app_photos: dict[str, dict] | None = None) -> list[Photo]:
    """The photos in these files and folders, oldest first (photos without a time go last, by name)."""
    files: list[Path] = []
    for p in items:
        files += sorted(f for f in p.iterdir() if f.is_file()) if p.is_dir() else [p]
    out: list[Photo] = []
    raws = 0
    for f in files:
        ext = f.suffix.lower()
        if ext in RAW_EXTS:
            raws += 1
            continue
        if ext not in USABLE or f.name.startswith("._"):
            continue
        if ext in (".heic", ".heif", ".hif") and not HEIC:
            say(f"  Skipped {f.name}: iPhone .heic photos need one more package (run the .bat again, or: pip install pillow-heif)")
            continue
        try:
            with Image.open(f) as im:
                t = _taken(im, tz)
        except (OSError, ValueError) as e:
            say(f"  Skipped {f.name}: {e}")
            continue
        info = (app_photos or {}).get(f.name) or {}
        out.append(Photo(f, t, str(info.get("caption") or "")))
    if raws:
        say(f"  {raws} raw photos skipped. Export the ones you want from Lightroom as JPEG first.")
    far = datetime.max.replace(tzinfo=parse_time(0).tzinfo)
    out.sort(key=lambda p: (p.time or far, p.path.name.lower()))
    return out


def open_photo(path: Path) -> Image.Image:
    with Image.open(path) as im:
        return ImageOps.exif_transpose(im).convert("RGB")


def fill(im: Image.Image, size: tuple[int, int]) -> Image.Image:
    """Cropped to fill the frame, keeping the middle."""
    return ImageOps.fit(im, size, Image.LANCZOS)


def whole(im: Image.Image, size: tuple[int, int]) -> Image.Image:
    """The whole photo, with a blurred copy of it behind."""
    back = ImageOps.fit(im, (max(1, size[0] // 8), max(1, size[1] // 8)), Image.BILINEAR).filter(ImageFilter.GaussianBlur(6))
    back = Image.blend(back.resize(size, Image.BICUBIC), Image.new("RGB", size, (0, 0, 0)), 0.45)
    front = ImageOps.contain(im, size, Image.LANCZOS)
    back.paste(front, ((size[0] - front.width) // 2, (size[1] - front.height) // 2))
    return back
