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
  Map/                       the MapLibre map (spec 01): MapTab, MapController, layer menu, cards, offline maps
  Features/<Module>/         each module's screens and app-side code (owned by that module)
  Views/, Services/,         Storm Radio's screens and services (the radio; see docs/STORM_RADIO_NOTES.md)
  Intents/
Packages/
  StormRadioCore/            the radio engine (Foundation only, Linux-testable)
  ChaseKit/                  shared models and services for every module (Foundation only, Linux-testable; spec 00)
  MapCore/                   the map's style builder, layer protocol, imagery list, PMTiles/manifests (spec 01)
  <Module>Core/              each module's Linux-testable logic and tests
```

Rule of thumb: **logic in a package, views in `App/Features/<Module>/`.** Packages never import UIKit, SwiftUI, MapKit,
CoreLocation or MapLibre, so `swift test` runs in cloud sessions on Linux.

## Tabs

| Tab | View | How modules add to it |
|---|---|---|
| Radio | `RadioView` (Storm Radio) | spec 12 only, through small hooks |
| Feed | `FeedView` (Storm Radio): segments Radio, NWS offices, **Local** | register section `feed.local` (spec 04) |
| Map | `MapTab` → `ChaseMapScreen` (MapLibre, spec 01) | map layers: `MapLayerInfo` + a `MapLayerModule` (see "Map layers") |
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
- Transport: `HTTPFeedTransport` reads `<baseURL>/<feed>.json?since=<cursor>` with the app key as a bearer header (HTTPS
  only) and merges the changes into the saved copy. If the PC doesn't answer, `NtfyBackup` reads the private backup topic
  (`result.backup`). The address is in settings; the app key and topic are in the keychain (`EngineKeys`), never exported.
- `EngineLink` sends the rounded position and the true / false answers to the engine (Feed › Local uses it).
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

## Map layers
The Map tab is MapLibre Native (spec 01). Everything on it, including the old map's alerts, reports, MDs, chasers and
monitoring area, is a **map layer**: a `MapLayerModule` (pure data, in a package, Linux-testable) that the app's
`MapLayerCenter` collects and the `MapStyleComposer` turns into one MapLibre style. `Packages/MapCore` has the protocol
and helpers; `App/Map` has the map view, layer menu, cards, driving alerts and the offline download manager.

### Adding a layer (step by step)
1. Your package depends on MapCore: `.package(path: "../MapCore")` and `.product(name: "MapCore", package: "MapCore")`.
   In project.yml your app target already gets MapCore (spec 01 added it).
2. Declare the layer in your manifest: `MapLayerInfo(id: "roads.railroads", title: "Railroads", group: .roads,
   systemImage: "tram", defaultVisible: false, offline: true, order: 10)`. Ids are `<module>.<layer>`.
3. Describe how it's drawn, in your package:
   ```swift
   import MapCore
   public struct RailroadsLayer: MapLayerModule {
       public init() {}
       public var info: MapLayerInfo { RoadsInfo.railroads }          // the same MapLayerInfo as in the manifest
       public var presets: Set<String> { [MapPreset.chaseID] }       // optional: joins the Chase preset
       public var legend: [MapLegendItem] { [MapLegendItem("Railroad", color: "#8E8E93", swatch: .dashed)] }
       public var images: [MapImage] { [MapImage(name: "roads.railroads.crossing", systemName: "xmark", background: "#8E8E93")] }

       public func sources(in env: MapEnvironment) -> [MapSource] {
           // One vector source per downloaded state file (ids "roads.railroads.nd", …).
           MapLayerKit.perFileSources(layerID: info.id, files: env.files(for: "roads"))
       }

       public func styleLayers(in env: MapEnvironment) -> [MapStyleLayer] {
           let line = MapStyleLayer(id: "roads.railroads.line", kind: .line, source: "", sourceLayer: "railroads",
                                    minzoom: 9, paint: ["line-color": env.pick(onImagery: "#FFFFFF", onMap: "#6E6E73"),
                                                        "line-width": .num(1.5 * env.scale), "line-dasharray": [3, 2]])
           return MapLayerKit.perFileLayers(layerID: info.id, files: env.files(for: "roads"), templates: [line])
       }

       public func card(for f: MapFeature) -> MapDetailCard? {
           MapDetailCard(id: "rail:\(f.featureID ?? "")", title: f.string("name") ?? "Railroad", systemImage: "tram",
                         rows: [.init("Owner", f.string("owner") ?? "Unknown")])
       }

       public func drivingAlerts(_ ahead: AheadContext) -> [DrivingAlert] {
           // `crossings`: your own list of crossing points, loaded once.
           AheadOfMe.points(crossings, ctx: ahead) { $0.point }.prefix(1).map { hit in
               DrivingAlert(id: "roads.railroads.\(hit.item.id)", title: "Railroad crossing · \(AheadOfMe.shortDistance(hit.miles))",
                            spoken: "Railroad crossing \(AheadOfMe.spokenDistance(hit.miles))", miles: hit.miles,
                            systemImage: "tram", priority: 3)
           }
       }
   }
   ```
   Each alert id is shown once and said once per 15 minutes. One that has to wait (another goes first, or the radio
   has something playing or queued) is shown or said later, as long as your `drivingAlerts` still returns it (`DrivingAlertGate`).
4. Register it from your `AppModule.start(services:)`: `MapLayerCenter.shared.register(RailroadsLayer())`.
5. Live data (anything not in a downloaded file): use `MapSource.liveGeoJSON("roads.closures")` and push data whenever it
   changes: `MapLayerCenter.shared.setGeoJSON(builder, source: "roads.closures")` (`GeoJSONBuilder` has `point`, `line`,
   `shape`; or pass a `JSONValue`/`Data`). The map keeps the latest copy and re-sends it after every style rebuild.
6. Downloadable files: `LayerDownloadCenter.shared.register(LayerPackage(id: "roads", title: "Roads", detail: "…"))` in
   `start`, then publish the files (below). The download manager (Map tab › arrow button, or Settings › Map) lists it.

### Rules
- **Ids.** Every source id and style layer id starts with your layer id (`roads.railroads…`). Anything else, duplicates
  and layers pointing at missing sources are skipped and listed in Settings › Map › Map layer problems.
- **Stacking.** Each style layer has a zone: `.shapes` (fill, line, raster…) draws above imagery and the base map's
  roads but **under** the base map's place labels; `.points` (symbol, circle, heatmap; the default for those types)
  draws on top of everything. Within a zone, groups stack roads → hazards → places → tools → weather (weather on top),
  then by `info.order`, then in your order. Override with `MapStyleLayer(..., zone: .points)`.
- **Visibility** belongs to the engine: don't set `layout.visibility`. The layer menu shows/hides your style layers
  live, saved per radio profile. `MapSettings.isVisible(info, profile:)` tells you if a layer is on.
- **Fonts:** only `MapFonts.regular`, `.bold`, `.italic` (Noto Sans, bundled so labels work offline).
- **Icons:** list them in `images` (an SF Symbol, optionally on a colored circle; the app draws them) and use the name in
  `icon-image`. The OpenFreeMap sprite's icons are also available.
- **Look:** use `env.overImagery` / `env.pick(onImagery:onMap:)` for colors that read on both, `env.night` for the
  dark style and `env.scale` (bigger in big-text mode) for text and icon sizes. Sizes and colors are plain style JSON:
  `JSONValue` has literals, so `["interpolate", ["linear"], ["zoom"], 8, 1, 14, 4]` works as written.
- **Cards:** `card(for:)` gets the tapped feature's properties (from your GeoJSON or vector tiles), the tap point and
  the style layer it was found in. Card buttons: `.openURL`, `.speak(text)` (TTS-friendly, no URLs), `.directions(point)`
  and `.route("prefix:id")`. The engine knows `alert:<id>`, `chaser:<id>` and `scanners:<county FIPS>`; add your own
  with `MapLayerCenter.shared.registerRoute(prefix: "roads") { id in AnyView(…) }`. A tap that finds one card and no
  alerts shows it floating over the map (only as tall as its text, X to close, tap empty map to close); the first
  action is drawn as the main button, so put "Open"/"Details" first.
- **Icons for reports and marks** (spec 20): the app's own icons are named `uc.*` (`uc.tornado`, `uc.funnel`,
  `uc.wallcloud`, `uc.wallcloud.rotating`, `uc.shelfcloud`, `uc.hail`, `uc.winddamage`, `uc.flooding`, `uc.snow`,
  `uc.groundblizzard`, `uc.sprite`, `uc.structure`, `uc.lightning`) and work anywhere an SF Symbol name does: in
  `MapImage(systemName:)`, legends and cards. In SwiftUI use `IconImage(name)` / `IconLabel(title, icon:)` (App/Map/
  ChaseIcons.swift) instead of `Image(systemName:)`. Sources: `Packages/MapCore/tools/icons/make_icons.py`.
  `uc.tornado` shows Apple's built-in `tornado` symbol (spec 24); the name stays so saved marks keep working.
- **"You"** (spec 20): `MapYou.shared.point` (MapCore) is your live position (GPS or Wi-Fi), else the radio's point;
  `MapYou.shared.distanceText(to:)` gives "4 mi SW of you" for cards. In the app, `AppModel.youPoint`.
- **Showing something on the Map from another tab:** `MapLayerCenter.shared.show(layer:)` turns a layer on and
  `MapLayerCenter.shared.focus(points)` zooms to them the next time the Map shows; then switch to the Map tab.
- **Driving alerts:** called with each location fix while moving 5 mph or faster, only for visible layers. Keep it fast
  (index your features once). `AheadContext` has position, heading, speed and the look-ahead distance from
  Settings › Map. Helpers: `AheadOfMe.points` (point features in a corridor ahead), `AheadOfMe.firstCrossing` (where
  the line ahead crosses a line or polygon edge), `spokenDistance`/`shortDistance`. Give each alert a stable `id`
  (it is not repeated for 15 minutes), a `priority` and `speak: false` for banner-only hints. Spoken hints never talk
  over warnings. The county-lines layer (`CountyLinesLayer` in MapCore) is a complete small example.
- **Presets:** list preset ids in `presets` (`MapPreset.chaseID`, `.winterID`, `.nightID`); the preset button turns
  exactly the member layers on (border layers are never turned off by a preset).
- **Taps without a drawn feature** (spec 23): `cards(at:zoom:)` returns cards for a tap anywhere while the layer is on
  (county lines answer with the county you tapped inside, from `CountyIndex`).
- **Replacing the base map's lines** (spec 23): `replacesBase` (`.stateBoundary`, `.countryBoundary`) hides the base
  map's own lines of that kind while your layer is on (`ComposedStyle.baseHiddenBy`).
- **Line looks** (spec 23): `MapLineStyle` (MapCore: width, opacity, color, dashed, outline) makes a casing and a line
  with `styleLayers(id:source:sourceLayer:env:)`; the app's `LineStyleEditor`, `ThicknessSlider`, `OpacitySlider`,
  `LineColorChoice`, `DashChoice` and `LinePreview` (App/Map/MapStyleControls.swift) edit one. A settings change that
  only changes paint properties or zoom ranges is applied to the drawn layers live, without reloading the map.

### Map files (PMTiles) on GitHub releases
- One release per package in this repo, tag **`layers-<package>`** (e.g. `layers-roads`), marked pre-release. Assets:
  `manifest.json` plus the files. URLs: `https://github.com/Brownie-5596/UltimateStormChasingApp/releases/download/layers-roads/manifest.json`.
