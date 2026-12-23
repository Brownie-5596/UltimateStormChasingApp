import SwiftUI
import UIKit
import CoreLocation
import ChaseKit
import StormRadioCore
import DashboardCore

/// Where the wall is centered: your GPS position or a picked place.
struct DashRegion: Equatable, Sendable {
    var name: String
    var point: GeoPoint
    var isGPS: Bool
    /// Cache key: the preset id, or the GPS position rounded to half a degree (so small moves keep the cached panels).
    var key: String
}

/// A loaded value, when it was downloaded, and for which region.
struct Stamped<T> {
    var value: T
    var fetchedAt: Date
    var regionKey: String
}

/// One picture layer of a panel.
struct PanelImage: Identifiable, Hashable, Sendable {
    /// Cache file name (region-specific where the picture is).
    var id: String
    var url: URL
    var maxAge: TimeInterval
    /// False for a background map: the panel's age and "didn't load" come from the layers that carry the weather.
    var isData = true
    var opacity = 1.0
}

/// The Dashboard's data: everything the weather wall and the night section show, with the last copy of each kept in
/// the OfflineStore (folder "dashboard") so panels still show something, with their age, without signal.
/// Panels refresh only while they're on screen. Data Saver doubles the waits and holds pictures until you tap.
@MainActor
final class DashboardStore: ObservableObject {
    static let shared = DashboardStore()

    @Published private(set) var region: DashRegion?
    @Published private(set) var info: PointInfo?
    @Published private(set) var surface: Stamped<[SurfaceOb]>?
    @Published private(set) var series: Stamped<[ObsPoint]>?
    @Published private(set) var seriesStation: String?
    @Published private(set) var observed: Stamped<Sounding>?
    @Published private(set) var modelSoundings: Stamped<[Sounding]>?
    @Published private(set) var vwp: Stamped<VWPProfile>?
    @Published private(set) var storms: Stamped<ProbSevereSnapshot>?
    @Published private(set) var meteogram: Stamped<Meteogram>?
    @Published private(set) var initiation: Stamped<[InitiationTimingItem]>?
    @Published private(set) var initiationNote: String?
    static let initiationSetupNote = "Needs the background engine: set its address in Settings › Chasing › Background engine."
    @Published private(set) var images: [String: Stamped<UIImage>] = [:]
    @Published private(set) var loop: [UIImage] = []
    @Published private(set) var loading: Set<String> = []
    @Published private(set) var errors: [String: String] = [:]
    /// Clear-sky checks for sprite targets (target id → result).
    @Published private(set) var sightlines: [String: SpriteFinder.Sightline] = [:]
    /// Winter storm severity layer shown (MapServer layer id).
    @Published var wssiLayer = 4
    /// When the shown severity map was issued and what it covers (nil value: no winter impacts are outlooked).
    @Published private(set) var wssiTimes: Stamped<WSSITimes?>?
    /// Last close lightning strike (lightning safety countdown). Kept across launches.
    @Published var lastStrike: Date? {
        didSet {
            UserDefaults.standard.set(lastStrike, forKey: Self.strikeKey)
            scheduleAllClear()
        }
    }

    static let strikeKey = "dashboard.lastStrike"
    private let fetcher = URLSessionFetcher(timeout: 25)
    private var allClearTask: Task<Void, Never>?
    /// Where each region key was, to say how far away an older copy is for.
    private var regionPoints: [String: GeoPoint] = [:]

    init() {
        lastStrike = UserDefaults.standard.object(forKey: Self.strikeKey) as? Date
    }

    private var services: ChaseServices { ChaseServices.shared }
    private var model: AppModel { AppModel.shared }
    var settings: DashboardSettings { services.chase.module(DashboardSettings.self) }

    // MARK: Region

    /// GPS (the live fix, else the last track point, else the radio's location) or the picked preset.
    func resolveRegion() -> DashRegion? {
        if let p = settings.preset {
            return DashRegion(name: p.name, point: p.point, isGPS: false, key: "p-" + p.id)
        }
        return resolveRegionIgnoringPreset()
    }

