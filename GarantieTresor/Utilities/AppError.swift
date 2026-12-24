import Foundation

/// Zentrale, nutzerfreundliche Fehlertypen für Alerts und Statusmeldungen.
enum AppError: LocalizedError, Identifiable, Equatable {
    case storageFailed(String)
    case fileNotFound
    case invalidDocument
    case ocrFailed(String)
    case notificationPermissionDenied
    case notificationSchedulingFailed(String)
    case storeProductUnavailable
    case storePurchaseFailed(String)
    case storeVerificationFailed
    case exportFailed(String)

    var id: String { localizedDescription }

    var errorDescription: String? {
        switch self {
        case .storageFailed(let detail):
            return String(localized: "Datei konnte nicht gespeichert werden: \(detail)")
        case .fileNotFound:
            return String(localized: "Der gespeicherte Beleg wurde auf dem Gerät nicht gefunden.")
        case .invalidDocument:
            return String(localized: "Das ausgewählte Dokument konnte nicht gelesen werden.")
        case .ocrFailed(let detail):
            return String(localized: "Texterkennung fehlgeschlagen: \(detail)")
        case .notificationPermissionDenied:
            return String(localized: "Benachrichtigungen sind in den iOS-Einstellungen deaktiviert.")
        case .notificationSchedulingFailed(let detail):
            return String(localized: "Erinnerung konnte nicht geplant werden: \(detail)")
        case .storeProductUnavailable:
            return String(localized: "Das Pro-Upgrade ist derzeit nicht verfügbar. Bitte prüfe deine Internetverbindung und versuche es erneut.")
        case .storePurchaseFailed(let detail):
            return String(localized: "Der Kauf konnte nicht abgeschlossen werden: \(detail)")
        case .storeVerificationFailed:
            return String(localized: "Der Kaufbeleg konnte nicht verifiziert werden. Bitte versuche „Käufe wiederherstellen“.")
        case .exportFailed(let detail):
            return String(localized: "Export fehlgeschlagen: \(detail)")
        }
    }
}
