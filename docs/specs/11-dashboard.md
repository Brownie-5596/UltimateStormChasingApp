# 11 — Dashboard tab (weather wall + night & photo)

**Goal:** the weather-wall view the owner liked at UND (weather.atmos.und.edu/weather-wall), but for wherever he is, on
the iPad. Storm Radio's Products screen is already here as a section (moved by spec 00).

**Owns:** `App/Features/Dashboard/`, `Packages/DashboardCore/`.

## Panels (each a tile that opens full screen, cached with its age shown)
- Surface: nearby obs time series (ASOS, Nebraska Mesonet, NDAWN), a regional surface map.
- Soundings: nearest observed sounding and a **model sounding at your exact location** (research picks: draw it in
  the app from free pressure-level data, or have the engine render a SounderPy image).
- Radar-derived **storm motion / hodograph** from the nearest radar's wind profile (VAD).
- SPC: outlook, mesoanalysis links/images, watches and MDs (already in Products).
- Models: HRRR / RRFS images for the region (e.g. simulated reflectivity, updraft helicity tracks), forecast meteogram.
- **Warn-on-Forecast** when it's running over the area; **LightningCast / ProbSevere** imagery; **WSSI** in winter.
- Satellite loop (visible / IR) centered on you.
- **Backup targets**: second-choice targets ranked by drive time from where you are.
- **Initiation timing** results from spec 15 when available.

## Region and modes
- Follow GPS, or pick a region (Grand Forks, Omaha, a target).
- Modes: **Planning** (morning), **On the road** (few big tiles), **Winter**, **Night**.
- **Big-text mode**: huge numbers and words readable at a glance while driving.

## Night & photo section
- **Sprite finder**: storms with lots of lightning 100–300 mi away, clear sky between you and them (satellite), moon
  and darkness; suggests spots and the direction and elevation angle to aim.
- Moon and Milky Way planner (rise/set, phase, where the core is).
- **Post-storm sky alert**: mammatus, sunset light or a rainbow behind a departing storm is likely.
- **Structure light planner**: which side of the storm has the best light, from sun angle and storm motion.
- Lightning safety countdown (30 minutes since the last close strike) when outside with the tripod.
- Room for the owner's existing aurora tools (link or embed).

## Done when
Panels load and cache for a GPS region, modes and big-text mode work, the night section's calculators work.

## Status
**Built** (branch `feat/11-dashboard`). Logic in `Packages/DashboardCore` (tested on Linux), screens in
`App/Features/Dashboard`.

Done:
- **Weather wall** section (replaces the "Panels" placeholder; Products is untouched and still first). 16 panels:
  surface obs (IEM: airports + road sensors, with a 12-hour chart for the nearest airport), storm motion / hodograph
  (nearest radar's VWP, falling back to the model sounding), soundings (nearest observed RAOB and an HRRR sounding at
  your spot, skew-T with SB/ML/MU parcels, CAPE/CIN, LCL/LFC/EL, shear, SRH, STP, SCP), SPC mesoanalysis (picked
  parameter over topo/counties/highways), ProbSevere storms near you, LightningCast, satellite (visible by day,
  infrared at night, loop), HRRR meteogram, SPC day 1 outlook, WPC surface map, WSSI (winter), Warn-on-Forecast
  viewers, model sites, backup targets ranked by drive time, initiation timing (from the engine feed), UND wall link.
- Follows GPS (live fix, last track point, then the radio's location) or a picked place / backup target.
- Modes Auto, Planning, On the road, Winter, Night (Auto picks by sun, month and time of day); panels can be hidden.
- Big text: the shared glance mode, plus a big-number board (wind, temp/dew, storm motion, shear, CAPE, nearest
  storm, sunset, lightning countdown).
- Every download is cached in the Offline store ("dashboard") and shown with its age; Data Saver doubles refresh
  waits and holds pictures until tapped.
- **Night & photo** section: lightning safety countdown (manual, with flash-to-bang timer and a spoken all-clear),
  sprite finder (ProbSevere storm complexes 100–300 mi, aim direction and elevation, satellite clear-sky check),
  Milky Way and moon planner, structure light planner, post-storm sky hints, aurora links.

Not done / later:
- Nebraska Mesonet and NDAWN stations in the surface panel (IEM currents only cover airports and road sensors).
- HRRR / RRFS map images (simulated reflectivity, UH tracks) as tiles: the panel opens model sites instead.
- Backup-target drive times are straight-line × a road factor until spec 10's routing is available.

Decisions (from the research): model soundings are drawn in the app from Open-Meteo's free HRRR pressure-level data
(no SounderPy images); the radar wind profile is parsed in Swift from the NWS VWP product; WoFS is a link to the
viewers (no public image API); the lightning countdown is manual first (no free lightning feed with real strikes);
ProbSevere storm motion comes from its own motion vectors.
