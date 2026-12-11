import SwiftUI
import UIKit
import StormRadioCore
import ChaseKit
import LocalCore

/// Pick what you saw; location, time and wording are filled in. Produces a phone script for the NWS or sheriff, an X
/// post for the share sheet (your posting Shortcut shows up there), a SpotterNetwork text and an mPING report.
struct ReportFormatterView: View {
    @EnvironmentObject var model: AppModel
    @EnvironmentObject var services: ChaseServices
    @State private var kind: ObservationKind = .tornado
    @State private var time = Date()
    @State private var atMyLocation = true
    @State private var distance: Double = 2
    @State private var direction: Double = 270
    @State private var hail: Double = 1.0
    @State private var wind: Double = 60
    @State private var windMeasured = false
    @State private var snowRate: Double = 1
    @State private var visibility: Double = 0.25
    @State private var knowsMotion = false
    @State private var motion: Double = 45
    @State private var trapped = false
    @State private var hurt = false
    @State private var details = ""
    @State private var mpingResult: String?
    @State private var sendingMPing = false
    @State private var copied: String?

    private var settings: LocalSettings { services.chase.module(LocalSettings.self) }

    private var observation: Observation {
        Observation(kind: kind, time: time, observer: model.currentReferencePoint,
                    distanceMiles: atMyLocation ? 0 : distance, directionFromYou: atMyLocation ? nil : direction,
                    hailInches: kind.usesHailSize ? hail : nil, windMph: kind.usesWind ? wind : nil, windMeasured: windMeasured,
                    snowInchesPerHour: kind.usesSnow ? snowRate : nil, visibilityMiles: kind.usesVisibility ? visibility : nil,
                    movingToward: knowsMotion ? motion : nil, peopleHurt: hurt, peopleTrapped: trapped, details: details)
    }

