import Foundation
import UserNotifications

/// Thread-sicherer Schnappschuss der für Benachrichtigungen relevanten Felder eines `WarrantyItem`.
/// Verhindert das Übergeben von SwiftData `@Model`-Objekten über Concurrency-Grenzen.
struct WarrantyReminderSnapshot: Sendable {
    let itemID: UUID
    let productName: String
    let merchantName: String
    let warrantyEndDate: Date
    let returnDeadline: Date?
    let remindersEnabled: Bool
    let reminderOffsetsDays: [Int]
    let returnReminderEnabled: Bool

    @MainActor
    init(item: WarrantyItem) {
        self.itemID = item.id
        self.productName = item.productName
        self.merchantName = item.merchantName
        self.warrantyEndDate = item.warrantyEndDate
        self.returnDeadline = item.returnDeadline
        self.remindersEnabled = item.remindersEnabled
        self.reminderOffsetsDays = item.reminderOffsetsDays
        self.returnReminderEnabled = item.returnReminderEnabled
    }
}

/// Verwaltet lokale Push-Erinnerungen (Garantie-Ablauf & Rückgabefrist) via `UserNotifications`.
/// Berücksichtigt das iOS-Limit von 64 ausstehenden lokalen Benachrichtigungen.
final class NotificationService: Sendable {
    private static let warrantyPrefix = "garantietresor.warranty."
    private static let returnPrefix = "garantietresor.return."
    private static let testNotificationID = "garantiemaster.test.notification"

    // MARK: - Berechtigungen

    func authorizationStatus() async -> UNAuthorizationStatus {
        let settings = await UNUserNotificationCenter.current().notificationSettings()
        return settings.authorizationStatus
    }

    /// Anzahl aktuell geplanter Garantie- & Rückgabe-Erinnerungen auf diesem iPhone/iPad.
    func pendingNotificationCount() async -> Int {
        let pending = await UNUserNotificationCenter.current().pendingNotificationRequests()
        return pending.filter {
            $0.identifier.hasPrefix(Self.warrantyPrefix) || $0.identifier.hasPrefix(Self.returnPrefix)
        }.count
    }

    /// Aktualisiert den roten App-Icon-Badge mit der Anzahl bald ablaufender Garantien (<= 30 Tage).
    func updateAppBadge(expiringSoonCount: Int) async {
        let status = await authorizationStatus()
        guard status == .authorized || status == .provisional else { return }
        try? await UNUserNotificationCenter.current().setBadgeCount(max(0, expiringSoonCount))
    }

    /// Sendet nach 3 Sekunden eine echte lokale Apple-Test-Mitteilung auf iPhone/iPad.
    func sendTestNotification() async throws {
        let status = await authorizationStatus()
        if status == .notDetermined {
            let granted = try await requestAuthorization()
            guard granted else {
                throw AppError.notificationSchedulingFailed(
                    String(localized: "Mitteilungen wurden nicht erlaubt. Bitte aktiviere sie in den iOS-Einstellungen.")
                )
            }
        } else if status != .authorized && status != .provisional {
            throw AppError.notificationSchedulingFailed(
                String(localized: "Mitteilungen sind deaktiviert. Bitte aktiviere sie in den iOS-Einstellungen.")
            )
        }

        let content = UNMutableNotificationContent()
        content.title = String(localized: "GarantieMaster – Erinnerung aktiv")
        content.body = String(localized: "Du wirst rechtzeitig vor Ablauf deiner Garantien auf diesem Gerät benachrichtigt.")
        content.sound = .default
        content.relevanceScore = 1.0

        let trigger = UNTimeIntervalNotificationTrigger(timeInterval: 3, repeats: false)
        let request = UNNotificationRequest(identifier: Self.testNotificationID, content: content, trigger: trigger)
        try await UNUserNotificationCenter.current().add(request)
    }

    @discardableResult
    func requestAuthorization() async throws -> Bool {
        do {
            return try await UNUserNotificationCenter.current()
                .requestAuthorization(options: [.alert, .badge, .sound])
        } catch {
            throw AppError.notificationSchedulingFailed(error.localizedDescription)
        }
    }

    // MARK: - Planen & Entfernen

    /// Aktualisiert alle Erinnerungen eines einzelnen Artikels.
    func rescheduleNotifications(for snapshot: WarrantyReminderSnapshot) async {
        await cancelNotifications(for: snapshot.itemID)

        let status = await authorizationStatus()
        guard status == .authorized || status == .provisional else { return }

        let requests = buildRequests(for: snapshot, now: Date())
        let center = UNUserNotificationCenter.current()
        for request in requests {
            try? await center.add(request)
        }
    }

    /// Entfernt sämtliche offenen Garantie- und Rückgabe-Erinnerungen eines Artikels.
    func cancelNotifications(for itemID: UUID) async {
        let center = UNUserNotificationCenter.current()
        let pending = await center.pendingNotificationRequests()
        let idString = itemID.uuidString

        let matchingIdentifiers = pending
            .map(\.identifier)
            .filter { $0.contains(idString) }

        guard !matchingIdentifiers.isEmpty else { return }
        center.removePendingNotificationRequests(withIdentifiers: matchingIdentifiers)
    }

