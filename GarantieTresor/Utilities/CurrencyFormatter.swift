import Foundation

/// Formatierung von Kaufpreisen nach Währungscode und aktuellem Locale.
enum CurrencyFormatter {
    static func string(from amount: Decimal?, currencyCode: String) -> String? {
        guard let amount else { return nil }
        return amount.formatted(.currency(code: currencyCode))
    }

    /// Parst Nutzereingaben im deutschen (`1.299,99` / `49,95`) oder internationalen (`49.95`) Format.
    static func parseDecimal(from input: String) -> Decimal? {
        let trimmed = input
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .replacingOccurrences(of: "€", with: "")
            .replacingOccurrences(of: "EUR", with: "")
            .replacingOccurrences(of: "CHF", with: "")
            .replacingOccurrences(of: "Fr.", with: "")
            .replacingOccurrences(of: "$", with: "")
            .replacingOccurrences(of: "'", with: "")
            .replacingOccurrences(of: "\u{2019}", with: "")
            .replacingOccurrences(of: " ", with: "")

        guard !trimmed.isEmpty else { return nil }

        // Wenn Komma und Punkt vorkommen, entscheidet das letzte Trennzeichen über Dezimal vs. Tausender.
        let normalized: String
        if let lastComma = trimmed.lastIndex(of: ","), let lastDot = trimmed.lastIndex(of: ".") {
            if lastComma > lastDot {
                // 1.299,99 -> 1299.99
                normalized = trimmed
                    .replacingOccurrences(of: ".", with: "")
                    .replacingOccurrences(of: ",", with: ".")
            } else {
                // 1,299.99 -> 1299.99
                normalized = trimmed.replacingOccurrences(of: ",", with: "")
            }
        } else if trimmed.contains(",") {
            normalized = trimmed.replacingOccurrences(of: ",", with: ".")
        } else {
            normalized = trimmed
        }

        return Decimal(string: normalized, locale: Locale(identifier: "en_US_POSIX"))
    }
}
