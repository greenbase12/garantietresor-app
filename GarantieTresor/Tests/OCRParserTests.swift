import XCTest
@testable import GarantieTresor

final class OCRParserTests: XCTestCase {
    func testGermanElectronicsReceiptParsing() {
        let lines = [
            "MediaMarkt TV-HiFi-Elektro GmbH",
            "Musterstraße 12, 80331 München",
            "Rechnungsdatum: 14.03.2026",
            "Artikel: Sony WH-1000XM5 Kopfhörer",
            "S/N: SN98451234AB",
            "Netto 251,26 EUR",
            "MwSt 19% 47,74 EUR",
            "GESAMTBETRAG 299,00 €"
        ]

        let calendar = Calendar(identifier: .gregorian)
        let refDate = calendar.date(from: DateComponents(year: 2026, month: 6, day: 1))!
        let result = ReceiptTextParser.parse(lines: lines, referenceDate: refDate)

        XCTAssertEqual(result.suggestedMerchant, "MediaMarkt")
        XCTAssertEqual(result.suggestedPrice, Decimal(string: "299.00"))
        XCTAssertEqual(result.suggestedCurrencyCode, "EUR")
        XCTAssertEqual(result.suggestedSerialNumber, "SN98451234AB")
        XCTAssertEqual(result.suggestedProductName, "Sony WH-1000XM5 Kopfhörer")

        let expectedDate = calendar.date(from: DateComponents(year: 2026, month: 3, day: 14))!
        XCTAssertEqual(
            calendar.startOfDay(for: result.suggestedPurchaseDate ?? .distantPast),
            calendar.startOfDay(for: expectedDate)
        )
    }

    func testIgnoresChangeAndVatForTotal() {
        let lines = [
            "OBI Bau- und Heimwerkermarkt",
            "Datum 02.11.2025",
            "Akkuschrauber 129,99",
            "Summe 129,99 EUR",
            "Rückgeld 20,01 EUR"
        ]

        let calendar = Calendar(identifier: .gregorian)
        let refDate = calendar.date(from: DateComponents(year: 2026, month: 1, day: 1))!
        let result = ReceiptTextParser.parse(lines: lines, referenceDate: refDate)

        XCTAssertEqual(result.suggestedMerchant, "OBI")
        XCTAssertEqual(result.suggestedPrice, Decimal(string: "129.99"))
    }

    func testApplePayFooterDoesNotOverrideMerchantAndSingleDigitDateParses() {
        let lines = [
            "REWE Markt GmbH",
            "Datum: 4.3.2026",
            "Kaffeemaschine 89,90 EUR",
            "SUMME 89,90 EUR",
            "APPLE PAY KONTAKTLOS"
        ]

        let calendar = Calendar(identifier: .gregorian)
        let refDate = calendar.date(from: DateComponents(year: 2026, month: 6, day: 1))!
        let result = ReceiptTextParser.parse(lines: lines, referenceDate: refDate)

        XCTAssertEqual(result.suggestedMerchant, "REWE")
        XCTAssertEqual(result.suggestedPrice, Decimal(string: "89.90"))

        let expectedDate = calendar.date(from: DateComponents(year: 2026, month: 3, day: 4))!
        XCTAssertEqual(
            calendar.startOfDay(for: result.suggestedPurchaseDate ?? .distantPast),
            calendar.startOfDay(for: expectedDate)
        )
    }
}
