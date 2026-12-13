import Foundation
import ActivityKit
import RadioPlusShared

/// Spec 12: starts, updates and ends the radio's Live Activity (local updates only, no push). iOS keeps one alive for
/// up to 8 hours, so it's restarted after 7½ hours while the app is open. Starting one needs the app on screen; if the
/// radio turns on in the background, it starts the next time you open the app.
@MainActor
final class RadioLiveActivityController: ObservableObject {
    @Published private(set) var status = "Not running"
    private var activity: Activity<RadioActivityAttributes>?
    private var startedAt: Date?
    private var lastState: RadioLiveState?
    private var lastUpdate = Date.distantPast
    /// You swiped it away: don't bring it back until the radio is turned off and on again.
    private var dismissedByYou = false

    var isEnabledOnDevice: Bool { ActivityAuthorizationInfo().areActivitiesEnabled }

    func update(_ state: RadioLiveState, profileName: String) {
        guard isEnabledOnDevice else { status = "Live Activities are off for this app in iOS Settings"; return }
        if activity == nil, let existing = Activity<RadioActivityAttributes>.activities.first(where: { $0.activityState == .active }) {
            activity = existing
            startedAt = startedAt ?? Date()
        }
        if let a = activity, a.activityState == .dismissed || a.activityState == .ended {
            if a.activityState == .dismissed, let s = startedAt, Date().timeIntervalSince(s) < 7.9 * 3600 { dismissedByYou = true }
            activity = nil
        }
        guard !dismissedByYou else { status = "You closed it; it comes back next time the radio starts"; return }
        if let a = activity, let s = startedAt, Date().timeIntervalSince(s) > 7.5 * 3600 {
            let old = a
            Task { await old.end(nil, dismissalPolicy: .immediate) }
            activity = nil
        }
        let content = ActivityContent(state: state, staleDate: Date().addingTimeInterval(20 * 60))
        if activity == nil {
            do {
                activity = try Activity<RadioActivityAttributes>.request(attributes: RadioActivityAttributes(profileName: profileName), content: content, pushType: nil)
                startedAt = Date()
                lastState = state
                lastUpdate = Date()
                status = "Running"
            } catch {
                status = "Couldn't start (\(error.localizedDescription)). It starts when the app is on screen."
            }
            return
        }
        // Only when something you'd see changed (or every 10 minutes so it never looks stale).
        var a = state, b = lastState
        a.updated = .distantPast
        b?.updated = .distantPast
        guard a != b || Date().timeIntervalSince(lastUpdate) > 600, let act = activity else { return }
        lastState = state
        lastUpdate = Date()
        status = "Running"
        Task { await act.update(content) }
    }

    func end() {
        dismissedByYou = false
        activity = nil
        startedAt = nil
        lastState = nil
        let all = Activity<RadioActivityAttributes>.activities
        guard !all.isEmpty else { return }
        status = "Not running"
        Task { for a in all { await a.end(nil, dismissalPolicy: .immediate) } }
    }
}
