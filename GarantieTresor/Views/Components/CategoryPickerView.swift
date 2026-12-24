import SwiftUI

/// Horizontale Filter-Leiste für Kategorien im Dashboard (Dynamic Type & VoiceOver-tauglich).
struct CategoryFilterBarView: View {
    @Binding var selectedCategory: WarrantyCategory?

    var body: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                FilterChip(
                    title: String(localized: "Alle"),
                    symbolName: "tray.full",
                    isSelected: selectedCategory == nil,
                    tint: .accentColor
                ) {
                    selectedCategory = nil
                }

                ForEach(WarrantyCategory.allCases) { category in
                    FilterChip(
                        title: category.localizedTitle,
                        symbolName: category.symbolName,
                        isSelected: selectedCategory == category,
                        tint: category.accentColor
                    ) {
                        selectedCategory = (selectedCategory == category) ? nil : category
                    }
                }
            }
            .padding(.horizontal)
            .padding(.vertical, 6)
        }
    }
}

private struct FilterChip: View {
    let title: String
    let symbolName: String
    let isSelected: Bool
    let tint: Color
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Label(title, systemImage: symbolName)
                .font(.subheadline.weight(.medium))
                .padding(.horizontal, 12)
                .padding(.vertical, 7)
                .foregroundStyle(isSelected ? .white : .primary)
                .background(
                    isSelected ? tint : Color(.secondarySystemGroupedBackground),
                    in: Capsule()
                )
                .overlay(
                    Capsule()
                        .strokeBorder(isSelected ? Color.clear : Color.primary.opacity(0.1), lineWidth: 1)
                )
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(isSelected ? [.isSelected] : [])
    }
}
