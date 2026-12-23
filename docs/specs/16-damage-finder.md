# 16 — Damage finder (proof of concept, PC / Google Cloud)

**Goal:** right after storms, a map of where damage most likely is (tornado paths, strongest winds, biggest hail),
so the owner can go look, document and help, and later compare with the NWS survey.

**Owns:** `research/damage-finder/`. Later its output becomes a map layer (`data/pipelines/damage/`).

## Inputs
- MRMS rotation tracks (low-level and mid-level, 30 min–24 h) and MESH hail tracks.
- Radar velocity: strongest near-surface inbound/outbound along the tracks (Level II, Py-ART or similar).
- **Debris signatures** from spec 25's output file, when it exists. A possible debris signature ranks near the top, but
  a missing one never lowers a spot's rank.
- **Damage events** from the PC engine's damage watch (spec 26), with their trust level and links.
- Clusters of storm reports (LSR, SpotterNetwork, mPING) and local reports from the engine.
- Power outage clusters if a free source exists.
- Satellite change detection in the days after: Sentinel-2 (optical) and Sentinel-1 (radar) for tornado scars;
  GOES visible for hail swaths through crops.
- NWS Damage Assessment Toolkit archive and survey statements (Storm Radio already parses survey text) for checking.

## Outputs
- A ranked list of "go check" spots near roads (with why: rotation track + reports + velocity), and a map file
  (GeoJSON/PMTiles) for the app.
- **Hail ground-truth finder**: right after a core passes, where the biggest stones probably fell and are still on the
  ground (MESH max + time since passage + temperature), so the owner can measure them.
- After the survey: how well the finder matched (for tuning).

## Done when
Works on 3+ past events in the Plains with a written comparison to the NWS surveys.

## Status
_Not started._
