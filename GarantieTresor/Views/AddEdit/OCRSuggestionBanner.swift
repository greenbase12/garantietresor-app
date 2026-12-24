import SwiftUI

/// Zeigt erkannte Offline-OCR-Vorschläge an – unterstützt sowohl Einzelbelege als auch
/// Sammelbelege mit mehreren Geräten, individuellen Einzelpreisen und erkannter Garantiedauer.
struct OCRSuggestionBanner: View {
    let result: OCRResult
    let detectedItems: [DetectedReceiptLineItem]
    let fallbackCurrencyCode: String
    let isEditingSingleItem: Bool
    let onApplySingle: () -> Void
    let onToggleItem: (UUID) -> Void
    let onUpdateItemWarranty: (UUID, Int) -> Void
    let onPickSingleItem: (DetectedReceiptLineItem) -> Void
    let onCreateAllSelected: () -> Void
    let onDismiss: () -> Void

    private let warrantyQuickChoices = [6, 12, 24, 36, 48, 60]

    private var currencyCode: String {
        result.suggestedCurrencyCode ?? fallbackCurrencyCode
    }

    private var selectedCount: Int {
        detectedItems.filter(\.isSelected).count
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Label(
                    detectedItems.count > 1
                        ? String(localized: "\(detectedItems.count) Geräte auf Beleg erkannt")
                        : String(localized: "Aus Beleg erkannt"),
                    systemImage: "sparkles"
                )
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(.tint)

                Spacer()

                Button {
                    onDismiss()
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .foregroundStyle(.secondary)
                }
                .buttonStyle(.plain)
                .accessibilityLabel(String(localized: "Vorschläge ausblenden"))
            }