- File names `<package>-<region>.pmtiles`: region is the state (`roads-nd.pmtiles`) or `chase` for one file with all six
  states (region `CHASE`). Each file under 2 GiB (GitHub's limit).
- Tiles must be **gzip-compressed or uncompressed** (MapLibre Native can't read brotli or zstd PMTiles; the app refuses
  those files). Vector tiles' source-layer names are your choice; tell your style layers (`sourceLayer:`).
- `manifest.json`:
  ```json
  {"format": "ultimate-chase-layers", "version": 1, "package": "roads", "title": "Roads",
   "built": "2026-05-01T00:00:00Z", "dataVersion": "2026-05-01",
   "files": [{"name": "roads-nd.pmtiles", "region": "ND", "title": "North Dakota roads", "bytes": 123456,
              "sha256": "<hex>", "kind": "vector", "minzoom": 5, "maxzoom": 14, "bounds": [-104.05, 45.93, -96.55, 49.0]}]}
  ```
  Unknown fields are ignored; a higher `version` is refused. `states` (list) overrides `region` for multi-state files.
  `"preferCombined": true` makes the app take one file covering all picked states (used by the base map, which can
  draw only one file). A file's `version` (else its `sha256`, else `dataVersion`) is compared with the downloaded
  copy to show "update available"; the app checks twice a day.
- The app downloads to `OfflineStore` folder `<package>` (`Application Support/Offline/roads/roads-nd.pmtiles`), checks
  the size, SHA-256 and PMTiles header, and the map rebuilds with the new file (`env.files(for: "roads")`).
- Built-in packages: `basemap` (an OpenMapTiles-schema extract, e.g. from OpenFreeMap's planet file, drawn instead of
  online tiles when present), `terrain` (Terrarium raster-dem for hillshade) and `test` (county lines for ND and NE,
  built by `Packages/MapCore/tools/make_test_pmtiles.py`, which also shows how to write a manifest).
- Publishing: cloud sessions can't create releases. Build the files (data pipelines, spec 03), then the owner creates the
  release (GitHub › Releases › Draft a new release › tag `layers-<package>` › attach the files › pre-release › Publish).

### Imagery and the base map
- Imagery sources are a list in `MapCore/Imagery.swift` (`ImageryCatalog`): USGS Imagery Only (default, with the
  sharper NAIP layer from zoom 17, asked for only once the map stops moving), USGS Topo, and Esri World Imagery once a key is saved (Keychain account
  `map.key.esri`, never exported). Adding a keyed source (MapTiler, Mapbox) is one entry with `keyAccount` and a
  `{key}` placeholder in the tile URL.
- The base map is OpenFreeMap (OpenMapTiles schema; styles Streets, Light, Dark, Dark blue) with glyphs and sprites
  bundled. Modes: Map, Hybrid (imagery with roads and labels) and Imagery only.
- Saved imagery areas use MapLibre offline packs (USGS only; Esri's terms don't allow it). The map's cache keeps
  recently viewed tiles (400 MB) so imagery you've looked at shows without signal.

### Map settings
`MapSettings` (module id `map`, in ChaseSettings): imagery, base mode and style, night, opacity, hillshade, layers per
profile (`layersByProfile`), follow mode, alert/scanner tap options, driving alerts and look-ahead miles, download
states, `alertsWholeUS`, `borders` (`BorderSettings`: a `MapLineStyle` each for states, counties, country, NWS office
areas, and `countyMinZoom`) and `alertLook` (`MapAlertLook`: warnings' fill opacity and outline width).

### Borders (spec 23)
Layers `map.states`, `map.counties`, `map.country`, `map.cwa` (`BorderLayer`, `CountyLinesLayer`), shown together in
Layers › Borders. Lines come from the bundled `MapResources/data/borders.pmtiles` (all 50 states, zooms 0–10) and
county outlines from `MapResources/data/counties.json` (`CountyIndex`); both are rebuilt with
`Packages/MapCore/tools/borders/make_borders.py`.

### NWS alerts on the map (spec 20)
Four layers, one switch each: `map.warnings`, `map.watches`, `map.advisories`, `map.statements` (`NWSAlertsLayer`,
MapCore). They show every active NWS alert, whatever the radio profile speaks. `MapAlertsCenter` (App/Map) downloads
them about once a minute only while the Map is on screen, for the chase states and neighbors plus where the map looks
(`MapAlertCoverage`), or the whole U.S.; Data Saver leaves out the extra area. Alerts without a polygon are drawn from
the NWS zone and county outlines bundled with MapCore (`NWSOutlines`, `MapResources/data/nws-outlines.json`, rebuilt
with `Packages/MapCore/tools/nws-outlines/make_nws_outlines.py`). Colors are the NWS hazard map's (`NWSHazardColors`).

### Backup alerts (spec 20)
When api.weather.gov fails, the radio retries after 5 and 15 seconds (`AlertRetry`), and while it keeps failing (and
the internet works) warnings come from the Iowa Environmental Mesonet's current warnings (`IEMWarningsParser`,
`StormMonitor.alertSource == .backup`), marked "Backup source" on screen. Watches and advisories already known are kept. Read it with `services.chase.module(MapSettings.self)`.

### Radio additions (spec 12)
New announcement types live in `AnnouncementCategory` (StormRadioCore): `.stormTrack`, `.blowingSnow`,
`.stormInitiation` (first storm), `.lightning`, `.driving`, `.fatigue`, `.localReport`. Each has a per-profile
`ProductRule` (on/off, sound, distance, priority, interrupt, notification) in `RadioPlusSettings.profileRules`
(`Packages/RadioPlusCore`, module id `radioplus`); defaults come from `RadioPlusKind.defaultRule`.
- **Sending one from your module:** build the `Announcement` with the new category and pass it to
  `AppModel.shared.speech.enqueue(_:)` (as today). Before it's queued, `RadioPlusCenter.route` applies that type's rule
  and quiet hours (the `SpeechCenter.willEnqueue` hook). Driving alerts: `category: .driving` (one shared low-priority
  sound, never above priority 4, never interrupts). Fatigue: `.fatigue`. Urgent local reports: `.localReport`. The
  existing senders (`DrivingAlertMonitor`, the chase log's fatigue check, Feed › Local) are recognized as they are
  (`RadioPlusRetagger`), so they don't need to change.
- **"Ahead and to your left":** `RelativeDirection.phrase(bearing:heading:)` (StormRadioCore). The heading comes from GPS
  course while moving (`RadioPlusCenter.heading`); nil when stopped, so fall back to compass words. Warnings get it
  through the `.relativeDirection` phrase block (off by default; Settings › Chasing › Radio additions turns it on).
- **Quiet hours:** new warnings always play (`QuietHours.isNewWarning`); below the chosen priority, other messages become silent feed entries (`QuietHours.apply`); a summary is
  spoken when they end. `speakNow` (things you tap) is never held.
- **Widget and Live Activity:** the `UltimateChaseWidgets` app extension (`Widgets/`, in `project.yml`). The app writes
  `RadioSnapshot` (`RadioPlusShared`) to the App Group folder when the sideloader gave it one (`RadioSharedContainer`,
  `SharedGroup`); otherwise the widget downloads alerts for its own location. The Live Activity
  (`RadioActivityAttributes`, content `RadioLiveState`) is started and updated by `RadioLiveActivityController` while
  the radio is on (local updates only, restarted before iOS's 8-hour limit).

### Offline routing (spec 10)
`Packages/MapToolsCore`, all plain Swift, off the main thread:
- `RoadGraph(contentsOf:)` reads one state's `routing-<st>.json` (OfflineStore folder `routing`); `RoadNetwork([graphs])`
  joins states at the line. In the app: `MapToolsCenter.shared.loadRoads(near:)`, then `MapToolsCenter.shared.store.network`.
- `Router(network:rules:hazards:now:)`: `route(from:to:depart:)`, `reach(from:depart:maxSeconds:avoiding:)` +
  `route(_:to:)` for many destinations, `turnOffs(along:)`, `isDeadEnd(edge:from:)`.
- `Route`: timed `points`, `legs`, `position(at:)`, `passages(inside:)` (when and where the drive is inside something that
  moves), and `cautions` and `notChecked`, which must always be shown with it. Never call a route safe.
- `TrackedStorm.towardDegrees` is where a storm is GOING; NWS motion is where it comes FROM (`init(alert:)` converts).
- In the app, `MapToolsCenter.shared.router(near:now:)` gives a `Router` with the roads and everything known about them, and
  `hazards(near:now:)` only the latter. Outside the app: `RoadHazards.gather(from:near:miles:now:timeout:)`.
- Junctions, on `RoadNetwork`: `nearestNode(to:meters:)`, `exits(node:)` (each `Exit` has `edge`, `to`, `heading`, `allowed`,
  `forward`), `ends(edge:)`, `node(across:from:)`, `point(node:)`, `edges(south:west:north:east:)`, `highways(edge:)`
  ("US81"). Whether you'd use a road: `RoadConditions.blocked(_:_:)`.
- `Route`, `Route.TimedPoint`, `Route.Leg` and `Route.Step` have public initializers.
- Ways out: `EscapeCheck.run(from:heading:storm:others:router:now:)`. Pass every storm you know in `others`, with when they were
  downloaded: without it the answer says other storms weren't checked. `MapToolsCenter.shared.escape(from:storm:)` does that. Start
  only from `MapToolsCenter.shared.fix` when `positionProblem()` is nil, never from `youPoint` (it can be the radio's listening point).
- `StormThreat` is the one danger area (5 miles around, 7 miles on the hook side, and a radar storm's outline plus 2 miles) for
  escapes and `StormSide`. Make radar storms with `TrackedStorm.radar(outline:)`.
- Show `Route.starts`, `cautions` and `avoids` (closed roads it goes around) with every route.
- Hazards are loaded for an area (`RoadHazards.area`); a route past it says so. For a long drive use `gather(from:start:end:now:)` or
  `router(near:miles:now:)`.
- `ROUTING_DIR=<folder with NE/routing/routing-ne.json …> swift test -c release -Xswiftc -enable-testing --filter SafetyCheckTests`
  is the safety check of the ways out on real roads. Run it after any change there, with new `SAFETY_SEEDS=1,2,3`.
- Closures and winter roads come from spec 08 through `StateRoadHazards` (reads `HazardStore` and `WinterStore`). For mud,
  flooding or anything else: implement `RoadHazardProviding` and add it to `MapToolsCenter.shared.hazardSources`. A kind nobody
  reports as `.current` is shown as not checked, and so is every kind of a source that takes over 5 seconds.
- Give a hazard its `road` (number, name, direction) when you know it: then only that road is touched. A closure that isn't on
  any road here goes in `RoadConditions.unplaced`. Show `RoadConditions.gaps`, not `RoadHazards.gaps`: it has both.
- `Deadline.within(seconds:)` waits only so long for anything. A task group doesn't: it waits for all its tasks, also after
  `cancelAll()`.

### Core check (spec 27)
`Packages/CoreCheckCore`: `CoreVerdict.check(CoreSituation)` is the whole verdict (nil = not checked, which only raises
the risk). Open a storm's card from anywhere with the map route `corecheck:<ProbSevere storm number>`. Its closures and
floods come from the same `MapToolsCenter.shared.hazardSources`. Its messages have the kind `Announcement.coreCheckKind`:
everything else goes before them and stops them (`Announcement.givesWay`). To wait for the radio to be free of other messages, use
`SpeechCenter.othersBusy`.

## Folder ownership

| Folder / file | Owner |
|---|---|
| `App/ContentView.swift`, `App/Shared/`, `App/Modules/AppModules.swift`, `Packages/ChaseKit/`, `.github/workflows/`, `project.yml`, `docs/ARCHITECTURE.md` | spec 00 (others: smallest change + "Shared files touched") |
| `App/Map/`, `Packages/MapCore/` | spec 01 |
| `App/Features/<Module>/`, `Packages/<Module>Core/` | that module (see docs/PLAN.md) |
| `Widgets/` (widget extension) | spec 12 |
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
