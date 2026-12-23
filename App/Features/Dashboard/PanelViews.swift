import SwiftUI
import Charts
import ChaseKit
import StormRadioCore
import DashboardCore

/// The small version of a panel, inside its tile.
struct PanelPreview: View {
    @ObservedObject private var store = DashboardStore.shared
    let panel: PanelID

    var body: some View {
        switch panel {
        case .surface: SurfaceList(count: 4)
        case .stormMotion: StormMotionPanel(compact: true)
        case .sounding: SoundingPanel(compact: true)
        case .storms: StormsPanel(compact: true)
        case .meteogram: MeteogramPanel(compact: true)
        case .initiation: InitiationPanel(compact: true)
        case .backupTargets: BackupTargetsPanel(compact: true)
        case .wofs, .models, .und: LinksPanel(panel: panel, compact: true)
        default: ImagePanel(panel: panel, zoomable: false)
        }
    }
}

/// The full-screen version of a panel.
struct PanelDetail: View {
    let panel: PanelID

    var body: some View {
        switch panel {
        case .surface: SurfaceDetail()
        case .stormMotion: StormMotionPanel(compact: false)
        case .sounding: SoundingPanel(compact: false)
        case .storms: StormsPanel(compact: false)
        case .meteogram: MeteogramPanel(compact: false)
        case .initiation: InitiationPanel(compact: false)
        case .backupTargets: BackupTargetsPanel(compact: false)
        case .wofs, .models, .und: LinksPanel(panel: panel, compact: false)
        case .mesoanalysis: MesoDetail()
        case .satellite: SatelliteDetail()
        case .wssi: WSSIDetail()
        case .lightningCast:
            ImagePanel(panel: panel, zoomable: true)
            Text("LightningCast (NOAA/CIMSS) shows the chance of lightning in the next hour, drawn over infrared satellite. Watermarked pictures from CIMSS RealEarth, for your own use.")
                .font(.callout).foregroundStyle(.secondary)
        default: ImagePanel(panel: panel, zoomable: true)
        }
    }
}

// MARK: - Pictures

struct ImagePanel: View {
    @ObservedObject private var store = DashboardStore.shared
    let panel: PanelID
    var zoomable: Bool

    private var usesBox: Bool { [.satellite, .lightningCast, .wssi].contains(panel) }

    var body: some View {
        if let r = store.region {
            let layers = store.images(for: panel, region: r)
            let f = store.box(for: r).fraction(of: r.point)
            LayeredImageView(layers: layers, marker: usesBox ? f : nil, zoomable: zoomable)
                .overlay(alignment: .topLeading) {
                    if panel == .wssi, !zoomable { WSSITimesText().padding(6) }
                }
        }
    }
}

/// "Overall, days 1–3 · issued Tue 6:00 PM, covers Tue 6:00 PM to Fri 6:00 PM": the map's own times, not when it was
/// downloaded.
struct WSSITimesText: View {
    @ObservedObject private var store = DashboardStore.shared

    var body: some View {
        TimelineView(.periodic(from: .now, by: 60)) { ctx in
            if pictureOlder, let img = store.wssiPicture {
                Button {
                    Task { await store.loadImage(img, force: true) }
                } label: {
                    label("Picture is older than the latest issue: tap to load", old: true).frame(minHeight: 44)
                }
                .buttonStyle(.plain)
            } else {
                let (text, old) = line(now: ctx.date)
                label(text, old: old)
            }
        }
    }

    private func label(_ text: String, old: Bool) -> some View {
        Text(text).font(.caption.weight(.semibold)).foregroundStyle(old ? Color.orange : Color.primary)
            .padding(6).background(.thinMaterial, in: RoundedRectangle(cornerRadius: 6))
    }

    /// nil while the picture or its times aren't loaded.
    private var match: WSSITimes.PictureMatch? {
        guard let img = store.wssiPicture, let picture = store.images[img.id],
              let s = store.wssiTimes, s.regionKey == "\(store.wssiLayer)" else { return nil }
        return WSSITimes.match(pictureAt: picture.fetchedAt, timesAt: s.fetchedAt, issued: s.value?.issued)
    }

    private var pictureOlder: Bool { match == .pictureOlder && !store.isLoading(.wssi) }

    private func line(now: Date) -> (String, Bool) {
        let title = PanelSources.wssiLayers.first { $0.id == store.wssiLayer }?.title ?? "Winter severity"
        guard let s = store.wssiTimes, s.regionKey == "\(store.wssiLayer)" else { return ("\(title) · issue time not loaded", false) }
        // Never the times of another issue than the picture's.
        guard let match else { return ("\(title) · map not loaded", false) }
        guard match == .matches else { return ("\(title) · issue time not loaded", false) }
        guard let t = s.value else { return ("\(title) · no winter impacts on this map", false) }
        let tz = store.timeZone
        var out = "\(title) · issued \(DashFormat.dayClock(t.issued, tz: tz))"
        if let a = t.start, let b = t.end { out += ", covers \(DashFormat.dayClock(a, tz: tz)) to \(DashFormat.dayClock(b, tz: tz))" }
        if let b = t.end, b < now { return ("OUT OF DATE · " + out, true) }
        return (out, now.timeIntervalSince(t.issued) > 18 * 3600)
    }
}