    /// Where you actually are, whatever the wall is centered on (backup targets rank from here).
    func resolveRegionIgnoringPreset() -> DashRegion? {
        var point: GeoPoint?
        var name = "Your location"
        func old(_ t: Date) -> String? {
            let s = Date().timeIntervalSince(t)
            return s < 30 * 60 ? nil : (s < 5400 ? "\(Int(s / 60)) min ago" : "\(Int((s / 3600).rounded())) hr ago")
        }
        if let loc = model.location.location {
            point = GeoPoint(lat: loc.coordinate.latitude, lon: loc.coordinate.longitude)
            if let a = old(loc.timestamp) { name = "Your location \(a)" }
        } else if let last = services.track.last {
            point = last.point
            name = "Last GPS fix" + (old(last.time).map { ", \($0)" } ?? "")
        } else if let p = model.pointInfo?.point {
            point = p
            name = model.pointInfo?.city ?? "Radio location"
        }
        guard let point else { return nil }
        let key = String(format: "gps-%.1f_%.1f", (point.lat * 2).rounded() / 2, (point.lon * 2).rounded() / 2)
        return DashRegion(name: name, point: point, isGPS: true, key: key)
    }

    /// Asks for one fix when nothing is known yet (the radio isn't monitoring) or the last one is over 10 minutes old
    /// (a parked iPad only reports when asked).
    func requestLocationIfNeeded() {
        guard settings.preset == nil else { return }
        if let l = model.location.location, Date().timeIntervalSince(l.timestamp) < 10 * 60 { return }
        model.location.requestPermission()
        model.location.requestOnce()
    }

    private func updateRegion() -> DashRegion? {
        guard let r = resolveRegion() else { return nil }
        regionPoints[r.key] = r.point
        if region != r {
            let moved = region.map { Geo.distanceMiles($0.point, r.point) > 0.5 || $0.key != r.key || $0.name != r.name } ?? true
            if moved { region = r }
        }
        return region
    }

    var daylight: Bool {
        guard let r = region ?? resolveRegion() else { return true }
        return Astro.sun(Date(), at: r.point).altitude > 0
    }

    /// The mode Auto picks right now.
    func effectiveMode(_ chosen: DashboardMode) -> DashboardMode {
        guard chosen == .auto else { return chosen }
        let r = region ?? resolveRegion()
        let p = r?.point ?? GeoPoint(lat: 44, lon: -97)
        let tz = info?.timeZone.flatMap(TimeZone.init(identifier:)) ?? .current
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = tz
        let now = Date()
        return PanelLayout.autoMode(sunAltitude: Astro.sun(now, at: p).altitude, month: cal.component(.month, from: now),
                                    localHour: cal.component(.hour, from: now))
    }

    // MARK: Refresh

    /// Loads what the given panels need. Cached copies show first; downloads happen only when a copy is older than
    /// its refresh time (or `force`).
    func refresh(_ panels: [PanelID], force: Bool = false) async {
        requestLocationIfNeeded()
        guard let r = updateRegion() else { return }
        await loadPointInfo(r, force: force)
        let wanted = Set(panels)
        await withTaskGroup(of: Void.self) { g in
            if wanted.contains(.surface) || wanted.contains(.stormMotion) {
                g.addTask { await self.loadSurface(r, force: force) }
            }
            if wanted.contains(.stormMotion) { g.addTask { await self.loadVWP(r, force: force) } }
            if wanted.contains(.sounding) || wanted.contains(.stormMotion) {
                g.addTask { await self.loadModelSoundings(r, force: force) }
            }
            if wanted.contains(.sounding) { g.addTask { await self.loadObserved(r, force: force) } }
            if wanted.contains(.storms) { g.addTask { await self.loadStorms(force: force) } }
            if wanted.contains(.meteogram) { g.addTask { await self.loadMeteogram(r, force: force) } }
            if wanted.contains(.initiation) { g.addTask { await self.loadInitiation(force: force) } }
            if wanted.contains(.wssi) { g.addTask { await self.loadWSSITimes(force: force) } }
            for p in wanted where p.isImage {
                for img in self.images(for: p, region: r) {
                    g.addTask { await self.loadImage(img, force: force) }
                }
            }
        }
        if wanted.contains(.surface) { await loadSeries(r, force: force) }
    }

    /// Minutes between downloads, doubled while Data Saver is holding back data.
    private func maxAge(_ minutes: Double) -> TimeInterval {
        let base = max(minutes, Double(settings.refreshMinutes))
        return base * 60 * (model.savingData ? 2 : 1)
    }

    // MARK: Loaders

