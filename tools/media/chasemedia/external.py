"""Finding and running ffmpeg, ffprobe and exiftool."""

from __future__ import annotations

import json
import os
import shutil
import subprocess
import sys
from dataclasses import dataclass, field
from fractions import Fraction
from pathlib import Path
from typing import Iterator

import numpy as np

from .settings import TOOLS_DIR

# Hide the console window that subprocesses would otherwise open on Windows.
_NO_WINDOW = getattr(subprocess, "CREATE_NO_WINDOW", 0)


class ToolMissing(RuntimeError):
    """A required program (ffmpeg, ffprobe, exiftool) could not be found."""


HOW_TO_INSTALL = {
    "ffmpeg": "Install it with:  winget install Gyan.FFmpeg   (then open a new window)",
    "ffprobe": "It comes with ffmpeg:  winget install Gyan.FFmpeg   (then open a new window)",
    "exiftool": "Install it with:  winget install OliverBetz.ExifTool   (then open a new window)",
}


def find_tool(name: str, settings: dict | None = None, required: bool = True) -> str | None:
    """Return the path of ``name`` (ffmpeg, ffprobe or exiftool).

    Looks in: the settings file, the CHASEMEDIA_<NAME> environment variable, tools/media/bin/,
    then the PATH.
    """
    configured = ""
    if settings:
        configured = settings.get("programs", {}).get(name, "") or ""
    candidates: list[str] = []
    if configured:
        candidates.append(os.path.expanduser(configured))
    env = os.environ.get(f"CHASEMEDIA_{name.upper()}")
    if env:
        candidates.append(env)
    bin_dir = TOOLS_DIR / "bin"
    candidates += [str(bin_dir / f"{name}.exe"), str(bin_dir / name)]
    for c in candidates:
        if c and Path(c).is_file():
            return c
    found = shutil.which(name)
    if found:
        return found
    if required:
        extra = ""
        if name == "exiftool" and (bin_dir / "exiftool(-k).exe").is_file():
            extra = "\nFound 'exiftool(-k).exe' in tools\\media\\bin: rename it to 'exiftool.exe'."
        raise ToolMissing(f"Could not find {name}. {HOW_TO_INSTALL.get(name, '')}{extra}")
    return None


def run(args: list[str], **kw) -> subprocess.CompletedProcess:
    kw.setdefault("creationflags", _NO_WINDOW)
    return subprocess.run(args, **kw)


# --------------------------------------------------------------------------------------------
# ffprobe
# --------------------------------------------------------------------------------------------


@dataclass
class MediaInfo:
    path: Path
    duration: float = 0.0
    width: int = 0
    height: int = 0
    fps: float = 0.0
    fps_fraction: Fraction = Fraction(0)
    video_streams: int = 0
    has_audio: bool = False
    audio_rate: int = 48000
    audio_channels: int = 2
    tags: dict = field(default_factory=dict)
    spherical: bool = False
    timecode: str | None = None  # source timecode (e.g. iPhone clips start at time of day)

    @property
    def is_equirect(self) -> bool:
        return self.width > 0 and self.height > 0 and abs(self.width / self.height - 2.0) < 0.03

    @property
    def is_insv(self) -> bool:
        return self.path.suffix.lower() == ".insv"


def _parse_rate(s: str | None) -> Fraction:
    if not s or s in ("0/0", "0"):
        return Fraction(0)
    try:
        return Fraction(s)
    except (ValueError, ZeroDivisionError):
        return Fraction(0)


