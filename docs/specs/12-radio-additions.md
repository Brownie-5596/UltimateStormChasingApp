# 12 — Radio additions

**Goal:** add new announcement types to the radio and finish ideas from Storm Radio's own "ideas for later" list.

**Owns:** `App/Features/RadioPlus/`; small, clearly marked hooks in `Packages/StormRadioCore` (list every change in the
pull request; keep Storm Radio's existing behavior and tests unchanged).

## New announcements (each with on/off, sound, priority, distance, interrupt rules like existing types)
- **Ground blizzard / blowing snow** near you or on your route (from WSSI, nearby obs visibility drops, and the engine).
- **First storm going up** near your target (from spec 14 via the engine feed).
- **Close lightning** (distance setting).
- **Driving alerts** from map modules (railroad crossing, stop sign, pavement ends, low-water crossing, black ice on
  bridge, deer zone at dusk, last gas, dead zone ahead): one shared low-priority category with its own tone, never
  interrupting warnings.
- **Fatigue reminders** (from spec 06).
- **Urgent local reports** (from spec 04).

## From Storm Radio's ideas list
- Storm-track based ETAs (radar storm cells, not only warning text).
- Quiet hours.
- A home screen widget (nearest alert, sunset, next ping).
- Live Activities (local updates while the app runs; no push).
- Directions relative to where you're driving: "ahead and to your left", "behind you".

## Done when
New types appear in settings with the same controls as existing ones, are covered by tests in the replay tool, and the
widget and Live Activity show on the device.

## Status
**Built (spec 12 session).** What's in:
- Seven new announcement types with the same controls as warnings, per profile (Settings › This profile › New
  announcements): storm tracks (radar ETAs), ground blizzard, first storm, close lightning, driving alerts (one shared
  "Road chime" sound, priority 4 or lower, never interrupts), fatigue, urgent local reports. Driving alerts, fatigue
  checks and local reports from specs 03/06/04 are routed into their types without changing those modules.
- Storm-track ETAs from NOAA's ProbSevere storm objects (shared download with the Dashboard), announced at 30, 15 and 5
  minutes before arrival (adjustable), skipping storms already inside a warning.
- Quiet hours with a priority that still breaks through and a "what you missed" summary.
- "Ahead and to your left" / "behind you" while driving, for the new types and (optional phrase block) for warnings.
- Home screen / lock screen widget and a Live Activity (lock screen + Dynamic Island), in the new `UltimateChaseWidgets`
  extension.
- Tests: `Packages/RadioPlusCore` (replay scenarios for every new type, also playable in the app under Settings ›
  Chasing › Radio additions › Try each announcement) and `RadioAdditionsHookTests` in StormRadioCore.

Decisions changed from the research (docs/research/12-radio-additions.md):
- Storm tracks use **ProbSevere** (MRMS listing ~10 KB + file ~31 KB, gzip) instead of IEM `nexrad_attr` (measured
  ~300 KB uncompressed, no gzip): smaller, already parsed by DashboardCore, and it also gives the lightning fallback
  (flash rate) and the first-echo stand-in.
- **No App Group signing in CI.** Changing the build workflow is off limits for module sessions (docs/MERGING.md), and an
  unsigned build carries no entitlements. The widget reads the app's snapshot when a sideloader provides an App Group,
  and otherwise downloads the alerts at its own location (one small api.weather.gov request about every 15 minutes).
  Live Activities don't need an App Group.

Not done / later:
- Ground blizzard along a planned route (only "where you are" and 25 miles ahead): needs spec 03/08's route.
- Live Activities can only start while the app is on screen (iOS rule). If the radio starts in the background, it
  appears the next time the app is opened. The iPad shows Live Activities only on iPadOS versions that support them;
  the iPhone always does.
- Signing with an App Group (spec 99 / spec 00) would let the widget show exactly what the radio knows.
