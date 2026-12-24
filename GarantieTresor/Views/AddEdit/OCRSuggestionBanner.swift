import SwiftUI

/// Zeigt erkannte Offline-OCR-Vorschläge (Händler, Kaufdatum, Preis, Seriennummer)
/// und erlaubt die Übernahme per Fingertipp.
struct OCRSuggestionBanner: View {
    let result: OCRResult
    let onApply: () -> Void
    let onDismiss: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Label(String(localized: "Aus Beleg erkannt"), systemImage: "sparkles")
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

            VStack(alignment: .leading, spacing: 4) {
                if let merchant = result.suggestedMerchant {
                    suggestionRow(label: String(localized: "Händler"), value: merchant)
                }
                if let date = result.suggestedPurchaseDate {
                    suggestionRow(
                        label: String(localized: "Kaufdatum"),
                        value: date.formatted(date: .abbreviated, time: .omitted)
                    )
                }
                if let price = result.suggestedPrice {
                    let code = result.suggestedCurrencyCode ?? (Locale.current.currency?.identifier ?? "EUR")
                    if let formatted = CurrencyFormatter.string(from: price, currencyCode: code) {
                        suggestionRow(label: String(localized: "Betrag"), value: formatted)
                    }
                }
                if let serial = result.suggestedSerialNumber {
                    suggestionRow(label: String(localized: "Seriennummer"), value: serial)
                }
                if let product = result.suggestedProductName {
                    suggestionRow(label: String(localized: "Produkt"), value: product)
                }
            }
            .font(.caption)

            Button {
                onApply()
            } label: {
                Text(String(localized: "Vorschläge übernehmen"))
                    .font(.subheadline.weight(.semibold))
                    .frame(maxWidth: .infinity)
            }
            .buttonStyle(.borderedProminent)
            .controlSize(.small)
        }
        .padding(.vertical, 4)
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
