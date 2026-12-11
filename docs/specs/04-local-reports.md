# 04 — Feed › Local: local reports, who-to-call, report formatter

**Goal:** see local, non-NWS reports near you (sheriff pages, scanner news accounts, local posts) alongside NWS reports,
and always know who to call.

**Owns:** `App/Features/Local/`, `Packages/LocalCore/`.

## Local reports (Feed › Local)
- Reads the background engine's published feed (spec 05) plus sources the app can read itself for free: NWS LSRs
  (already in StormRadioCore), Bluesky public posts (no key), and any RSS sources.
- Each item: source, time (and how long ago), place (geocoded), distance and direction from you, text, photo/video
  flag, link to the original post.
- **Urgency ranking**: "trapped", "injuries", "collapse", "rollover", "power lines down", "tornado on the ground" at
  the top; "trees down", "hail", "flooding" next. Editable keyword lists.
- **Merge duplicates** when several sources report the same thing (same place, same time window, similar words).
- **Mute** by source, keyword or county. Choose counties: near you, within X miles, or under warnings near you.
- Optional speech for high-urgency items through the radio (its own sound, its own priority, never interrupts a
  tornado warning).
- **Replay**: after the chase, scrub through what was reported, when, on a map.
- Items also appear on the Map as a layer (via spec 01's layer protocol).
- Storm Radio's "local scanner news accounts" links move here and become sources.

## Who-to-call card
- For wherever you are: NWS office (spotter line if public, otherwise main number), county sheriff non-emergency,
  electric utility (downed lines / outages), state DOT/highway patrol road-condition line, nearest ER.
- One tap to call. Data bundled per state and editable by the owner; the research sweep says where it comes from.

## Report formatter
- Pick what you saw (tornado, funnel, wall cloud, hail with size, wind damage, flooding, downed lines, vehicle in
  ditch…), auto-fill location ("3 mi SW of Larimore, Grand Forks County"), time and details, and produce:
  1. A clean script to read when calling the NWS or sheriff.
  2. A ready-to-paste post for X (the owner already has a Shortcut for posting; offer the text to the share sheet).
  3. A SpotterNetwork / mPING report if those are set up.

## Done when
- Feed › Local shows live items (engine feed stubbed if spec 05 isn't merged), ranked, merged and mutable.
- Who-to-call works for ND and NE at least.
- Report formatter produces all three outputs.

## Status
_Not started._
