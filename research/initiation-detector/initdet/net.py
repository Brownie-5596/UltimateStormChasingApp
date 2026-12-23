"""Small, polite downloads from NOAA's open data on AWS (no key, no login)."""
from __future__ import annotations

import io
import re
import time
import xml.etree.ElementTree as ET
from datetime import datetime, timedelta, timezone
from threading import Lock, local

import requests

AGENT = "initiation-detector-research/1.0"
NS = "{http://s3.amazonaws.com/doc/2006-03-01/}"
_local = local()
_lock = Lock()
downloaded_bytes = 0


def session() -> requests.Session:
    if not hasattr(_local, "s"):
        _local.s = requests.Session()
        _local.s.headers["User-Agent"] = AGENT
    return _local.s


def get(url: str, params: dict | None = None, byte_range: tuple[int, int] | None = None, tries: int = 4) -> bytes:
    """Raises requests.HTTPError after the last try. A 404 is raised right away."""
    global downloaded_bytes
    headers = {"Range": f"bytes={byte_range[0]}-{byte_range[1]}"} if byte_range else {}
    for n in range(tries):
        try:
            r = session().get(url, params=params, headers=headers, timeout=60)
            if r.status_code == 404:
                r.raise_for_status()
            if r.status_code >= 400:
                raise requests.ConnectionError(f"HTTP {r.status_code} from {url}")
            if byte_range and r.status_code != 206:
                raise requests.ConnectionError(f"The server ignored the byte range for {url}")
            with _lock:
                downloaded_bytes += len(r.content)
            return r.content
        except (requests.ConnectionError, requests.Timeout, requests.exceptions.ChunkedEncodingError):
            if n == tries - 1:
                raise
            time.sleep(1.5 * 2 ** n)
    raise AssertionError


def list_bucket(bucket: str, prefix: str, start_after: str | None = None) -> list[tuple[str, int]]:
    """[(key, size)] for every object under a prefix."""
    out, token = [], None
    while True:
        params = {"list-type": "2", "prefix": prefix}
        if token:
            params["continuation-token"] = token
        elif start_after:
            params["start-after"] = start_after
        root = ET.fromstring(get(f"https://{bucket}.s3.amazonaws.com/", params))
        out += [(c.findtext(NS + "Key"), int(c.findtext(NS + "Size"))) for c in root.iter(NS + "Contents")]
        token = root.findtext(NS + "NextContinuationToken")
        if not token:
            return out


class RangeFile(io.RawIOBase):
    """A read-only file over HTTP that only downloads the blocks that are read. h5py can open it."""

    def __init__(self, url: str, size: int, block: int = 32768, head: int = 0):
        self.url, self.size, self.block = url, size, block
        self.pos, self.cache = 0, {}
        if head:
            self._load(0, (min(head, size) - 1) // block)

    def _load(self, first: int, last: int) -> None:
        data = get(self.url, byte_range=(first * self.block, min((last + 1) * self.block, self.size) - 1))
        for i in range(first, last + 1):
            self.cache[i] = data[(i - first) * self.block:(i - first + 1) * self.block]

    def readable(self): return True
    def seekable(self): return True
    def tell(self): return self.pos

    def seek(self, offset, whence=0):
        self.pos = offset + (0 if whence == 0 else self.pos if whence == 1 else self.size)
        return self.pos

    def readinto(self, buf):
        n = min(len(buf), self.size - self.pos)
        if n <= 0:
            return 0
        a, b = self.pos // self.block, (self.pos + n - 1) // self.block
        i = a
        while i <= b:
            if i in self.cache:
                i += 1
                continue
            j = i
            while j < b and j + 1 not in self.cache:
                j += 1
            self._load(i, j)
            i = j + 1
        joined = b"".join(self.cache[i] for i in range(a, b + 1))
        off = self.pos - a * self.block
        buf[:n] = joined[off:off + n]
        self.pos += n
        return n


_STAMP = re.compile(r"_([sec])(\d{4})(\d{3})(\d{2})(\d{2})(\d{2})(\d?)")


def goes_times(key: str) -> dict[str, datetime]:
    """Scan start (s), scan end (e) and file creation (c), all UTC, from a GOES file name."""
    out = {}
    for tag, y, doy, hh, mm, ss, tenth in _STAMP.findall(key):
        out[tag] = datetime(int(y), 1, 1, tzinfo=timezone.utc) + timedelta(
            days=int(doy) - 1, hours=int(hh), minutes=int(mm), seconds=int(ss), milliseconds=100 * int(tenth or 0))
    return out


def mrms_time(key: str) -> datetime:
    m = re.search(r"_(\d{8})-(\d{6})\.grib2", key)
    if not m:
        raise ValueError(f"No time in {key}")
    return datetime.strptime(m[1] + m[2], "%Y%m%d%H%M%S").replace(tzinfo=timezone.utc)
