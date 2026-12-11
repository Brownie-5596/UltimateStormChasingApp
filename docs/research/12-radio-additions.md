# Research — 12 Radio additions

> Spec: `docs/specs/12-radio-additions.md` · Researched 2026-12-11 · Sources checked by fetching unless marked (unverified)

## 1. Already exists

### What Storm Radio already does (read from a shallow clone of `Brownie-5596/stormRadio`, 2026-12-11)

Build on these. Don't rebuild them.

- **Fetching:** `WeatherClient` (in `StormRadioCore`) wraps one `fetcher` and sends `User-Agent:
  StormRadio/1.0 (personal storm alert app; <contact>)`. Feeds it already reads:
  - `api.weather.gov/alerts/active?status=actual&area=<states>` (CAP JSON incl. storm motion and IBW tags)
  - `/points`, `/zones`, and `/products?office=…&type=…` (comma lists)
  - SPC `dayN otlk_<kind>.nolyr.geojson`, plus MD / watch / outlook text pages
  - IEM `geojson/lsr.geojson?hours=&states=`, IEM AFOS archive (replay)
  - SpotterNetwork `feeds/reports.txt` and `feeds/gr.txt`
  - mPING API (optional key), YouTube RSS, Broadcastify pages
- **Monitor loop:** `StormMonitor` is an actor that polls via `WeatherClient` and has network-free entry points
  `process(alerts:now:)` and `process(reports:now:)` for tests. `AppModel` owns the loop, plus `SpeechCenter`
  (priority queue, interrupts), `TonePlayer`, `LocationService` (continuous background location) and
  `NotificationService`.
- **Announcement kinds** (`Announcement.swift`): `warning, update, location, path, report, md, watch, outlook, afd,
  summary, system`.
- **Per-type settings:** `ProductRule` `{enabled, mode: AnnounceMode(speak/toneThenSpeak/tone/notifyOnly/off), tone:
  ToneID, maxDistanceMiles, priority 1…10, canInterrupt, announceUpdates, announceEnding, notify}`; `ReportRule` for
  reports. `ToneID` is string-backed (`custom:<file>` for user sounds). Settings decode only through
  `SettingsIO.decode` (merge onto defaults).
- **ETA math:** `StormPath.evaluate(motion:point:now:halfWidthMiles:)` in `AlertPhraser.swift` turns a warning's
  TIME…MOT…LOC into "heading your way, arrives in N minutes". **Reuse it for radar cells:** give it a cell position
  plus motion instead of a warning's motion line.
- **Already there, don't add:** watch/MD/outlook alerts, HWO spotter activation, LSR/SpotterNetwork/mPING reports,
  damage surveys, sunset countdown, no-signal warning, Data Saver, Siri/App Shortcuts, replay tool
  (`ReplayView` + `PastEvent.all` + `stormradio-cli iem`).
- No WidgetKit or ActivityKit code exists yet: only the README idea "an iOS widget, Live Activities". The in-app
  `HomeWidgets.swift` holds Radio-tab views, not a home-screen widget.

### Outside products

| Name | Link | Relevance |
|---|---|---|
| IEM NEXRAD storm attributes | https://mesonet.agron.iastate.edu/geojson/nexrad_attr.geojson ✅ | National radar storm cells with motion (`drct`, `sknt`), hail (`poh`, `posh`, `max_size`), `meso`, `tvs`, `top`, `vil`, `valid`. **Ready-made storm-track source.** |
| IEM placefile of the same | https://mesonet.agron.iastate.edu/request/grx/l3attr.txt ✅ | Shows how IEM draws cell tracks. |
| ProbSevere v3 | https://mrms.ncep.noaa.gov/ProbSevere/PROBSEVERE/ ✅ | Per-cell polygons with `MOTION_EAST/SOUTH`, `ProbTor/Hail/Wind`, `FLASH_RATE`, every 2 min (details in `docs/research/11-dashboard.md`). |
| RadarScope / RadarOmega | (apps) | Storm-track arrows with ETAs. Same idea, but they're paid, closed source and not spoken. Nothing to copy except the UI idea. |
| ntfy | https://docs.ntfy.sh/ ✅ | Phone pings from the engine (spec 05 owns this). Priorities 1–5; message max 4,096 bytes; attachments up to 15 MB (ntfy.sh defaults). |

