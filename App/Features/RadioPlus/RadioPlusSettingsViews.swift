import SwiftUI
import CoreLocation
import ChaseKit
import StormRadioCore
import RadioPlusCore

// MARK: - Per-profile rules (Settings › This profile › New announcements)

/// The seven new announcement types for one profile, with the same controls as warnings (on/off, sound, distance,
/// priority, interrupt, notification).
struct RadioPlusProfileView: View {
    @EnvironmentObject var services: ChaseServices
    @Binding var profile: Profile
    @State private var confirmReset = false

    private var s: Binding<RadioPlusSettings> { services.binding(RadioPlusSettings.self) }

    var body: some View {
        Form {
            Section {
                ForEach(RadioPlusKind.allCases) { k in
                    NavigationLink {
                        RadioPlusRuleEditor(kind: k, rule: ruleBinding(k))
                    } label: {
                        RadioPlusRuleRow(kind: k, rule: s.wrappedValue.rule(k, profileID: profile.id))
                    }
                }
            } footer: {
                Text("Driving alerts share one quiet sound and never cut off a warning. Sources and thresholds for each type are in Settings › Chasing › Radio additions.")
            }
            Section {
                Button("Reset these to the defaults", role: .destructive) { confirmReset = true }
            }
        }
        .navigationTitle("New announcements")
        .confirmationDialog("Reset the new announcement types for \(profile.name)?", isPresented: $confirmReset, titleVisibility: .visible) {
            Button("Reset", role: .destructive) { s.wrappedValue.resetRules(profileID: profile.id) }
        }
    }

    private func ruleBinding(_ k: RadioPlusKind) -> Binding<ProductRule> {
        Binding(get: { s.wrappedValue.rule(k, profileID: profile.id) },
                set: { s.wrappedValue.setRule($0, for: k, profileID: profile.id) })
    }
}

struct RadioPlusRuleRow: View {
    var kind: RadioPlusKind
    var rule: ProductRule

    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: kind.systemImage).frame(width: 28).foregroundStyle(.tint)
            VStack(alignment: .leading, spacing: 2) {
                Text(kind.title)
                if rule.enabled && rule.mode != .off {
                    let miles = kind.distanceLabel == nil ? "" : (rule.maxDistanceMiles == 0 ? " · any distance" : " · \(Int(rule.maxDistanceMiles)) mi")
                    Text("\(rule.mode.label)\(miles) · P\(rule.priority)\(rule.canInterrupt && kind.canEverInterrupt ? " · interrupts" : "")")
                        .font(.caption).foregroundStyle(.secondary)
                } else {
                    Text("Off").font(.caption).foregroundStyle(.secondary)
                }
            }
        }
        .padding(.vertical, 4)
        .opacity(rule.enabled ? 1 : 0.55)
    }
}

struct RadioPlusRuleEditor: View {
    var kind: RadioPlusKind
    @Binding var rule: ProductRule

    var body: some View {
        Form {
            Section {
                Text(kind.explanation).font(.callout).foregroundStyle(.secondary)
            }
            Section {
                Toggle("Enabled", isOn: $rule.enabled)
                ModePicker(mode: $rule.mode)
                TonePicker(tone: $rule.tone)
            } footer: {
                Text("\"Tone only\" plays the sound without reading it. \"Silent\" only adds it to the feed (and a notification).")
            }
            if let label = kind.distanceLabel {
                Section {
                    MilesField(title: label, miles: $rule.maxDistanceMiles, range: 0...150, zeroLabel: "any distance")
                }
            }
            Section {
                Stepper(value: $rule.priority, in: 1...kind.maxPriority) {
                    HStack {
                        Text("Priority")
                        Spacer()
                        Text("\(rule.priority)").foregroundStyle(.secondary)
                    }
                }
                if kind.canEverInterrupt {
                    Toggle("Can interrupt other messages", isOn: $rule.canInterrupt)
                }
            } footer: {
                Text(kind.canEverInterrupt
                     ? "Higher priority is read first. With interrupting on, this cuts off a less important message being read."
                     : "Driving alerts stay at priority \(kind.maxPriority) or lower and never cut off another message.")
            }
            Section {
                Toggle("iOS notification", isOn: $rule.notify)
            }
        }
        .navigationTitle(kind.title)
        .navigationBarTitleDisplayMode(.inline)
    }
}

// MARK: - Module page (Settings › Chasing › Radio additions)

struct RadioPlusSettingsView: View {
    @EnvironmentObject var services: ChaseServices
    @EnvironmentObject var model: AppModel
    @ObservedObject private var center = RadioPlusCenter.shared
    @ObservedObject private var live = RadioPlusCenter.shared.live

