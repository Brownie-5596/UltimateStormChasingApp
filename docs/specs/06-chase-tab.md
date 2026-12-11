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
_Not started._
