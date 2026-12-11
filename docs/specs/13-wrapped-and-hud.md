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
_Not started._