    private var s: Binding<RadioPlusSettings> { services.binding(RadioPlusSettings.self) }

    var body: some View {
        Form {
            Section {
                NavigationLink {
                    RadioPlusProfileView(profile: model.activeProfileBinding)
                } label: {
                    Label("Sounds, distances & priorities (\(model.profile.name))", systemImage: "slider.horizontal.3")
                }
                NavigationLink { RadioPlusTryView() } label: { Label("Try each announcement", systemImage: "play.circle") }
            } header: {
                Text("Announcements")
            } footer: {
                Text("Each profile has its own settings for the new types, like warnings do.")
            }

            directionsSection
            quietSection
            stormTrackSection
            firstStormSection
            lightningSection
            blowingSnowSection
            widgetSection

            if !center.sourceStatus.isEmpty {
                Section("Sources right now") {
                    ForEach(center.sourceStatus.keys.sorted(), id: \.self) { k in
                        VStack(alignment: .leading, spacing: 2) {
                            Text(k)
                            Text(center.sourceStatus[k] ?? "").font(.caption).foregroundStyle(.secondary)
                        }
                    }
                }
            }
        }
        .navigationTitle("Radio additions")
    }

    // MARK: Directions

    private var directionsBlockOn: Bool {
        model.profile.template.blocks.contains { $0.kind == .relativeDirection && $0.enabled }
    }

    private var directionsSection: some View {
        Section {
            Toggle("Say where things are compared with your driving direction", isOn: s.relativeDirections)
            if s.wrappedValue.relativeDirections {
                HStack {
                    Text("Right now")
                    Spacer()
                    Text(center.heading.map { "Driving \(Compass.name(for: $0, style: .eight))" } ?? "Stopped: compass directions only")
                        .foregroundStyle(.secondary)
                }
                Toggle("Also in warnings (this profile)", isOn: Binding(
                    get: { directionsBlockOn },
                    set: { on in
                        var p = model.profile
                        if let i = p.template.blocks.firstIndex(where: { $0.kind == .relativeDirection }) {
                            p.template.blocks[i].enabled = on
                        } else {
                            p.template.blocks.append(TemplateBlock(.relativeDirection, on))
                        }
                        model.profile = p
                    }))
            }
        } header: {
            Text("Ahead and to your left")
        } footer: {
            Text("Adds \"ahead and to your left\" or \"behind you\" after the compass direction while you're moving (GPS only). Storm tracks, lightning, ground blizzard and first storm use it when this is on. For warnings it's the \"Direction from where you're driving\" block in Message builder, which this switch turns on or off.")
        }
    }

    // MARK: Quiet hours

    private var quietSection: some View {
        Section {
            Toggle("Quiet hours", isOn: s.quietHours.enabled)
            if s.wrappedValue.quietHours.enabled {
                DatePicker("From", selection: minuteBinding(s.quietHours.startMinute), displayedComponents: .hourAndMinute)
                DatePicker("Until", selection: minuteBinding(s.quietHours.endMinute), displayedComponents: .hourAndMinute)
                WeekdayPicker(days: s.quietHours.weekdays)
                IntStepper(title: "Still speak priority", value: s.quietHours.breakthroughPriority, range: 1...10, unit: " and up")
                Toggle("Tell me what I missed when they end", isOn: s.quietHours.summaryAtEnd)
                if center.heldDuringQuiet > 0 {
                    Text("Held so far: \(center.heldDuringQuiet)").foregroundStyle(.secondary)
                }
            }
        } header: {
            Text("Quiet hours")
        } footer: {
            Text("During quiet hours, messages below the priority you pick go to the feed (and a notification, if that type sends one) without sound. New warnings in range (tornado, blizzard, winter storm...) always speak, whatever their priority; their updates, and watches and advisories, follow the priority you pick.")
        }
    }

    private func minuteBinding(_ b: Binding<Int>) -> Binding<Date> {
        Binding(get: {
            Calendar.current.date(bySettingHour: b.wrappedValue / 60, minute: b.wrappedValue % 60, second: 0, of: Date()) ?? Date()
        }, set: { d in
            let c = Calendar.current.dateComponents([.hour, .minute], from: d)
            b.wrappedValue = (c.hour ?? 0) * 60 + (c.minute ?? 0)
        })
    }

    // MARK: Storm tracks