    private func loadPointInfo(_ r: DashRegion, force: Bool) async {
        if let i = info, Geo.distanceMiles(i.point, r.point) < 15, !force { return }
        if r.isGPS, let mi = model.pointInfo, Geo.distanceMiles(mi.point, r.point) < 15 { info = mi; return }
        let name = "point-\(r.key).json"
        if let c = services.offline.cached(module: DashboardInfo.cacheModule, name: name),
           let i = try? JSONDecoder.chaseKit.decode(PointInfo.self, from: c.data), Geo.distanceMiles(i.point, r.point) < 15 {
            info = i
            if !force { return }
        }
        do {
            let i = try await WeatherClient(fetcher: fetcher).pointInfo(r.point)
            info = i
            if let data = try? JSONEncoder.chaseKit.encode(i) { save(data, name: name, title: "NWS office and radar", source: "api.weather.gov") }
        } catch {
            errors["point"] = message(error)
            // Another region's office, radar and time zone: better none than the wrong ones.
            if let i = info, Geo.distanceMiles(i.point, r.point) > 100 { info = nil }
        }
    }

    private func loadWSSITimes(force: Bool) async {
        let layer = wssiLayer
        await loadData(id: "wssi-times-\(layer)", name: "wssi-times-\(layer).json", url: PanelSources.wssiTimesURL(layer: layer),
                       maxAge: maxAge(60), force: force, current: wssiTimes, regionKey: "\(layer)",
                       parse: { try PanelSources.parseWSSITimes($0) }, assign: { if self.wssiLayer == layer { self.wssiTimes = $0 } })
    }

    /// A copy made for a spot more than 60 miles away isn't a forecast for here.
    private func tooFar(_ key: String, from r: DashRegion) -> Bool {
        guard key != r.key, let p = regionPoints[key] else { return key != r.key }
        return Geo.distanceMiles(p, r.point) > 60
    }

    private func loadSurface(_ r: DashRegion, force: Bool) async {
        let wfo = info?.cwa
        await loadData(id: "surface", name: "surface-\(wfo ?? r.key).json",
                       url: wfo.map { SurfaceObs.currentsURL(wfo: $0) }, maxAge: maxAge(5), force: force,
                       current: surface, regionKey: r.key, parse: { try SurfaceObs.parseCurrents($0, maxAgeMinutes: 24 * 60) },
                       assign: { self.surface = $0 })
    }

    private func loadSeries(_ r: DashRegion, force: Bool) async {
        guard let obs = surface?.value,
              let nearest = SurfaceObs.nearest(obs.filter { !$0.isRWIS }, to: r.point, count: 1).first else { return }
        seriesStation = nearest.ob.station
        let id = nearest.ob.station
        await loadData(id: "series", name: "series-\(id).csv", url: ASOSSeries.url(station: id, hours: 12),
                       maxAge: maxAge(10), force: force, current: series?.regionKey == id ? series : nil, regionKey: id,
                       parse: { try ASOSSeries.parse($0) }, assign: { self.series = $0 })
    }

    private func loadVWP(_ r: DashRegion, force: Bool) async {
        guard let radar = info?.radarStation, let url = VWPParser.url(radar: radar) else {
            errors["vwp"] = info == nil ? "Waiting for the nearest radar" : "No radar wind profile for this spot"
            return
        }
        await loadData(id: "vwp", name: "vwp-\(radar).bin", url: url, maxAge: maxAge(5), force: force,
                       current: vwp?.regionKey == radar ? vwp : nil, regionKey: radar,
                       parse: { try VWPParser.parse($0, radar: radar) }, assign: { self.vwp = $0 })
    }

    private func loadObserved(_ r: DashRegion, force: Bool) async {
        guard let station = RAOBStation.nearest(to: r.point, count: 1).first?.station else { return }
        let latest = RAOBStation.latestSynopticTime(now: Date())
        let parse: (Data) throws -> Sounding = { try RAOBParser.parse($0, stationName: station.name) }
        // The cached copy first.
        await loadData(id: "raob", name: "raob-\(station.id).json", url: nil, maxAge: 0, force: false,
                       current: observed?.regionKey == station.id ? observed : nil, regionKey: station.id,
                       parse: parse, assign: { self.observed = $0 })
        if let o = observed, o.regionKey == station.id, !force {
            if o.value.valid >= latest { return }                               // soundings don't change once in
            if Date().timeIntervalSince(o.fetchedAt) < 15 * 60 { return }       // the new launch isn't in yet
        }
        // The latest launch, else the one before it.
        for time in [latest, latest.addingTimeInterval(-12 * 3600)] {
            await loadData(id: "raob", name: "raob-\(station.id).json", url: Self.raobURL(station: station.id, time: time),
                           maxAge: 0, force: true, current: nil, regionKey: station.id, parse: parse,
                           assign: { self.observed = $0 })
            if let o = observed, o.regionKey == station.id, o.value.valid >= time { break }
        }
    }

