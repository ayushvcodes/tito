import Foundation
import UserNotifications

/// "Tito is still listening" as a macOS notification, with a Stop listening button, so a
/// reminder reaches you when Tito's window is hidden (2 Dec: the call ended and Tito listened
/// on for 52 minutes).
///
/// macOS asks for permission when you start listening, not at the first reminder (5 Dec): asked
/// then, the prompt took the first reminder's place, a minute after the call had ended and you'd
/// likely left the screen.
///
/// It also says why ⌥⌘E or ⌥⌘K did nothing (5 Dec): before, the shortcut brought up the window
/// with the reason in small print, which looked like nothing had happened.
@MainActor
final class ReminderNotifications: NSObject, UNUserNotificationCenterDelegate {
    var onStop: () -> Void = {}
    /// The Start listening button on a shortcut notice.
    var onStart: () -> Void = {}
    /// A click on a shortcut notice: open Tito, at the saved meeting it was about, if any.
    var onOpen: (UUID?) -> Void = { _ in }
    private let center = UNUserNotificationCenter.current()
    nonisolated private static let category = "tito.listening"
    nonisolated private static let stopAction = "tito.stop"
    nonisolated private static let noticeCategory = "tito.shortcut"
    nonisolated private static let startCategory = "tito.shortcut.start"
    nonisolated private static let startAction = "tito.start"

    override init() {
        super.init()
        center.delegate = self
        let stop = UNNotificationAction(identifier: Self.stopAction, title: "Stop listening", options: [])
        let start = UNNotificationAction(identifier: Self.startAction, title: "Start listening", options: [])
        center.setNotificationCategories([
            UNNotificationCategory(identifier: Self.category, actions: [stop], intentIdentifiers: [], options: []),
            UNNotificationCategory(identifier: Self.noticeCategory, actions: [], intentIdentifiers: [], options: []),
            UNNotificationCategory(identifier: Self.startCategory, actions: [start], intentIdentifiers: [], options: []),
        ])
    }

    /// Whether reminders can be shown. The first time, macOS asks you; after that it's your choice
    /// in System Settings › Notifications › Tito.
    func allowed() async -> Bool {
        switch await center.notificationSettings().authorizationStatus {
        case .authorized, .provisional, .ephemeral:
            return true
        case .notDetermined:
            let granted = (try? await center.requestAuthorization(options: [.alert, .sound])) ?? false
            AudioLog.note(granted ? "Notifications allowed" : "Notifications not allowed")
            return granted
        default:
            return false
        }
    }

    func post(_ text: String) {
        Task {
            guard await allowed() else { return }
            let content = UNMutableNotificationContent()
            content.title = "Tito is still listening"
            content.body = text
            content.categoryIdentifier = Self.category
            // One reminder on screen at a time: a new one replaces the last.
            try? await center.add(UNNotificationRequest(identifier: "tito.reminder", content: content, trigger: nil))
        }
    }

    /// Why a shortcut couldn't act, with a Start listening button when that's the fix. Its own
    /// identifier, so it never replaces a "still listening" reminder. Calls `fallback` instead
    /// when notifications aren't allowed.
    func notice(_ title: String, _ body: String, offerStart: Bool, meeting: UUID? = nil,
                fallback: @escaping @MainActor () -> Void) {
        Task {
            guard await allowed() else { fallback(); return }
            let content = UNMutableNotificationContent()
            content.title = title
            content.body = body
            content.categoryIdentifier = offerStart ? Self.startCategory : Self.noticeCategory
            if let meeting { content.userInfo = ["meeting": meeting.uuidString] }
            try? await center.add(UNNotificationRequest(identifier: "tito.shortcut", content: content, trigger: nil))
        }
    }

    // Show it even when Tito is the app in front.
    nonisolated func userNotificationCenter(_ center: UNUserNotificationCenter, willPresent notification: UNNotification,
                                            withCompletionHandler completionHandler: @escaping (UNNotificationPresentationOptions) -> Void) {
        completionHandler([.banner, .sound])
    }

    nonisolated func userNotificationCenter(_ center: UNUserNotificationCenter, didReceive response: UNNotificationResponse,
                                            withCompletionHandler completionHandler: @escaping () -> Void) {
        let category = response.notification.request.content.categoryIdentifier
        if response.actionIdentifier == UNNotificationDefaultActionIdentifier,
           category == Self.noticeCategory || category == Self.startCategory {
            let meeting = (response.notification.request.content.userInfo["meeting"] as? String).flatMap(UUID.init(uuidString:))
            Task { @MainActor in self.onOpen(meeting) }
        }
        if response.actionIdentifier == Self.startAction {
            Task { @MainActor in
                AudioLog.note("Started from a shortcut notice")
                self.onStart()
            }
        }
        if response.actionIdentifier == Self.stopAction {
            Task { @MainActor in
                AudioLog.note("Stopped from the reminder notification")
                self.onStop()
            }
        }
        completionHandler()
    }
}