    private var stormTrackSection: some View {
        Section {
            IntStepper(title: "Storms with ProbSevere of at least", value: intBinding(s.stormTrack.minProbSevere), range: 5...90, step: 5, unit: "%")
            IntStepper(title: "or ProbTor of at least", value: intBinding(s.stormTrack.minProbTor), range: 5...90, step: 5, unit: "%")
            Stepper(value: s.stormTrack.minHailInches, in: 0.5...3, step: 0.25) {
                HStack { Text("or hail of at least"); Spacer(); Text(String(format: "%.2f in", s.wrappedValue.stormTrack.minHailInches)).foregroundStyle(.secondary) }
            }
            LeadTimesField(minutes: s.stormTrack.leadTimesMinutes)
            Stepper(value: s.stormTrack.pathHalfWidthMiles, in: 2...15, step: 1) {
                HStack { Text("Path width either side"); Spacer(); Text("\(Int(s.wrappedValue.stormTrack.pathHalfWidthMiles)) mi").foregroundStyle(.secondary) }
            }
            IntStepper(title: "Seen on at least", value: s.stormTrack.minScans, range: 1...4, unit: " scans")
            Toggle("Skip storms already inside a warning", isOn: s.stormTrack.skipWarnedStorms)
            IntStepper(title: "Check every", value: s.stormTrack.pollMinutes, range: 2...10, unit: " min")
        } header: {
            Text("Storm tracks (radar estimate)")
        } footer: {
            Text("Uses NOAA's ProbSevere storm objects (about 40 KB a download, shared with the Dashboard). It announces when a storm's track puts it over you within each lead time. Data Saver doubles the wait.")
        }
    }

    private func intBinding(_ b: Binding<Double>) -> Binding<Int> {
        Binding(get: { Int(b.wrappedValue.rounded()) }, set: { b.wrappedValue = Double($0) })
    }

    // MARK: First storm

    private var firstStormSection: some View {
        Section {
            HStack {
                Text("Target")
                Spacer()
                if let t = s.wrappedValue.firstStorm.target {
                    Text(s.wrappedValue.firstStorm.targetName.isEmpty ? String(format: "%.2f, %.2f", t.lat, t.lon) : s.wrappedValue.firstStorm.targetName)
                        .foregroundStyle(.secondary)
                } else {
                    Text("None set").foregroundStyle(.secondary)
                }
            }
            TextField("Target name (for example York)", text: s.firstStorm.targetName)
            Button {
                if let l = model.location.location {
                    s.wrappedValue.firstStorm.target = GeoPoint(lat: l.coordinate.latitude, lon: l.coordinate.longitude)
                }
            } label: { Label("Use where I am now as the target", systemImage: "location") }
                .disabled(model.location.location == nil)
            if s.wrappedValue.firstStorm.target != nil {
                Button("Clear the target", role: .destructive) { s.wrappedValue.firstStorm.target = nil }
            }
            Toggle("From the background engine", isOn: s.firstStorm.useEngine)
            Toggle("Radar stand-in (first echo)", isOn: s.firstStorm.radarStandIn)
            IntStepper(title: "Only after no storms for", value: s.firstStorm.quietMinutes, range: 15...240, step: 15, unit: " min")
        } header: {
            Text("First storm going up")
        } footer: {
            Text("The engine's \"first storm\" pings are spoken as they arrive. Without the engine, the radar stand-in announces the first ProbSevere storm near your target after a quiet spell; it says \"first echo\", since radar sees a storm a little after it starts.")
        }
    }

    // MARK: Lightning

    private var lightningSection: some View {
        Section {
            Toggle("Flashes from the background engine", isOn: s.lightning.useEngine)
            Toggle("Radar storms with lightning when there are no flashes", isOn: s.lightning.probSevereFallback)
            IntStepper(title: "Repeat at most every", value: s.lightning.repeatMinutes, range: 5...60, step: 5, unit: " min")
            Toggle("Start the lightning all-clear countdown", isOn: s.lightning.startCountdown)
        } header: {
            Text("Close lightning")
        } footer: {
            Text("Flashes come from the GOES lightning mapper through the engine (about a minute behind). The radar fallback uses ProbSevere's flash rate and says it's an estimate. It repeats sooner if the lightning gets 3 miles closer. The countdown is the lightning all-clear on the Dashboard tab's weather wall.")
        }
    }

    // MARK: Ground blizzard

