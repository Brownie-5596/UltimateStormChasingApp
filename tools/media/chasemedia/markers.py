"""Premiere Pro marker files.

Premiere Pro cannot import a CSV of markers, but it does import Final Cut Pro 7 XML ("xmeml") through
File > Import. The file we write holds one sequence with the clip on it, and the markers on both the
sequence (shown on the timeline ruler) and the clip. Import it and open the sequence: the markers are
there, and the clip in the project panel links to the original file.
"""

from __future__ import annotations

import csv
import os
from dataclasses import dataclass
from pathlib import Path
from urllib.parse import quote
import xml.etree.ElementTree as ET

from .external import MediaInfo
from .timecode import nominal_timebase, seconds_to_frame


@dataclass
class Marker:
    seconds: float
    name: str
    comment: str = ""
    duration: float = 0.0  # seconds; 0 = a single-point marker


def path_to_url(path: Path) -> str:
    """file:// URL in the form Premiere writes (file://localhost/C%3a/Users/...)."""
    p = os.path.abspath(path).replace("\\", "/")
    if not p.startswith("/"):
        p = "/" + p
    return "file://localhost" + quote(p, safe="/")


def _sub(parent: ET.Element, tag: str, text: str | int | None = None, **attrs: str) -> ET.Element:
    el = ET.SubElement(parent, tag, attrs)
    if text is not None:
        el.text = str(text)
    return el


def _rate(parent: ET.Element, fps: float) -> None:
    tb, ntsc = nominal_timebase(fps)
    rate = _sub(parent, "rate")
    _sub(rate, "timebase", tb)
    _sub(rate, "ntsc", "TRUE" if ntsc else "FALSE")


def _markers(parent: ET.Element, markers: list[Marker], fps: float) -> None:
    for m in markers:
        start = seconds_to_frame(m.seconds, fps)
        end = seconds_to_frame(m.seconds + m.duration, fps) if m.duration > 0 else -1
        el = _sub(parent, "marker")
        _sub(el, "name", m.name)
        _sub(el, "comment", m.comment)
        _sub(el, "in", start)
        _sub(el, "out", end)


def _clipitem(parent: ET.Element, cid: str, info: MediaInfo, fps: float, frames: int) -> ET.Element:
    clip = _sub(parent, "clipitem", id=cid)
    _sub(clip, "name", info.path.name)
    _sub(clip, "enabled", "TRUE")
    _sub(clip, "duration", frames)
    _rate(clip, fps)
    for tag, val in (("start", 0), ("end", frames), ("in", 0), ("out", frames)):
        _sub(clip, tag, val)
    return clip


def premiere_xml(info: MediaInfo, markers: list[Marker], sequence_name: str) -> str:
    """Build FCP7 XML (xmeml version 4) for one clip with markers."""
    fps = info.fps or 30.0
    frames = max(1, seconds_to_frame(info.duration, fps))
    width, height = info.width or 1920, info.height or 1080

    root = ET.Element("xmeml", version="4")
    seq = _sub(root, "sequence", id="sequence-1")
    _sub(seq, "name", sequence_name)
    _sub(seq, "duration", frames)
    _rate(seq, fps)
    media = _sub(seq, "media")
    video = _sub(media, "video")
    sc = _sub(_sub(video, "format"), "samplecharacteristics")
    _rate(sc, fps)
    _sub(sc, "width", width)
    _sub(sc, "height", height)
    _sub(sc, "pixelaspectratio", "square")

    vclip = _clipitem(_sub(video, "track"), "clipitem-1", info, fps, frames)
    f = _sub(vclip, "file", id="file-1")
    _sub(f, "name", info.path.name)
    _sub(f, "pathurl", path_to_url(info.path))
    _rate(f, fps)
    _sub(f, "duration", frames)
    fmedia = _sub(f, "media")
    vsc = _sub(_sub(fmedia, "video"), "samplecharacteristics")
    _sub(vsc, "width", width)
    _sub(vsc, "height", height)
    if info.has_audio:
        fa = _sub(fmedia, "audio")
        asc = _sub(fa, "samplecharacteristics")
        _sub(asc, "depth", 16)
        _sub(asc, "samplerate", info.audio_rate)
        _sub(fa, "channelcount", info.audio_channels)
    _markers(vclip, markers, fps)

    if info.has_audio:
        aclip = _clipitem(_sub(_sub(media, "audio"), "track"), "clipitem-2", info, fps, frames)
        _sub(aclip, "file", id="file-1")
        st = _sub(aclip, "sourcetrack")
        _sub(st, "mediatype", "audio")
        _sub(st, "trackindex", 1)
    _markers(seq, markers, fps)

    ET.indent(root, space="  ")
    body = ET.tostring(root, encoding="unicode")
    return '<?xml version="1.0" encoding="UTF-8"?>\n<!DOCTYPE xmeml>\n' + body + "\n"


def write_premiere_xml(path: Path, info: MediaInfo, markers: list[Marker], sequence_name: str) -> Path:
    path.write_text(premiere_xml(info, markers, sequence_name), encoding="utf-8")
    return path


def write_csv(path: Path, rows: list[dict], fieldnames: list[str] | None = None) -> Path:
    """CSV that opens cleanly in Excel (UTF-8 with BOM)."""
    if fieldnames is None:
        fieldnames = list(rows[0].keys()) if rows else []
    with open(path, "w", newline="", encoding="utf-8-sig") as f:
        w = csv.DictWriter(f, fieldnames=fieldnames, extrasaction="ignore")
        w.writeheader()
        for r in rows:
            w.writerow(r)
    return path
