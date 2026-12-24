import Foundation
import Observation
import SwiftData
import UIKit
import UserNotifications

/// Verwaltet Einstellungen, Defaults, Speicherplatz, Backup-Export, Restore & Support.
@MainActor
@Observable
final class SettingsViewModel {
    var defaultWarrantyMonths: Int {
        didSet {
            UserDefaults.standard.set(defaultWarrantyMonths, forKey: AppConfiguration.DefaultsKey.defaultWarrantyMonths)
        }
    }

    var defaultReminderOffsets: Set<Int> {
        didSet {
            let csv = WarrantyItem.encodeReminderOffsets(Array(defaultReminderOffsets))
            UserDefaults.standard.set(csv, forKey: AppConfiguration.DefaultsKey.defaultReminderOffsetsCSV)
        }
    }

    var iCloudSyncEnabled: Bool {
        didSet {
            UserDefaults.standard.set(iCloudSyncEnabled, forKey: AppConfiguration.DefaultsKey.iCloudSyncEnabled)
        }
    }

    var notificationStatus: UNAuthorizationStatus = .notDetermined
    var formattedStorageUsage: String = "–"

    var isShowingPaywall: Bool = false
    var isShowingPrivacySheet: Bool = false
    var exportedBackupURL: URL? = nil
    var isShowingBackupShareSheet: Bool = false

    var alertTitle: String = ""
    var alertMessage: String = ""
    var isShowingAlert: Bool = false

    var appVersionDisplay: String {
        let version = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "1.0"
        let build = Bundle.main.infoDictionary?["CFBundleVersion"] as? String ?? "1"
        return "\(version) (\(build))"
    }

    init() {
        let storedMonths = UserDefaults.standard.integer(forKey: AppConfiguration.DefaultsKey.defaultWarrantyMonths)
        self.defaultWarrantyMonths = storedMonths > 0 ? storedMonths : AppConfiguration.defaultWarrantyMonths

        let storedCSV = UserDefaults.standard.string(forKey: AppConfiguration.DefaultsKey.defaultReminderOffsetsCSV)
            ?? WarrantyItem.encodeReminderOffsets(AppConfiguration.defaultReminderOffsetsDays)
        let parsed = WarrantyItem.decodeReminderOffsets(storedCSV)
        self.defaultReminderOffsets = Set(parsed.isEmpty ? AppConfiguration.defaultReminderOffsetsDays : parsed)

        self.iCloudSyncEnabled = UserDefaults.standard.bool(forKey: AppConfiguration.DefaultsKey.iCloudSyncEnabled)
    }

    func refreshStatus(services: AppServices) async {
        notificationStatus = await services.notifications.authorizationStatus()
        let bytes = services.fileStorage.totalStorageUsedBytes()
        formattedStorageUsage = ByteCountFormatter.string(fromByteCount: bytes, countStyle: .file)
    }

    func toggleDefaultReminderOffset(_ days: Int) {
        if defaultReminderOffsets.contains(days) {
            if defaultReminderOffsets.count > 1 {
                defaultReminderOffsets.remove(days)
            }
        } else {
            defaultReminderOffsets.insert(days)
        }
    }

    func setICloudSync(_ enabled: Bool, storeKit: StoreKitService) {
        if enabled && !storeKit.isProUnlocked {
            iCloudSyncEnabled = false
            isShowingPaywall = true
            return
        }

        iCloudSyncEnabled = enabled
        presentInfoAlert(
            title: String(localized: "iCloud-Synchronisation"),
            message: enabled
                ? String(localized: "iCloud-Sync wurde aktiviert. Starte GarantieTresor einmal neu, damit die Synchronisation über dein privates iCloud-Konto beginnt.")
                : String(localized: "iCloud-Sync wurde deaktiviert. Nach einem Neustart bleiben alle Daten ausschließlich lokal auf diesem Gerät.")
        )
    }

    func exportBackup(items: [WarrantyItem], services: AppServices) {
        do {
            let url = try services.export.createBackupJSON(for: items)
            exportedBackupURL = url
            isShowingBackupShareSheet = true
        } catch let error as AppError {
            presentInfoAlert(
                title: String(localized: "Export fehlgeschlagen"),
                message: error.localizedDescription
            )
        } catch {
            presentInfoAlert(
                title: String(localized: "Export fehlgeschlagen"),
                message: error.localizedDescription
            )
        }
    }

    func restorePurchases(storeKit: StoreKitService) async {
        let result = await storeKit.restorePurchases()
        switch result {
        case .restored:
            presentInfoAlert(
                title: String(localized: "Wiederhergestellt"),
                message: String(localized: "GarantieTresor Pro wurde erfolgreich wiederhergestellt.")
            )
        case .nothingToRestore:
            presentInfoAlert(
                title: String(localized: "Kein Kauf gefunden"),
                message: String(localized: "Für diese Apple-ID wurde kein früherer Pro-Kauf gefunden.")
            )
        case .failed(let error):
            presentInfoAlert(
                title: String(localized: "Fehler"),
                message: error.localizedDescription
            )
        }
    }

    func requestNotificationPermissionOrOpenSettings(
        items: [WarrantyItem],
        services: AppServices
    ) async {
        let status = await services.notifications.authorizationStatus()
        if status == .notDetermined {
            let granted = (try? await services.notifications.requestAuthorization()) ?? false
            notificationStatus = await services.notifications.authorizationStatus()
            if granted {
                let snapshots = items.map(WarrantyReminderSnapshot.init)
                await services.notifications.rescheduleAllNotifications(for: snapshots)
            }
        } else if let url = URL(string: UIApplication.openSettingsURLString) {
            await UIApplication.shared.open(url)
        }
    }

    func openSupportEmail() {
        let subject = "Feedback zu \(AppConfiguration.appName) v\(appVersionDisplay)"
        let encodedSubject = subject.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? ""
        if let url = URL(string: "mailto:\(AppConfiguration.supportEmail)?subject=\(encodedSubject)"),
           UIApplication.shared.canOpenURL(url) {
            UIApplication.shared.open(url)
        } else {
            UIPasteboard.general.string = AppConfiguration.supportEmail
            presentInfoAlert(
                title: String(localized: "Support-E-Mail kopiert"),
                message: String(localized: "Auf diesem Gerät ist keine Mail-App eingerichtet. Die Adresse \(AppConfiguration.supportEmail) wurde in die Zwischenablage kopiert.")
            )
        }
    }

    private func presentInfoAlert(title: String, message: String) {
        alertTitle = title
        alertMessage = message
        isShowingAlert = true
    }
}
