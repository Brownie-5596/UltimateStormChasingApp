import UserNotifications
import UIKit
import StormRadioCore

/// Posts iOS notifications for announcements (shown on the lock screen and in Notification Center).
final class NotificationService: NSObject, UNUserNotificationCenterDelegate {
    static let shared = NotificationService()

    /// Called on the main thread with an announcement id when the user taps a notification.
    var onOpen: ((String) -> Void)?

    func requestPermission() {
        UNUserNotificationCenter.current().delegate = self
        UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .badge, .sound]) { _, _ in }
    }

    func post(_ a: Announcement) {
        let content = UNMutableNotificationContent()
        content.title = a.title
        content.body = a.spokenText
        content.userInfo = ["announcementID": a.id]
        content.threadIdentifier = a.category.rawValue
        // The radio speaks; the notification itself stays quiet unless it's top priority.
        content.sound = a.priority >= 9 ? .default : nil
        if a.priority >= 8 { content.interruptionLevel = .active }
        let req = UNNotificationRequest(identifier: a.id, content: content, trigger: nil)
        UNUserNotificationCenter.current().add(req)
    }

    static let graphicsThread = "nws-graphics"

    /// A new graphic from an NWS office. It never makes a sound over the radio while the app is open.
    func post(graphic s: WeatherStory) {
        let content = UNMutableNotificationContent()
        content.title = "NWS \(s.officeName): \(s.title)"
        content.body = s.summary
        content.threadIdentifier = Self.graphicsThread
        content.sound = .default
        UNUserNotificationCenter.current().add(UNNotificationRequest(identifier: s.id, content: content, trigger: nil))
    }

    func clearDelivered() {
        UNUserNotificationCenter.current().removeAllDeliveredNotifications()
    }

    // Show only in the list while the app is open (the radio is already speaking).
    func userNotificationCenter(_ center: UNUserNotificationCenter, willPresent notification: UNNotification,
                                withCompletionHandler completionHandler: @escaping (UNNotificationPresentationOptions) -> Void) {
        completionHandler(notification.request.content.threadIdentifier == Self.graphicsThread ? [.banner, .list] : [.list])
    }

    func userNotificationCenter(_ center: UNUserNotificationCenter, didReceive response: UNNotificationResponse,
                                withCompletionHandler completionHandler: @escaping () -> Void) {
        if let id = response.notification.request.content.userInfo["announcementID"] as? String {
            DispatchQueue.main.async { self.onOpen?(id) }
        } else if response.notification.request.content.threadIdentifier == Self.graphicsThread {
            DispatchQueue.main.async {
                WeatherStoryCenter.shared.openRequested = true
                AppModel.shared.selectedTab = .feed
            }
        }
        completionHandler()
    }
}
