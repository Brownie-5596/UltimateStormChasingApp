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
**Built** on `feat/04-local-reports` (2026-12-11). Logic in `Packages/LocalCore` (tested on Linux), screens in
`App/Features/Local`.

Done:
- Feed › Local list: engine feed (`local-reports`, format in `Packages/LocalCore/LOCAL_REPORTS_FEED.md`; spec 05 isn't
  merged, so example items can be switched on), the radio's NWS / SpotterNetwork / mPING reports, IEMBot (storm reports,
  special weather statements, damage surveys from nearby offices), Bluesky accounts and searches (no login), RSS.
  Each item: source, time ago, place, distance and direction from you, photo/video flags, link to the original.
- Urgency ranking with editable keyword lists (urgent / notable / low), duplicate merging (same place + 30 min +
  similar words, same link, or the engine's group), mutes by source, word, county or single item, and county choice
  (everywhere, near you, within X miles, under warnings near you). Offline place finding ("3 mi SW of Larimore",
  "Larimore, ND", "Grand Forks County", or a town name near you).
- Speech for urgent items through the radio: own sound, priority below warnings (7 max), never interrupts, silent while
  snoozed; off by default.
- Replay: every report is saved per day; Replay scrubs through a day on a map with your track.
- Map: a MapKit map of the items in Feed › Local, and the `local.reports` layer declared in the manifest with
  `LocalMapLayer.geoJSON` ready for spec 01's map engine.
- Who to call: NWS office (spotter line when typed in, else main number), sheriff / dispatch non-emergency, power
  companies (star yours), state road line, highway patrol (\*55 in NE), nearest ERs, your own numbers. One tap to call.
  Data for ND, SD, NE, MN, IA, KS built by `Packages/LocalCore/tools/build_whotocall.py`; ND and NE sheriffs bundled.
- Report formatter: phone script (read-aloud friendly), X post for the share sheet, SpotterNetwork text, and an mPING
  report (sent directly with an mPING key, otherwise opens mPING). Includes winter kinds (heavy snow, blizzard, ice).

Decisions changed (from the research):
- Who-to-call sources follow `docs/research/04-local-reports.md` §5 (HIFLD is gone): ND POST list, NE PSC PSAP list,
  EIA-861 2025, CMS hospitals. SD/MN/IA/KS sheriffs are not bundled (the 2019 HIFLD archive wasn't reachable); the card
  says so and the owner can add numbers.
- SpotterNetwork has no public report API: the formatter copies the text and opens the site.
- The Storm Radio scanner news accounts stay in the radio's settings (not moved, so the radio's files aren't touched);
  Feed › Local › Sources lists them as links. The engine reads X/Facebook.

Not done / later:
- Spec 01 map layer drawing (waits for the map engine; data is ready).
- Bluesky handles, RSS feeds and spotter lines must be filled in by the owner.
- 27 small Nebraska counties have no dispatch number in the NE PSC list.