    private var blowingSnowSection: some View {
        Section {
            Toggle("Only from October to April", isOn: s.blowingSnow.winterOnly)
            Stepper(value: s.blowingSnow.maxVisibilityMiles, in: 0.25...3, step: 0.25) {
                HStack { Text("Visibility at or below"); Spacer(); Text(String(format: "%.2f mi", s.wrappedValue.blowingSnow.maxVisibilityMiles)).foregroundStyle(.secondary) }
            }
            IntStepper(title: "with gusts of at least", value: intBinding(s.blowingSnow.minGustMPH), range: 20...60, step: 5, unit: " mph")
            Toggle("Include road weather stations (MN, ND, SD, IA, NE)", isOn: s.blowingSnow.includeRoadStations)
            Toggle("Winter Storm Severity Index", isOn: s.blowingSnow.useWSSI)
            if s.wrappedValue.blowingSnow.useWSSI {
                Picker("Announce WSSI impacts from", selection: s.blowingSnow.wssiMinImpact) {
                    ForEach(WSSIImpact.allCases.filter { $0 != .none }, id: \.self) { i in Text(i.label).tag(i) }
                }
            }
            IntStepper(title: "Check every", value: s.blowingSnow.pollMinutes, range: 5...30, step: 5, unit: " min")
        } header: {
            Text("Ground blizzard")
        } footer: {
            Text("Airport (ASOS) and road weather stations from the Iowa Environmental Mesonet, plus the WSSI's blowing snow forecast where you are and 25 miles ahead.")
        }
    }

    // MARK: Widget & Live Activity

    private var widgetSection: some View {
        Section {
            Toggle("Home screen widget", isOn: s.widget)
            Toggle("Live Activity while the radio is on", isOn: s.liveActivity)
            HStack {
                Text("Live Activity")
                Spacer()
                Text(live.status).foregroundStyle(.secondary).multilineTextAlignment(.trailing)
            }
            HStack {
                Text("Sharing with the widget")
                Spacer()
                Text(center.sharedFolder == nil ? "Widget gets its own data" : "On").foregroundStyle(.secondary)
            }
        } header: {
            Text("Widget & Live Activity")
        } footer: {
            Text("The widget shows the alert nearest you, sunset and the next reminder. When your sideloader didn't set up app sharing, the widget downloads alerts for your location itself. The Live Activity shows the top alert or storm arrival on the lock screen (and the Dynamic Island on iPhone); it updates while the app runs.")
        }
    }
}

/// Seven toggle buttons, Sunday first.
struct WeekdayPicker: View {
    @Binding var days: [Int]

    var body: some View {
        HStack {
            ForEach(1...7, id: \.self) { d in
                let on = days.contains(d)
                Button {
                    if on { days.removeAll { $0 == d } } else { days.append(d); days.sort() }
                } label: {
                    Text(Calendar.current.veryShortWeekdaySymbols[d - 1])
                        .frame(maxWidth: .infinity, minHeight: 36)
                        .background(on ? Color.accentColor.opacity(0.25) : Color.secondary.opacity(0.1), in: RoundedRectangle(cornerRadius: 8))
                }
                .buttonStyle(.plain)
            }
        }
    }
}

/// Lead times as chips (30, 15, 5 minutes).
struct LeadTimesField: View {
    @Binding var minutes: [Int]
    private let choices = [60, 45, 30, 20, 15, 10, 5]

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("Announce at (minutes before arrival)")
            HStack {
                ForEach(choices, id: \.self) { m in
                    let on = minutes.contains(m)
                    Button {
                        if on { if minutes.count > 1 { minutes.removeAll { $0 == m } } } else { minutes.append(m); minutes.sort(by: >) }
                    } label: {
                        Text("\(m)")
                            .frame(maxWidth: .infinity, minHeight: 36)
                            .background(on ? Color.accentColor.opacity(0.25) : Color.secondary.opacity(0.1), in: RoundedRectangle(cornerRadius: 8))
                    }
                    .buttonStyle(.plain)
                }
            }
        }
    }
}

// MARK: - Try each announcement (the replay scenarios from RadioPlusCore)

struct RadioPlusTryView: View {
    var body: some View {
        List {
            Section {
                ForEach(RadioPlusReplay.all) { sc in
                    Button {
                        RadioPlusCenter.shared.play(sc)
                    } label: {
                        HStack(spacing: 12) {
                            Image(systemName: sc.kind.systemImage).frame(width: 28)
                            VStack(alignment: .leading, spacing: 2) {
                                Text(sc.title).foregroundStyle(.primary)
                                Text(sc.detail).font(.caption).foregroundStyle(.secondary)
                            }
                            Spacer()
                            Image(systemName: "play.circle.fill").font(.title2)
                        }
                        .padding(.vertical, 4)
                    }
                }
            } footer: {
                Text("Each one plays a recorded or made-up example with this profile's sound and wording, and adds it to the feed. The same examples are checked by the app's automatic tests.")
            }
        }
        .navigationTitle("Try each announcement")
    }
}