    var body: some View {
        let formatter = ReportFormatter(reporter: settings.reporter)
        let out = formatter.format(observation, county: atMyLocation ? model.yourCounty : nil)
        Form {
            Section("What did you see?") {
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 150), spacing: 8)], spacing: 8) {
                    ForEach(ObservationKind.allCases) { k in
                        Button { kind = k } label: {
                            Label(k.label, systemImage: k.systemImage)
                                .font(.subheadline.weight(.semibold))
                                .frame(maxWidth: .infinity, minHeight: 48)
                                .background((kind == k ? Color.accentColor : Color.secondary).opacity(kind == k ? 0.25 : 0.1),
                                            in: RoundedRectangle(cornerRadius: 10))
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(.vertical, 4)
            }
            Section("Details") {
                if kind.usesHailSize {
                    Stepper(value: $hail, in: 0.25...6, step: 0.25) {
                        Text("Hail: \(String(format: "%.2f", hail)) in\(Spoken.hailObject(hail).map { " (\($0))" } ?? "")")
                    }
                }
                if kind.usesWind {
                    Stepper(value: $wind, in: 30...150, step: 5) { Text("Wind: \(Int(wind)) mph") }
                    Toggle("Measured (not estimated)", isOn: $windMeasured)
                }
                if kind.usesSnow {
                    Stepper(value: $snowRate, in: 0.5...6, step: 0.5) { Text("Snow: \(String(format: "%g", snowRate)) in per hour") }
                }
                if kind.usesVisibility {
                    Stepper(value: $visibility, in: 0...2, step: 0.25) { Text("Visibility: \(String(format: "%g", visibility)) mi") }
                }
                DatePicker("Time", selection: $time, displayedComponents: [.hourAndMinute])
                Button("Set time to now") { time = Date() }
                Toggle("At my location", isOn: $atMyLocation)
                if !atMyLocation {
                    Stepper(value: $distance, in: 0.5...30, step: 0.5) { Text("About \(String(format: "%g", distance)) mi away") }
                    Picker("Direction from me", selection: $direction) {
                        ForEach(0..<16, id: \.self) { i in
                            let deg = Double(i) * 22.5
                            Text(Compass.abbreviation(for: deg)).tag(deg)
                        }
                    }
                }
                Toggle("I can tell where it's moving", isOn: $knowsMotion)
                if knowsMotion {
                    Picker("Moving toward", selection: $motion) {
                        ForEach(0..<8, id: \.self) { i in
                            let deg = Double(i) * 45
                            Text(Compass.name(for: deg).capitalized).tag(deg)
                        }
                    }
                }
                Toggle("People trapped", isOn: $trapped)
                Toggle("Injuries", isOn: $hurt)
                TextField("More details (debris, road names, what's blocked…)", text: $details, axis: .vertical)
                    .lineLimit(2...5)
            }
            Section {
                Text(out.locationLine).font(.headline)
                if model.currentReferencePoint == nil {
                    Text("Waiting for GPS: the location will fill in when it arrives.").foregroundStyle(.orange)
                }
            } header: {
                Text("Location")
            }

            Section {
                Text(out.phoneScript).textSelection(.enabled)
                HStack {
                    Button { model.speech.speakNow(Announcement(date: Date(), category: .system, title: "Report script",
                                                               spokenText: out.phoneScript, notify: false)) }
                        label: { Label("Read aloud", systemImage: "speaker.wave.2") }
                    Spacer()
                    copyButton(out.phoneScript, id: "script")
                }
                .buttonStyle(.bordered)
                callButtons
            } header: {
                Text("1. Phone script (N W S or sheriff)")
            }

            Section {
                Text(out.xPost).textSelection(.enabled)
                HStack {
                    ShareLink(item: out.xPost) { Label("Share / post", systemImage: "square.and.arrow.up") }
                    Spacer()
                    Text("\(out.xPost.count)/280").font(.caption).foregroundStyle(out.xPost.count > 280 ? .red : .secondary)
                    copyButton(out.xPost, id: "post")
                }
                .buttonStyle(.bordered)
            } header: {
                Text("2. Post for X")
            } footer: {
                Text("Share opens the share sheet, where your posting Shortcut appears.")
            }

            Section {
                if let m = out.mping {
                    LabeledContent("mPING", value: "\(m.category): \(m.description)")
                    if KeychainStore.get(LocalKeys.mping)?.isEmpty == false {
                        Button {
                            Task { await sendMPing(m) }
                        } label: {
                            Label(sendingMPing ? "Sending…" : "Send to mPING", systemImage: "paperplane")
                        }
                        .disabled(sendingMPing)
                    } else {
                        Link(destination: URL(string: "https://mping.ou.edu/")!) {
                            Label("Open mPING (no API key set: report it in the mPING app)", systemImage: "arrow.up.forward.square")
                        }
                    }
                    if let r = mpingResult { Text(r).font(.caption).foregroundStyle(.secondary) }
                } else {
                    Text("mPING has no category for this; use SpotterNetwork or the phone script.").foregroundStyle(.secondary)
                }
                Text(out.spotterNetworkText).font(.callout.monospaced()).textSelection(.enabled)
                HStack {
                    copyButton(out.spotterNetworkText, id: "sn")
                    Spacer()
                    Link(destination: URL(string: "https://www.spotternetwork.org/")!) {
                        Label("Open SpotterNetwork", systemImage: "arrow.up.forward.square")
                    }
                }
                .buttonStyle(.bordered)
            } header: {
                Text("3. SpotterNetwork / mPING")
            } footer: {
                Text("SpotterNetwork has no public report API: copy the text and paste it into its report form. Set your name, spotter ID, hashtags and mPING key in Local settings › Report formatter.")
            }
        }
        .navigationTitle("Make a report")
        .onAppear { time = Date() }
    }

    /// Call buttons for the NWS office and sheriff where you are.
    @ViewBuilder
    private var callButtons: some View {
        let card = WhoToCall.card(countyFIPS: model.yourCounty?.fips, at: model.currentReferencePoint, overrides: settings.whoToCall,
                                  hospitalCount: 0)
        let targets = (card.entries(.nwsSpotter) + card.entries(.nwsOffice).prefix(1) + card.entries(.sheriff)).filter { $0.dialURL != nil }
        ForEach(targets) { e in
            if let url = e.dialURL {
                Link(destination: url) {
                    Label("Call \(e.name) · \(e.phone ?? "")", systemImage: "phone.fill")
                        .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                }
            }
        }
    }

    private func copyButton(_ text: String, id: String) -> some View {
        Button {
            UIPasteboard.general.string = text
            copied = id
        } label: {
            Label(copied == id ? "Copied" : "Copy", systemImage: copied == id ? "checkmark" : "doc.on.doc")
        }
    }

    private func sendMPing(_ m: MPingReport) async {
        guard let key = KeychainStore.get(LocalKeys.mping), let body = try? m.body() else { return }
        sendingMPing = true
        defer { sendingMPing = false }
        var req = URLRequest(url: URL(string: "https://mping.ou.edu/mping/api/v2/reports")!, timeoutInterval: 20)
        req.httpMethod = "POST"
        req.setValue("Token \(key)", forHTTPHeaderField: "Authorization")
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        req.httpBody = body
        do {
            let (_, response) = try await URLSession.shared.data(for: req)
            let code = (response as? HTTPURLResponse)?.statusCode ?? 0
            mpingResult = (200..<300).contains(code) ? "Sent to mPING." : "mPING said no (HTTP \(code)). Check that your key allows sending reports."
        } catch {
            mpingResult = "Couldn't reach mPING: \(error.localizedDescription)"
        }
    }
}

/// Keychain names for Local's secrets (never in the settings file).
enum LocalKeys {
    static let mping = "local.mping.apikey"
}