    static func raobURL(station: String, time: Date) -> URL {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.timeZone = TimeZone(identifier: "UTC")
        f.dateFormat = "yyyyMMddHH00"
        return URL(string: "https://mesonet.agron.iastate.edu/json/raob.py?ts=\(f.string(from: time))&station=\(station)")!
    }

    private func loadModelSoundings(_ r: DashRegion, force: Bool) async {
        await loadData(id: "model", name: "model-\(r.key).json", url: OpenMeteoSounding.url(point: r.point),
                       maxAge: maxAge(60), force: force, current: modelSoundings, regionKey: r.key,
                       parse: { try OpenMeteoSounding.parse($0, modelName: "HRRR") }, assign: { self.modelSoundings = $0 })
        // Outside HRRR's area (or HRRR missing): the global model.
        if modelSoundings?.regionKey != r.key, errors["model"] != nil {
            await loadData(id: "model", name: "model-\(r.key).json",
                           url: OpenMeteoSounding.url(point: r.point, model: "gfs_seamless", hours: 12),
                           maxAge: maxAge(60), force: true, current: nil, regionKey: r.key,
                           parse: { try OpenMeteoSounding.parse($0, modelName: "GFS") }, assign: { self.modelSoundings = $0 })
        }
        if let m = modelSoundings, tooFar(m.regionKey, from: r) { modelSoundings = nil }
    }

    func loadStorms(force: Bool) async {
        let fetcher = self.fetcher
        await loadData(id: "storms", name: "probsevere.json", url: ProbSevere.listingURL, maxAge: 120, force: force,
                       current: storms, regionKey: "conus", parse: { try ProbSevere.parse($0) },
                       assign: { self.storms = $0 },
                       download: { _ in
                           // The newest file from the directory listing; CIMSS RealEarth if NOAA's server fails.
                           do {
                               let listing = try await fetcher.get(ProbSevere.listingURL, headers: Self.headers)
                               guard let file = ProbSevere.latestFile(inListing: listing) else { throw DashboardParseError.empty("ProbSevere") }
                               return try await fetcher.get(file, headers: Self.headers)
                           } catch {
                               return try await fetcher.get(ProbSevere.realEarthURL, headers: Self.headers)
                           }
                       })
    }

    private func loadMeteogram(_ r: DashRegion, force: Bool) async {
        await loadData(id: "meteogram", name: "meteogram-\(r.key).json", url: MeteogramSource.url(point: r.point),
                       maxAge: maxAge(30), force: force, current: meteogram, regionKey: r.key,
                       parse: { try MeteogramSource.parse($0) }, assign: { self.meteogram = $0 })
        if let m = meteogram, tooFar(m.regionKey, from: r) { meteogram = nil }
    }

    private func loadInitiation(force: Bool) async {
        guard !services.chase.remoteFeeds.baseURL.trimmingCharacters(in: .whitespaces).isEmpty else {
            initiationNote = Self.initiationSetupNote
            return
        }
        if let i = initiation, !force, Date().timeIntervalSince(i.fetchedAt) < maxAge(10) { return }
        loading.insert("initiation")
        defer { loading.remove("initiation") }
        do {
            let r = try await services.remoteFeeds.fetch(InitiationTimingItem.feedName, as: InitiationTimingItem.self)
            initiation = Stamped(value: r.feed.items, fetchedAt: r.fetchedAt, regionKey: "engine")
            initiationNote = r.error.map { "Showing the last copy: \($0)" }
        } catch {
            initiationNote = "The engine hasn't published initiation timing yet (\(message(error)))."
        }
    }

    // MARK: Pictures

