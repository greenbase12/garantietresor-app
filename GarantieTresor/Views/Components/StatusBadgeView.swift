import SwiftUI

/// Kompakter, farbcodierter Status-Indikator mit Symbol (nicht nur Farbe -> barrierefrei).
struct StatusBadgeView: View {
    let status: WarrantyStatus

    var body: some View {
        Label(status.localizedTitle, systemImage: status.symbolName)
            .font(.caption.weight(.semibold))
            .foregroundStyle(status.color)
            .padding(.horizontal, 8)
            .padding(.vertical, 4)
            .background(status.color.opacity(0.14), in: Capsule())
            .accessibilityLabel(String(localized: "Status: \(status.localizedTitle)"))
    }
}
