"""Small generated sample clips for the tests (made with numpy + ffmpeg, a few seconds each)."""

from __future__ import annotations

import shutil
import subprocess
import sys
import wave
from pathlib import Path

import numpy as np
import pytest

sys.path.insert(0, str(Path(__file__).resolve().parent.parent))

from chasemedia.external import find_tool  # noqa: E402
from chasemedia.settings import load_settings  # noqa: E402

FPS = 30


def _ffmpeg() -> str | None:
    return find_tool("ffmpeg", required=False)


def _exiftool() -> str | None:
    return find_tool("exiftool", required=False)


needs_ffmpeg = pytest.mark.skipif(_ffmpeg() is None or find_tool("ffprobe", required=False) is None,
                                  reason="ffmpeg/ffprobe not installed")
needs_exiftool = pytest.mark.skipif(_exiftool() is None, reason="exiftool not installed")


@pytest.fixture
def settings(tmp_path):
    # Defaults only: never pick up the user's own settings.toml in tests.
    return load_settings(tmp_path / "none.toml", quiet=True)


def encode_video(frames: np.ndarray, out: Path, fps: int = FPS, audio: Path | None = None, extra: list[str] | None = None) -> Path:
    """Encode (N, H, W, 3) uint8 RGB frames to H.264."""
    n, h, w, _ = frames.shape
    args = [_ffmpeg(), "-v", "error", "-y", "-f", "rawvideo", "-pix_fmt", "rgb24", "-s", f"{w}x{h}", "-r", str(fps), "-i", "-"]
    if audio:
        args += ["-i", str(audio), "-c:a", "aac", "-shortest"]
    args += ["-c:v", "libx264", "-crf", "12", "-preset", "veryfast", "-pix_fmt", "yuv420p", *(extra or []), str(out)]
    subprocess.run(args, input=frames.tobytes(), check=True)
    return out