def probe(path: str | os.PathLike, settings: dict | None = None) -> MediaInfo:
    ffprobe = find_tool("ffprobe", settings)
    res = run(
        [ffprobe, "-v", "error", "-print_format", "json", "-show_format", "-show_streams", str(path)],
        capture_output=True,
    )
    if res.returncode != 0:
        msg = res.stderr.decode("utf-8", "replace").strip()
        raise RuntimeError(f"ffprobe could not read {path}: {msg}")
    data = json.loads(res.stdout.decode("utf-8", "replace") or "{}")
    info = MediaInfo(path=Path(path))
    fmt = data.get("format", {})
    try:
        info.duration = float(fmt.get("duration") or 0)
    except ValueError:
        info.duration = 0.0
    tags: dict = {}
    for k, v in (fmt.get("tags") or {}).items():
        tags[k.lower()] = v
    first_video = None
    for s in data.get("streams", []):
        kind = s.get("codec_type")
        if kind == "video" and s.get("disposition", {}).get("attached_pic"):
            continue
        if kind == "video":
            info.video_streams += 1
            if first_video is None:
                first_video = s
        elif kind == "audio" and not info.has_audio:
            info.has_audio = True
            try:
                info.audio_rate = int(s.get("sample_rate") or 48000)
            except ValueError:
                pass
            info.audio_channels = int(s.get("channels") or 2)
        elif kind == "data" and s.get("codec_tag_string") == "tmcd":
            tc = (s.get("tags") or {}).get("timecode")
            if tc:
                info.timecode = tc
        for k, v in (s.get("tags") or {}).items():
            tags.setdefault(k.lower(), v)
    if first_video is not None:
        info.width = int(first_video.get("width") or 0)
        info.height = int(first_video.get("height") or 0)
        rotation = 0
        for sd in first_video.get("side_data_list", []) or []:
            if "rotation" in sd:
                try:
                    rotation = int(sd["rotation"])
                except (TypeError, ValueError):
                    pass
            if "spherical" in str(sd.get("side_data_type", "")).lower():
                info.spherical = True
        if abs(rotation) in (90, 270):
            info.width, info.height = info.height, info.width
        rate = _parse_rate(first_video.get("avg_frame_rate"))
        if rate == 0:
            rate = _parse_rate(first_video.get("r_frame_rate"))
        info.fps_fraction = rate
        info.fps = float(rate) if rate else 0.0
        if not info.duration:
            try:
                info.duration = float(first_video.get("duration") or 0)
            except ValueError:
                pass
        vt = (first_video.get("tags") or {}).get("timecode")
        if vt and not info.timecode:
            info.timecode = vt
    if not info.timecode and tags.get("timecode"):
        info.timecode = tags["timecode"]
    info.tags = tags
    return info


# --------------------------------------------------------------------------------------------
# ffmpeg frame and audio readers
# --------------------------------------------------------------------------------------------


