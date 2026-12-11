# 08 — Map: hazards

**Goal:** see what can trap you, wreck you or strand someone: mud, water, animals, ice, snow, closed roads.

**Owns:** `App/Features/MapHazards/`, `Packages/HazardsCore/`, `data/pipelines/hazards/`.
Uses: spec 01 layer protocol, spec 03 road layer (surface, bridges).

## Layers
- **Mud risk**: rainfall in the last 24/48/72 h (MRMS) × road surface (dirt/gravel/minimum maintenance) × soil clay
  content (Red River Valley clay is worst) × days since rain; spring thaw soft-road season. The owner's own "muddy here"
  reports raise the risk.
- **Flood-prone spots and low-water crossings**: NWS flood inundation mapping where available, roads that cross
  low spots/streams, known low-water crossings, plus the owner's marks. Highlight when recent heavy rain is upstream.
- **Hydroplaning risk**: heavy rain rate (radar) on fast roads; spoken caution.
- **Deer and animal zones**: river corridors, shelterbelts and woods next to roads; higher at dawn/dusk and in the fall
  rut; a dusk reminder when driving through them.
- **Black ice**: road sensor (RWIS) pavement temperatures where available, plus a probability from air temp, dewpoint,
  recent precipitation and sky cover. **Bridges first** (they freeze before the road). Labelled as "likely", never
  certain.
- **511**: closures, "travel not advised", crashes, incidents, road conditions and plow cameras/trackers for ND, SD,
  NE, MN, IA, KS (research sweep lists each state's feed). Tap a camera for its latest image.
- **Stuck drivers near you (best effort)**: there's no public list of stranded drivers; combine 511 incidents/crashes,
  local reports with "in the ditch"/"slide-off"/"stuck" (spec 04/05) and places where slide-offs often cluster.
- **Drifting / ground blizzard**: WSSI ground blizzard and blowing snow areas, plus spec 17's per-road drift layer when
  it exists.
- **Whiteout escape**: when visibility near you drops (nearby obs), show the nearest town / truck stop / shelter.

## Driving alerts
Low-water crossing ahead after heavy rain; mud-risk road ahead; black ice likely on the bridge ahead; entering deer
zone at dusk; road closed ahead (511).

## Done when
All layers show for ND and NE at least, with legends, tap cards and the driving alerts.

## Status
_Not started._
