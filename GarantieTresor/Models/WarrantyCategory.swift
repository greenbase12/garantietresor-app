import Foundation
import SwiftUI

/// Produktkategorien für Filterung, Sortierung und visuelle Einordnung.
enum WarrantyCategory: String, CaseIterable, Identifiable, Codable, Sendable {
    case electronics
    case household
    case furniture
    case fashion
    case sports
    case automotive
    case tools
    case other

    var id: String { rawValue }

    var localizedTitle: String {
        switch self {
        case .electronics: String(localized: "Elektronik")
        case .household:   String(localized: "Haushalt")
        case .furniture:   String(localized: "Möbel")
        case .fashion:     String(localized: "Mode")
        case .sports:      String(localized: "Sport & Freizeit")
        case .automotive:  String(localized: "Auto & Fahrrad")
        case .tools:       String(localized: "Werkzeug")
        case .other:       String(localized: "Sonstiges")
        }
    }

    var symbolName: String {
        switch self {
        case .electronics: "desktopcomputer"
        case .household:   "washer"
        case .furniture:   "sofa"
        case .fashion:     "tshirt"
        case .sports:      "figure.run"
        case .automotive:  "car"
        case .tools:       "wrench.and.screwdriver"
        case .other:       "shippingbox"
        }
    }

    var accentColor: Color {
        switch self {
        case .electronics: .blue
        case .household:   .teal
        case .furniture:   .brown
        case .fashion:     .pink
        case .sports:      .orange
        case .automotive:  .indigo
        case .tools:       .gray
        case .other:       .purple
        }
    }
}
