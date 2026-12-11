# 10 — Map: tools

**Goal:** answer "can I get there", "can I get out" and "where is everyone" on the map.

**Owns:** `App/Features/MapTools/`, `Packages/MapToolsCore/`.
Uses: spec 03 roads (surface, speeds, dead ends, rail, rivers), spec 08 hazards, StormRadioCore warnings and storm
motion, SpotterNetwork positions.

## Tools
- **Escape check**: from the storm's position and motion (warning storm motion, or tap the storm), show the best roads
  out of its path ranked by time, avoiding dead ends, minimum-maintenance or muddy roads after rain, flooded low-water
  crossings, closed roads and slow rail crossings; flag river barriers. One tap from the Radio tab during a warning.
- **Intercept calculator**: tap the storm → routes to intercept points ahead of it with drive time (using road surface
  speeds), whether you beat sunset, and whether you have the fuel (asks for the gas estimate or uses the last fill-up).
- **Storm-side check**: warns when your route approaches the storm from the wrong side (into the core / hook region).
- **Chaser traffic**: SpotterNetwork positions and live streamers shown as a density layer, with "busy road ahead";
  tap a nearby livestream to watch the storm from another angle (reuse Storm Radio's chaser code).
- **Cell signal layer**: from the chase tab's logs (spec 06): where data worked, at what radio technology; **dead
  zones ahead** warning; optional FCC coverage map as a background.
- Routing must work offline. Research picks between an on-device routing library and a simple graph built from our
  road layer.

## Done when
Escape check and intercept calculator work offline for ND and NE; chaser density and signal layers show.

## Status
_Not started._