    /// Plant die nächsten 60 zeitlich dringendsten Erinnerungen über alle Artikel neu,
    /// damit iOS bei großen Sammlungen nie wichtige zeitnahe Fristen stillschweigend verwirft.
    func rescheduleAllNotifications(for snapshots: [WarrantyReminderSnapshot]) async {
        let center = UNUserNotificationCenter.current()
        let pending = await center.pendingNotificationRequests()
        let managedIDs = pending
            .map(\.identifier)
            .filter { $0.hasPrefix(Self.warrantyPrefix) || $0.hasPrefix(Self.returnPrefix) }
        center.removePendingNotificationRequests(withIdentifiers: managedIDs)

        let status = await authorizationStatus()
        guard status == .authorized || status == .provisional else { return }

        let now = Date()
        var candidates: [(fireDate: Date, request: UNNotificationRequest)] = []

        for snapshot in snapshots {
            candidates.append(contentsOf: buildTimedRequests(for: snapshot, now: now))
        }

        let prioritized = candidates
            .sorted { $0.fireDate < $1.fireDate }
            .prefix(AppConfiguration.maxScheduledNotifications)

        for entry in prioritized {
            try? await center.add(entry.request)
        }

        // App-Icon-Badge auf die Anzahl bald ablaufender Garantien (0...30 Tage) aktualisieren
        let calendar = Calendar.current
        let expiringSoonCount = snapshots.filter { snap in
            let days = now.calendarDays(until: snap.warrantyEndDate, calendar: calendar)
            return days >= 0 && days <= AppConfiguration.defaultExpiringSoonThresholdDays
        }.count
        try? await center.setBadgeCount(expiringSoonCount)
    }

    // MARK: - Request-Erstellung

    private func buildRequests(for snapshot: WarrantyReminderSnapshot, now: Date) -> [UNNotificationRequest] {
        buildTimedRequests(for: snapshot, now: now).map(\.request)
    }

    private func buildTimedRequests(
        for snapshot: WarrantyReminderSnapshot,
        now: Date
    ) -> [(fireDate: Date, request: UNNotificationRequest)] {
        let calendar = Calendar.current
        var results: [(Date, UNNotificationRequest)] = []
        let displayTitle = snapshot.productName.isEmpty
            ? String(localized: "Gespeichertes Produkt")
            : snapshot.productName

        // 1. Garantie-Erinnerungen
        if snapshot.remindersEnabled {
            for offsetDays in snapshot.reminderOffsetsDays {
                let triggerDate = snapshot.warrantyEndDate
                    .addingDays(-offsetDays, calendar: calendar)
                    .atTime(
                        hour: AppConfiguration.defaultReminderHour,
                        minute: AppConfiguration.defaultReminderMinute,
                        calendar: calendar
                    )

                guard triggerDate > now else { continue }

                let content = UNMutableNotificationContent()
                content.title = String(localized: "Garantie-Erinnerung: \(displayTitle)")
                content.body = warrantyBodyText(
                    productName: displayTitle,
                    merchantName: snapshot.merchantName,
                    offsetDays: offsetDays
                )
                content.sound = .default
                content.relevanceScore = offsetDays <= 7 ? 1.0 : 0.75
                content.userInfo = ["warrantyItemID": snapshot.itemID.uuidString]

                let components = calendar.dateComponents(
                    [.year, .month, .day, .hour, .minute],
                    from: triggerDate
                )
                let trigger = UNCalendarNotificationTrigger(dateMatching: components, repeats: false)
                let identifier = "\(Self.warrantyPrefix)\(snapshot.itemID.uuidString).d\(offsetDays)"

                results.append((triggerDate, UNNotificationRequest(identifier: identifier, content: content, trigger: trigger)))
            }
        }

        // 2. Optionale Rückgabefrist-Erinnerung (2 Tage & 1 Tag vorher)
        if snapshot.returnReminderEnabled, let returnDeadline = snapshot.returnDeadline {
            for offsetDays in [2, 1] {
                let triggerDate = returnDeadline
                    .addingDays(-offsetDays, calendar: calendar)
                    .atTime(
                        hour: AppConfiguration.defaultReminderHour,
                        minute: AppConfiguration.defaultReminderMinute,
                        calendar: calendar
                    )

                guard triggerDate > now else { continue }

                let content = UNMutableNotificationContent()
                content.title = String(localized: "Rückgabefrist: \(displayTitle)")
                content.body = offsetDays == 1
                    ? String(localized: "Die Rückgabefrist für \(displayTitle) endet morgen.")
                    : String(localized: "Die Rückgabefrist für \(displayTitle) endet in \(offsetDays) Tagen.")
                content.sound = .default
                content.relevanceScore = offsetDays <= 7 ? 1.0 : 0.75
                content.userInfo = ["warrantyItemID": snapshot.itemID.uuidString]

                let components = calendar.dateComponents(
                    [.year, .month, .day, .hour, .minute],
                    from: triggerDate
                )
                let trigger = UNCalendarNotificationTrigger(dateMatching: components, repeats: false)
                let identifier = "\(Self.returnPrefix)\(snapshot.itemID.uuidString).d\(offsetDays)"

                results.append((triggerDate, UNNotificationRequest(identifier: identifier, content: content, trigger: trigger)))
            }
        }

        return results
    }

    private func warrantyBodyText(productName: String, merchantName: String, offsetDays: Int) -> String {
        let merchantSuffix = merchantName.isEmpty ? "" : " (\(merchantName))"
        switch offsetDays {
        case 0:
            return String(localized: "Die Garantie für \(productName)\(merchantSuffix) läuft heute ab.")
        case 1:
            return String(localized: "Die Garantie für \(productName)\(merchantSuffix) läuft morgen ab.")
        default:
            return String(localized: "Die Garantie für \(productName)\(merchantSuffix) läuft in \(offsetDays) Tagen ab.")
        }
    }
}