    /// The layers of a picture panel, bottom first.
    func images(for panel: PanelID, region r: DashRegion) -> [PanelImage] {
        let box = self.box(for: r)
        let w = 800, h = 600
        let spot = r.isGPS ? "c-\(r.key)" : r.key       // "c": centered on the square (see GeoBox.gridCenter)
        switch panel {
        case .mesoanalysis:
            let sector = PanelSources.mesoSector(for: r.point)
            let param = settings.mesoParam
            return PanelSources.mesoanalysisLayers(sector: sector, param: param).map { url in
                let layer = url.deletingLastPathComponent().lastPathComponent
                let base = layer == "topo" || layer == "cnty" || layer == "hiway"
                return PanelImage(id: "meso-s\(sector)-\(layer).gif", url: url, maxAge: base ? 7 * 86_400 : maxAge(15), isData: !base)
            }
        case .outlook:
            return [PanelImage(id: "spc-day1.png", url: PanelSources.outlookDay1, maxAge: maxAge(30))]
        case .surfaceMap:
            return [PanelImage(id: "wpc-surface.gif", url: PanelSources.wpcSurface, maxAge: maxAge(30))]
        case .satellite:
            let product = PanelSources.satelliteProduct(settings.satellite, daylight: daylight)
            return [PanelImage(id: "sat-\(product)-\(spot).png",
                               url: PanelSources.realEarthImage(products: [product], box: box, width: w, height: h),
                               maxAge: maxAge(10))]
        case .lightningCast:
            return [PanelImage(id: "ltgcast-\(spot).png",
                               url: PanelSources.realEarthImage(products: ["G19-ABI-CONUS-BAND13", PanelSources.lightningCastProduct],
                                                                box: box, width: w, height: h),
                               maxAge: maxAge(10))]
        case .wssi:
            // The severity colors come solid from the server; see-through so town names and borders show under them.
            return [PanelImage(id: "wssi-base-\(spot).png", url: PanelSources.wssiUnderlay(box: box, width: w, height: h),
                               maxAge: maxAge(30), isData: false),
                    PanelImage(id: "wssi-\(wssiLayer)-\(spot).png",
                               url: PanelSources.wssiOverlay(layer: wssiLayer, box: box, width: w, height: h), maxAge: maxAge(60),
                               opacity: 0.6)]
        default:
            return []
        }
    }

    /// The box the RealEarth pictures cover (for the "you are here" dot).
    /// The severity colors now shown (nil until loaded).
    var wssiPicture: PanelImage? { region.flatMap { images(for: .wssi, region: $0).last } }

    func box(for r: DashRegion) -> GeoBox {
        GeoBox.around(r.isGPS ? GeoBox.gridCenter(r.point) : r.point, latSpan: 5, aspect: 4.0 / 3.0)
    }

    /// A picture is waiting for a tap because Data Saver is on.
    func heldByDataSaver(_ img: PanelImage) -> Bool {
        guard model.savingData else { return false }
        guard let have = images[img.id] else { return true }
        return Date().timeIntervalSince(have.fetchedAt) > img.maxAge
    }

    func loadImage(_ img: PanelImage, force: Bool) async {
        if images[img.id] == nil, let c = services.offline.cached(module: DashboardInfo.cacheModule, name: img.id),
           let ui = UIImage(data: c.data) {
            images[img.id] = Stamped(value: ui, fetchedAt: c.savedAt, regionKey: "")
        }
        if let have = images[img.id], !force, Date().timeIntervalSince(have.fetchedAt) < img.maxAge { return }
        // Data Saver: pictures wait for a tap (`force`).
        if model.savingData && !force { return }
        guard !loading.contains(img.id) else { return }
        loading.insert(img.id)
        defer { loading.remove(img.id) }
        do {
            let data = try await fetcher.get(img.url, headers: Self.headers)
            guard let ui = UIImage(data: data) else { throw DashboardParseError.format("picture") }
            images[img.id] = Stamped(value: ui, fetchedAt: Date(), regionKey: "")
            save(data, name: img.id, title: img.id, source: img.url.host ?? "")
            errors[img.id] = nil
            // The severity map's issue time goes with the picture, also when only the picture was asked for.
            if img.id.hasPrefix("wssi-"), img.isData { await loadWSSITimes(force: true) }
        } catch {
            errors[img.id] = message(error)
        }
    }

