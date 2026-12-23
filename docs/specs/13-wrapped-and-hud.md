# 13 — Chase Wrapped + HUD overlay (Windows PC)

**Goal:** turn a chase into an Instagram-ready recap, and give videos a heads-up-display overlay.

**Owns:** `tools/media/wrapped/`, `tools/media/hud/`.
The owner is also building a radar overlay in a separate repo (`Brownie-5596/stormChaseRadarOutput`). Read it to reuse
its approach and inputs; **don't change that repo**.

## Chase Wrapped
- Input: a chase export from the app (spec 06: GPX track, marks, warnings, reports, stats, decision journal) and a
  folder of photos.
- Output: an Instagram carousel (1080×1350 images): cover, route map with the storm's track and warnings, stats cards
  (miles, hours, warnings you were in, largest hail, closest approach to a tornado), the **storm timeline** (first echo,
  warnings, reports, your marks, NWS survey result), and the chosen photos. A caption with hashtags.
- Optional short vertical video version; the owner can put his longer video at the start or end.
- **Season Wrapped** at the end of the year from all chases.
- One command or drag-and-drop on Windows.

## HUD overlay
- From the GPX track (and Kestrel/temperature data if present): time, speed, heading, location (nearest town), active
  warnings, temperature/dewpoint, pressure (iPhone barometer if logged).
- Output: a transparent overlay video (ProRes 4444 or PNG sequence) timed to a chosen clip, to stack in Premiere with
  the radar overlay.

## Done when
Both run on a sample chase export and produce the files.

## Status
Built, with tests, in `tools/media/wrapped/` and `tools/media/hud/`. Both run on sample exports written by the app's own export code and
produce the files. **Not yet tried** on a Windows PC, in Premiere, on Instagram, or with a real chase export.

Changed from the plan:
- The HUD is drawn with our own code, not gopro-dashboard-overlay as the research suggested (decision 3B-1).
- Pressure comes from Kestrel readings. The app doesn't record the iPhone's barometer.
- First echo comes from the decision journal or `--first-echo`. It isn't worked out from radar data.
- The radar overlay repo is still empty, so there was nothing to match. The HUD keeps to one corner and follows the clip's size and frame rate.

Choices are in `docs/decisions/3B.md`.
