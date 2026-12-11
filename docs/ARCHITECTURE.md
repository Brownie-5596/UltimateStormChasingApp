# Architecture

How the app is put together and how a module plugs in. Written by the foundation session (spec 00); every other
session builds from it. If you change a shared piece, update this file in the same pull request.

## The pieces

```
App/                         SwiftUI app (iOS 17+, Swift 5 language mode), generated into Xcode by XcodeGen (project.yml)
  UltimateChaseApp.swift     @main: creates AppModel.shared + ChaseServices.shared, injects both as environment objects
  ContentView.swift          the five tabs (spec 00 owns it)
  AppModel.swift             Storm Radio's app state: radio settings, monitor loop, speech, scanner, location, Data Saver
  Shared/                    spec 00's app-side services: ChaseServices, AppModule, FoundationModule, SectionedTabView,
                             ChaseSettingsViews (Settings › Chasing pages)
  Modules/AppModules.swift   THE list of modules (one line per module)
  Map/MapTab.swift           the Map tab seam (spec 01 owns App/Map/)
  Features/<Module>/         each module's screens and app-side code (owned by that module)
  Views/, Services/,         Storm Radio's screens and services (the radio; see docs/STORM_RADIO_NOTES.md)
  Intents/
Packages/
  StormRadioCore/            the radio engine (Foundation only, Linux-testable)
  ChaseKit/                  shared models and services for every module (Foundation only, Linux-testable; spec 00)
  <Module>Core/              each module's Linux-testable logic and tests
```

Rule of thumb: **logic in a package, views in `App/Features/<Module>/`.** Packages never import UIKit, SwiftUI, MapKit,
CoreLocation or MapLibre, so `swift test` runs in cloud sessions on Linux.

## Tabs

| Tab | View | How modules add to it |
|---|---|---|
| Radio | `RadioView` (Storm Radio) | spec 12 only, through small hooks |
| Feed | `FeedView` (Storm Radio): segments Radio, NWS offices, **Local** | register section `feed.local` (spec 04) |
| Map | `MapTab` → `MapScreen` (Apple Maps for now) | spec 01 replaces `MapTab`'s body; layers via `MapLayerInfo` (below) |
| Dashboard | `SectionedTabView(tab: .dashboard)` | register `ModuleSection`s with `tab: .dashboard` |
| Chase | `SectionedTabView(tab: .chase)` | register `ModuleSection`s with `tab: .chase` |

Dashboard and Chase show their sections as a row of big buttons on top (it scrolls sideways when there are many).
Today they hold:

| Section id | Tab | Order | What | Owner |
|---|---|---|---|---|
| `feed.local` | Feed | 0 | placeholder "Coming soon: local reports" | spec 04 replaces |
| `dashboard.products` | Dashboard | 0 | Storm Radio's Products screen | foundation |
| `dashboard.panels` | Dashboard | 100 | placeholder | spec 11 replaces |
| `chase.mychase` | Chase | 0 | placeholder | spec 06 replaces |
| `chase.chasers` | Chase | 1000 | Storm Radio's Chasers screen | foundation |

To jump somewhere from code: `model.open(.chase, section: "chase.chasers")`. `AppModel.Tab` is ChaseKit's `AppTab`.
Settings stays a sheet: `model.settingsPresented = true`.

## Adding a module (step by step)

1. **Package** `Packages/<Module>Core/` (swift-tools 5.9, `platforms: [.iOS(.v17), .macOS(.v13)]`), depending on ChaseKit
   by path (`.package(path: "../ChaseKit")`) and StormRadioCore if needed. Put the manifest and all logic here, with tests.
