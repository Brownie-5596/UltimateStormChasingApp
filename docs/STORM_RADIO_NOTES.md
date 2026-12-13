> **Copied from Storm Radio's `CLAUDE.md`** (Brownie-5596/stormRadio at 60c0c05). It still describes the radio engine
> and its audio rules accurately. What changed in Ultimate Chase (see `docs/ARCHITECTURE.md`):
> - The app entry is `App/UltimateChaseApp.swift`, the tab bar `App/ContentView.swift`. Tabs are Radio | Feed | Map |
>   Dashboard | Chase: Products is now Dashboard › Products, Chasers is Chase › Chasers, Feed has a third segment (Local).
>   `AppModel.Tab` is ChaseKit's `AppTab`; jump with `model.open(.chase, section: "chase.chasers")`.
> - Bundle id `com.ultimatestormchasing.app`, display name "Ultimate Chase", target/product `UltimateChase`.
> - CI tests every package, builds `UltimateChase.ipa` (version `0.3.<run>`), and **only `main`** publishes to the
>   `latest` release; branches upload an artifact. `UpdateChecker` reads this repo.
> - Settings export is now a bundle (radio + chase settings); the radio part is still exactly Storm Radio's format.

# Storm Radio — notes for coding sessions

Personal iOS/iPadOS storm-alert "radio" (sideloaded with Sideloadly; single user). Reads NWS alerts, SPC products,
AFDs and storm reports aloud, filtered by a per-profile configuration. See README.md for the feature list.

