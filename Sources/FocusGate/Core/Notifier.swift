import Foundation
import UserNotifications

enum Notifier {
    private static var lastByKey: [String: Date] = [:]
    private static let lock = NSLock()

    static func setup() {
        let center = UNUserNotificationCenter.current()
        center.delegate = NotificationDelegate.shared
        center.requestAuthorization(options: [.alert, .sound]) { _, _ in }
    }

    /// Posts a notification. `throttleKey` suppresses repeats within `interval` seconds.
    static func post(_ title: String, _ body: String, throttleKey: String? = nil, interval: TimeInterval = 30) {
        if let key = throttleKey {
            lock.lock()
            if let last = lastByKey[key], Date().timeIntervalSince(last) < interval {
                lock.unlock()
                return
            }
            lastByKey[key] = Date()
            lock.unlock()
        }
        let content = UNMutableNotificationContent()
        content.title = title
        content.body = body
        let request = UNNotificationRequest(identifier: UUID().uuidString, content: content, trigger: nil)
        UNUserNotificationCenter.current().add(request) { _ in }
    }
}

final class NotificationDelegate: NSObject, UNUserNotificationCenterDelegate {
    static let shared = NotificationDelegate()

    func userNotificationCenter(_ center: UNUserNotificationCenter,
                                willPresent notification: UNNotification,
                                withCompletionHandler completionHandler: @escaping (UNNotificationPresentationOptions) -> Void) {
        completionHandler([.banner, .sound])
    }
}