    /// The last `frames` satellite pictures for a loop (memory only, not cached).
    func loadLoop(frames: Int) async {
        guard let r = region ?? resolveRegion(), frames > 1, !model.savingData else { loop = []; return }
        let product = PanelSources.satelliteProduct(settings.satellite, daylight: daylight)
        loading.insert("loop")
        defer { loading.remove("loop") }
        do {
            let tdata = try await fetcher.get(PanelSources.realEarthTimes(product: product), headers: Self.headers)
            let times = Array(PanelSources.parseRealEarthTimes(tdata, product: product).suffix(frames))
            var out: [UIImage] = []
            for t in times {
                let url = PanelSources.realEarthImage(products: [product], box: box(for: r), width: 800, height: 600, time: t)
                if let d = try? await fetcher.get(url, headers: Self.headers), let ui = UIImage(data: d) { out.append(ui) }
            }
            loop = out
        } catch {
            errors["loop"] = message(error)
        }
    }

    // MARK: Sprite finder clear-sky check

    func checkSightline(_ target: SpriteTarget, from you: GeoPoint) async {
        loading.insert("sight-\(target.id)")
        defer { loading.remove("sight-\(target.id)") }
        var temps: [Double] = []
        for p in SpriteFinder.sightline(from: you, to: target.complex.center, count: 5) {
            if let d = try? await fetcher.get(PanelSources.realEarthIRValue(at: p), headers: Self.headers),
               let k = PanelSources.parseIRValue(d) { temps.append(k) }
        }
        sightlines[target.id] = SpriteFinder.sightline(temperaturesK: temps)
    }

    // MARK: Lightning all-clear

    /// Called once at launch: re-arms the all-clear if a countdown was running.
    func start() { scheduleAllClear() }

    /// Speaks once when the countdown runs out (through the radio's speech queue, never interrupting).
    private func scheduleAllClear() {
        allClearTask?.cancel()
        guard let strike = lastStrike else { return }
        let minutes = settings.lightningMinutes
        let wait = LightningSafety.remaining(since: strike, minutes: minutes)
        guard wait > 0 else { return }
        allClearTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: UInt64(wait * 1_000_000_000))
            guard !Task.isCancelled, let self, self.lastStrike == strike else { return }
            let text = "\(Spoken.duration(minutes: minutes)) since the last close lightning strike. It's safe to go back out."
            self.model.speech.enqueue(Announcement(date: Date(), category: .system, title: "Lightning all clear", spokenText: text,
                                                   detailText: text, mode: .toneThenSpeak, tone: .chimeUp, priority: 4,
                                                   notify: false, kind: "Lightning safety"))
        }
    }

    // MARK: Plumbing

    nonisolated static let headers: [String: String] = ["User-Agent": "UltimateChase/1.0 (personal storm chasing app)"]

    /// Shows the cached copy first, then downloads when it is older than `maxAge` (or `force`).
    private func loadData<T>(id: String, name: String, url: URL?, maxAge: TimeInterval, force: Bool, current: Stamped<T>?,
                             regionKey: String, parse: @escaping (Data) throws -> T, assign: @escaping (Stamped<T>) -> Void,
                             download: ((URL) async throws -> Data)? = nil) async {
        var have = current?.regionKey == regionKey ? current : nil
        if have == nil, let c = services.offline.cached(module: DashboardInfo.cacheModule, name: name), let v = try? parse(c.data) {
            let s = Stamped(value: v, fetchedAt: c.savedAt, regionKey: regionKey)
            assign(s)
            have = s
        }
        if let have, !force, Date().timeIntervalSince(have.fetchedAt) < maxAge { return }
        guard let url, !loading.contains(id) else { return }
        loading.insert(id)
        defer { loading.remove(id) }
        do {
            let data: Data
            if let download { data = try await download(url) } else { data = try await fetcher.get(url, headers: Self.headers) }
            let v = try parse(data)
            assign(Stamped(value: v, fetchedAt: Date(), regionKey: regionKey))
            save(data, name: name, title: id, source: url.host ?? "")
            errors[id] = nil
        } catch {
            errors[id] = message(error)
        }
    }

    private func save(_ data: Data, name: String, title: String, source: String) {
        _ = try? services.offline.save(data, module: DashboardInfo.cacheModule, name: name,
                                       meta: OfflineMeta(title: "Dashboard: \(title)", source: source, region: region?.name))
    }

    private func message(_ error: Error) -> String {
        if let u = error as? URLError {
            switch u.code {
            case .notConnectedToInternet, .networkConnectionLost, .dataNotAllowed: return "No connection"
            case .timedOut: return "The server took too long"
            default: return u.localizedDescription
            }
        }
        if let h = error as? HTTPError { return h.status == 429 ? "Too many requests: try again later" : "Server said \(h.status)" }
        return error.localizedDescription
    }
}

