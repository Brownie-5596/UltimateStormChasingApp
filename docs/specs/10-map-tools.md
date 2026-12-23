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
Built, not yet tried on an iPad.
- **Escape & intercept** (Chase tab, first after My chase; one tap from the Radio tab during a tornado or severe
  thunderstorm warning; or tap a storm on the map): escape check and intercept calculator, for warnings, radar storms and
  storms you type in.
- **Ways out** never go through a storm's core or hook side, and are checked against every warned and strong radar storm. When
  nothing stays clear, it says so and to get to a sturdy building. They only start from a current position of this device.
- **Offline routing** on this app's own road graph (`Packages/MapToolsCore`, data pipeline `routing`, release
  `layers-routing`). The research suggested a routing library or our own graph; our own won (docs/decisions/2C.md).
- **Driving alerts**: road goes into a storm's core or hook side, busy road (chasers), no data ahead before.
- **Map layers**: routes, chaser traffic heat map, my cell signal.
- **Road closures and winter roads** from spec 08's state reports and black ice estimate are used by every route. Each route lists
  the closed roads it goes around, and any part past the area that was checked. If any state in that area is old, incomplete or not loaded, the route says closures weren't checked.
- **Not checked yet**: mud and flooding. Every route says so until those layers add themselves (`RoadHazardProviding`).
- **Left out**: the FCC coverage background (docs/decisions/2C.md).
- Livestreams: tapping a chaser on the map's Chasers and spotters layer (spec 01) already opens them.
