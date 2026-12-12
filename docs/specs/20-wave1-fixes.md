# 20 — Fixes from Wave 1 testing

**Goal:** fix what the owner hit while testing Wave 1 on the iPad (December 12), and finish the map hookups that were
left for later because the map engine was built at the same time as Local and Chase.

**Owns:** `App/Map/`, `Packages/MapCore/`, `App/Features/Local/`, `Packages/LocalCore/`, `App/Features/Chase/` and
`Packages/ChaseLogCore/` (except the tow-eye lookup, which belongs to spec 21).

**Shared files you may need (smallest possible change, list each one under "Shared files touched"):**
`App/Shared/SectionedTabView.swift`, `App/Views/Theme.swift`, `App/AppModel.swift`, `App/Services/LocationService.swift`,
and the alert download in `Packages/StormRadioCore` (`StormMonitor.swift`, `WeatherClient.swift`, `Awareness.swift`).
Read `docs/STORM_RADIO_NOTES.md` before touching the radio. Every existing radio test must stay green; add tests for
what you change. Spec 12 (Radio additions) also edits StormRadioCore, so the owner runs it after this one is merged.

Work through the items in order: the first three are the ones he notices every time he opens the app.

---

## 1. Chase and Dashboard section buttons hidden under the tab bar
**What he saw:** on the Chase tab, the row of section buttons (My chase, Log & season, Winter & recovery) runs into the
tab bar at the top of the screen. Guides, Achievements and Chasers are hidden behind it and can't be reached.

**Why:** `SectionBar` (in `App/Shared/SectionedTabView.swift`) sits at the very top of the tab's content. On iPadOS 18
and later the tab bar floats at the top of the screen, in the same row. The Dashboard tab uses the same bar.

**Done when:** the section buttons sit on their own row, fully below the tab bar, on the iPad in landscape and
portrait (and in Split View), and on the iPhone (tab bar at the bottom). Every section is reachable on Chase and on
Dashboard. Nothing else on those screens moves under the tab bar either. Also check the Feed tab's switch between
its sections (it sits in the middle of the navigation bar, `FeedView.swift`), which shares that row on the iPad.

## 2. A tapped report fills the whole Local reports map
**What he saw:** Feed › Local › Map › tap a pin: the report card grows to fill the whole screen. The only way back to
the map is the back arrow, then opening the map again.

**Why:** the card is `LocalClusterRow` inside the map's bottom inset (`App/Features/Local/LocalMapViews.swift`). Its
colored side bar is a shape with no height, so it stretches to all the height it's offered.

**Done when:** the card is only as tall as its text, has a close (X) button in its top-right corner, closes when you
tap empty map, and has a clear **Open** button for the full report. (Item 3 moves this map onto the main Map tab; fix
the card there, and in Replay, which stays on its own screen for now.)

## 3. Local reports, marks and today's route on the main Map
**What he asked:** "are we going to have this on the main map eventually, so we can see everything." Yes: the plan
is one map with everything on it, and no Apple Maps.

**Why it isn't there yet:** Local and Chase were built while the map engine was still being written. Their layers are
declared (`local.reports`, `chaselog.marks`, `chaselog.route`, so they show as switches in the Map's **Layers** menu)
but nothing registers a `MapLayerModule` for them, so they draw nothing. Feed › Local draws its own Apple Maps
(MapKit) screen instead.

**Done when:**
- The **Local reports** layer draws on the main Map (data from `LocalMapLayer.geoJSON`): pins colored by urgency with
  the report-type icon (item 8), grouped like the Feed, updating as reports arrive. Tapping one opens the Map's normal
  card (medium height, not full screen): source, text, time ago, distance and direction from you, **Open** (the full
  report) and **Open the original post**.
- **My marks** and **Today's chase route** draw on the main Map too (the Chase tab's marks with their label icons, and
  the GPS track of the open chase).
- Feed › Local › **Map** switches to the Map tab, turns the Local reports layer on and zooms to the reports (or to the
  one report you came from). The Local section's own MapKit map is removed.