struct MesoDetail: View {
    @EnvironmentObject var services: ChaseServices
    @State private var web: WebLink?

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Picker("Parameter", selection: services.binding(DashboardSettings.self).mesoParam) {
                ForEach(PanelSources.mesoParams, id: \.id) { p in Text(p.title).tag(p.id) }
            }
            .pickerStyle(.menu)
            .font(.headline)
            ImagePanel(panel: .mesoanalysis, zoomable: true)
            Text("SPC's hourly RAP-based analysis for your region (sector picked from where the wall is centered). Pinch to zoom, double-tap to reset.")
                .font(.callout).foregroundStyle(.secondary)
            LinkRow(title: "All SPC mesoanalysis pages", url: PanelSources.spcMesoPage, open: $web)
        }
        .sheet(item: $web) { SafariView(url: $0.url).ignoresSafeArea() }
    }
}

struct SatelliteDetail: View {
    @EnvironmentObject var model: AppModel
    @EnvironmentObject var services: ChaseServices
    @ObservedObject private var store = DashboardStore.shared
    @State private var frame = 0
    @State private var playing = false

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Picker("Picture", selection: services.binding(DashboardSettings.self).satellite) {
                ForEach(SatelliteChoice.allCases) { c in Text(c.title).tag(c) }
            }
            .pickerStyle(.menu)
            if playing && !store.loop.isEmpty {
                TimelineView(.periodic(from: .now, by: 0.6)) { ctx in
                    let i = Int(ctx.date.timeIntervalSinceReferenceDate / 0.6) % store.loop.count
                    Image(uiImage: store.loop[i]).resizable().scaledToFit()
                        .clipShape(RoundedRectangle(cornerRadius: 10))
                        .overlay(alignment: .bottomLeading) {
                            Text("Frame \(i + 1) of \(store.loop.count)").font(.caption).padding(6)
                                .background(.thinMaterial, in: Capsule()).padding(8)
                        }
                }
            } else {
                ImagePanel(panel: .satellite, zoomable: true)
            }
            HStack {
                let frames = services.chase.module(DashboardSettings.self).loopFrames
                if model.savingData {
                    Label("Data Saver is on: still picture only", systemImage: "leaf").font(.callout).foregroundStyle(.secondary)
                } else if frames > 1 {
                    Button {
                        if playing { playing = false } else {
                            playing = true
                            Task { await store.loadLoop(frames: frames) }
                        }
                    } label: {
                        Label(playing ? "Stop the loop" : "Play the last \(frames) pictures", systemImage: playing ? "stop.fill" : "play.fill")
                            .frame(minHeight: 44)
                    }
                    .buttonStyle(.borderedProminent)
                    if store.loading.contains("loop") { ProgressView() }
                }
            }
            Text("GOES-East pictures from CIMSS RealEarth, centered on \(store.region?.name ?? "you") (blue dot).")
                .font(.callout).foregroundStyle(.secondary)
        }
    }
}

struct WSSIDetail: View {
    @ObservedObject private var store = DashboardStore.shared
    @State private var web: WebLink?

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Picker("Layer", selection: $store.wssiLayer) {
                ForEach(PanelSources.wssiLayers, id: \.id) { l in Text(l.title).tag(l.id) }
            }
            .pickerStyle(.menu)
            .onChange(of: store.wssiLayer) { _, _ in Task { await store.refresh([.wssi]) } }
            WSSITimesText()
            ImagePanel(panel: .wssi, zoomable: true)
            Text("WPC's Winter Storm Severity Index over infrared satellite. Pale blue winter weather area, yellow minor, orange moderate, red major, purple extreme impacts. Blowing snow layers show where ground blizzards are likely.")
                .font(.callout).foregroundStyle(.secondary)
            LinkRow(title: "WPC winter storm severity page", url: PanelSources.wssiPage, open: $web)
        }
        .sheet(item: $web) { SafariView(url: $0.url).ignoresSafeArea() }
    }
}

// MARK: - Surface

struct SurfaceList: View {
    @ObservedObject private var store = DashboardStore.shared
    var count: Int

    var body: some View {
        let near = store.nearestObs(count: count)
        if near.isEmpty {
            Text(store.info == nil ? "Finding the nearest stations…" : "No recent observations").foregroundStyle(.secondary)
                .frame(maxWidth: .infinity, alignment: .leading)
        } else {
            VStack(spacing: 6) {
                ForEach(near, id: \.ob.id) { n in ObRow(ob: n.ob, miles: n.miles) }
            }
        }
    }
}