def flat_flash_frames(rng: np.random.Generator) -> tuple[np.ndarray, dict]:
    """8 s, 320x180 night scene with three lightning flashes and one set of passing headlights."""
    n, h, w = 8 * FPS, 180, 320
    base = np.full((n, h, w), 22.0, np.float32)
    for f in range(n):
        base[f] += rng.normal(0, 1.5, size=(h, w)).astype(np.float32)
    # 1) Big whole-sky flash at frame 45 with a fading second stroke.
    for f, add in ((45, 140), (46, 70), (47, 25), (52, 90), (53, 30)):
        base[f] += add
    # 2) Flash lighting only the upper-left sky at frame 120.
    for f, add in ((120, 160), (121, 120), (122, 40)):
        base[f, : h // 2, : w // 3] += add
    # 3) Weak whole-frame flash at frame 190.
    base[190] += 45
    # Headlights: bottom-right patch fades in over 15 frames at 70, stays on 2.5 s, then off.
    for f in range(70, 160):
        level = min(1.0, (f - 70) / 15) * 110 if f < 145 else max(0.0, 110 - (f - 145) * 8)
        base[f, int(h * 0.7):, int(w * 0.6):] += level
    rgb = np.repeat(np.clip(base, 0, 255).astype(np.uint8)[..., None], 3, axis=3)
    return rgb, {"lightning": [45, 120, 190], "headlights": (70, 160)}


def equirect_flash_frames(rng: np.random.Generator) -> np.ndarray:
    """4 s, 512x256 equirectangular clip with one flash to the camera's right (yaw +90)."""
    n, h, w = 4 * FPS, 256, 512
    base = np.full((n, h, w), 18.0, np.float32)
    for f in range(n):
        base[f] += rng.normal(0, 1.0, size=(h, w)).astype(np.float32)
    cx = int(w * 0.75)  # yaw +90 degrees
    for f, add in ((60, 170), (61, 90)):
        base[f, 20:150, cx - 40 : cx + 40] += add
    return np.repeat(np.clip(base, 0, 255).astype(np.uint8)[..., None], 3, axis=3)


def sprite_frames(rng: np.random.Generator) -> tuple[np.ndarray, dict]:
    """6 s, 480x272 night sky: one sprite, one white flash, one red light left on for 1 s."""
    n, h, w = 6 * FPS, 272, 480
    ys, xs = rng.integers(0, h, 25), rng.integers(0, w, 25)
    out = np.empty((n, h, w, 3), np.uint8)
    for f in range(n):
        img = np.zeros((h, w, 3), np.float32) + np.array([10, 10, 14], np.float32)
        img += rng.normal(0, 1.2, size=(h, w, 1)).astype(np.float32)
        img[ys, xs] += 120  # stars
        if f in (60, 61):  # sprite: red/magenta patch high in the frame for 2 frames
            img[30:62, 296:312] += np.array([90, 6, 35], np.float32) * (1.0 if f == 60 else 0.6)
        if f in (120, 121):  # lightning lighting the cloud white (not a sprite)
            img[150:272, :] += 110
        if 140 <= f < 170:  # a red tail light on for a second (not a sprite)
            img[240:256, 60:76] += np.array([120, 8, 8], np.float32)
        out[f] = np.clip(img, 0, 255).astype(np.uint8)
    return out, {"sprite": 60}


def write_wav(path: Path, samples: np.ndarray, rate: int) -> Path:
    data = (np.clip(samples, -1, 1) * 32767).astype("<i2")
    with wave.open(str(path), "wb") as wf:
        wf.setnchannels(1)
        wf.setsampwidth(2)
        wf.setframerate(rate)
        wf.writeframes(data.tobytes())
    return path


def storm_audio(rng: np.random.Generator, rate: int = 48000) -> tuple[np.ndarray, dict]:
    """40 s: quiet background, thunder at 10-14 s, hail on the roof at 22-27 s, a loud horn at 33 s."""
    n = 40 * rate
    t = np.arange(n) / rate
    x = rng.normal(0, 0.004, n).astype(np.float32)  # background hiss
    # Thunder: low rumble (35-120 Hz) swelling and fading over 4 s.
    th = (t >= 10) & (t < 14)
    env = np.zeros(n, np.float32)
    env[th] = np.sin(np.pi * (t[th] - 10) / 4) ** 0.5
    rumble = sum(np.sin(2 * np.pi * f * t + rng.uniform(0, 6.28)) for f in (35, 48, 61, 77, 95, 118))
    x += 0.08 * env * rumble.astype(np.float32)
    # Hail: sharp clicks, about 8 a second.
    for start in np.sort(rng.uniform(22, 27, 40)):
        i = int(start * rate)
        k = np.arange(int(0.004 * rate))
        x[i : i + len(k)] += (0.5 * np.exp(-k / (0.0006 * rate)) * rng.choice([-1, 1], len(k))).astype(np.float32)
    # Loud horn: 400 Hz for 0.6 s.
    hn = (t >= 33) & (t < 33.6)
    x[hn] += 0.3 * np.sin(2 * np.pi * 400 * t[hn]).astype(np.float32)
    return x, {"thunder": (10, 14), "hail": (22, 27), "loud": 33}


@pytest.fixture(scope="session")
def samples(tmp_path_factory):
    """Build all sample media once per test run."""
    if _ffmpeg() is None:
        pytest.skip("ffmpeg not installed")
    d = tmp_path_factory.mktemp("samples")
    rng = np.random.default_rng(7)
    out: dict = {}
    frames, truth = flat_flash_frames(rng)
    out["flat"] = encode_video(frames, d / "night_drive.mp4")
    out["flat_truth"] = truth
    out["equirect"] = encode_video(equirect_flash_frames(rng), d / "VID_360_export.mp4")
    frames, truth = sprite_frames(rng)
    out["sprites"] = encode_video(frames, d / "sprite_watch.mp4")
    out["sprites_truth"] = truth
    audio, truth = storm_audio(rng)
    wav = write_wav(d / "storm.wav", audio, 48000)
    out["wav"] = wav
    out["audio_truth"] = truth
    black = np.zeros((40 * 10, 64, 64, 3), np.uint8)
    out["audio_video"] = encode_video(black, d / "hail_core.mp4", fps=10, audio=wav)
    return out


@pytest.fixture
def workdir(tmp_path):
    return tmp_path


def copy_to(src: Path, dst_dir: Path, name: str | None = None) -> Path:
    dst = dst_dir / (name or src.name)
    shutil.copy2(src, dst)
    return dst