- Replay may keep its own screen for now. List every remaining MapKit screen (Chase log list and detail, the old radio
  screens) in the Status section so spec 10 can move them later.

## 4. Every NWS alert on the map, not just what the radio speaks
**What he asked:** does the map only show warnings in my zone, and can it show every warning possible (it helps in
quiet times, like winter).

**Why:** the map draws the radio's list (`model.activeAlerts`). That list only has the alert types turned on in the
active radio profile's **Warnings & watches** settings, and only for the radio's state plus its neighbors (the
"Only download my state + neighbors" setting). A profile that listens from a fixed point far away means the map shows
that faraway region, not where he is.

**Done when:**
- The map has its own alerts layer that shows **every active NWS alert type** (warnings, watches, advisories,
  statements: winter storm, blizzard, extreme cold, high wind, dense fog, special weather statements and the rest),
  whatever the radio profile speaks. The radio's spoken alerts don't change.
- Colors follow the official NWS hazard map colors (weather.gov/help-map), with a legend.
- In **Layers**, switches for Warnings, Watches, Advisories, and Statements and other (all on by default).
- Coverage: the chase region by default (ND, SD, NE, MN, IA, KS and their neighbors), plus wherever the map is
  looking. A **Whole U.S.** switch for more.
- Alerts with no polygon of their own (most winter and county-based alerts) are drawn from NWS forecast zone and county
  outlines that ship with the app or download once as a map file, not one download per zone.
- Data: reuse the radio's alert download where you can (it already downloads every type, then filters). Refresh about
  every minute while the Map is on screen. Follow Data Saver on cellular for the extra area. The radio's own alert
  checks are never slowed.
- Tapping an alert shows its headline, times and full text, as the map does now.
- When the last good download is old, the map says so ("Alerts as of 1:52 PM").