struct ObRow: View {
    let ob: SurfaceOb
    let miles: Double

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            VStack(alignment: .leading, spacing: 1) {
                Text(ob.name).font(.callout.weight(.semibold)).lineLimit(1)
                TimelineView(.periodic(from: .now, by: 60)) { ctx in
                    let old = SurfaceObs.isOld(ob, now: ctx.date)
                    Text("\(ob.station)\(ob.isRWIS ? " road sensor" : "") · \(Int(miles.rounded())) mi · \(DashFormat.clock(ob.time))"
                         + (old ? ", \(OfflineStore.ageText(since: ob.time, now: ctx.date))" : ""))
                        .font(.caption).foregroundStyle(old ? Color.orange : Color.secondary).lineLimit(1)
                }
            }
            Spacer()
            Text("\(DashFormat.degrees(ob.tempF))/\(DashFormat.degrees(ob.dewF))")
                .font(.title3.weight(.semibold).monospacedDigit())
            VStack(alignment: .trailing, spacing: 1) {
                if let w = ob.windMph {
                    Text("\(ob.windDirection.map { Compass.abbreviation(for: $0) } ?? "") \(Int(w.rounded()))" + (ob.gustMph.map { "G\(Int($0.rounded()))" } ?? ""))
                        .font(.callout.monospacedDigit())
                }
                if let v = ob.visibilityMiles, v < 6 {
                    Text("vis \(SurfaceObs.visibilityText(v)) mi").font(.caption.weight(.semibold)).foregroundStyle(v < 1 ? Color.red : Color.orange)
                }
            }
            .frame(minWidth: 70, alignment: .trailing)
        }
        .padding(.vertical, 2)
    }
}

struct SurfaceDetail: View {
    @ObservedObject private var store = DashboardStore.shared

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            if let pts = store.series?.value, !pts.isEmpty {
                DashCard(title: "\(store.seriesStation ?? "Nearest airport"), last 12 hours", systemImage: "chart.xyaxis.line") {
                    Chart {
                        ForEach(pts, id: \.time) { p in
                            if let t = p.tempF { LineMark(x: .value("Time", p.time), y: .value("°F", t)).foregroundStyle(by: .value("", "Temperature")) }
                            if let d = p.dewF { LineMark(x: .value("Time", p.time), y: .value("°F", d)).foregroundStyle(by: .value("", "Dewpoint")) }
                        }
                    }
                    .chartForegroundStyleScale(["Temperature": Color.red, "Dewpoint": Color.green])
                    .frame(height: 220)
                    Chart {
                        ForEach(pts, id: \.time) { p in
                            if let w = p.windKnots { LineMark(x: .value("Time", p.time), y: .value("mph", w * Geo.mphPerKnot)).foregroundStyle(by: .value("", "Wind")) }
                            if let g = p.gustKnots { PointMark(x: .value("Time", p.time), y: .value("mph", g * Geo.mphPerKnot)).foregroundStyle(by: .value("", "Gust")) }
                        }
                    }
                    .chartForegroundStyleScale(["Wind": Color.blue, "Gust": Color.purple])
                    .frame(height: 160)
                    if pts.contains(where: { ($0.visibilityMiles ?? 10) < 5 }) {
                        Chart {
                            ForEach(pts, id: \.time) { p in
                                if let v = p.visibilityMiles { AreaMark(x: .value("Time", p.time), y: .value("Visibility (mi)", v)).foregroundStyle(.gray.opacity(0.5)) }
                            }
                        }
                        .frame(height: 120)
                    }
                    let dTrend = ASOSSeries.trend(pts, hours: 3) { $0.dewF }
                    let tTrend = ASOSSeries.trend(pts, hours: 3) { $0.tempF }
                    HStack {
                        StatBox(label: "3-hour temperature change", value: tTrend.map { String(format: "%+.0f°", $0) } ?? "–")
                        StatBox(label: "3-hour dewpoint change", value: dTrend.map { String(format: "%+.0f°", $0) } ?? "–")
                    }
                }
            }
            DashCard(title: "Nearby stations", systemImage: "list.bullet") {
                SurfaceList(count: 12)
            }
            if let r = store.region, let obs = store.surface?.value {
                let low = SurfaceObs.lowVisibility(obs, near: r.point, within: 120, below: 1)
                if !low.isEmpty {
                    DashCard(title: "Visibility under a mile", systemImage: "eye.slash") {
                        ForEach(low, id: \.ob.id) { n in ObRow(ob: n.ob, miles: n.miles) }
                    }
                }
            }
            Text("Airports (ASOS/AWOS) and road weather sensors from the Iowa Environmental Mesonet for the N W S office's area.")
                .font(.caption).foregroundStyle(.secondary)
        }
    }
}

// MARK: - Storm motion / hodograph

struct StormMotionPanel: View {
    @ObservedObject private var store = DashboardStore.shared
    let compact: Bool
    @State private var useModel = false

