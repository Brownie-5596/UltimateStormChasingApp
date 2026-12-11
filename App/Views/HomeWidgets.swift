import SwiftUI
import UIKit
import StormRadioCore

// MARK: - Radio tab buttons

extension QuickAction {
    var color: Color {
        switch self {
        case .repeatLast, .links: return .blue
        case .stopTalking: return .red
        case .nearbyAlerts: return .orange
        case .snooze: return .brown
        case .refresh, .scanners, .mixer: return .green
        case .stormReports: return .purple
        case .latestMD, .nearestMD, .products: return .indigo
        case .watches: return Color(red: 0.8, green: 0.6, blue: 0.0)
        case .day1, .day2: return .teal
        case .afd, .hwo, .settings: return .gray
        case .radio: return .mint
        case .chasers: return .pink
        }
    }
}

struct QuickTileLabel: View {
    var title: String
    var icon: String
    var color: Color
    var active = false

    var body: some View {
        VStack(spacing: 5) {
            Image(systemName: icon).font(.title3)
            Text(title).font(.footnote.weight(.semibold)).multilineTextAlignment(.center).lineLimit(2).minimumScaleFactor(0.8)
        }
        .frame(maxWidth: .infinity, minHeight: 66)
        .padding(.vertical, 4)
        .background(color.opacity(active ? 0.32 : 0.15), in: RoundedRectangle(cornerRadius: 14))
        .overlay { if active { RoundedRectangle(cornerRadius: 14).stroke(color, lineWidth: 2) } }
        .foregroundStyle(color)
        .contentShape(RoundedRectangle(cornerRadius: 14))
    }
}

/// The buttons you picked (Settings › Home screen), plus More for everything else.
struct QuickButtonGrid: View {
    @EnvironmentObject var model: AppModel
    let actions: [QuickAction]
    let perform: (QuickAction) -> Void
    let more: () -> Void
    private let columns = [GridItem(.adaptive(minimum: 100), spacing: 10)]

    var body: some View {
        LazyVGrid(columns: columns, spacing: 10) {
            ForEach(actions, id: \.self) { a in
                if a == .snooze {
                    Menu { SnoozeMenuItems(model: model) } label: {
                        QuickTileLabel(title: model.isSnoozed ? "Snoozed" : a.label, icon: a.icon, color: a.color, active: model.isSnoozed)
                    }
                } else {
                    Button { perform(a) } label: { QuickTileLabel(title: a.label, icon: a.icon, color: a.color, active: active(a)) }
                        .buttonStyle(.plain)
                }
            }
            Button(action: more) { QuickTileLabel(title: "More", icon: "square.grid.2x2", color: .gray) }
                .buttonStyle(.plain)
        }
    }

    private func active(_ a: QuickAction) -> Bool {
        switch a {
        case .stopTalking: return model.speech.current != nil
        case .mixer, .scanners: return model.scanner.hasAudio
        default: return false
        }
    }
}

struct SnoozeMenuItems: View {
    let model: AppModel

    var body: some View {
        Button("15 minutes") { model.snooze(minutes: 15) }
        Button("30 minutes") { model.snooze(minutes: 30) }
        Button("1 hour") { model.snooze(minutes: 60) }
        Button("2 hours") { model.snooze(minutes: 120) }
        if model.isSnoozed { Button("Resume now") { model.snooze(minutes: 0) } }
    }
}

/// Everything the Radio tab can do, grouped.
struct MoreActionsSheet: View {
    @EnvironmentObject var model: AppModel
    @Environment(\.dismiss) private var dismiss
    let perform: (QuickAction) -> Void
    let customize: () -> Void

    var body: some View {
        NavigationStack {
            List {
                ForEach(QuickAction.groups, id: \.self) { g in
                    Section(g) {
                        ForEach(QuickAction.allCases.filter { $0.group == g }, id: \.self) { a in
                            if a == .snooze {
                                Menu { SnoozeMenuItems(model: model) } label: { row(a) }
                            } else {
                                Button { perform(a) } label: { row(a) }
                            }
                        }
                    }
                }
                Section {
                    Button(action: customize) { Label("Choose the Radio tab buttons", systemImage: "square.grid.3x3.square") }
                }
            }
            .navigationTitle("Everything")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
        }
        .presentationDetents([.medium, .large])
    }

    private func row(_ a: QuickAction) -> some View {
        HStack {
            Label { Text(a == .snooze && model.isSnoozed ? "Snoozed" : a.label).foregroundStyle(.primary) } icon: {
                Image(systemName: a.icon).foregroundStyle(a.color)
            }
            Spacer()
            if model.settings.general.display.quickActions.contains(a) {
                Image(systemName: "square.grid.2x2").font(.caption).foregroundStyle(.tertiary)
                    .accessibilityLabel("On the Radio tab")
            }
        }
    }
}

// MARK: - Ticker

private struct TickerWidthKey: PreferenceKey {
    static let defaultValue: CGFloat = 0
    static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) { value = max(value, nextValue()) }
}

/// The alerts you're in range of, scrolling across the top of the Radio tab.
struct AlertTicker: View {
    let items: [ActiveAlertInfo]
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var contentWidth: CGFloat = 0
    @State private var start = Date()

