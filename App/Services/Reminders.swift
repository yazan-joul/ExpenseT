import Foundation
import UserNotifications

/// Weekly "Count your cash" reminder: Fridays at 09:00. Tapping it opens the count screen.
@MainActor
enum Reminders {
    static let enabledKey = "cashReminderEnabled"
    static let askedKey = "cashReminderAsked"
    private static let id = "cash-count-weekly"

    static var isEnabled: Bool { UserDefaults.standard.bool(forKey: enabledKey) }

    /// First launch after this feature: ask for notification permission once and turn the reminder on if allowed.
    static func setUpOnFirstRun() async {
        guard !UserDefaults.standard.bool(forKey: askedKey) else {
            if isEnabled { await schedule() } // keep it registered after reinstalls
            return
        }
        UserDefaults.standard.set(true, forKey: askedKey)
        _ = await setEnabled(true)
    }

    /// Returns whether the reminder ended up enabled (false if notifications are not allowed).
    @discardableResult
    static func setEnabled(_ on: Bool) async -> Bool {
        let center = UNUserNotificationCenter.current()
        guard on else {
            center.removePendingNotificationRequests(withIdentifiers: [id])
            UserDefaults.standard.set(false, forKey: enabledKey)
            return false
        }
        let granted = (try? await center.requestAuthorization(options: [.alert, .sound])) ?? false
        UserDefaults.standard.set(granted, forKey: enabledKey)
        if granted { await schedule() }
        return granted
    }

    private static func schedule() async {
        let content = UNMutableNotificationContent()
        content.title = "Count your cash"
        content.body = "Check your wallet so ExpenseT can catch cash spending you didn't log."
        content.sound = .default
        content.userInfo = ["url": "expenset://cashcount"]
        var when = DateComponents()
        when.weekday = 6 // Friday (Sunday = 1)
        when.hour = 9
        when.minute = 0
        let request = UNNotificationRequest(identifier: id, content: content,
                                            trigger: UNCalendarNotificationTrigger(dateMatching: when, repeats: true))
        try? await UNUserNotificationCenter.current().add(request)
    }
}

/// Routes notification taps to the app and shows notifications that arrive while the app is open.
final class NotificationRouter: NSObject, UNUserNotificationCenterDelegate {
    static let shared = NotificationRouter()

    func userNotificationCenter(_ center: UNUserNotificationCenter, didReceive response: UNNotificationResponse) async {
        guard let s = response.notification.request.content.userInfo["url"] as? String, let url = URL(string: s) else { return }
        await MainActor.run { AppRouter.shared.handle(url: url) }
    }

    func userNotificationCenter(_ center: UNUserNotificationCenter, willPresent notification: UNNotification) async -> UNNotificationPresentationOptions {
        [.banner, .sound]
    }
}
