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
**Winter half built (swarm lane 1B, pull request #43); not yet tried on an iPad or on the road.**

- In: 511 closures, no travel advised, conditions, crashes and cameras for ND, NE, SD, MN, IA and KS; black ice likely
  (bridges first); blowing snow (WSSI, day 1) and roads the 511s report it on; whiteout escape (towns, rest areas,
  open shelters); stuck drivers (best effort); "road closed ahead", "no travel advised ahead", "black ice likely on the
  bridge ahead" and low-visibility alerts; a status page and map banner for states that couldn't be checked.
- Left out: truck stops (no free list found), South Dakota rest areas and pavement temperatures, Kansas road stations
  (not shared), plow trackers, places where slide-offs cluster, blowing snow for days 2 and 3.
- Changed: WSSI's "Ground Blizzard" part no longer exists, so its Blowing Snow part is used.
- Decisions: `docs/decisions/1B.md`.

**Ground half built (swarm lane 2A); not yet tried on an iPad or on the road. The Mac build passed on
December 23 (`d884174`), before the last fixes for fords and banners.**

- In: mud risk (radar rain over 8 days, soil, surface, frozen or thawing ground, your "Muddy here" marks); fords and possible
  low-water crossings, river gauges, streams forecast to flood, current estimated flood water, your "Water over the road"
  marks; hydroplaning from radar; deer stretches from land cover; an alert for each, with off / banner / voice.
- Data files: `hazards-<st>.pmtiles` and `hazards-<st>-ahead.json` (`data/pipelines/hazards/pipeline.py`), 3 to 18 MB a
  state. ND, SD, NE, MN and KS are published in the release `layers-hazards` (December 23). Iowa built and passed the checks
  (run 51288706882) but isn't published: the map-data server refused the three publishing tries. To add it, run Data layers with
  pipeline `hazards`, states `IA`, publish on. Without a state's file, crossings and deer don't show and mud doesn't know the soil.
- Mud alerts also need the Roads download (which roads are unpaved).
- Mud and fords only warn on the road you're on, using the paved highways in the lookup file.
- Left out: FEMA flood zones, which way is upstream, water over roads that have a bridge, animals other than deer.
- Decisions: `docs/decisions/2A.md`.