    var body: some View {
        let radar = store.radarProfile
        let modelProfile = store.currentModelSounding?.windProfile
        let profile = (useModel ? modelProfile : radar) ?? radar ?? modelProfile
        let summary = profile?.summary
        let motion = summary?.motion ?? store.bestKinematics?.summary.motion
        if let profile {
            if compact {
                HStack(alignment: .top, spacing: 12) {
                    HodographView(profile: profile, motion: motion)
                    VStack(alignment: .leading, spacing: 8) {
                        StatBox(label: "Right mover", value: DashFormat.motion(motion?.rightMover), tint: .red)
                        StatBox(label: "Left mover", value: DashFormat.motion(motion?.leftMover), tint: .blue)
                        StatBox(label: "0–1 km SRH", value: DashFormat.int(summary?.srh01))
                        StatBox(label: "0–6 km shear", value: DashFormat.int(summary?.shear06, suffix: " kt"))
                    }
                    .frame(width: 140)
                }
            } else {
                VStack(alignment: .leading, spacing: 12) {
                    if radar != nil && modelProfile != nil {
                        Picker("Winds from", selection: $useModel) {
                            Text("Radar (VWP)").tag(false)
                            Text("Model sounding").tag(true)
                        }
                        .pickerStyle(.segmented)
                    }
                    HStack(alignment: .top, spacing: 16) {
                        VStack {
                            HodographView(profile: profile, motion: motion, compare: useModel ? radar : modelProfile)
                                .frame(maxWidth: 560)
                            HodographKey()
                        }
                        VStack(alignment: .leading, spacing: 10) {
                            StatBox(label: "Right mover (toward)", value: DashFormat.motion(motion?.rightMover), tint: .red)
                            StatBox(label: "Left mover (toward)", value: DashFormat.motion(motion?.leftMover), tint: .blue)
                            StatBox(label: "Mean wind 0–6 km", value: DashFormat.motion(motion?.meanWind))
                            StatBox(label: "0–1 km shear", value: DashFormat.int(summary?.shear01, suffix: " kt"))
                            StatBox(label: "0–3 km shear", value: DashFormat.int(summary?.shear03, suffix: " kt"))
                            StatBox(label: "0–6 km shear", value: DashFormat.int(summary?.shear06, suffix: " kt"))
                            StatBox(label: "0–1 km SRH (RM)", value: DashFormat.int(summary?.srh01, suffix: " m²/s²"))
                            StatBox(label: "0–3 km SRH (RM)", value: DashFormat.int(summary?.srh03, suffix: " m²/s²"))
                        }
                        .frame(maxWidth: 260)
                    }
                    if let v = store.vwp?.value, !useModel {
                        Text("Radar \(v.radar) wind profile at \(DashFormat.clock(v.time)), \(v.rows.count) heights from \(DashFormat.feet(profile.bottom)) to \(DashFormat.feet(profile.top)) above the radar. The ground wind is the nearest airport's.")
                            .font(.callout).foregroundStyle(.secondary)
                    }
                    if let p = summary, !(profile.covers(6000)) {
                        Text("These winds only reach \(DashFormat.feet(p.top)), so storm motion comes from \(store.bestKinematics?.source ?? "the model sounding").")
                            .font(.callout).foregroundStyle(.orange)
                    }
                    Text("Bunkers storm motion (7.5 m/s off the 0–6 km mean wind). Gray dashes: the other source, for comparison.")
                        .font(.caption).foregroundStyle(.secondary)
                }
            }
        } else {
            Text(store.error(.stormMotion) ?? "Loading the nearest radar's wind profile…")
                .foregroundStyle(.secondary).frame(maxWidth: .infinity, alignment: .leading)
        }
    }
}

// MARK: - Sounding

struct SoundingPanel: View {
    @ObservedObject private var store = DashboardStore.shared
    let compact: Bool
    @State private var source = 0          // 0 model, 1 observed
    @State private var hour = 0
    @State private var parcelKind: ParcelKind = .mixedLayer

    private var modelList: [Sounding] { store.modelSoundings?.value ?? [] }

    private var currentIndex: Int {
        let now = Date()
        return modelList.indices.min { abs(modelList[$0].valid.timeIntervalSince(now)) < abs(modelList[$1].valid.timeIntervalSince(now)) } ?? 0
    }

    private var sounding: Sounding? {
        if source == 1 { return store.observed?.value ?? store.currentModelSounding }
        guard !modelList.isEmpty else { return store.observed?.value }
        return modelList[min(max(0, currentIndex + hour), modelList.count - 1)]
    }

