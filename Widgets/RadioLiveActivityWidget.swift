import WidgetKit
import SwiftUI
import ActivityKit
import RadioPlusShared

/// The radio's Live Activity: lock screen banner and Dynamic Island (iPhone). Updated by the running app.
struct RadioLiveActivityWidget: Widget {
    var body: some WidgetConfiguration {
        ActivityConfiguration(for: RadioActivityAttributes.self) { context in
            RadioLiveLockScreen(state: context.state, profile: context.attributes.profileName)
                .activityBackgroundTint(Color(red: 0.08, green: 0.07, blue: 0.16).opacity(0.85))
                .activitySystemActionForegroundColor(.white)
        } dynamicIsland: { context in
            let s = context.state
            return DynamicIsland {
                DynamicIslandExpandedRegion(.leading) {
                    Image(systemName: s.quiet ? "moon.fill" : "dot.radiowaves.left.and.right")
                        .foregroundStyle(Color(radioHex: s.colorHex))
                        .font(.title2)
                }
                DynamicIslandExpandedRegion(.trailing) {
                    RadioCountdown(state: s).font(.title3.monospacedDigit())
                }
                DynamicIslandExpandedRegion(.center) {
                    Text(s.headline).font(.headline).lineLimit(1)
                }
                DynamicIslandExpandedRegion(.bottom) {
                    VStack(spacing: 2) {
                        Text(s.detail).font(.caption).lineLimit(1)
                        if !s.lastMessage.isEmpty { Text("Last: \(s.lastMessage)").font(.caption2).foregroundStyle(.secondary).lineLimit(1) }
                    }
                }
            } compactLeading: {
                Image(systemName: "dot.radiowaves.left.and.right").foregroundStyle(Color(radioHex: s.colorHex))
            } compactTrailing: {
                RadioCountdown(state: s).font(.caption2.monospacedDigit()).frame(maxWidth: 52)
            } minimal: {
                Image(systemName: "dot.radiowaves.left.and.right").foregroundStyle(Color(radioHex: s.colorHex))
            }
        }
    }
}

struct RadioCountdown: View {
    var state: RadioLiveState

    var body: some View {
        if let end = state.countdownTo, end > Date() {
            Text(timerInterval: Date()...end, countsDown: true)
                .multilineTextAlignment(.trailing)
        } else {
            Text(state.quiet ? "Quiet" : "On")
        }
    }
}

struct RadioLiveLockScreen: View {
    var state: RadioLiveState
    var profile: String

    var body: some View {
        HStack(alignment: .center, spacing: 12) {
            RoundedRectangle(cornerRadius: 4)
                .fill(Color(radioHex: state.colorHex))
                .frame(width: 8)
            VStack(alignment: .leading, spacing: 3) {
                Text(state.headline).font(.headline).lineLimit(1)
                Text(state.detail).font(.subheadline).lineLimit(1)
                if !state.lastMessage.isEmpty {
                    Text("Last: \(state.lastMessage)").font(.caption).foregroundStyle(.white.opacity(0.7)).lineLimit(1)
                }
            }
            Spacer(minLength: 4)
            VStack(alignment: .trailing, spacing: 2) {
                if !state.countdownLabel.isEmpty, state.countdownTo.map({ $0 > Date() }) == true {
                    Text(state.countdownLabel).font(.caption2).foregroundStyle(.white.opacity(0.7))
                }
                RadioCountdown(state: state).font(.title2.monospacedDigit().weight(.semibold)).frame(maxWidth: 90)
                if state.quiet { Label("Quiet hours", systemImage: "moon.fill").font(.caption2) }
            }
        }
        .foregroundStyle(.white)
        .padding(14)
    }
}