## 5. Alerts keep coming when api.weather.gov has trouble
**What happened:** at 1:54 PM the alert check and the nearest-station lookup both got **HTTP 503** ("temporarily
unavailable") from api.weather.gov. After 3 minutes with no alert data the radio said it had lost its connection
(Storm Radio's existing "Warn if no data for 3 min" setting), and it was restored about 2 minutes later. The app asks
for alerts once every 30 seconds, which is normal use, so this was the NWS server, not the app or his Wi-Fi.

**Done when:**
- After a server error (5xx) the alert check retries sooner (for example after 5 and 15 seconds) instead of waiting
  the full interval, then goes back to normal.
- The spoken message tells the two cases apart: "The N W S alert server isn't answering. Your internet is working."
  versus "No internet connection." It names the app as "the app" or "Ultimate Chase", not Storm Radio.
- **Backup source:** while api.weather.gov keeps failing, warnings (with polygons) come from the Iowa Environmental
  Mesonet's current warnings service (mesonet.agron.iastate.edu; it gets NWS products separately from api.weather.gov).
  Check its API page for the current endpoint. Use it only while the NWS fails, at the normal alert interval, and
  switch back as soon as the NWS answers. Alerts from the backup are marked as such on screen, and Settings ›
  **Source status** shows which source is in use.
- No change in behavior while api.weather.gov works.

## 6. Nearest station (Chase › Winter & recovery)
**What he saw:** **Nearest station** showed "Couldn't get the nearest observation: The operation couldn't be
completed. (NSURLErrorDomain error -1011.)"

**Why:** -1011 is the app's own "bad server response" for any HTTP error; this one was the 503 from item 5. The
lookup also uses `/points/{lat},{lon}/stations`, which the NWS marks as deprecated (it redirects).

**Done when:**
- It gets the station list the documented way: `/points/{lat},{lon}`, then the `observationStations` link in that
  answer, then `/stations/{id}/observations/latest`.
- If the NWS fails, it falls back to the nearest METAR from aviationweather.gov's data API.
- Errors are in plain words: "The weather service didn't answer (error 503). Try again in a minute." No error domains
  or codes beyond the HTTP number.
- It uses your live position (item 7) and shows the station name and how far away it is.
- The Temperature and Wind fields show their unit once (they show "°F °F" and "mph mph" now) and are big, easy to tap
  boxes.

## 7. Your position without a GPS receiver
**What he saw:** with no external GPS connected, Google Maps still showed where he was on the iPad, but this app
didn't.

**Background:** a Wi-Fi iPad still gets a position from nearby Wi-Fi networks, and the app can ask iOS for that the same
way Google Maps does. Two things get in the way now:
- The app only starts location updates while the radio is monitoring.
- With a radio profile set to listen from a fixed point, "where you are" (`AppModel.currentReferencePoint`) is that
  fixed point. That one point drives distances in Feed › Local, the map's starting view, and the nearest-station
  lookup.

**Done when:**
- Everything that means "where I am" (the Map's dot and follow mode, distances and directions in Feed › Local, nearest
  station, **Add where I am**, the chase log track) uses the iPad's live position whenever iOS has one: GPS or Wi-Fi,
  monitoring on or off. The radio profile's fixed point is used only for the radio's listening area.
- Location permission is asked the first time the Map or Chase tab needs it, not only when monitoring starts.
- One place shows where the position comes from: "GPS, ±5 m", "Wi-Fi estimate, ±80 m, 20 s ago", or
  "No position yet". Put it on the Map (a small line or button) and on Chase › My chase.
- If Precise Location is off for the app, say so in plain words and how to turn it on (Settings app › **Privacy &
  Security** › **Location Services** › **Ultimate Chase** › **Precise Location**).
- Location only runs in the background while monitoring or during an open chase (battery).

## 8. Report and mark icons
**What he saw:** the funnel cloud icon is Apple's hurricane symbol, and wall cloud is a plain cloud.

**Why:** SF Symbols has no funnel or wall cloud. `MarkLabels.all` (`Packages/ChaseLogCore`) uses `hurricane` for
funnel and `cloud.fill` for wall cloud. Reports use `cloud` for both (`MapColors.reportIcon` in MapCore,
`Theme.icon(forReport:)`, `ObservationKind` in LocalCore's report formatter).

**Done when:**
- New icons, **drawn for this app** (original designs; he likes the simple storm icons in the WeatherFront app, so
  aim for that clean, readable style without copying any app's icons):
  - funnel cloud: a cloud base with a narrow funnel that doesn't reach the ground
  - tornado: a funnel reaching a ground line
  - wall cloud: a cloud base with a lowered, flat-bottomed block under it
  - rotating wall cloud: the same with a curved rotation arrow
  - shelf cloud, hail, wind damage, flooding, snow, ground blizzard, sprite, structure, lightning
- They work at map-pin size (about 13 pt) and on the big mark buttons (40 pt or more), in light and dark mode, as
  template images (tintable). SVG sources are kept in the repo.
- Used everywhere the old ones were: Chase › My chase mark buttons and marks list, map report pins and the legend,
  Feed rows, Local report pins.
- The pull request includes a preview image of every icon at both sizes, so he can approve them before merging. If he
  hasn't answered within the session, merge anyway; he can ask for changes later.

## 9. Imagery loads slowly when zoomed in close
**What he saw:** with no Esri key, zooming in close takes 15 seconds or more to show imagery, on Wi-Fi.

**Why:** USGS Imagery is a fast, cached tile set up to zoom 16. Past that, "Sharper aerial photos when zoomed in
close" asks the USGS NAIP image server to draw every picture on request (`exportImage` in `Imagery.swift`). That takes
seconds per picture. It also starts at zoom 16, where it duplicates the fast cached tiles.

**Done when:**
- Sharper NAIP photos start at zoom 17 (where the cached tiles end), not 16.
- They're only requested once the map stops moving, not for every zoom level you pass through on the way in.
- While they load, the stretched zoom-16 tiles stay on screen, and a small "Loading sharper photos…" note shows.
- Layers › Imagery says in one line that Esri World Imagery is the fastest sharp option and where to add the free key.
- Write down the time to a sharp picture before and after (same spot, Wi-Fi) in the pull request.

**North America only?** No change needed. The app never downloads imagery for the world: it keeps what you've looked
at (up to 400 MB) plus the areas you save, so limiting the region wouldn't save space. Add that sentence as a footnote
under **Offline maps**.

---

## Test steps
Write them per `docs/TEST_STEPS.md`, starting with the setup the owner does himself (switching the radio profile to
GPS, adding the Esri key if he wants it). Cover each item above.

## Status
Done (branch `feat/20-wave1-fixes`). All nine items are in; the test steps are in the pull request.

1. Section buttons and the Feed switch sit below the iPadOS 18 floating tab bar (iPad, regular width only; iPhone and
   Split View narrow widths are unchanged because the tab bar is at the bottom there).
2. One tapped card (no alerts under the finger) floats over the map, only as tall as its text, with an X, closing when
   you tap empty map, and a main **Open** button. Same card on Local's Replay.
3. Local reports, My marks and Today's chase route are map layers. Feed › Local › **Map** and **Show on map** switch to
   the Map tab with the layer on, zoomed to the reports. Local's Apple Maps screen is gone. Screens still on Apple
   Maps (MapKit), for spec 10: Local › Replay, Chase log list map and chase detail map, and the old radio screens
   (the old map screen, Products' small maps, the chaser page, the NWS office feed's maps and the listening-area
   picker in Settings › Location & area).
4. Four alert layers (Warnings, Watches, Advisories, Statements and other), every NWS alert type, NWS hazard-map colors,
   legends, a **Whole U.S.** switch, outlines from bundled NWS zone and county shapes (2.3 MB, simplified to about
   1 km), refreshed every minute while the Map is open, "Alerts as of 1:52 PM" when older than 3 minutes. Decision: the
   map downloads its own copy (the radio's download is filtered to its profile and its states, so it can't be reused
   for "every alert"); the radio's checks are untouched.
5. Retries after 5 and 15 seconds on a server error or no answer; separate spoken messages for "the N W S alert server
   isn't answering, your internet is working" and "no internet connection", naming Ultimate Chase. While the NWS fails,
   warnings come from the Iowa Environmental Mesonet (storm-based warnings only: watches and advisories already known
   are kept, new ones wait for the NWS), marked **Backup source**, shown in Settings › **Source status**. The
   connection-lost wording in the radio's existing test changed from "Storm Radio has not…" to "Ultimate Chase hasn't…".
6. Nearest station: `/points` → `observationStations` → latest, falling back to the nearest airport report from
   aviationweather.gov; plain error messages with the error number; uses your live position; shows the station name
   and distance. Temperature and Wind are big boxes with the unit shown once, and they fill in after **Nearest station**.
7. Live position (GPS or Wi-Fi) for the map, Local distances, nearest station, the chase log and track; the fixed point
   is only the radio's listening area. One-line position status on the Map (bottom-left) and Chase › My chase, with
   help for Precise Location being off. Background location only while monitoring or with an open chase.
8. Thirteen original icons (`uc.*`, SVG sources and generator in `Packages/MapCore/tools/icons`), used in the mark
   buttons and list, map report pins and legends, Feed rows, Local pins and the report formatter.
9. NAIP from zoom 17, asked for only once the map stops moving (finger gestures only, so following you while driving
   doesn't flicker), "Loading sharper photos…" note, Esri line in Layers › Imagery, footnote in Offline maps.
   Measured from a cloud server (one iPad screen of NAIP pictures, 6 at a time, pinching from zoom 15 to 17.5):
   central Nebraska 23.4 s → 21.0 s, central South Dakota 44.4 s → 19.7 s, central Iowa 27.1 s → 26.6 s to a sharp
   screen. Half the pictures are asked for, but each NAIP picture is drawn on request and stays slow (about 2 s each);
   Esri World Imagery is the fast option.
