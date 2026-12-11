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
_Not started._