// MARK: - Derived values the views share

extension DashboardStore {
    /// Nearest surface obs to the wall's center.
    func nearestObs(count: Int = 5) -> [(ob: SurfaceOb, miles: Double)] {
        guard let r = region, let obs = surface?.value else { return [] }
        return SurfaceObs.nearest(obs, to: r.point, count: count)
    }

    /// The model sounding closest to now (nil when an old copy has none within 2 hours of now).
    var currentModelSounding: Sounding? {
        modelSoundings?.value.min { abs($0.valid.timeIntervalSinceNow) < abs($1.valid.timeIntervalSinceNow) }
            .flatMap { abs($0.valid.timeIntervalSinceNow) <= 2 * 3600 ? $0 : nil }
    }

    /// The radar's wind profile, with the nearest airport's wind as the ground wind.
    var radarProfile: WindProfile? {
        guard let v = vwp?.value, !v.rows.isEmpty else { return nil }
        let sfc = nearestObs(count: 3).first { !$0.ob.isRWIS }?.ob.wind
        return v.profile(surfaceWind: sfc)
    }

    /// Shear and storm motion: the radar profile when it reaches 6 km, else the model sounding.
    var bestKinematics: (summary: KinematicSummary, source: String)? {
        if let p = radarProfile, p.covers(6000) { return (p.summary, "Radar wind profile \(vwp?.value.radar ?? "")") }
        if let m = currentModelSounding { return (m.windProfile.summary, m.title) }
        if let p = radarProfile { return (p.summary, "Radar wind profile (low levels only)") }
        return nil
    }

    var timeZone: TimeZone { info?.timeZone.flatMap(TimeZone.init(identifier:)) ?? .current }

    /// When a panel's data was downloaded (the oldest of its parts), for the tile's age label.
    func fetchedAt(_ p: PanelID) -> Date? {
        switch p {
        case .surface: return surface?.fetchedAt
        case .stormMotion: return vwp?.fetchedAt ?? modelSoundings?.fetchedAt
        case .sounding: return [observed?.fetchedAt, modelSoundings?.fetchedAt].compactMap { $0 }.max()
        case .storms: return storms?.fetchedAt
        case .meteogram: return meteogram?.fetchedAt
        case .initiation: return initiation?.value.first.flatMap { InitiationReading.madeAt($0) }   // the forecast's age
        default:
            guard p.isImage, let r = region else { return nil }
            // No age while a layer that carries the weather is missing: a bare map isn't "just now, nothing going on".
            let dates = images(for: p, region: r).filter(\.isData).map { images[$0.id]?.fetchedAt }
            return dates.contains { $0 == nil } ? nil : dates.compactMap { $0 }.min()
        }
    }

    /// "For a spot 32 mi SE of here": the copy shown was made for another place.
    func awayNote(_ key: String?) -> String? {
        guard let key, let r = region, key != r.key, let p = regionPoints[key] else { return nil }
        return "For a spot \(Int(Geo.distanceMiles(r.point, p).rounded())) mi \(Compass.abbreviation(for: Geo.bearing(from: r.point, to: p))) of here (nothing newer loaded)."
    }

    /// Ids this panel's loaders use (for spinners and errors).
    func loadIDs(_ p: PanelID) -> [String] {
        switch p {
        case .surface: return ["surface", "series"]
        case .stormMotion: return ["vwp", "model"]
        case .sounding: return ["raob", "model"]
        case .storms: return ["storms"]
        case .meteogram: return ["meteogram"]
        case .initiation: return ["initiation"]
        default:
            guard p.isImage, let r = region else { return [] }
            return images(for: p, region: r).map(\.id)
        }
    }

    func isLoading(_ p: PanelID) -> Bool { loadIDs(p).contains { loading.contains($0) } }
    func error(_ p: PanelID) -> String? {
        guard let e = loadIDs(p).compactMap({ errors[$0] }).first else { return nil }
        return fetchedAt(p) == nil ? e : "\(e): showing the last copy"
    }
}