## 2. Data sources

| Source | URL | Format | Update rate | ND | SD | NE | MN | IA | KS | License / terms | Key? | Free limits | Offline? | Checked |
|---|---|---|---|---|---|---|---|---|---|---|---|---|---|---|
| NWS alerts (existing) | `https://api.weather.gov/alerts/active` | GeoJSON | ~1 min | ✅ | ✅ | ✅ | ✅ | ✅ | ✅ | public domain; User-Agent required | no | unpublished rate limit | no | ✅ (event types: `Blizzard Warning`, `Snow Squall Warning`, `Blowing Dust …` exist; **no "Ground Blizzard" event type**) |
| **IEM NEXRAD storm attributes** | `https://mesonet.agron.iastate.edu/geojson/nexrad_attr.geojson` | GeoJSON (≈ 34 KB nationwide in winter) | each volume scan | ✅ | ✅ | ✅ | ✅ | ✅ | ✅ | IEM, free | no | be polite (≥ 2 min) | no | ✅ 200 |
| **ProbSevere v3** | `https://mrms.ncep.noaa.gov/ProbSevere/PROBSEVERE/MRMS_PROBSEVERE_<time>.json` | GeoJSON (gzip ≈ 5 KB) | 2 min | ✅ | ✅ | ✅ | ✅ | ✅ | ✅ | NOAA, public domain | no | – | no | ✅ 200 |
| NEXRAD Storm Tracking Info (product 58) | `https://tgftp.nws.noaa.gov/SL.us008001/DF.of/DC.radar/DS.58sti/SI.k{site}/sn.last` | Level III (≈ 1.4 KB) | each volume scan | ✅ | ✅ | ✅ | ✅ | ✅ | ✅ | public domain | no | – | no | ✅ 200 (no storms on test day; MetPy read the adaptation page; cell table not seen) |
| **WSSI blowing snow** | `https://mapservices.weather.noaa.gov/vector/rest/services/outlooks/wpc_wssi/MapServer/24/query?geometry=<lon>,<lat>&geometryType=esriGeometryPoint&inSR=4326&spatialRel=esriSpatialRelIntersects&outFields=impact,valid_time,start_time,end_time&f=json` (layers 24–27 = Blowing Snow Day 1/2/3/1–3; 1–4 = Overall) | JSON | WPC cycles | ✅ | ✅ | ✅ | ✅ | ✅ | ✅ | public domain | no | – | no | ✅ 200 (layer list and query tested) |
| **Visibility / wind obs** | `https://mesonet.agron.iastate.edu/api/1/currents.json?network=<ST>_ASOS` / `MN_RWIS` | JSON (`vsby`, `sknt`, `gust`, `wxcodes`, `utc_valid`) | 5–20 min | ✅ ASOS (37/40 with vsby) | ✅ ASOS; RWIS has no vsby | ✅ ASOS; RWIS no vsby | ✅ ASOS + 161 RWIS with vsby | ✅ ASOS (+4 RWIS) | ✅ ASOS | IEM | no | – | no | ✅ 200 |
| SPC watch probabilities (WWP) | `https://api.weather.gov/products/types/WWP` | text | per watch | ✅ | ✅ | ✅ | ✅ | ✅ | ✅ | public domain | no | – | no | ✅ 200 (17 recent products) |
| GOES-19 GLM flashes | `https://noaa-goes19.s3.amazonaws.com/GLM-L2-LCFA/YYYY/DDD/HH/` | NetCDF, 20-s files ≈ 0.45–0.5 MB | 20 s | ✅ | ✅ | ✅ | ✅ | ✅ | ✅ | NOAA Open Data | no | – | no | ✅ 200. **Engine only** |
| Blitzortung / LightningMaps | https://www.lightningmaps.org/ ✅ | websocket (unofficial) | real time | ✅ | ✅ | ✅ | ✅ | ✅ | ✅ | **"Commercial use … prohibited"**; data CC BY-SA 4.0 (forum); "apps … have to retrieve their data from a separate server and not from the servers of Blitzortung.org"; access granted after you run a station (forum; unverified) | – | – | – | ⚠️ terms via search only |
| Engine feeds (spec 05) | defined by spec 05 / `RemoteFeedClient` | JSON | engine | – | – | – | – | – | – | own | – | – | cache | n/a |