    var body: some View {
        if let s = sounding {
            let ix = ParcelMath.indices(s)
            let kin = s.windProfile.summary
            let parcel = ix.parcel(parcelKind) ?? ix.parcels.first
            if compact {
                HStack(alignment: .top, spacing: 10) {
                    SkewTView(sounding: s, parcel: parcel, showBarbs: false)
                    VStack(alignment: .leading, spacing: 6) {
                        Text(s.title).font(.caption.weight(.semibold)).lineLimit(2)
                        StatBox(label: "SB CAPE", value: DashFormat.int(ix.parcel(.surface)?.cape))
                        StatBox(label: "ML CAPE", value: DashFormat.int(ix.parcel(.mixedLayer)?.cape))
                        StatBox(label: "ML LCL", value: DashFormat.feet(ix.parcel(.mixedLayer)?.lclHeight))
                        StatBox(label: "0–6 km shear", value: DashFormat.int(kin.shear06, suffix: " kt"))
                    }
                    .frame(width: 120)
                }
            } else {
                VStack(alignment: .leading, spacing: 12) {
                    Picker("Sounding", selection: $source) {
                        Text("Model at this spot").tag(0)
                        Text(store.observed.map { "Observed: \($0.value.title)" } ?? "Observed (nearest balloon)").tag(1)
                    }
                    .pickerStyle(.segmented)
                    if source == 0 && modelList.count > 1 {
                        let lo = -currentIndex, hi = modelList.count - 1 - currentIndex
                        HStack {
                            Text("Valid \(DashFormat.dayClock(s.valid, tz: store.timeZone))").font(.headline.monospacedDigit())
                            Spacer()
                            Stepper("Hour", value: $hour, in: lo...max(lo, hi)).labelsHidden()
                        }
                    }
                    Picker("Parcel", selection: $parcelKind) {
                        ForEach(ParcelKind.allCases, id: \.self) { k in Text(k.title).tag(k) }
                    }
                    .pickerStyle(.segmented)
                    ViewThatFits(in: .horizontal) {
                        HStack(alignment: .top, spacing: 14) {
                            SkewTView(sounding: s, parcel: parcel).frame(minWidth: 520, minHeight: 560)
                            VStack {
                                HodographView(profile: s.windProfile, motion: kin.motion).frame(width: 300)
                                HodographKey()
                            }
                        }
                        VStack(spacing: 14) {
                            SkewTView(sounding: s, parcel: parcel).frame(height: 520)
                            HodographView(profile: s.windProfile, motion: kin.motion).frame(maxWidth: 360)
                            HodographKey()
                        }
                    }
                    SoundingIndicesGrid(ix: ix, kin: kin)
                    Text(s.kind == .model
                         ? "HRRR through Open-Meteo, interpolated to this spot (25 hPa levels: fine for CAPE and shear, not for small inversions)."
                         : "Observed weather balloon from the Iowa Environmental Mesonet.")
                        .font(.caption).foregroundStyle(.secondary)
                }
            }
        } else {
            Text(store.error(.sounding) ?? "Loading the soundings…").foregroundStyle(.secondary)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
    }
}

struct SoundingIndicesGrid: View {
    let ix: SoundingIndices
    let kin: KinematicSummary

    var body: some View {
        let sb = ix.parcel(.surface), ml = ix.parcel(.mixedLayer), mu = ix.parcel(.mostUnstable)
        let stp = (sb != nil && kin.srh01 != nil && kin.shear06 != nil)
            ? Composites.stp(sbCAPE: sb!.cape, lclHeight: sb!.lclHeight, srh01: kin.srh01!, shear06Knots: kin.shear06!) : nil
        let scp = (mu != nil && kin.srh03 != nil && kin.shear06 != nil)
            ? Composites.scp(muCAPE: mu!.cape, srh03: kin.srh03!, shear06Knots: kin.shear06!) : nil
        LazyVGrid(columns: [GridItem(.adaptive(minimum: 150), spacing: 10)], spacing: 10) {
            StatBox(label: "SB CAPE / CIN", value: "\(DashFormat.int(sb?.cape)) / \(DashFormat.int(sb?.cin))")
            StatBox(label: "ML CAPE / CIN", value: "\(DashFormat.int(ml?.cape)) / \(DashFormat.int(ml?.cin))")
            StatBox(label: "MU CAPE", value: DashFormat.int(mu?.cape))
            StatBox(label: "ML 0–3 km CAPE", value: DashFormat.int(ml?.cape3km))
            StatBox(label: "ML LCL", value: DashFormat.feet(ml?.lclHeight))
            StatBox(label: "ML LFC", value: DashFormat.feet(ml?.lfcHeight))
            StatBox(label: "0–3 km lapse rate", value: ix.lapseRate03km.map { String(format: "%.1f °C/km", $0) } ?? "–")
            StatBox(label: "700–500 lapse rate", value: ix.lapseRate700500.map { String(format: "%.1f °C/km", $0) } ?? "–")
            StatBox(label: "Precipitable water", value: ix.precipitableWater.map { String(format: "%.2f in", $0) } ?? "–")
            StatBox(label: "Freezing level", value: DashFormat.feet(ix.freezingLevel))
            StatBox(label: "0–1 km SRH", value: DashFormat.int(kin.srh01))
            StatBox(label: "0–3 km SRH", value: DashFormat.int(kin.srh03))
            StatBox(label: "0–6 km shear", value: DashFormat.int(kin.shear06, suffix: " kt"))
            StatBox(label: "Storm motion (RM)", value: DashFormat.motion(kin.motion?.rightMover))
            StatBox(label: "STP (fixed)", value: stp.map { String(format: "%.1f", $0) } ?? "–", tint: (stp ?? 0) >= 1 ? .red : .primary)
            StatBox(label: "Supercell composite", value: scp.map { String(format: "%.1f", $0) } ?? "–", tint: (scp ?? 0) >= 4 ? .orange : .primary)
        }
    }
}

// MARK: - Storms (ProbSevere)

struct StormsPanel: View {
    @ObservedObject private var store = DashboardStore.shared
    let compact: Bool
    @State private var web: WebLink?