            if detectedItems.count > 1 {
                multiItemContent
            } else {
                singleItemContent
            }
        }
        .padding(.vertical, 4)
    }

    // MARK: - Einzelbeleg

    private var singleItemContent: some View {
        VStack(alignment: .leading, spacing: 8) {
            VStack(alignment: .leading, spacing: 4) {
                if let merchant = result.suggestedMerchant {
                    suggestionRow(label: String(localized: "Händler"), value: merchant)
                }
                if let product = result.suggestedProductName {
                    suggestionRow(label: String(localized: "Produkt"), value: product)
                }
                if let date = result.suggestedPurchaseDate {
                    suggestionRow(
                        label: String(localized: "Kaufdatum"),
                        value: date.formatted(date: .abbreviated, time: .omitted)
                    )
                }
                if let price = result.suggestedPrice,
                   let formatted = CurrencyFormatter.string(from: price, currencyCode: currencyCode) {
                    suggestionRow(label: String(localized: "Betrag"), value: formatted)
                }
                if let warrantyMonths = result.suggestedWarrantyMonths {
                    suggestionRow(label: String(localized: "Garantie"), value: formattedWarranty(warrantyMonths))
                }
                if let serial = result.suggestedSerialNumber {
                    suggestionRow(label: String(localized: "Seriennummer"), value: serial)
                }
            }
            .font(.caption)

            Button {
                onApplySingle()
            } label: {
                Text(String(localized: "Vorschläge übernehmen"))
                    .font(.subheadline.weight(.semibold))
                    .frame(maxWidth: .infinity)
            }
            .buttonStyle(.borderedProminent)
            .controlSize(.small)
        }
    }

    // MARK: - Sammelbeleg mit mehreren Geräten

    private var multiItemContent: some View {
        VStack(alignment: .leading, spacing: 10) {
            if let merchant = result.suggestedMerchant {
                HStack(spacing: 6) {
                    Text(merchant)
                        .font(.caption.weight(.semibold))
                    if let date = result.suggestedPurchaseDate {
                        Text("· \(date.formatted(date: .abbreviated, time: .omitted))")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
            }

            Text(String(localized: "Wähle aus, welche Geräte jeweils mit eigenem Einzelpreis und eigener Garantie angelegt werden sollen:"))
                .font(.caption)
                .foregroundStyle(.secondary)

            VStack(spacing: 8) {
                ForEach(detectedItems) { item in
                    HStack(alignment: .center, spacing: 10) {
                        if !isEditingSingleItem {
                            Button {
                                onToggleItem(item.id)
                            } label: {
                                Image(systemName: item.isSelected ? "checkmark.circle.fill" : "circle")
                                    .font(.title3)
                                    .foregroundStyle(item.isSelected ? Color.accentColor : Color.secondary)
                            }
                            .buttonStyle(.plain)
                            .accessibilityLabel(
                                item.isSelected
                                    ? String(localized: "Gerät abwählen")
                                    : String(localized: "Gerät auswählen")
                            )
                        }

                        VStack(alignment: .leading, spacing: 3) {
                            Text(item.productName)
                                .font(.subheadline.weight(.medium))
                                .foregroundStyle(.primary)
                                .lineLimit(2)

                            HStack(spacing: 8) {
                                if let price = item.price,
                                   let formatted = CurrencyFormatter.string(from: price, currencyCode: currencyCode) {
                                    Text(formatted)
                                        .font(.caption.weight(.semibold))
                                        .foregroundStyle(.primary)
                                }

                                if let months = item.warrantyMonths ?? result.suggestedWarrantyMonths {
                                    Menu {
                                        ForEach(warrantyQuickChoices, id: \.self) { optionMonths in
                                            Button {
                                                onUpdateItemWarranty(item.id, optionMonths)
                                            } label: {
                                                Text(formattedWarranty(optionMonths))
                                            }
                                        }
                                    } label: {
                                        HStack(spacing: 3) {
                                            Text(formattedWarranty(months))
                                            Image(systemName: "chevron.up.chevron.down")
                                                .font(.system(size: 8, weight: .bold))
                                        }
                                        .font(.caption2.weight(.semibold))
                                        .padding(.horizontal, 6)
                                        .padding(.vertical, 2)
                                        .background(Color.green.opacity(0.16), in: Capsule())
                                        .foregroundStyle(.green)
                                    }
                                    .buttonStyle(.plain)
                                } else {
                                    Menu {
                                        ForEach(warrantyQuickChoices, id: \.self) { optionMonths in
                                            Button {
                                                onUpdateItemWarranty(item.id, optionMonths)
                                            } label: {
                                                Text(formattedWarranty(optionMonths))
                                            }
                                        }
                                    } label: {
                                        Text(String(localized: "Garantie wählen"))
                                            .font(.caption2.weight(.medium))
                                            .padding(.horizontal, 6)
                                            .padding(.vertical, 2)
                                            .background(Color.secondary.opacity(0.15), in: Capsule())
                                            .foregroundStyle(.secondary)
                                    }
                                    .buttonStyle(.plain)
                                }

                                Label(item.suggestedCategory.localizedTitle, systemImage: item.suggestedCategory.symbolName)
                                    .font(.caption2)
                                    .foregroundStyle(.secondary)
                                    .lineLimit(1)
                            }
                        }

                        Spacer(minLength: 4)

                        Button {
                            onPickSingleItem(item)
                        } label: {
                            Text(String(localized: "Einzeln"))
                                .font(.caption.weight(.medium))
                        }
                        .buttonStyle(.bordered)
                        .controlSize(.mini)
                    }
                    .padding(8)
                    .background(Color(.tertiarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                }
            }

            if !isEditingSingleItem {
                Button {
                    onCreateAllSelected()
                } label: {
                    Text(
                        selectedCount == 1
                            ? String(localized: "1 ausgewähltes Gerät direkt anlegen")
                            : String(localized: "Alle \(selectedCount) ausgewählten Geräte anlegen")
                    )
                    .font(.subheadline.weight(.semibold))
                    .frame(maxWidth: .infinity)
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.regular)
                .disabled(selectedCount == 0)
            }
        }
    }

    private func formattedWarranty(_ months: Int) -> String {
        if months % 12 == 0, months >= 12 {
            let years = months / 12
            return years == 1
                ? String(localized: "1 Jahr Garantie")
                : String(localized: "\(years) Jahre Garantie")
        }
        return String(localized: "\(months) Monate")
    }

    private func suggestionRow(label: String, value: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 6) {
            Text("\(label):")
                .foregroundStyle(.secondary)
            Text(value)
                .foregroundStyle(.primary)
                .fontWeight(.medium)
        }
    }
}
