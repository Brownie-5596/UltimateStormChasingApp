# 17 — Snow driftability and drift map (PC / Google Cloud)

**Goal:** a per-road map of where snow will drift and where ground blizzards will hit first, for winter chasing and
helping stranded drivers. Nobody publishes a public road-by-road drift map, so we build one.

**Owns:** `research/drift-map/`, later `data/pipelines/drift/`.

## Ingredients
- **Snow that can blow**: NOHRSC snow depth and snow age/density, recent snowfall, temperature history (crusted vs.
  loose).
- **Wind**: HRRR/RRFS wind speed and direction (forecast and current).
- **WSSI** ground blizzard and blowing snow components (GIS) and NWS blowing snow model guidance where available.
- **Open fetch**: for each road segment, how much open, unsheltered ground lies upwind (land cover, shelterbelts,
  trees, cuts and fills). Minnesota DOT treats more than about 1,000 ft of open ground on the windward side as a drift
  problem; use that as a starting rule and generalize it to any wind direction.
- Known problem spots from DOT plow operators where public, plus the owner's own drift reports.

## Outputs
- **Driftability grid** (how easily the current snowpack drifts).
- **Per-road drift risk** for the next 12–24 h (PMTiles for the Map, spec 08) and a feed item for ground blizzard pings
  (spec 12 via the engine).
- A verification note against a few past ground-blizzard days in the Red River Valley.

## Done when
Runs for a past event and for today, produces the grid, the road layer and the ping item.

## Status
_Not started._