    var body: some View {
        if let r = store.region, let snap = store.storms?.value {
            let near = ProbSevere.nearby(snap.cells, to: r.point, within: compact ? 120 : 250)
            VStack(alignment: .leading, spacing: 10) {
                if compact {
                    if near.isEmpty {
                        Text("No ProbSevere storms within 120 miles.").foregroundStyle(.secondary)
                    } else {
                        ForEach(near.prefix(4), id: \.cell.id) { n in StormRow(n: n) }
                    }
                } else {
                    StormScope(you: r.point, nearby: near, rangeMiles: 150).frame(maxWidth: 560).frame(maxWidth: .infinity)
                    Text("Rings every 50 miles; arrows show where each storm is moving (next 30 minutes). Red = ProbTor 30% or more.")
                        .font(.caption).foregroundStyle(.secondary)
                    if let v = snap.valid { Text("Valid \(DashFormat.clock(v)) · \(snap.cells.count) storms in the US").font(.caption).foregroundStyle(.secondary) }
                    ForEach(near, id: \.cell.id) { n in StormRow(n: n) }
                    LinkRow(title: "About ProbSevere (CIMSS)", url: PanelSources.probSeverePage, open: $web)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .sheet(item: $web) { SafariView(url: $0.url).ignoresSafeArea() }
        } else {
            Text(store.error(.storms) ?? "Loading ProbSevere storms…").foregroundStyle(.secondary)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
    }
}

struct StormRow: View {
    let n: ProbSevere.Nearby

    var body: some View {
        let c = n.cell
        HStack(spacing: 10) {
            BearingArrow(degrees: n.bearing, size: 18).foregroundStyle(c.probTor >= 30 ? Color.red : Color.orange)
            VStack(alignment: .leading, spacing: 1) {
                Text("\(Compass.abbreviation(for: n.bearing)) \(Int(n.miles.rounded())) mi")
                    .font(.callout.weight(.semibold))
                Text(motionText(c) + (n.closestMinutes.map { m in " · closest \(Int((n.closestMiles ?? 0).rounded())) mi in \(Int(m.rounded())) min" } ?? ""))
                    .font(.caption).foregroundStyle(.secondary).lineLimit(1)
            }
            Spacer()
            HStack(spacing: 8) {
                prob("Sev", c.probSevere, .orange)
                prob("Tor", c.probTor, .red)
                prob("Hail", c.probHail, .green)
                prob("Wind", c.probWind, .blue)
            }
        }
    }

    private func motionText(_ c: ProbSevereCell) -> String {
        var s = ""
        if let h = c.headingDegrees, let v = c.speedMph { s = "moving \(Compass.abbreviation(for: h)) \(Int(v.rounded())) mph" }
        if let m = c.mesh, m >= 0.5 { s += (s.isEmpty ? "" : " · ") + String(format: "hail %.1f in", m) }
        if let f = c.flashRate, f > 0 { s += (s.isEmpty ? "" : " · ") + "\(Int(f.rounded())) flashes/min" }
        return s.isEmpty ? "Not moving much" : s
    }

    private func prob(_ label: String, _ v: Double, _ color: Color) -> some View {
        VStack(spacing: 0) {
            Text("\(Int(v))").font(.callout.weight(.bold).monospacedDigit()).foregroundStyle(v >= 50 ? color : Color.primary)
            Text(label).font(.system(size: 9)).foregroundStyle(.secondary)
        }
        .frame(minWidth: 30)
    }
}

/// Storms around you on rings, with 30-minute motion arrows.
struct StormScope: View {
    let you: GeoPoint
    let nearby: [ProbSevere.Nearby]
    let rangeMiles: Double

    var body: some View {
        Canvas { ctx, size in
            let side = min(size.width, size.height)
            let c = CGPoint(x: size.width / 2, y: size.height / 2)
            let k = (side / 2 - 6) / CGFloat(rangeMiles)
            for r in stride(from: 50.0, through: rangeMiles, by: 50) {
                let rr = CGFloat(r) * k
                ctx.stroke(Path(ellipseIn: CGRect(x: c.x - rr, y: c.y - rr, width: rr * 2, height: rr * 2)), with: .color(.gray.opacity(0.35)))
                ctx.draw(Text("\(Int(r)) mi").font(.system(size: 9)).foregroundColor(.secondary), at: CGPoint(x: c.x, y: c.y - rr + 8))
            }
            for n in nearby where n.miles <= rangeMiles {
                let xy = Geo.project(n.cell.center, origin: you)
                let p = CGPoint(x: c.x + CGFloat(xy.x) * k, y: c.y - CGFloat(xy.y) * k)
                let color: Color = n.cell.probTor >= 30 ? .red : (n.cell.probSevere >= 50 ? .orange : .yellow)
                let rad = CGFloat(4 + min(n.cell.probSevere, 100) / 12)
                ctx.fill(Path(ellipseIn: CGRect(x: p.x - rad, y: p.y - rad, width: rad * 2, height: rad * 2)), with: .color(color))
                if let m = n.cell.motion, m.speed > 2 {
                    let miles = m.speed * Geo.mphPerKnot / 2     // 30 minutes
                    let end = CGPoint(x: p.x + CGFloat(m.u / m.speed * miles) * k, y: p.y - CGFloat(m.v / m.speed * miles) * k)
                    var path = Path()
                    path.move(to: p)
                    path.addLine(to: end)
                    ctx.stroke(path, with: .color(color), style: StrokeStyle(lineWidth: 2, lineCap: .round))
                }
            }
            ctx.fill(Path(ellipseIn: CGRect(x: c.x - 6, y: c.y - 6, width: 12, height: 12)), with: .color(.blue))
            ctx.draw(Text("N").font(.caption.bold()), at: CGPoint(x: c.x, y: 8))
        }
        .aspectRatio(1, contentMode: .fit)
        .accessibilityLabel("\(nearby.count) storms around you")
    }
}

// MARK: - Meteogram

struct MeteogramPanel: View {
    @ObservedObject private var store = DashboardStore.shared
    let compact: Bool

    var body: some View {
        if let m = store.meteogram?.value {
            let hours = m.hours
            VStack(alignment: .leading, spacing: 10) {
                if let note = store.awayNote(store.meteogram?.regionKey) {
                    Text(note).font(.caption).foregroundStyle(.orange)
                }
                Chart {
                    ForEach(hours, id: \.time) { h in
                        if let t = h.tempF { LineMark(x: .value("Time", h.time), y: .value("°F", t)).foregroundStyle(by: .value("", "Temperature")) }
                        if let d = h.dewF { LineMark(x: .value("Time", h.time), y: .value("°F", d)).foregroundStyle(by: .value("", "Dewpoint")) }
                    }
                }
                .chartForegroundStyleScale(["Temperature": Color.red, "Dewpoint": Color.green])
                .chartLegend(compact ? .hidden : .visible)
                .frame(height: compact ? 110 : 220)
                Chart {
                    ForEach(hours, id: \.time) { h in
                        if let w = h.windMph { LineMark(x: .value("Time", h.time), y: .value("mph", w)).foregroundStyle(by: .value("", "Wind")) }
                        if let g = h.gustMph { LineMark(x: .value("Time", h.time), y: .value("mph", g)).foregroundStyle(by: .value("", "Gust")) }
                    }
                }
                .chartForegroundStyleScale(["Wind": Color.blue, "Gust": Color.purple])
                .chartLegend(compact ? .hidden : .visible)
                .frame(height: compact ? 70 : 160)
                if !compact {
                    Chart {
                        ForEach(hours, id: \.time) { h in
                            if let c = h.cape { BarMark(x: .value("Time", h.time, unit: .hour), y: .value("CAPE (J/kg)", c)).foregroundStyle(.orange) }
                        }
                    }
                    .frame(height: 140)
                    Chart {
                        ForEach(hours, id: \.time) { h in
                            if let p = h.precipInches { BarMark(x: .value("Time", h.time, unit: .hour), y: .value("Inches", p)).foregroundStyle(by: .value("", "Rain or melted snow"))
                                .position(by: .value("", "Rain or melted snow")) }
                            if let s = h.snowInches, s > 0 { BarMark(x: .value("Time", h.time, unit: .hour), y: .value("Inches", s)).foregroundStyle(by: .value("", "Snow depth"))
                                .position(by: .value("", "Snow depth")) }
                        }
                    }
                    .chartForegroundStyleScale(["Rain or melted snow": Color.green, "Snow depth": Color.cyan])
                    .frame(height: 120)
                    Text("\(m.model) forecast for this spot through Open-Meteo, next \(hours.count) hours.")
                        .font(.caption).foregroundStyle(.secondary)
                }
            }
        } else {
            Text(store.error(.meteogram) ?? "Loading the forecast…").foregroundStyle(.secondary)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
    }
}

// MARK: - Initiation timing (spec 15 through the engine)

struct InitiationPanel: View {
    @ObservedObject private var store = DashboardStore.shared
    let compact: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            if let items = store.initiation?.value, !items.isEmpty {
                // Redrawn every minute, so an old forecast turns orange while you're looking at it.
                TimelineView(.periodic(from: .now, by: 60)) { ctx in
                    VStack(alignment: .leading, spacing: 16) {
                        ForEach(items.prefix(compact ? 1 : 5)) { item in
                            InitiationItemView(item: item, compact: compact,
                                               reading: InitiationReading(item, now: ctx.date, timeZone: store.timeZone))
                        }
                    }
                }
            } else {
                Text("Initiation timing comes from the PC (spec 15) through the background engine's feed once it's running.")
                    .foregroundStyle(.secondary)
            }
            if let note = store.initiationNote {
                let setup = note == DashboardStore.initiationSetupNote      // not a failure, just not set up
                Label(note, systemImage: setup ? "gearshape" : "exclamationmark.triangle")
                    .font(.caption).foregroundStyle(setup ? Color.secondary : Color.orange)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

private struct InitiationItemView: View {
    let item: InitiationTimingItem
    let compact: Bool
    let reading: InitiationReading

    private var noAnswer: Bool { reading.kind == .unreadable || reading.kind == .notYet }

    private var icon: String {
        switch reading.kind {
        case .storms, .already: return "cloud.bolt"
        case .quiet: return "sun.max"
        case .unreadable, .notYet: return "questionmark.circle"
        case .summaryOnly: return "clock"
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            if let t = item.target { Text(t).font(.headline) }
            Text(reading.ageLine).font(.callout.weight(reading.isStale ? .bold : .regular))
                .foregroundStyle(reading.isStale ? Color.orange : Color.secondary)
            Label(reading.headline, systemImage: icon).font(compact ? .headline : .title3.weight(.semibold))
                .foregroundStyle(noAnswer ? Color.orange : reading.isStale ? Color.secondary : Color.primary)
            ForEach(reading.details, id: \.self) { Text($0).font(.callout).foregroundStyle(.secondary) }
            if !compact {
                ForEach(Array(reading.rows.enumerated()), id: \.offset) { _, r in
                    HStack {
                        Text(r.run)
                        Spacer()
                        Text(r.text).foregroundStyle(r.problem ? Color.orange : reading.isStale ? Color.secondary : Color.primary)
                    }
                    .font(.callout.monospacedDigit())
                }
                ForEach(reading.problems, id: \.self) { Text($0).font(.caption).foregroundStyle(.orange) }
                if let s = item.imageURL {
                    InitiationPicture(source: s).opacity(reading.isStale ? 0.5 : 1)
                }
            }
        }
    }
}

/// The timeline picture, unpacked off the main thread.
private struct InitiationPicture: View {
    let source: String
    @State private var picture: UIImage?
    @State private var failed = false

    var body: some View {
        Group {
            if let picture {
                Image(uiImage: picture).resizable().scaledToFit()
                    .accessibilityLabel("Timeline of the first storm in each model run")
            } else if failed {
                Label("The timeline picture didn't load.", systemImage: "photo").font(.callout).foregroundStyle(.orange)
            } else {
                ProgressView()
            }
        }
        .task(id: source) {
            let source = source
            let made = await Task.detached(priority: .userInitiated) { () -> UIImage? in
                var data = InitiationReading.embeddedPicture(source)
                if data == nil, let url = URL(string: source), url.scheme == "https" {
                    data = try? await URLSession.shared.data(from: url).0
                }
                return data.flatMap(UIImage.init(data:))?.preparingForDisplay()
            }.value
            guard !Task.isCancelled else { return }
            picture = made
            failed = made == nil
        }
    }
}

// MARK: - Backup targets

struct BackupTargetsPanel: View {
    @EnvironmentObject var services: ChaseServices
    @ObservedObject private var store = DashboardStore.shared
    let compact: Bool

    var body: some View {
        let s = services.chase.module(DashboardSettings.self)
        let from = store.resolveRegionIgnoringPreset()?.point ?? store.region?.point
        VStack(alignment: .leading, spacing: 8) {
            if s.targets.isEmpty {
                Text("Add your targets in Settings › Chasing › Dashboard › Backup targets. They're ranked here by drive time from where you are.")
                    .foregroundStyle(.secondary)
            } else if let from {
                let ranked = BackupTargets.rank(s.targets, from: from, roadFactor: s.roadFactor, averageMph: s.averageMph)
                ForEach(ranked.prefix(compact ? 4 : 20)) { t in
                    HStack {
                        BearingArrow(degrees: t.bearing, size: 16).foregroundStyle(.secondary)
                        VStack(alignment: .leading, spacing: 1) {
                            Text(t.target.name).font(.callout.weight(.semibold))
                            Text("\(Compass.abbreviation(for: t.bearing)) \(Int(t.miles.rounded())) mi straight, about \(Int(t.roadMiles.rounded())) by road")
                                .font(.caption).foregroundStyle(.secondary)
                        }
                        Spacer()
                        Text(BackupTargets.durationText(minutes: t.minutes)).font(.title3.weight(.semibold).monospacedDigit())
                        if !compact {
                            Button("Center here") { services.binding(DashboardSettings.self).wrappedValue.regionID = t.target.id }
                                .buttonStyle(.bordered)
                        }
                    }
                    .frame(minHeight: 44)
                }
                if !compact {
                    Text("Drive times are estimates: straight-line miles × \(String(format: "%.1f", s.roadFactor)) at \(Int(s.averageMph)) mph (change these in Settings).")
                        .font(.caption).foregroundStyle(.secondary)
                }
            } else {
                Text("Waiting for your location…").foregroundStyle(.secondary)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

// MARK: - Links (WoFS, models, UND)

struct LinksPanel: View {
    @EnvironmentObject var services: ChaseServices
    let panel: PanelID
    let compact: Bool
    @State private var web: WebLink?

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            switch panel {
            case .wofs:
                Text("Warn-on-Forecast runs only on days NSSL places its domain over a severe threat. Open the viewer to see if it covers you.")
                    .font(compact ? .callout : .body)
                LinkRow(title: "WoFS viewer (NSSL)", url: PanelSources.wofsNSSL, open: $web)
                LinkRow(title: "WoFS viewer (backup)", url: PanelSources.wofsVLab, open: $web)
                Text(PanelSources.wofsCredit).font(.caption).foregroundStyle(.secondary)
            case .models:
                if !compact {
                    Text("The meteogram and the sounding at your spot are drawn in the app from HRRR. For model maps, open a site:")
                        .foregroundStyle(.secondary)
                }
                ForEach(services.chase.module(DashboardSettings.self).modelLinks.prefix(compact ? 4 : 50)) { l in
                    if let url = URL(string: l.url) { LinkRow(title: l.title, url: url, open: $web) }
                }
            default:
                Text("The University of North Dakota's weather wall, the inspiration for this one: Grand Forks-centered soundings, ceilometer, models.")
                    .font(compact ? .callout : .body)
                LinkRow(title: "Open the UND weather wall", url: PanelSources.undWeatherWall, open: $web)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .sheet(item: $web) { SafariView(url: $0.url).ignoresSafeArea() }
    }
}
