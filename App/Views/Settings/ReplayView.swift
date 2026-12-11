import SwiftUI
import StormRadioCore

/// Pick a real past event to replay.
struct ReplayListView: View {
    var body: some View {
        List {
            Section {
                ForEach(PastEvent.all) { e in
                    NavigationLink { ReplayView(event: e) } label: {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(e.name).font(.headline)
                            Text(e.summary).font(.caption).foregroundStyle(.secondary)
                        }
                    }
                }
            } footer: {
                Text("Downloads the real NWS warnings and statements from that night (Iowa Environmental Mesonet archive) and runs them through Storm Radio with your active profile, as if you were in that town. Use it to hear and fine-tune your wording, sounds and distances.")
            }
        }
        .navigationTitle("Replay a real event")
    }
}

struct ReplayView: View {
    @EnvironmentObject var model: AppModel
    let event: PastEvent
    @State private var log: [Announcement] = []
    @State private var status = "Ready"
    @State private var running = false
    @State private var waitForSpeech = true
    @State private var task: Task<Void, Never>?

    var body: some View {
        List {
            Section {
                Text(event.summary).font(.subheadline)
                LabeledContent("Listening from", value: event.placeName)
                LabeledContent("Profile", value: model.profile.name)
                Toggle("Wait for each message to finish", isOn: $waitForSpeech)
                HStack {
                    if running {
                        Button(role: .destructive) { stop() } label: { Label("Stop", systemImage: "stop.fill") }
                    } else {
                        Button { start() } label: { Label("Start replay", systemImage: "play.fill") }
                    }
                    Spacer()
                    Text(status).font(.caption).foregroundStyle(.secondary)
                }
                .buttonStyle(.borderless)
            } footer: {
                Text("Times are spoken in the event's local time. Turn off \"Wait\" to see the whole night's messages quickly without hearing them.")
            }
            Section("What Storm Radio said") {
                if log.isEmpty { Text("Nothing yet.").foregroundStyle(.secondary) }
                ForEach(log) { a in
                    VStack(alignment: .leading, spacing: 4) {
                        HStack {
                            Image(systemName: Theme.icon(for: a)).foregroundStyle(Theme.color(for: a))
                            Text(a.title).font(.subheadline.weight(.semibold))
                            Spacer()
                            Button { model.speech.speakNow(a) } label: { Image(systemName: "speaker.wave.2") }.buttonStyle(.borderless)
                        }
                        Text(a.spokenText).font(.caption).foregroundStyle(.secondary)
                    }
                }
            }
        }
        .navigationTitle(event.name)
        .onDisappear { stop() }
    }

    private func stop() {
        task?.cancel()
        task = nil
        running = false
        model.speech.stopAll()
    }

    private func start() {
        log = []
        running = true
        status = "Downloading…"
        let ev = event
        var settings = model.settings
        var p = settings.activeProfile
        p.location.mode = .fixed
        p.location.fixedPoint = ev.location
        p.location.areaMode = .radius
        p.startupSummary = false
        settings.activeProfile = p
        task = Task {
            do {
                let products = try await IEMArchive.fetch(pils: ev.pils, start: ev.start, end: ev.end)
                let messages = products.flatMap { NWSTextProduct.parse($0) }
                    .filter { ($0.sent ?? .distantPast) >= ev.start && ($0.sent ?? .distantFuture) <= ev.end }
                let steps = EventReplay.steps(messages)
                let monitor = StormMonitor(settings: settings)
                let tz = TimeZone(identifier: ev.timeZone) ?? .current
                await monitor.setTimeZone(tz)
                _ = await monitor.process(alerts: [], now: ev.start.addingTimeInterval(-60))
                let f = DateFormatter()
                f.timeZone = tz
                f.dateFormat = "h:mm a"
                for (i, step) in steps.enumerated() {
                    if Task.isCancelled { return }
                    status = "\(f.string(from: step.time)) · \(i + 1) of \(steps.count)"
                    let out = await monitor.process(alerts: step.active, now: step.time.addingTimeInterval(30))
                    for var a in out {
                        a.title = "\(f.string(from: step.time)) · \(a.title)"
                        log.append(a)
                        if waitForSpeech { model.speech.enqueue(a) }
                    }
                    if waitForSpeech && !out.isEmpty {
                        try? await Task.sleep(nanoseconds: 400_000_000)
                        while model.speech.isBusy || !model.speech.queue.isEmpty {
                            if Task.isCancelled { return }
                            try? await Task.sleep(nanoseconds: 300_000_000)
                        }
                        try? await Task.sleep(nanoseconds: 700_000_000)
                    }
                }
                status = "Done · \(log.count) messages"
            } catch {
                status = "Couldn't download: \(error.localizedDescription)"
            }
            running = false
        }
    }
}