    var body: some View {
        GeometryReader { geo in
            let gap: CGFloat = 48
            let scrolls = !reduceMotion && contentWidth > geo.size.width - 24
            TimelineView(.animation(minimumInterval: 1.0 / 30, paused: !scrolls)) { ctx in
                let cycle = contentWidth + gap
                let x = scrolls && cycle > 0 ? CGFloat(ctx.date.timeIntervalSince(start) * 40).truncatingRemainder(dividingBy: cycle) : 0
                HStack(spacing: gap) {
                    content
                    if scrolls { content }
                }
                .offset(x: 12 - x)
                .frame(width: geo.size.width, height: geo.size.height, alignment: .leading)
            }
        }
        .frame(height: 30)
        .clipped()
        .background(alignment: .leading) {
            content
                .background(GeometryReader { g in Color.clear.preference(key: TickerWidthKey.self, value: g.size.width) })
                .hidden()
        }
        .onPreferenceChange(TickerWidthKey.self) { contentWidth = $0 }
        .background(tint.opacity(0.22))
        .background(.bar)
        .overlay(alignment: .bottom) { Rectangle().fill(tint.opacity(0.6)).frame(height: 1) }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("In range: " + items.map(\.title).joined(separator: ", "))
    }

    /// The most serious alert's color.
    private var tint: Color {
        Theme.color(forEvent: items.max { $0.priority < $1.priority }?.alert.event ?? "")
    }

    private var content: some View {
        HStack(spacing: 26) {
            ForEach(items) { info in
                HStack(spacing: 6) {
                    Circle().fill(Theme.color(forEvent: info.alert.event)).frame(width: 9, height: 9)
                    Text(line(info)).font(.footnote.weight(.semibold)).lineLimit(1)
                }
            }
        }
        .fixedSize()
    }

    private func line(_ info: ActiveAlertInfo) -> String {
        var parts = [info.title]
        if info.inside {
            parts.append("you're in it")
        } else if let d = info.distanceMiles {
            parts.append("\(Int(d.rounded())) mi\(info.bearing.map { " " + Compass.abbreviation(for: $0) } ?? "")")
        }
        if let eta = info.path?.etaMinutes { parts.append("in path ~\(Int(eta)) min") }
        if let end = info.alert.endTime { parts.append("until \(end.formatted(date: .omitted, time: .shortened))") }
        return parts.joined(separator: " · ")
    }
}

// MARK: - New warning flash

/// Flashes a new warning across the top of the screen (a few quick flashes in its color), then fades away.
struct FlashBanner: View {
    @EnvironmentObject var model: AppModel
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var shown: Announcement?
    @State private var bright = true
    @State private var task: Task<Void, Never>?

    var body: some View {
        VStack {
            if let a = shown {
                let color = Theme.color(for: a)
                let ink: Color = Theme.prefersDarkText(a) ? .black : .white
                HStack(spacing: 12) {
                    Image(systemName: icon(a)).font(.title2.bold())
                    VStack(alignment: .leading, spacing: 2) {
                        Text(a.title).font(.headline).lineLimit(2)
                        Text("Tap to open").font(.caption2).opacity(0.85)
                    }
                    Spacer(minLength: 0)
                    Button { hide() } label: { Image(systemName: "xmark").font(.subheadline.bold()) }
                        .accessibilityLabel("Dismiss")
                }
                .foregroundStyle(bright ? ink : .white)
                .padding(14)
                .frame(maxWidth: .infinity)
                .background(bright ? color : Color.black.opacity(0.85), in: RoundedRectangle(cornerRadius: 16))
                .overlay(RoundedRectangle(cornerRadius: 16).stroke(color, lineWidth: 3))
                .shadow(color: color.opacity(0.6), radius: 12)
                .contentShape(Rectangle())
                .onTapGesture {
                    model.openAnnouncementID = a.id
                    model.selectedTab = .feed
                    hide()
                }
                .padding(.horizontal, 12)
                .transition(.move(edge: .top).combined(with: .opacity))
            }
            Spacer()
        }
        .animation(.spring(duration: 0.35), value: shown?.id)
        .onChange(of: model.flash?.id) { _, _ in show(model.flash) }
    }

    private func show(_ a: Announcement?) {
        guard let a else { return }
        task?.cancel()
        shown = a
        UINotificationFeedbackGenerator().notificationOccurred(.warning)
        task = Task { @MainActor in
            // Six quick flashes, then stay lit for a few seconds.
            if !reduceMotion {
                for i in 0..<12 {
                    bright = i % 2 == 1
                    try? await Task.sleep(nanoseconds: 170_000_000)
                    if Task.isCancelled { return }
                }
            }
            bright = true
            try? await Task.sleep(nanoseconds: 8_000_000_000)
            if Task.isCancelled { return }
            hide()
        }
    }

    private func hide() {
        task?.cancel()
        shown = nil
        model.flash = nil
    }

    private func icon(_ a: Announcement) -> String {
        switch a.category {
        case .path: return "arrow.right.to.line.compact"
        case .location: return "location.fill"
        case .watch: return "eye.trianglebadge.exclamationmark"
        case .md: return "doc.text.magnifyingglass"
        default: return "exclamationmark.triangle.fill"
        }
    }
}
