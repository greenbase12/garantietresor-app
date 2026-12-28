import CoreGraphics
import Foundation

/// Zentrale App-Konfiguration und Konstanten für GarantieMaster.
enum AppConfiguration {
    static let appName = "GarantieMaster"

    /// Privater Apple CloudKit-Container für automatische iCloud-Synchronisation
    static let cloudKitContainerIdentifier = "iCloud.ch.greenbase.garantietresor"

    // MARK: - Freemium & StoreKit 2
    /// Anzahl kostenloser Belege vor der Pro-Paywall
    static let freeItemLimit = 8

    /// Non-Consumable Einmalkauf-ID (muss exakt mit App Store Connect & .storekit übereinstimmen)
    static let proProductID = "ch.greenbase.garantietresor.pro"

    // MARK: - Standardwerte für neue Einträge
    static let defaultWarrantyMonths = 24
    static let defaultReminderOffsetsDays = [30, 7, 1]
    static let defaultExpiringSoonThresholdDays = 30
    static let defaultReminderHour = 9
    static let defaultReminderMinute = 0

    // MARK: - UserDefaults / AppStorage Keys
    enum DefaultsKey {
        static let defaultWarrantyMonths = "settings.defaultWarrantyMonths"
        static let defaultReminderOffsetsCSV = "settings.defaultReminderOffsetsCSV"
        static let iCloudSyncEnabled = "settings.iCloudSyncEnabled"
        static let appLockEnabled = "settings.appLockEnabled"
        static let hasCompletedOnboarding = "app.hasCompletedOnboarding"
    }

    // MARK: - Support & Rechtliches
    static let supportEmail = "info@greenbase.ch"
    static let privacyPolicyURL = URL(string: "https://greenbase12.github.io/garantietresor-app/datenschutz.html")!

    // MARK: - Dateispeicher & Bildkompression
    static let maxImageDimension: CGFloat = 1800
    static let jpegCompressionQuality: CGFloat = 0.72
    static let thumbnailMaxDimension: CGFloat = 320
    static let thumbnailCompressionQuality: CGFloat = 0.70
    /// Maximale Dateigröße für automatische CloudKit-ExternalStorage-Synchronisation (12 MB)
    static let maxCloudSyncAttachmentBytes: Int = 12 * 1024 * 1024

    /// Maximalanzahl geplanter lokaler Benachrichtigungen (iOS-Limit liegt bei 64)
    static let maxScheduledNotifications = 60
}
