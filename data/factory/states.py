"""The states the data factory builds. Add a state here (and a DOT adapter in each pipeline that has one)."""
from __future__ import annotations

from dataclasses import dataclass


@dataclass(frozen=True)
class State:
    code: str          # "ND"
    name: str          # "North Dakota"
    fips: str          # "38"
    bbox: tuple[float, float, float, float]  # west, south, east, north
    geofabrik: str     # "north-dakota"

    @property
    def key(self) -> str:
        """Lowercase code for file names ("nd")."""
        return self.code.lower()

    @property
    def upper_name(self) -> str:
        return self.name.upper()

    def near(self, lon: float, lat: float, margin: float = 0.25) -> bool:
        """Inside the state's box, give or take `margin` degrees. Catches typos in federal inventories' coordinates."""
        w, s, e, n = self.bbox
        return w - margin <= lon <= e + margin and s - margin <= lat <= n + margin

    @property
    def geofabrik_url(self) -> str:
        return f"https://download.geofabrik.de/north-america/us/{self.geofabrik}-latest.osm.pbf"


STATES: dict[str, State] = {s.code: s for s in [
    State("ND", "North Dakota", "38", (-104.05, 45.93, -96.55, 49.00), "north-dakota"),
    State("SD", "South Dakota", "46", (-104.06, 42.48, -96.44, 45.95), "south-dakota"),
    State("NE", "Nebraska", "31", (-104.06, 39.99, -95.31, 43.00), "nebraska"),
    State("MN", "Minnesota", "27", (-97.24, 43.49, -89.48, 49.39), "minnesota"),
    State("IA", "Iowa", "19", (-96.64, 40.37, -90.14, 43.50), "iowa"),
    State("KS", "Kansas", "20", (-102.05, 36.99, -94.59, 40.00), "kansas"),
]}


def get(code: str) -> State:
    try:
        return STATES[code.upper()]
    except KeyError:
        raise SystemExit(f"Unknown state {code!r}. Known: {', '.join(STATES)}") from None
