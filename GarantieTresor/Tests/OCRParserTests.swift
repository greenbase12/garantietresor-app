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

    func testMultiDeviceSwissReceiptWithIndividualPricesAndWarranties() {
        let lines = [
            "Digitec Galaxus AG",
            "Pfingstweidstrasse 60b, 8005 Zürich",
            "Rechnungsdatum: 18.04.2026",
            "1x LG OLED55C4 TV 1'149.00",
            "Garantie: 24 Monate Bring-In",
            "1x Sonos Beam Gen 2 Soundbar 399.00",
            "3 Jahre Herstellergarantie",
            "S/N: SONOS-884210",
            "1x Philips Hue Lightstrip 69.90",
            "MwSt 8.1% 121.25 CHF",
            "Gesamtbetrag 1'617.90 CHF"
        ]

        let calendar = Calendar(identifier: .gregorian)
        let refDate = calendar.date(from: DateComponents(year: 2026, month: 6, day: 1))!
        let result = ReceiptTextParser.parse(lines: lines, referenceDate: refDate)

        XCTAssertEqual(result.suggestedMerchant, "Digitec")
        XCTAssertEqual(result.suggestedCurrencyCode, "CHF")
        XCTAssertTrue(result.hasMultipleItems)
        XCTAssertEqual(result.detectedLineItems.count, 3)

        XCTAssertEqual(result.detectedLineItems[0].productName, "LG OLED55C4 TV")
        XCTAssertEqual(result.detectedLineItems[0].price, Decimal(string: "1149.00"))
        XCTAssertEqual(result.detectedLineItems[0].warrantyMonths, 24)
        XCTAssertEqual(result.detectedLineItems[0].suggestedCategory, .electronics)

        XCTAssertEqual(result.detectedLineItems[1].productName, "Sonos Beam Gen 2 Soundbar")
        XCTAssertEqual(result.detectedLineItems[1].price, Decimal(string: "399.00"))
        XCTAssertEqual(result.detectedLineItems[1].warrantyMonths, 36)
        XCTAssertEqual(result.detectedLineItems[1].serialNumber, "SONOS-884210")

        XCTAssertEqual(result.detectedLineItems[2].productName, "Philips Hue Lightstrip")
        XCTAssertEqual(result.detectedLineItems[2].price, Decimal(string: "69.90"))
    }

    func testTwoLineReceiptItemFormat() {
        let lines = [
            "Interdiscount",
            "Datum: 10.05.2026",
            "Dyson V15 Detect Staubsauger",
            "CHF 599.00",
            "2 Jahre Garantie",
            "Jura E8 Kaffeevollautomat",
            "CHF 1'099.00",
            "25 Monate Garantie",
            "Total CHF 1'698.00"
        ]

        let calendar = Calendar(identifier: .gregorian)
        let refDate = calendar.date(from: DateComponents(year: 2026, month: 6, day: 1))!
        let result = ReceiptTextParser.parse(lines: lines, referenceDate: refDate)

        XCTAssertEqual(result.suggestedMerchant, "Interdiscount")
        XCTAssertEqual(result.detectedLineItems.count, 2)
        XCTAssertEqual(result.detectedLineItems[0].productName, "Dyson V15 Detect Staubsauger")
        XCTAssertEqual(result.detectedLineItems[0].price, Decimal(string: "599.00"))
        XCTAssertEqual(result.detectedLineItems[0].warrantyMonths, 24)
        XCTAssertEqual(result.detectedLineItems[0].suggestedCategory, .household)

        XCTAssertEqual(result.detectedLineItems[1].productName, "Jura E8 Kaffeevollautomat")
        XCTAssertEqual(result.detectedLineItems[1].price, Decimal(string: "1099.00"))
        XCTAssertEqual(result.detectedLineItems[1].warrantyMonths, 25)
    }

    func testSwissDashPricesFustAndInterleavedThreeLineReceipt() {
        let lines = [
            "Dipl. Ing. Fust AG",
            "8001 Zürich",
            "Datum 12.05.2026",
            "Intel NUC 13 Pro Mini PC",
            "Art.Nr. 10492817",
            "Garantie 36 Monate",
            "CHF 699.-",
            "Bosch Kaffeemühle TSM6A013B",
            "1 Stk",
            "29.-",
            "Rabatt -10.00",
            "Total CHF 718.-",
            "TWINT BEZAHLT"
        ]

        let calendar = Calendar(identifier: .gregorian)
        let refDate = calendar.date(from: DateComponents(year: 2026, month: 6, day: 1))!
        let result = ReceiptTextParser.parse(lines: lines, referenceDate: refDate)

        XCTAssertEqual(result.suggestedMerchant, "Fust")
        XCTAssertEqual(result.suggestedCurrencyCode, "CHF")
        XCTAssertEqual(result.detectedLineItems.count, 2)

        XCTAssertEqual(result.detectedLineItems[0].productName, "Intel NUC 13 Pro Mini PC")
        XCTAssertEqual(result.detectedLineItems[0].price, Decimal(string: "699.00"))
        XCTAssertEqual(result.detectedLineItems[0].warrantyMonths, 36)

        XCTAssertEqual(result.detectedLineItems[1].productName, "Bosch Kaffeemühle TSM6A013B")
        XCTAssertEqual(result.detectedLineItems[1].price, Decimal(string: "29.00"))
    }

    func testRealFustReceiptMultiDeviceWithGarMtColumnAndVRB() {
        let lines = [
            "Fust 990001030360605260051990",
            "5075 Schänis (1/3036) 06.05.2026 11:22",
            "109@fust.ch / 055 619 30 60",
            "Gar.Mt.",
            "10645399 Novamatic CL 1220 24 499.95 1",
            "Vorbez. Recyclingbeitrag (vRB) 28.11",
            "10800780 Fust Hot Air Stop 12 19.95 1",
            "Total, inki MWST CHF 519.90",
            "VISA XXXXXX******3615 CHF -519.90",
            "RETOUR CHF 0.00",
            "MWST-Nummer: CHE-116.311.185",
            "GR MWST% TOTAL MWST",
            "1 8.10 519.90 38.96",
            "Supercard-Nr: 2501x0xxxx7251",
            "ALTER PUNKTESTAND Saldo 702",
            "Superpunkte sammeln 491.79 491",
            "SUPERPUNKTE AUS EINKAUF 491",
            "NEUER PUNKTESTAND Total 1193",
            "Besten Dank.",
            "Bitte Kassabon aufbewahren. Gilt bei Geräten",
            "als Garantieschein.",
            "(Mit Nachbesserungsrecht, Rückgaberecht"
        ]

        let calendar = Calendar(identifier: .gregorian)
        let refDate = calendar.date(from: DateComponents(year: 2026, month: 6, day: 1))!
        let result = ReceiptTextParser.parse(lines: lines, referenceDate: refDate)

        XCTAssertEqual(result.suggestedMerchant, "Fust")
        XCTAssertEqual(result.suggestedCurrencyCode, "CHF")
        XCTAssertTrue(result.hasMultipleItems)
        XCTAssertEqual(result.detectedLineItems.count, 2)

        let expectedDate = calendar.date(from: DateComponents(year: 2026, month: 5, day: 6))!
        XCTAssertEqual(
            calendar.startOfDay(for: result.suggestedPurchaseDate ?? .distantPast),
            calendar.startOfDay(for: expectedDate)
        )

        XCTAssertEqual(result.detectedLineItems[0].productName, "Novamatic CL 1220")
        XCTAssertEqual(result.detectedLineItems[0].price, Decimal(string: "499.95"))
        XCTAssertEqual(result.detectedLineItems[0].warrantyMonths, 24)
        XCTAssertEqual(result.detectedLineItems[0].suggestedCategory, .household)

        XCTAssertEqual(result.detectedLineItems[1].productName, "Fust Hot Air Stop")
        XCTAssertEqual(result.detectedLineItems[1].price, Decimal(string: "19.95"))
        XCTAssertEqual(result.detectedLineItems[1].warrantyMonths, 12)
        XCTAssertEqual(result.detectedLineItems[1].suggestedCategory, .household)
    }
}
