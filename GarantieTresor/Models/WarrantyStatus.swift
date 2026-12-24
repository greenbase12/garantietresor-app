import Foundation
import SwiftUI

/// Status einer Garantie basierend auf den verbleibenden Kalendertagen.
enum WarrantyStatus: String, CaseIterable, Identifiable, Sendable {
    case active
    case expiringSoon
    case expired

    var id: String { rawValue }

    var localizedTitle: String {
        switch self {
        case .active:       String(localized: "Aktiv")
        case .expiringSoon: String(localized: "Läuft bald ab")
        case .expired:      String(localized: "Abgelaufen")
        }
    }

    var symbolName: String {
        switch self {
        case .active:       "checkmark.shield.fill"
        case .expiringSoon: "exclamationmark.triangle.fill"
        case .expired:      "xmark.shield.fill"
        }
    }

    var color: Color {
        switch self {
        case .active:       .green
        case .expiringSoon: .orange
        case .expired:      .red
        }
    }
}
