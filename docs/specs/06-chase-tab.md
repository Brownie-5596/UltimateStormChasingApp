# 06 — Chase tab

**Goal:** everything about the owner's own chase: marking moments, logging the chase, timers for winter recoveries, and
reference guides, in one tab. Storm Radio's Chasers (livestreams) stays as a section of this tab (moved by spec 00).

**Owns:** `App/Features/Chase/`, `Packages/ChaseLogCore/`.

## Mark button
- A big on-screen MARK button, plus: a cheap Bluetooth camera shutter remote (it sends a volume-up key; research how
  iOS lets the app catch it), a Siri/Shortcuts "Mark it", and the iPhone Action Button via Shortcuts.
- Each mark: time (to the second), GPS, heading, optional voice note (recorded, transcribed on the PC later) and an
  optional label (tornado, lightning, hail, structure, funny).
- Marks show on the map and in the log, and export for the PC tools (spec 07 lines them up with footage). This
  replaces taking a screenshot to remember a time.

## Chase log
- Start/stop chase (or automatic: leaving home area with chasing profile on). Shared GPS track from ChaseKit.
- Automatically filled: start/end time, hours out, miles, counties and states, max distance from home, **every
  warning you were inside and how long**, storm reports near your route, sunset time.
- Added by the owner: target and why (the **decision journal**: target, reasoning, backup target, where he set up, what
  happened, lessons), tornado count, largest hail measured, notes, photos.
- Fuel and cost per chase (fill-ups entered by hand; cost per mile).
- **Kestrel readings**: quick entry (temp, dewpoint, wind, pressure) stamped with time and place; import from the
  Kestrel app/LiNK export if his model supports it.
- Export: GPX/JSON/CSV per chase and for the season (for Chase Wrapped, spec 13). Optional upload to a folder the owner
  chooses (Files / iCloud Drive / Google Drive via the share sheet).
- Season view: totals, map of all routes, heat map.

## Winter and recovery
- **Wind chill timer**: current wind chill (NWS formula from nearest obs or Kestrel), estimated frostbite time, and a
  countdown while you're outside; reminders to warm up.
- **Recovery timer + log**: each recovery: time, place, the other vehicle (type, make/model), method (traction boards,
  digging, sand, tow strap, kinetic rope), photos before/after, notes.
- **Kinetic rope pull counter** and tow strap use count, with a reminder to inspect / replace.
- **Tow eye lookup**: search make/model → where the tow eye is stored and screws in (from the guides content, spec 18).

## Safety
- **Fatigue tracker**: hours awake (set at start), hours driving, time since last stop; gentle spoken reminders;
  "drive home is X hours, you've been up Y hours" check before heading home.

## Cell signal logging (quiet background)
- Log what iOS allows (radio technology such as LTE/5G, whether data works, a tiny latency probe a few times per
  mile; no big downloads) with GPS into the track. Must use very little data and storage. The map layer is spec 10.
- If iOS can't measure enough, document it and log "data worked / didn't" only.
- The iPad rides on the iPhone's hotspot: check whether the iPad can learn anything about the phone's signal; if not,
  log on the iPhone and sync.

## Guides
- A reader for `docs/guides/` content (spec 18), bundled in the app for offline use: recovery hookups, damage
  indicators, and room for more.

## Achievements
- First tornado of the year, first 2" hail, first sprite, first ground blizzard, 10,000 chase miles, etc. Fun only.

## Done when
- Mark button (on-screen + Shortcut) and chase log work offline, with exports.
- Timers, recovery log and rope counter work.
- Warnings-inside detection works using StormRadioCore's alert history.

## Status
**Built** on `feat/06-chase-tab` (pull request into `main`).

Sections on the Chase tab: **My chase** (replaces the placeholder), **Log & season**, **Winter & recovery**,
**Guides**, **Achievements**. Storm Radio's **Chasers** section is untouched (still the foundation's). Settings page:
Settings › Chase log (also the gear button on My chase). Files live in the app's Documents/Chase Log folder (visible in
the Files app): `chases/<id>.json`, `marks.json`, `recoveries.json`, `gear.json`, `state.json`, `signal/<day>.jsonl`,
`photos/`.

What works:
- **Marks**: big on-screen MARK button; hardware keys (Return, Enter, space, Page Up/Down, arrows: keyboards, page-turner
  pedals and many shutter remotes) app-wide while the app is on screen; opt-in volume-button marks (off by default);
  App Intents "Mark it", "Start chase", "End chase", "Drive home check" for Siri, Shortcuts and the Action Button
  (works in the background, the radio keeps playing). Each mark: time to the second, GPS, accuracy, speed, heading,
  label, note, which source made it. If there's no fresh fix it asks for one and fills the position in later.
