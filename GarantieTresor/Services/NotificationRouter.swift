import Foundation
import Observation
import UserNotifications

/// Verarbeitet angetippte lokale Push-Erinnerungen und navigiert direkt zum zugehörigen Produkt.
@MainActor
@Observable
final class NotificationRouter: NSObject, UNUserNotificationCenterDelegate {
    var pendingItemID: UUID?

    override init() {
        super.init()
        UNUserNotificationCenter.current().delegate = self
    }

    func consumePendingItemID() {
        pendingItemID = nil
    }

    // MARK: - UNUserNotificationCenterDelegate

    nonisolated func userNotificationCenter(
        _ center: UNUserNotificationCenter,
        willPresent notification: UNNotification
    ) async -> UNNotificationPresentationOptions {
        [.banner, .sound, .list]
    }

    nonisolated func userNotificationCenter(
        _ center: UNUserNotificationCenter,
        didReceive response: UNNotificationResponse
    ) async {
        let userInfo = response.notification.request.content.userInfo
        guard let rawID = userInfo["warrantyItemID"] as? String,
              let uuid = UUID(uuidString: rawID) else {
            return
        }

        await MainActor.run {
            self.pendingItemID = uuid
        }
    }
}
