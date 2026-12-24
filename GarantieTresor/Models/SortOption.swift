import Foundation

/// Sortieroptionen für die Produktübersicht.
enum SortOption: String, CaseIterable, Identifiable, Sendable {
    case expiringSoon
    case purchaseDateNewest
    case purchaseDateOldest
    case nameAscending
    case category

    var id: String { rawValue }

    var localizedTitle: String {
        switch self {
        case .expiringSoon:       String(localized: "Läuft bald ab")
        case .purchaseDateNewest: String(localized: "Kaufdatum (neueste)")
        case .purchaseDateOldest: String(localized: "Kaufdatum (älteste)")
        case .nameAscending:      String(localized: "Name (A–Z)")
        case .category:           String(localized: "Kategorie")
        }
    }

    var symbolName: String {
        switch self {
        case .expiringSoon:       "clock.badge.exclamationmark"
        case .purchaseDateNewest: "calendar.badge.clock"
        case .purchaseDateOldest: "calendar"
        case .nameAscending:      "textformat.abc"
        case .category:           "square.grid.2x2"
        }
    }
}