2. **Manifest** (in the package, so it's testable):
   ```swift
   import ChaseKit
   public enum ChaseLogInfo {
       public static let manifest = ModuleManifest(
           id: "chaselog", name: "Chase log",
           sections: [ModuleSection(id: "chase.mychase", tab: .chase, title: "My chase", systemImage: "flag.checkered", order: 0)],
           settingsPages: [SettingsPage(id: "chaselog.settings", title: "Chase log", systemImage: "flag.checkered")],
           mapLayers: [],
           jobs: [BackgroundJob(id: "chaselog.autosave", title: "Save the open chase", everySeconds: 60, dataUse: .none)])
   }
   ```
   Ids: module ids are short lowercase words (`local`, `chaselog`, `roads`). Every other id starts with the tab
   (`chase.…`, `dashboard.…`, `feed.…`) or the module id (`chaselog.settings`, `roads.railroads`). Duplicates are
   reported in Settings › Chasing › Modules (and by `ModuleRegistry.problems`).
3. **App side** `App/Features/<Module>/<Module>Module.swift`:
   ```swift
   import SwiftUI
   import ChaseKit
   import ChaseLogCore

   struct ChaseLogModule: AppModule {
       let manifest = ChaseLogInfo.manifest
       func sectionView(_ id: String) -> AnyView? { id == "chase.mychase" ? AnyView(MyChaseView()) : nil }
       func settingsView(_ id: String) -> AnyView? { id == "chaselog.settings" ? AnyView(ChaseLogSettingsView()) : nil }
       func runJob(_ id: String, services: ChaseServices) async { /* … */ }
       func start(services: ChaseServices) { /* once at launch, optional */ }
   }
   ```
   Dashboard/Chase section views bring their own `NavigationStack`. The Feed › Local view must **not** (it's shown inside
   Feed's NavigationStack; use `NavigationLink(destination:)`). Settings pages are pushed inside Settings' NavigationStack.
   Views get `@EnvironmentObject var model: AppModel` and `@EnvironmentObject var services: ChaseServices`.
4. **Register** with one line in `App/Modules/AppModules.swift` (`ChaseLogModule(),`), and add your package to
   `project.yml` (one entry under `packages:` and one under the target's `dependencies:`; examples are commented
   there). These are the only shared files most modules touch: list them under "Shared files touched".
5. **CI** tests every `Packages/*/` that has a `Tests/` folder, automatically.

Replacing a placeholder: register a section with the **same id** (`isPlaceholder` false). The real one wins whatever
the registration order, keeps its own title/icon/order, and you never edit `FoundationModule`.

## ChaseKit (shared services)

Everything below is in `Packages/ChaseKit/Sources/ChaseKit/` and has tests in `Tests/ChaseKitTests/`.
App-side, `ChaseServices.shared` (`App/Shared/ChaseServices.swift`, `@MainActor`) owns the one instance of each.

### ModuleRegistry, JobScheduler (`ModuleRegistry.swift`)
- `AppTab` (radio, feed, map, dashboard, chase), `ModuleSection`, `SettingsPage`, `MapLayerInfo` (+ `MapLayerGroup`:
  weather, roads, hazards, places, tools), `BackgroundJob` (+ `JobDataUse`), `ModuleManifest`.
- `ModuleRegistry(manifests)`: `sections(for:)` (sorted by `order`, placeholders replaced), `owner(ofSection:)`,
  `settingsPages`, `mapLayers(in:)`, `jobs`, `problems`.
- Background jobs: `ChaseServices` checks every 15 s and runs due jobs on the main actor (do slow work in your own
  `Task`/actor). `onlyWhileMonitoring` (default true) = only while the radio's power button is on, which is also when
  iOS keeps the app running in the background. **Data Saver** (`JobDataUse`): `.alert` and `.none` never slow down;
  `.light` runs half as often (at least 2 min apart) while saving data; `.heavy` (images, tiles, big files) pauses.
  "Saving data" is Storm Radio's setting (`model.savingData`: on cellular/hotspot by default, always in Low Data Mode).

### ChaseSettings (`ChaseSettings.swift`, `JSONValue.swift`)
- Stored in `Documents/chase-settings.json`, next to the radio's `Documents/settings.json` (both visible in Files ›
  On My iPad › Ultimate Chase). The radio's settings stay Storm Radio's `AppSettings`, unchanged.
- Shared fields: `track` (TrackSettings), `remoteFeeds` (engine address, poll seconds), `display.glanceMode`
  (big text while driving), `offline.wifiOnly`.
- **Your module's settings** go in `modules["<module id>"]`, never in a new shared field:
  ```swift
  public struct ChaseLogSettings: ModuleSettings {
      public static let moduleID = "chaselog"
      public static let defaults = ChaseLogSettings(autoStart: true, homeRadiusMiles: 15)
      public var autoStart: Bool
      public var homeRadiusMiles: Double
  }
  // read:  services.chase.module(ChaseLogSettings.self)
  // write: services.chase.setModule(newValue)          // saved automatically (debounced)
  // bind:  Toggle("Auto start", isOn: services.binding(ChaseLogSettings.self).autoStart)
  ```
  Reading merges the stored JSON onto `defaults`, so adding a field later is safe: give it a default in `defaults`
  and old files still load. Don't rename or change the type of a stored field; add a new one instead.
- Decoding always goes through `ChaseSettingsIO.decode` (lenient merge onto defaults), like Storm Radio's `SettingsIO`.
- Watch out: `glanceMode` raises Dynamic Type to accessibility sizes for the whole app. Test your screens with it on.

### Settings import / export
- Export (Settings › Import / export) writes one file:
  `{"format": "ultimate-chase-settings", "version": 1, "radio": <Storm Radio settings>, "chase": <ChaseSettings>}`.
  "Share radio settings only" writes a plain Storm Radio file (works in Storm Radio and its web editor).
- Import (`ChaseSettingsIO.importAny`) accepts that file, a **Storm Radio settings export or single-profile export**
  (decoded by Storm Radio's own `SettingsIO.decode`, so profiles and rules come across exactly; chase settings are left
  alone), or a bare `chase-settings.json`. "Import profiles (keep mine)" merges profiles like Storm Radio does.

### TrackStore (`TrackStore.swift`)
- The one shared GPS track. The app feeds it every location fix it gets (`AppModel.locationChanged` →
  `ChaseServices.record`). Location runs while the radio is monitoring, so **the track records while monitoring is on**
  (GPS mode = 10 m accuracy, 75 m distance filter; a fixed-location profile gives coarse fixes). Don't start your own
  CLLocationManager; if you need location when not monitoring, add a request to `LocationService` (shared file) and
  say so in your PR.
- `TrackPoint`: time, lat, lon, altitude (m), speed (m/s), course (°), accuracy (m). `point` → `GeoPoint`, `mph`.
- Filters (TrackSettings): recording on, accuracy ≤ 100 m, newer than the last point, and ≥ 5 s and ≥ 30 m apart —
  or ≥ 60 s apart (one point a minute while parked).
- `services.track.points(from:to:)`, `.last`, `.observe { point in … }` (returns a token for `removeObserver`),
  `.days()`, `.sizeBytes()`, `.prune()` (the foundation job deletes days older than `keepDays`). `TrackMath.miles(points)`.
- Files: `Application Support/Track/<yyyy-MM-dd UTC>.jsonl`, one JSON point per line.

### OfflineStore (`OfflineStore.swift`)
- Root `Application Support/Offline/` (not purged by iOS, excluded from iCloud backup). One folder per module id.
- `save(data, module:, name:, meta:)`, `cached(module:, name:)` → `(data, savedAt)` for "last copy + its age",
  `url(module:, name:)` / `directory(for:)` to stream big downloads to disk then `setMeta`, `items(module:)`,
  `totalBytes`, `delete`, `deleteAll(module:)`. `OfflineMeta`: title, source, downloadedAt, region (e.g. "NE"), version.
- Labels for the UI: `OfflineStore.ageText(since:)` ("5 min old"), `OfflineStore.sizeText(bytes)`.
- Settings › Chasing › Offline files lists everything with size, age and swipe-to-delete. Call
  `services.offlineRevision += 1` (or `services.deleteOffline`) after changing files so open lists refresh.
- Respect `services.bigDownloadsAllowed` (Wi-Fi-only setting) before big downloads.

### RemoteFeedClient (`RemoteFeedClient.swift`) — the background engine's feeds (spec 05)
- Envelope every feed uses:
  `{"format": "ultimate-chase-feed", "version": 1, "feed": "<name>", "generated": "<ISO 8601 UTC>", "items": [ … ]}`.
  Unknown fields are ignored; a higher `version` is refused with "update the app". Item shapes are defined per feed by
  spec 05 in `engine/FEED_FORMAT.md`.
- `try await services.remoteFeeds.fetch("local-reports", as: MyItem.self)` → `RemoteFeedResult` (`feed`,
  `fetchedAt`, `fromCache`, `error`). The last good copy is kept in the OfflineStore (module `remote-feeds`) and
  returned, with its age, when the network fails.
- Transport: `HTTPFeedTransport` reads `<baseURL>/<feed>.json` (base URL typed in Settings › Chasing › Background
  engine; never committed). Spec 05 may add another `RemoteFeedTransport` (e.g. ntfy) in ChaseKit and choose it in
  `RemoteFeedClient.init(settings:cache:)`.
- Poll from a `BackgroundJob` with `dataUse: .light` (or `.alert` for urgent reports) using
  `services.chase.remoteFeeds.pollSeconds`.

### ExportKit (`ExportKit.swift`) — chase data for the PC tools (specs 07, 13)
- `ChaseExport`: `{"format": "ultimate-chase-export", "version": 1, "title", "start", "end", "exportedAt", "app",
  "track": [TrackPoint], "marks": [ExportMark], "extras": {"<module id>": any JSON}}`. Modules put their own data
  (warnings you were inside, reports, decision journal, Kestrel readings, fuel…) under `extras["<module id>"]` and
  document its shape in their spec's Status or their folder.
- `ExportMark`: id, time, lat, lon, heading, label, note.
- Writers: `ExportKit.json(export)`, `ExportKit.gpx(export)` (GPX 1.1: marks as `<wpt>`, track as one `<trk>` with
  `<extensions><speed>`/`<course>`), `ExportKit.trackCSV(points)`, `ExportKit.marksCSV(marks)`, `ExportKit.csv(header:rows:)`
  (RFC 4180, CRLF), `ExportKit.fileName(for:kind:suffix:)` → `chase-2026-05-14-<title>.gpx`.
- All times are UTC ISO 8601. Share files with `Storage.exportFile(data, name:)` + `ShareLink`.

### JSON conventions
`JSONEncoder.chaseKit` (ISO 8601 dates, sorted keys, pretty) / `.chaseKitCompact`, `JSONDecoder.chaseKit` (ISO 8601
with or without fractional seconds). `JSONValue` holds free-form JSON; `a.merged(with: b)` is the lenient merge.

## Map layers (until spec 01 lands)
Declare layers as `MapLayerInfo` in your manifest (`id`, `title`, `group`, `systemImage`, `defaultVisible`, `offline`,
`order`). Spec 01 builds the drawing side (`MapLayerModule` in MapCore + App/Map) and will add a "Map layers" section
here describing how a module supplies sources, styles, legends and tap cards for its layer ids. Until then, keep the
drawing code behind your own types in your package and app folder.

## Folder ownership

| Folder / file | Owner |
|---|---|
| `App/ContentView.swift`, `App/Shared/`, `App/Modules/AppModules.swift`, `Packages/ChaseKit/`, `.github/workflows/`, `project.yml`, `docs/ARCHITECTURE.md` | spec 00 (others: smallest change + "Shared files touched") |
| `App/Map/`, `Packages/MapCore/` | spec 01 |
| `App/Features/<Module>/`, `Packages/<Module>Core/` | that module (see docs/PLAN.md) |
| `App/Views/`, `App/Services/`, `App/Intents/`, `App/AppModel.swift`, `Packages/StormRadioCore/` | the radio (Storm Radio); spec 12 adds small hooks; others avoid |

Shared files a module normally touches: `App/Modules/AppModules.swift` (one line), `project.yml` (two entries).

## Naming
- Swift packages `<Module>Core` (e.g. `LocalCore`, `ChaseLogCore`); app folders `App/Features/<Module>/`
  (e.g. `Local`, `Chase`, `MapRoads`); module ids short lowercase (`local`, `chaselog`, `roads`).
- Types prefixed when they could clash across modules (`LocalReport`, not `Report`).
- User-facing text: plain language, big targets (44 pt minimum), works in portrait and landscape on iPad.

## Rules that keep the radio alive
- Never deactivate or reconfigure `AVAudioSession`; speech and the scanner own it (see docs/STORM_RADIO_NOTES.md).
  Play your own sounds through `AppModel.shared.speech` / `TonePlayer` or ask spec 12 for a hook.
- Don't block the main actor. Tabs and sections may be rebuilt at any time; keep state in your module's own
  `ObservableObject` (created in `start(services:)` or a static), not only in `@State`.
- The background loop runs only while monitoring keeps the app alive (location updates). Nothing here can wake the app
  (no push with a free Apple ID): phone pings go through ntfy from the background engine.

## Build and release
- `swift test` in each package on Linux (CI runs every package's tests first).
- `xcodegen generate` makes `UltimateChase.xcodeproj` (git-ignored). The GitHub Actions workflow builds an unsigned
  `UltimateChase.ipa` on every push (version `0.3.<run>`). Read the "Show compile errors" step when it fails.
- Branches upload the `.ipa` as an artifact named `UltimateChase-<branch>-build<run>`; nothing is published.
- `main` also publishes to the `latest` release + `altstore-source.json`; the app's update checker
  (`UpdateChecker.repo`) reads that.
