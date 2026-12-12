import Foundation
import UserNotifications

/// System-delivered notifications: respects iOS sound permissions, Focus and silent mode.
@MainActor enum SpyderPayNotifications {
    static let soundFile = "spyder-pay-chime.caf"
    static let testID = "spyder.pay.notification.test"
    static func scheduleTest(title: String, body: String) async throws {
        guard Bundle.main.url(forResource: "spyder-pay-chime", withExtension: "caf") != nil else { throw Failure.missingSound }
        let center = UNUserNotificationCenter.current()
        let granted = try await center.requestAuthorization(options: [.alert, .sound])
        guard granted else { throw Failure.permission }
        let content = UNMutableNotificationContent()
        content.title = title; content.body = body
        content.sound = UNNotificationSound(named: UNNotificationSoundName(rawValue: soundFile))
        content.userInfo = ["spyder_event":"pay_test"]
        center.removePendingNotificationRequests(withIdentifiers: [testID])
        try await center.add(UNNotificationRequest(identifier: testID, content: content, trigger: UNTimeIntervalNotificationTrigger(timeInterval: 2, repeats: false)))
    }
    enum Failure: Error { case missingSound, permission }
}