- **Chase log**: start/end by hand or automatically (leaving the home area with monitoring on and a matching radio
  profile; ends after N minutes back home). Summary from the shared track: hours, miles, driving time, top speed,
  counties, states, max miles from home, stops, sunset. **Warnings inside**: while a chase is open the module saves
  every version of each warning polygon from the radio's active alerts every 30 s, then intersects your track with each
  version's time window (minutes inside, the most serious tags). Storm reports within N miles of the route. Decision
  journal + timestamped notes, tornado count, largest hail, notes, tags, photos, fuel and other costs (cost per mile,
  rough mpg), Kestrel readings. Map of route, marks, warning polygons and reports.
- **Exports** (share sheet or "save to a folder"): per chase GPX, JSON (ChaseKit `ChaseExport` with everything spec 06
  adds under `extras["chaselog"]`: `format: "chaselog-extras"`, `version`, `chase`, `summary`, `marks` with source and
  accuracy, `recoveries`, optional `signal`, `timeZone`, `utcOffsetSeconds`) and CSVs (track, marks, warnings, reports,
  costs, kestrel, journal, recoveries, signal). Season: `chase-season-<year>.json` (`format: "ultimate-chase-season"`,
  totals + every chase export, for Chase Wrapped), a GPX of every route and mark, and a CSV table of chases.
- **Season view**: totals, money, every route coloured by outcome, heat map. Each chase summary keeps a thinned route,
  so the season map still works if old track days are deleted.
- **Winter & recovery**: wind chill timer (N W S formula; nearest N W S station, last Kestrel reading or typed in;
  Environment Canada frostbite bands, faster in wind over 31 mph; spoken + local notification heads-up and warm-up
  reminders). Recovery timer and log (vehicle, place, people, methods, pulls per gear item, before/after photos,
  outcome, notes). Gear list with pull counter, inspect/replace reminders and "inspected now". Tow-eye lookup from
  `docs/guides/recovery/tow-eye-lookup.csv`.
- **Fatigue**: hours awake (wake time asked at start), driving hours, time since last stop, spoken reminders (awake
  past N hours, break every N hours of driving), "Heading home?" check with drive time to the nearest home.
- **Cell signal**: while a chase is open or you're moving, every ~0.4 mi or 5 min: interface (cellular / Wi-Fi via
  hotspot), radio technology (LTE, 5G…) where the device has a SIM, expensive/constrained flags, and a tiny HEAD probe
  (works or not, latency). Half as often with Data Saver on. Export/import a signal file to merge the iPhone's log
  into the iPad's.
- **Guides**: `docs/guides/` is bundled with the app (folder resource) and rendered offline: contents menu, search,
  links between guides, images inlined, bigger text in glance mode.
- **Achievements**: milestones worked out from the log (tornado of the year, first tornado, 2" and baseball hail, sprite, ground blizzard, 1,000 / 10,000 / 25,000 miles, warnings, states, night chases, recoveries and more).

Decisions changed (from research, `docs/research/06-chase-tab.md`, or limits found while building):
- **No recorded voice notes.** Recording would reconfigure the audio session the radio is playing on. Notes are typed or
  dictated with the keyboard's microphone instead.
- **Kestrel**: the 3000 has no LiNK/export, so manual entry only. Pressure can be filled from the nearest N W S station.
- **Shutter remote**: volume-button marking is opt-in and off by default (it really changes the volume by a step, and
  iOS gives no clean API). Keyboard-style remotes and page-turner pedals work without that. Flic 2 is not done (needs
  The owner's go-ahead to buy one and its free SDK).
- **Automatic chase start** is optional and off by default.
- **Reporting**: iNWS is gone, so "Report it" links to the N W S storm report form for your office and mPING.
- **Signal strength**: iOS has no API for bars, so the log is "data worked / latency / radio type" only. The iPad on
  the hotspot only sees Wi-Fi, so log on the iPhone as well and import its file on the iPad.
- **Shortcuts phrase**: the app's App Shortcuts list belongs to the radio (9 of 10 slots used), so "Mark it" isn't an
  automatic Siri phrase: the owner makes a one-action shortcut named "Mark it" (steps in Settings › Chase log).

Not done: Flic 2 button; marks/route as a MapLibre layer on the main map (the manifest declares `chaselog.marks` and
`chaselog.route` in the Tools group; drawing them belongs with the map engine, spec 01/10); uploading exports
automatically (exports go through the share sheet or a folder picker).