## Layout
- `Packages/StormRadioCore` — all logic, Foundation-only (builds/tests on Linux). Public API used by the app.
  - `WeatherAlert.swift` (NWS CAP JSON → model, IBW tags, storm motion), `VTEC.swift`, `Geo.swift`
  - `AlertTracker.swift` — groups messages by VTEC event key (watches keyed nationally `SPC.TO.A.0123`),
    emits lifecycle events (initial/issued/updated/partiallyCancelled/cancelled/expired/ended/upgraded) + `AlertChange` diffs.
  - `AlertPhraser.swift` + `Announcement.swift` — wording (template blocks or `{placeholder}` custom format), update/cancel text,
    `StormPath` ETA math, `AlertGeo` distances.
  - `StormMonitor.swift` — **actor**; polls feeds via `WeatherClient`, applies profile rules (range, per-type distance, polygon area),
    produces `Announcement`s. `process(alerts:now:)` / `process(reports:now:)` are network-free entry points for tests.
  - `Settings.swift`, `ProductCatalog.swift` (default rules + built-in profiles), `SettingsIO.swift` (lenient import: deep-merge onto defaults).
  - `StormReports.swift` (IEM LSR GeoJSON, SpotterNetwork placefile, mPING), `SPCProducts.swift` (MD, SEL watch, outlook text + GeoJSON, AFD).
  - `ThreatWording.swift` — traditional threat wording ("Radar indicated tornado with…"), `SourceInfo` (parses SOURCE… lines into
    who/verb/detail), `TimeText` ("946 PM CDT" → "9:46 PM"), situation line, rain totals, emergency area.
  - `NWSTextProduct.swift` — raw NWS text warning parser (VTEC segments, LAT…LON, TIME…MOT…LOC, IBW tags), `EventReplay`
    (what /alerts/active would have shown over time), `IEMArchive` (IEM AFOS text archive), `PastEvent.all` (curated replays).
  - `Counties.swift` + generated `CountyData.swift` (Census 2020 gazetteer via `tools/make_county_table.py`; 2020 keeps CT's
    8 counties, matching NWS/scanner sites): `CountyDirectory` lookups by FIPS, UGC (`OKC027`), SAME (`040027`), distance, name.
  - `Scanners.swift` — `Broadcastify` URLs (state page = `/listen/stid/<state FIPS>`, county page = `/listen/ctid/<RR id>`),
    `harvestScript` (JS run on a state page → county links), `ScannerDirectory` (learned ctids, saved by the app), `ScannerFeed`,
    mixer rules (`FeedCategory` from feed names, `ScannerPriorityMode`, `ScannerMixer.volumes` = talk-over ducking), `ScannerAccount`.
  - `ScannerTalk.swift` — `ScannerMetadata.clean` (stream "now playing" text → talkgroup + radio ID; drops "Scanning..." and the
    feed's own name), `TalkTracker` (recent-traffic log from meter talk start/stop; late tags attach to the current/just-ended call).
  - `Preferences.swift` — `DataSettings`/`DataPlan` (Data Saver intervals; alerts never slowed), `QuickAction` (Radio tab buttons),
    `DisplaySettings` (flash banner, ticker, button order).
  - `ResourceLinks.swift` — built-in link templates (all checked to load) + `{placeholder}` filling, IEM event page URL.
  - `HazardousWeatherOutlook.swift` — HWO parser (segments by UGC, day one / days 2–7 / spotter statement), spoken text.
  - `Awareness.swift` — `ConnectionWatch` (no-data warning), `SunTimes` (NOAA sunrise/sunset).
  - `NWSOffices.swift` + generated `NWSOfficeData.swift` (office id/ICAO/city/state); counties carry their CWA(s).
  - `OfficeFeed.swift` — "NWS offices" feed: `OfficeProductKind` groups, `OfficeProduct` (+`setText` → title/summary),
    per-type summaries (warnings via `NWSTextProduct`, headline paragraphs, LSR columns, HWO/AFD), `readableCase` for SHOUTING.
    API: `/products?office=KOUN,KTSA&type=TOR,PNS` — comma lists (a repeated param keeps only the last one).
  - `RadioFrequencies.swift` + generated `NWRData.swift` (tools/make_nwr_table.py from weather.gov/source/nwr/JS/CCL.js):
    `NWRCoverage` (county FIPS → transmitters, ranked by watts/distance²; `parseCCL` for the app's "Update" button),
    `RadioChannels` (WX1–7, 146.52/146.55/446.0, FRS/GMRS, MURS, RepeaterBook/RadioReference links), `RadioSettings`.
  - `DamageSurvey.swift` — PNS damage survey parser (DAT format: Rating / Estimated Peak Wind / Path… / Start Lat/Lon) + speech.
  - `Chasers.swift` — `Chaser`/`ChaserSettings`/`ChaserCatalog` (channel ids checked), YouTube RSS (`feeds/videos.xml`) +
    optional Data API `videos.list` status, title-based live guess (0 views = scheduled, not live), SpotterNetwork positions
    (`feeds/gr.txt`; phone/email dropped), `ChaserMonitor` actor (go-live announcements, `refreshPositions` for the map).
    Built-in chasers added later reach old settings once via `ChaserSettings.knownDefaults` + `mergeNewDefaults()` (called by
    `AppSettings.normalize()`). Don't use YouTube's private/innertube APIs.
  - `SpeechText.swift` — `SpeechRewriter` (pronunciations + weather jargon with position mapping for highlights), sentence splitter.
  - `ToneSynth.swift` — built-in tones generated as PCM. `ToneID` is string-backed; `custom:<file>` = user sound in Documents/Sounds
    (played by the app's `TonePlayer` via AVAudioPlayer, falls back to double beep if missing).
- `App/` — SwiftUI app (iOS 17+). Tabs: Radio, Feed (Radio | NWS offices), Chasers, Products (MD/watch/outlook/NWS/report
  browser), Map. Settings is a sheet (gear on the Radio tab, `AppModel.settingsPresented`).
  `ReadableText` = tap-a-word-to-read text with spoken-word highlight (SpeechCenter.read / readingHighlight).
  `SpeechCenter` speaks one sentence per utterance (pause, slower first sentence), applies pronunciations/jargon via
  `SpeechRewriter`, and picks voices through `VoiceCatalog` (best installed Premium/Enhanced voice when none chosen).
  Settings › Replay a real past event (`ReplayView`) runs `PastEvent`s through a separate `StormMonitor`. `AppModel` (@MainActor) owns the monitor loop, `SpeechCenter` (priority queue, interrupts,
  AVSpeechSynthesizer, audio session ducking), `TonePlayer` (AVAudioEngine + silent keep-alive), `LocationService`, `NotificationService`, `Storage`.
  `ScannerService` keeps ONE persistent `WKWebView` (parked invisibly in the window when the sheet closes so audio continues),
  learns Broadcastify county IDs from state pages, plays direct streams in a mixer (one AVPlayer per `MixerChannel`, priority
  order = array order; `ScannerMixer.swift` meters each with an MTAudioProcessingTap; a 0.15 s timer applies
  `ScannerMixer.volumes`; `StreamMetadataListener` reads each stream's ICY title = talkgroup; `ScannerActivity` is the traffic
  log, a separate ObservableObject so transmissions don't re-render the whole app), and pauses/ducks during speech (`SpeechCenter.onActivityChanged`). While it plays, `SpeechCenter.holdSession` keeps the audio session active and never
  deactivates/reconfigures it (that would stop the scanner). `App/Intents/StormRadioShortcuts.swift` = Siri/App Shortcuts using `AppModel.shared`.
  Radio tab: `QuickButtonGrid` + `MoreActionsSheet`, `AlertTicker`, and `FlashBanner` (overlay in `ContentView`, set via
  `AppModel.flash` in `deliver()`) live in `HomeWidgets.swift`. Data Saver: `NetworkWatch` (NWPathMonitor) → `AppModel.savingData`;
  views set `officeFeedVisible` / `chasersVisible` / `mapChasersVisible` so hidden feeds don't download.
  Broadcastify Premium: login in `KeychainStore`; `playPremium` streams `audio.broadcastify.com/<feed>.mp3` with a Basic auth
  header via `AVURLAsset` option `AVURLAssetHTTPHeaderFieldsKey`. `ChasersViews.swift` (tab, live tiles with
  `hqdefault_live.jpg?r=<frameRefresh>`, watch sheet), `OfficeFeedViews.swift` (timeline, detail, damage survey map).
- `project.yml` — XcodeGen; `.xcodeproj` is generated and git-ignored.
- `tools/settings-editor.src.html` → `tools/settings-editor.html` via `tools/build_settings_editor.py <defaults.json>` (embeds defaults).

### Spec 12 hooks (Radio additions)
Small, marked "Spec 12 hook" in the code: new `AnnouncementCategory` cases (appended), `ToneID.road`,
`PhraseBlockKind.relativeDirection` (off by default in `MessageTemplate.standard`), `AlertContext.heading` and
`StormMonitor.setHeading(_:)`, `RelativeDirection.swift`; in the app `SpeechCenter.willEnqueue`,
`AppModel.deliverFromModule(_:)` / `setDrivingHeading(_:)`, and icons/colors in `Theme`. Everything else for spec 12 is
in `App/Features/RadioPlus/`, `Packages/RadioPlusCore/` and `Widgets/` (see docs/ARCHITECTURE.md).

## Build & test
- Linux: Swift toolchain may need installing (swift.org tarball, Ubuntu 24.04). Then `cd Packages/StormRadioCore && swift test`.
- Live check: `swift run stormradio-cli simulate --lat 35.22 --lon -97.44 [--radius 150]`.
- Wording check against real events: `swift run stormradio-cli iem --pils TORTSA,SVSTSA --start 2024-05-07T01:30:00Z
  --end 2024-05-07T03:30:00Z --lat 36.7473 --lon -95.9808 --tz America/Chicago --quiet` (see `PastEvent.all` for more).
  Review every sentence after wording changes; `WordingTests` pin the key phrasings.
- iOS build only happens in GitHub Actions (`.github/workflows/build-ios.yml`, macos-15, Xcode 16.4): runs core tests,
  `xcodegen generate`, unsigned `xcodebuild`, zips `Payload/` → `StormRadio.ipa`, uploads the artifact and publishes the
  `latest` release (see below). Compile errors are printed by the "Show compile errors" step.
- App target uses Swift 5 language mode (minimal concurrency checking).
- Each CI build gets version `0.2.<run number>` / build `<run number>` and is published to the fixed `latest` release
  (`StormRadio.ipa`, `altstore-source.json` made by `tools/make_altstore_source.py`, `icon.png`). The app's `UpdateChecker`
  reads that source file to show "update available".

## Conventions / gotchas
- Settings are Codable with no per-field defaults in decoding; **always go through `SettingsIO.decode`** (it merges onto defaults).
  When adding a setting: add it to the struct + init default, and (optionally) a label in `tools/settings-editor.src.html` LABELS,
  then rebuild the editor HTML.
- New `PhraseBlockKind` cases are appended disabled to old templates by `MessageTemplate.normalize()`.
- NWS `/alerts/active` includes CAN/EXP messages briefly; events missing for 2 polls are treated as ended/expired.
- Keep spoken text TTS-friendly (spell "N W S", avoid URLs; use `Spoken.normalizeForSpeech`).
- No paid-account entitlements (CarPlay, critical alerts, push) — sideloaded with a free Apple ID.
- `MTAudioProcessingTapCreate` hands back `Unmanaged<MTAudioProcessingTap>?` in the CI SDK (Xcode 16.4): `takeRetainedValue()`.
- Pushes that only touch `**.md`, `docs/**` or `tools/**` don't run the iOS build (paths-ignore).