def analysis_size(info: MediaInfo, width: int) -> tuple[int, int]:
    """Small analysis size keeping the aspect ratio (even numbers, as ffmpeg likes)."""
    if info.width <= 0 or info.height <= 0:
        return width, (width * 9 // 16) // 2 * 2
    w = min(width, info.width)
    w -= w % 2
    h = max(2, int(round(w * info.height / info.width / 2)) * 2)
    return w, h


def _hwaccel_args(settings: dict | None) -> list[str]:
    hw = (settings or {}).get("programs", {}).get("hwaccel", "")
    return ["-hwaccel", hw] if hw else []


def read_frames(
    path: str | os.PathLike,
    info: MediaInfo,
    width: int,
    height: int,
    pix_fmt: str = "gray",
    settings: dict | None = None,
) -> Iterator[np.ndarray]:
    """Yield decoded frames as numpy arrays at a constant frame rate (``info.fps``).

    Frames are scaled down to ``width`` x ``height`` for speed. For raw .insv files with two
    video streams (one per lens) the two lenses are placed side by side.
    """
    ffmpeg = find_tool("ffmpeg", settings)
    channels = {"gray": 1, "rgb24": 3}[pix_fmt]
    pre = _hwaccel_args(settings)
    fps = info.fps_fraction if info.fps_fraction else Fraction(30)
    args = [ffmpeg, "-v", "error", "-nostdin", *pre, "-i", str(path)]
    if info.is_insv and info.video_streams >= 2:
        half = max(2, width // 2 // 2 * 2)
        flt = (
            f"[0:v:0]scale={half}:{height}[a];[0:v:1]scale={half}:{height}[b];"
            f"[a][b]hstack=inputs=2,fps={fps},format={pix_fmt}[out]"
        )
        width = half * 2
        args += ["-filter_complex", flt, "-map", "[out]"]
    else:
        args += ["-map", "0:v:0", "-vf", f"fps={fps},scale={width}:{height}:flags=area,format={pix_fmt}"]
    args += ["-an", "-sn", "-dn", "-f", "rawvideo", "-pix_fmt", pix_fmt, "-"]
    frame_bytes = width * height * channels
    proc = subprocess.Popen(
        args, stdout=subprocess.PIPE, stderr=subprocess.PIPE, creationflags=_NO_WINDOW, bufsize=frame_bytes * 8
    )
    try:
        assert proc.stdout is not None
        while True:
            buf = proc.stdout.read(frame_bytes)
            if not buf or len(buf) < frame_bytes:
                break
            arr = np.frombuffer(buf, dtype=np.uint8)
            if channels == 1:
                yield arr.reshape(height, width)
            else:
                yield arr.reshape(height, width, channels)
    finally:
        if proc.stdout:
            proc.stdout.close()
        err = proc.stderr.read().decode("utf-8", "replace") if proc.stderr else ""
        proc.wait()
        if proc.returncode not in (0, None) and "Broken pipe" not in err and err.strip():
            print(f"ffmpeg warning: {err.strip()[:500]}", file=sys.stderr)


def read_audio(
    path: str | os.PathLike, rate: int = 16000, settings: dict | None = None, chunk_seconds: float = 10.0
) -> Iterator[np.ndarray]:
    """Yield mono float32 audio (range -1..1) in chunks."""
    ffmpeg = find_tool("ffmpeg", settings)
    args = [
        ffmpeg, "-v", "error", "-nostdin", "-i", str(path), "-map", "0:a:0", "-vn", "-ac", "1",
        "-ar", str(rate), "-f", "s16le", "-acodec", "pcm_s16le", "-",
    ]
    chunk = int(rate * chunk_seconds) * 2
    proc = subprocess.Popen(args, stdout=subprocess.PIPE, stderr=subprocess.PIPE, creationflags=_NO_WINDOW)
    try:
        assert proc.stdout is not None
        while True:
            buf = proc.stdout.read(chunk)
            if not buf:
                break
            if len(buf) % 2:
                buf = buf[:-1]
            yield np.frombuffer(buf, dtype="<i2").astype(np.float32) / 32768.0
    finally:
        if proc.stdout:
            proc.stdout.close()
        err = proc.stderr.read().decode("utf-8", "replace") if proc.stderr else ""
        proc.wait()
        if proc.returncode not in (0, None) and err.strip():
            raise RuntimeError(f"ffmpeg could not read the audio in {path}: {err.strip()[:400]}")


def extract_still(
    path: str | os.PathLike,
    info: MediaInfo,
    frame_index: int,
    out_path: str | os.PathLike,
    settings: dict | None = None,
) -> bool:
    """Save one full-resolution frame (by frame number at ``info.fps``) as JPEG or PNG."""
    ffmpeg = find_tool("ffmpeg", settings)
    fps = info.fps or 30.0
    t = max(0.0, (frame_index - 0.25) / fps)
    args = [ffmpeg, "-v", "error", "-nostdin", "-y", "-ss", f"{t:.4f}", "-i", str(path)]
    if info.is_insv and info.video_streams >= 2:
        args += ["-filter_complex", "[0:v:0][0:v:1]hstack=inputs=2[out]", "-map", "[out]"]
    else:
        args += ["-map", "0:v:0"]
    args += ["-frames:v", "1"]
    if str(out_path).lower().endswith((".jpg", ".jpeg")):
        args += ["-q:v", "2"]
    args.append(str(out_path))
    res = run(args, capture_output=True)
    return res.returncode == 0 and Path(out_path).is_file()


# --------------------------------------------------------------------------------------------
# exiftool
# --------------------------------------------------------------------------------------------


def exiftool_json(files: list[Path], tags: list[str], settings: dict | None = None) -> list[dict]:
    """Read tags from many files at once. Returns exiftool's JSON list."""
    if not files:
        return []
    exiftool = find_tool("exiftool", settings)
    argfile = _write_argfile(["-json", "-charset", "filename=utf8", *[f"-{t}" for t in tags], *map(str, files)])
    try:
        res = run([exiftool, "-charset", "filename=utf8", "-@", argfile], capture_output=True)
    finally:
        os.unlink(argfile)
    out = res.stdout.decode("utf-8", "replace").strip()
    if not out:
        return []
    return json.loads(out)


def exiftool_batch(commands: list[list[str]], settings: dict | None = None) -> tuple[int, str]:
    """Run several exiftool commands in one process (joined with -execute)."""
    if not commands:
        return 0, ""
    exiftool = find_tool("exiftool", settings)
    lines: list[str] = []
    for i, cmd in enumerate(commands):
        lines += cmd
        if i < len(commands) - 1:
            lines.append("-execute")
    argfile = _write_argfile(lines)
    try:
        res = run([exiftool, "-charset", "filename=utf8", "-@", argfile], capture_output=True)
    finally:
        os.unlink(argfile)
    text = (res.stdout + res.stderr).decode("utf-8", "replace")
    return res.returncode, text


def _write_argfile(lines: list[str]) -> str:
    import tempfile

    fd, name = tempfile.mkstemp(prefix="chasemedia_", suffix=".args")
    with os.fdopen(fd, "w", encoding="utf-8", newline="\n") as f:
        for line in lines:
            f.write(line.replace("\n", " ") + "\n")
    return name
