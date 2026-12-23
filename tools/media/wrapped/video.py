"""The vertical video: the slides with a slow zoom on the photos and quick fades, plus your own clips at the ends."""

from __future__ import annotations

from pathlib import Path

from chasemedia import external
from chasemedia.common import say

from .slides import Slide

FPS = 30
FADE = 0.4
SIZE = (1080, 1920)
SECONDS = {"cover": 3.5, "photo": 3.0, "timeline": 6.0, "storm": 5.5}
_ENCODE = ["-c:v", "libx264", "-preset", "medium", "-crf", "19", "-pix_fmt", "yuv420p", "-c:a", "aac", "-b:a", "192k", "-ar", "48000", "-ac", "2",
           "-movflags", "+faststart"]


def _run(ffmpeg: str, args: list[str], what: str) -> None:
    res = external.run([ffmpeg, "-v", "error", "-nostdin", "-y", *args], capture_output=True)
    if res.returncode:
        raise RuntimeError(f"ffmpeg could not make {what}: {res.stderr.decode('utf-8', 'replace').strip()[-600:]}")


def lengths(slides: list[Slide]) -> list[float]:
    return [SECONDS.get(s.kind, 4.5) for s in slides]


def make(slides: list[Slide], out: Path, work: Path, settings: dict | None = None, intro: Path | None = None, outro: Path | None = None,
         threads: int = 0) -> Path:
    """Writes ``out`` (1080x1920, 30 fps, H.264). ``slides`` must already be 1080x1920."""
    ffmpeg = external.find_tool("ffmpeg", settings)
    assert ffmpeg
    limit = ["-threads", str(threads), "-filter_complex_threads", str(threads)] if threads else []
    times = lengths(slides)
    args: list[str] = []
    graph = []
    for i, (s, t) in enumerate(zip(slides, times)):
        png = work / f"video_{i:02d}.png"
        s.image.save(png, compress_level=1)
        frames = round(t * FPS)
        if s.kind == "photo":  # drawn at twice the size first, or the zoom wobbles
            args += ["-i", str(png)]
            graph.append(f"[{i}:v]scale={SIZE[0] * 2}:{SIZE[1] * 2},zoompan=z='1+0.06*on/{frames}':x='(iw-iw/zoom)/2':y='(ih-ih/zoom)/2'"
                         f":d={frames}:s={SIZE[0]}x{SIZE[1]}:fps={FPS},format=yuv420p,settb=1/{FPS},setpts=N[s{i}]")
        else:
            args += ["-loop", "1", "-framerate", str(FPS), "-t", f"{t}", "-i", str(png)]
            graph.append(f"[{i}:v]format=yuv420p,settb=1/{FPS},setpts=N[s{i}]")
    last, at = "s0", times[0]
    for i in range(1, len(slides)):
        graph.append(f"[{last}][s{i}]xfade=transition=fade:duration={FADE}:offset={at - FADE:.3f}[x{i}]")
        last, at = f"x{i}", at + times[i] - FADE
    n = len(slides)
    body = out if not (intro or outro) else work / "slides.mp4"
    _run(ffmpeg, [*args, "-f", "lavfi", "-t", f"{at:.3f}", "-i", "anullsrc=r=48000:cl=stereo", *limit, "-filter_complex", ";".join(graph),
                  "-map", f"[{last}]", "-map", f"{n}:a", "-t", f"{at:.3f}", "-r", str(FPS), *_ENCODE, str(body)], "the slide video")
    if body == out:
        return out

    parts = [p for p in (intro, body, outro) if p]
    args, graph, joins = [], [], ""
    for i, p in enumerate(parts):
        args += ["-i", str(p)]
        info = external.probe(p, settings)
        if not info.video_streams:
            raise SystemExit(f"{p.name} has no picture in it.")
        w, h = SIZE
        graph.append(f"[{i}:v:0]fps={FPS},split[a{i}][b{i}];[a{i}]scale={w // 8}:{h // 8}:force_original_aspect_ratio=increase,crop={w // 8}:{h // 8},"
                     f"gblur=sigma=5,eq=brightness=-0.12,scale={w}:{h}[c{i}];[b{i}]scale={w}:{h}:force_original_aspect_ratio=decrease"
                     f":force_divisible_by=2[d{i}];[c{i}][d{i}]overlay=(W-w)/2:(H-h)/2,setsar=1,format=yuv420p[v{i}]")
        if info.has_audio:
            graph.append(f"[{i}:a:0]aresample=48000,aformat=channel_layouts=stereo,apad,atrim=0:{info.duration:.3f}[u{i}]")
        else:
            graph.append(f"anullsrc=r=48000:cl=stereo,atrim=0:{info.duration:.3f}[u{i}]")
        joins += f"[v{i}][u{i}]"
    say("  Joining your clips...")
    _run(ffmpeg, [*args, *limit, "-filter_complex", ";".join(graph) + f";{joins}concat=n={len(parts)}:v=1:a=1[v][a]", "-map", "[v]", "-map", "[a]",
                  "-r", str(FPS), *_ENCODE, str(out)], "the joined video")
    return out