## 3. Gaps and blockers

- **No push (free Apple ID).** Every new ping is generated while the app runs: foreground, or background thanks to the
  radio's audio + location modes. Pings to the phone when the iPad app is off go through ntfy (spec 05). Time
  Sensitive notifications aren't allowed on a free account (Apple capabilities table, see
  `docs/research/00-foundation.md`), so local notifications can't break through Focus. The spoken radio is the real
  alert path.
- **Close lightning has no free real-time source in the app.** Options, best first:
  1. Engine reads GOES-19 GLM 20-s files from AWS (≈ 90 MB/h on the PC's line, not the hotspot) and publishes "flashes
     within N mi of the chase position" in its feed. GLM locates flash centroids to a few km, so it isn't
     ground-strike precision.
  2. In-app: ProbSevere `FLASH_RATE` (flashes/min per storm cell, GLM-based) gives "storm with lightning 8 miles
     west". Coarse, but free and 5 KB.
  3. Manual "close strike" button, which also feeds spec 11's 30-minute countdown.

  Blitzortung isn't usable without running a station and our own relay server, and its terms target non-commercial
  community projects. Skip it.
- **"Ground blizzard":** NWS has no separate event type. Ground blizzards come as Blizzard Warning or Winter Weather
  Advisory for blowing snow; the text says "blowing snow". Combine:
  1. WSSI Blowing Snow impact (minor/moderate/major/extreme) at your point and along your route (query points every
     ~10 mi);
  2. obs: `vsby ≤ 1 mi` with `gust ≥ 30 kt` (or `wxcodes` containing `BLSN`) within ~30 mi;
  3. alert text containing "blowing snow"/"ground blizzard";
  4. the drift map later (spec 17).
- **Storm-track ETAs:** radar cells are noisy (IDs change, motion jumps). Use IEM `nexrad_attr` (motion in
  `drct`/`sknt` = direction **from**, in knots; confirm the convention against a known case) or ProbSevere motion, and
  only announce cells that are strong (e.g. `max_dbz ≥ 50` or `ProbSevere ≥ 30 %`), track the same cell for 2 scans,
  and run them through `StormPath.evaluate`. Label them "radar estimate" in speech.
- **Widget (WidgetKit):**
  - Needs an app-extension target, so one more App ID (free accounts: 10 App IDs a week) and an **App Group** to
    share the "nearest alert / sunset / next ping" snapshot. Free accounts may use App Groups, but SideStore appends
    the team ID to the group name, and our unsigned CI build has no entitlements embedded. Details and workaround are
    in `docs/research/00-foundation.md` §3 (ad-hoc sign with entitlements; discover the group at runtime).
  - Widget refreshes come from `WidgetCenter.shared.reloadTimelines(ofKind:)` called by the running app. The system
    budgets background reloads (exact numbers unverified), so reload only when the content changes.
- **Live Activities (ActivityKit):**
  - Local updates from the running app work without push. Only push-driven updates need the Push capability, which we
    can't have.
  - Needs `NSSupportsLiveActivities = YES` in the app's Info.plist and the Live Activity UI inside the same widget
    extension.
  - Apple's documented limits (from memory; Apple's page is JS-rendered and couldn't be read, so unverified): a
    Live Activity can be active up to **8 hours**, then stays on the Lock Screen up to 4 more hours; the payload stays
    small (~4 KB).
  - For a long chase day, end and restart the activity. Because the app keeps running in the background (audio +
    location), it can keep updating it.
- **Directions relative to driving:** `CLLocation.course` is valid only when moving (course ≥ 0, speed > ~2 m/s).
  When stopped, fall back to compass directions ("to the northwest"). No data source needed.
- **Quiet hours:** pure settings logic. Warnings above a chosen priority must still break through (match Storm Radio's
  priority/interrupt model).

## 4. Recommendation

- **New announcement kinds** (append to `AnnouncementKind`, behind a clearly marked hook):
  `blowingSnow, stormInitiation, lightning, driving, fatigue, localReport, stormTrack`.
  - Each gets a `ProductRule` with defaults. `driving` and `fatigue` default to a new low-priority tone, priority ≤ 3,
    `canInterrupt = false`.
  - Old settings decode through `SettingsIO`'s merge, so they pick up the new defaults automatically.
- **Producers** (in `App/Features/RadioPlus/` + a Linux-testable `RadioPlusCore` or files under ChaseKit):
  - `StormTrackSource`: poll IEM `nexrad_attr.geojson` every 2–3 min while monitoring (≈ 34 KB; ask IEM whether a
    `?radar=` filter exists, else filter by distance), optionally ProbSevere. Keep cell continuity by ID + nearest
    position; ETA via `StormPath`.
  - `BlowingSnowSource`: WSSI point/route query every 30 min + IEM currents (ASOS + MN_RWIS) every 10 min in Winter
    mode only.
  - `LightningSource`: engine feed (GLM) if present, else ProbSevere `FLASH_RATE` within the distance setting.
  - `EngineFeedSource`: reads spec 05 / spec 14 / spec 04 feeds via ChaseKit's `RemoteFeedClient` for "first storm
    going up" and "urgent local reports".
    - Until spec 14 exists, a cheap stand-in for "first storm going up": the first ProbSevere object (or `nexrad_attr`
      cell with `max_dbz ≥ 45`) inside N mi of the target after a quiet period. Label it "first echo", not
      "initiation".
  - `DrivingAlertSource` and `FatigueSource`: protocol hooks that map modules (03/08/09/10) and spec 06 call; no
    network.
- **Relative directions:** a pure function `relativeDirection(bearingToTarget:, course:)` → ahead / ahead-left / left /
  behind-left / behind / behind-right / right / ahead-right (45° sectors, "ahead" = ±22.5°). Add it as an optional
  phrase block, defaulting off, appended through `MessageTemplate.normalize()` like Storm Radio does for new blocks.
- **Quiet hours:** a schedule in settings + a priority threshold; tones and speech below the threshold are held or
  sent as notifyOnly.
- **Widget + Live Activity:** one `UltimateChaseWidgets` app-extension target in `project.yml` (WidgetKit + ActivityKit,
  iOS 17). The app writes a tiny `RadioSnapshot` JSON (nearest alert, sunset, next ping, last update) to the App Group
  container. Live Activity state = current top alert + countdown. CI must ad-hoc sign with entitlements and the
  SideStore source must list the App Group entitlement (spec 00 research).
- **Tests:** feed recorded `nexrad_attr`, ProbSevere and WSSI JSON into the replay tool / `StormMonitor`-style
  network-free entry points. Pin the spoken phrasings in tests, as `WordingTests` does.
- **Skip:** Blitzortung, push-based Live Activity updates, Time Sensitive notifications, and NEXRAD Level III STI
  decoding in Swift (IEM's GeoJSON already decodes it).

## 5. Decisions that change the plan

- **Storm-track ETAs use IEM's `nexrad_attr.geojson`** (national radar cell attributes with motion), with ProbSevere
  motion as a second source. There's no need to decode Level III storm-tracking products ourselves.
- **Close lightning is engine-first (GLM)** with a coarse in-app fallback (ProbSevere flash rate). A precise "strike
  within 5 miles" ping isn't possible from free sources; say so in the settings text.
- **Ground blizzard ping = WSSI Blowing Snow + ASOS/RWIS visibility and gust + alert text.** NWS has no "ground
  blizzard" alert type. North Dakota and Kansas RWIS aren't in IEM, so in ND it relies on ASOS and WSSI.
- **Widget and Live Activity need App Group work in CI** (ad-hoc signing with entitlements + runtime group discovery);
  see 00 research. That's more than "add a target".

## 6. Open questions for the owner

- Which sideloader do you use (SideStore on device or Sideloadly from the PC)? The widget's App Group behaviour has
  only been traced in SideStore's code.
- Default distance for "close lightning", and should the 30-minute safety countdown start automatically from it?
- Quiet-hours times, and which alert types may always break through (e.g. tornado warnings only)?
