import Foundation
import ImageIO
import PDFKit
import UIKit
import Vision

/// Ein einzelnes erkanntes Gerät/Produkt auf einem Kassenbon oder einer Sammelrechnung.
struct DetectedReceiptLineItem: Identifiable, Sendable, Equatable {
    let id: UUID
    var productName: String
    var price: Decimal?
    var warrantyMonths: Int?
    var serialNumber: String?
    var suggestedCategory: WarrantyCategory
    var isSelected: Bool

    init(
        id: UUID = UUID(),
        productName: String,
        price: Decimal? = nil,
        warrantyMonths: Int? = nil,
        serialNumber: String? = nil,
        suggestedCategory: WarrantyCategory = .other,
        isSelected: Bool = true
    ) {
        self.id = id
        self.productName = productName
        self.price = price
        self.warrantyMonths = warrantyMonths
        self.serialNumber = serialNumber
        self.suggestedCategory = suggestedCategory
        self.isSelected = isSelected
    }
}

/// Strukturierte Vorschläge aus der lokalen Offline-Texterkennung.
struct OCRResult: Sendable, Equatable {
    let rawText: String
    let suggestedMerchant: String?
    let suggestedPurchaseDate: Date?
    let suggestedPrice: Decimal?
    let suggestedCurrencyCode: String?
    let suggestedProductName: String?
    let suggestedSerialNumber: String?
    let suggestedWarrantyMonths: Int?
    let detectedLineItems: [DetectedReceiptLineItem]

    var hasAnySuggestion: Bool {
        suggestedMerchant != nil
            || suggestedPurchaseDate != nil
            || suggestedPrice != nil
            || suggestedProductName != nil
            || suggestedSerialNumber != nil
            || suggestedWarrantyMonths != nil
            || !detectedLineItems.isEmpty
    }

    var hasMultipleItems: Bool {
        detectedLineItems.count > 1
    }
}

/// Führt lokale Offline-Texterkennung via Vision (`VNRecognizeTextRequest`)
/// bzw. PDFKit-Textextraktion durch und schlägt Geräte, Einzelpreise, Garantie & Metadaten vor.
final class OCRService: Sendable {

    // MARK: - Bilder (Kamera-Scan / Fotos)

    func recognizeText(in image: UIImage) async throws -> OCRResult {
        try await recognizeText(inImages: [image])
    }

    func recognizeText(inImages images: [UIImage]) async throws -> OCRResult {
        guard !images.isEmpty else {
            throw AppError.invalidDocument
        }

        let pagesToAnalyze = Array(images.prefix(3))

        return try await Task.detached(priority: .userInitiated) {
            var allLines: [String] = []
            for image in pagesToAnalyze {
                let pageLines = try Self.performVisionOCR(on: image)
                allLines.append(contentsOf: pageLines)
            }
            return ReceiptTextParser.parse(lines: allLines)
        }.value
    }

    // MARK: - PDF-Rechnungen (digitaler Text mit Vision-Fallback für gescannte PDFs)

    func recognizeText(inPDFAt url: URL) async throws -> OCRResult {
        try await Task.detached(priority: .userInitiated) {
            let didStartAccessing = url.startAccessingSecurityScopedResource()
            defer {
                if didStartAccessing {
                    url.stopAccessingSecurityScopedResource()
                }
            }

            guard let document = PDFDocument(url: url), document.pageCount > 0 else {
                throw AppError.invalidDocument
            }

            let embeddedText = (document.string ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            if embeddedText.count >= 25 {
                let lines = embeddedText
                    .components(separatedBy: .newlines)
                    .map { $0.trimmingCharacters(in: .whitespaces) }
                    .filter { !$0.isEmpty }
                return ReceiptTextParser.parse(lines: lines)
            }

            var allLines: [String] = []
            let pageLimit = min(document.pageCount, 2)
            for index in 0..<pageLimit {
                guard let page = document.page(at: index),
                      let image = FileStorageService.renderPDFPage(page, maxDimension: 1800) else {
                    continue
                }
                let lines = try Self.performVisionOCR(on: image)
                allLines.append(contentsOf: lines)
            }

            return ReceiptTextParser.parse(lines: allLines)
        }.value
    }

    // MARK: - Vision Core (mit Zeilen-Gruppierung nach Y-Position für saubere Spalten-Zuordnung)

    private static func performVisionOCR(on image: UIImage) throws -> [String] {
        guard let cgImage = image.cgImage else {
            throw AppError.invalidDocument
        }

        let orientation = CGImagePropertyOrientation(image.imageOrientation)
        let request = VNRecognizeTextRequest()
        request.recognitionLevel = .accurate
        request.usesLanguageCorrection = true
        request.recognitionLanguages = ["de-DE", "de-CH", "en-US"]

        let handler = VNImageRequestHandler(cgImage: cgImage, orientation: orientation, options: [:])
        do {
            try handler.perform([request])
        } catch {
            throw AppError.ocrFailed(error.localizedDescription)
        }

        let observations = request.results ?? []
        return reconstructVisualLines(from: observations)
    }

    /// Fasst nebeneinanderliegende Textboxen (z. B. Produktname links + Preis rechts)
    /// anhand ihrer vertikalen Position auf dem Beleg zu einer gemeinsamen Zeile zusammen.
    private static func reconstructVisualLines(from observations: [VNRecognizedTextObservation]) -> [String] {
        struct Token {
            let text: String
            let minX: CGFloat
            let midY: CGFloat
            let height: CGFloat
        }

        let tokens: [Token] = observations.compactMap { obs in
            guard let text = obs.topCandidates(1).first?.string
                .trimmingCharacters(in: .whitespacesAndNewlines),
                  !text.isEmpty else {
                return nil
            }
            let box = obs.boundingBox
            return Token(text: text, minX: box.minX, midY: box.midY, height: box.height)
        }

        // Vision-Koordinaten: y=1 ist oben, y=0 ist unten -> absteigend nach midY sortieren
        let sortedByY = tokens.sorted { $0.midY > $1.midY }
        var rows: [[Token]] = []

        for token in sortedByY {
            if let lastIndex = rows.indices.last,
               let anchor = rows[lastIndex].first {
                let tolerance = max(anchor.height, token.height) * 0.65
                if abs(anchor.midY - token.midY) <= max(tolerance, 0.012) {
                    rows[lastIndex].append(token)
                    continue
                }
            }
            rows.append([token])
        }

        return rows.map { row in
            row.sorted { $0.minX < $1.minX }
                .map(\.text)
                .joined(separator: " ")
        }
    }
}

// MARK: - Reiner, Unit-testbarer Beleg-Parser (DACH / EN, Multi-Produkt & Garantie)

enum ReceiptTextParser {
    private static let knownMerchants: [String] = [
        "Digitec", "Galaxus", "Interdiscount", "Fust", "Microspot", "Brack", "Melectronics",
        "MediaMarkt", "Media Markt", "Saturn", "Amazon", "Apple Store", "Apple Retail",
        "Apple Distribution", "IKEA", "OBI", "Bauhaus", "Hornbach", "Jumbo", "Landi",
        "toom", "Hagebau", "Migros", "Coop", "Manor", "Ochsner Sport", "dm-drogerie markt",
        "Rossmann", "Müller", "ALDI", "Lidl", "REWE", "EDEKA", "Kaufland", "OTTO", "Zalando",
        "Cyberport", "Notebooksbilliger", "Alternate", "Mindfactory", "Coolblue", "Decathlon",
        "expert", "EURONICS", "Conrad", "Thomann", "Tchibo", "XXXLutz", "Poco", "Roller",
        "Höffner", "Baur", "Netto", "Penny", "Globus", "Fielmann", "Apollo", "Deichmann"
    ]

    private static let merchantNoisePrefixes: [String] = [
        "kassenbon", "quittung", "rechnung", "beleg", "kundenbeleg", "kopie",
        "kaufbeleg", "receipt", "invoice", "tel", "fax", "www.", "http",
        "ust-id", "ust.", "steuernummer", "mwst-nr", "uid", "che-", "filiale",
        "kasse", "bediener", "datum", "uhrzeit", "tse", "signatur", "vielen dank", "willkommen"
    ]

    private static let totalKeywords: [String] = [
        "gesamtbetrag", "rechnungsbetrag", "endbetrag", "zu zahlen", "gesamtsumme",
        "summe", "gesamt", "total", "brutto", "ec-karte", "kartenzahlung",
        "girocard", "mastercard", "visa", "apple pay", "twint", "postfinance",
        "barzahlung", "betrag"
    ]

    private static let nonTotalKeywords: [String] = [
        "mwst", "ust", "mehrwertsteuer", "netto", "rückgeld", "wechselgeld",
        "rabatt", "ersparnis", "skonto", "zwischensumme", "subtotal", "tax", "vat", "pfand",
        "rundung", "rundungsdifferenz"
    ]

    private static let nonProductLineKeywords: [String] = [
        "gesamtbetrag", "rechnungsbetrag", "endbetrag", "zu zahlen", "gesamtsumme",
        "zwischensumme", "summe", "gesamt", "total", "subtotal", "brutto", "netto",
        "mwst", "ust", "mehrwertsteuer", "steuer", "tax", "vat", "rückgeld", "wechselgeld",
        "rabatt", "ersparnis", "skonto", "gutschein", "coupon", "barzahlung", "kartenzahlung",
        "ec-karte", "girocard", "mastercard", "visa", "maestro", "amex", "apple pay",
        "twint", "postfinance", "paypal", "klarna", "bezahlt", "gegeben", "zahlung",
        "versand", "versandkosten", "porto", "lieferkosten", "kleinmengenzuschlag", "pfand",
        "rundung", "kassenbon", "quittung", "rechnung", "kaufbeleg", "kundenbeleg",
        "rechnungsdatum", "kaufdatum", "bestelldatum", "belegdatum", "datum", "uhrzeit",
        "filiale", "kasse", "bediener", "tse", "signatur", "uid", "che-", "mwst-nr",
        "ust-id", "steuernummer", "iban", "bic", "tel", "telefon", "fax", "www.", "http",
        "vielen dank", "auf wiedersehen", "garantiebedingungen", "umtausch", "rückgabe",
        "pos.", "bezeichnung", "menge", "einzelpreis", "artikelnummer", "art.-nr", "ean",
        "seriennummer", "serial", "s/n", "imei"
    ]

    private static let dateKeywords: [String] = [
        "kaufdatum", "belegdatum", "rechnungsdatum", "bestelldatum", "datum", "date", "vom"
    ]

    private static let priceRegexPattern = #"(?<!\d)(\d{1,3}(?:[.,'\u{2019}\s]\d{3})*[.,]\d{2}|\d+[.,]\d{2})(?!\d)"#

    static func parse(lines: [String], referenceDate: Date = Date()) -> OCRResult {
        let cleanedLines = lines
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }

        let rawText = cleanedLines.joined(separator: "\n")
        let merchant = extractMerchant(from: cleanedLines, fullText: rawText)
        let purchaseDate = extractDate(from: cleanedLines, referenceDate: referenceDate)
        let (totalPrice, currency) = extractPriceAndCurrency(from: cleanedLines)
        let globalWarrantyMonths = extractWarrantyMonths(from: cleanedLines, purchaseDate: purchaseDate)
        let globalSerial = extractSerialNumber(from: cleanedLines)

        let lineItems = extractLineItems(
            from: cleanedLines,
            merchant: merchant,
            defaultWarrantyMonths: globalWarrantyMonths,
            purchaseDate: purchaseDate
        )

        // Bei genau 1 erkanntem Gerät dessen Einzelpreis & Einzelgarantie priorisieren
        let primaryItem = lineItems.first
        let suggestedProduct = primaryItem?.productName ?? extractExplicitProductName(from: cleanedLines, merchant: merchant)
        let suggestedPrice = (lineItems.count == 1 ? primaryItem?.price : nil) ?? primaryItem?.price ?? totalPrice
        let suggestedWarranty = primaryItem?.warrantyMonths ?? globalWarrantyMonths
        let suggestedSerial = primaryItem?.serialNumber ?? globalSerial

        return OCRResult(
            rawText: rawText,
            suggestedMerchant: merchant,
            suggestedPurchaseDate: purchaseDate,
            suggestedPrice: suggestedPrice,
            suggestedCurrencyCode: currency,
            suggestedProductName: suggestedProduct,
            suggestedSerialNumber: suggestedSerial,
            suggestedWarrantyMonths: suggestedWarranty,
            detectedLineItems: lineItems
        )
    }

    // MARK: - Mehrere Geräte & Einzelpreise erkennen

    private static func extractLineItems(
        from lines: [String],
        merchant: String?,
        defaultWarrantyMonths: Int?,
        purchaseDate: Date?
    ) -> [DetectedReceiptLineItem] {
        guard let priceRegex = try? NSRegularExpression(pattern: priceRegexPattern) else {
            return []
        }

        var items: [DetectedReceiptLineItem] = []
        var index = 0

        while index < lines.count {
            let line = lines[index]

            if isNonProductLine(line, merchant: merchant) {
                index += 1
                continue
            }

            let pricesOnLine = extractPrices(in: line, regex: priceRegex)

            // Fall A: Produktname und Einzelpreis stehen in derselben Zeile
            if !pricesOnLine.isEmpty {
                let candidateName = cleanProductName(removingPricesFrom: line, regex: priceRegex)
                if isPlausibleProductName(candidateName, merchant: merchant) {
                    let quantity = extractLeadingQuantity(from: line)
                    let itemPrice = resolveUnitPrice(pricesOnLine: pricesOnLine, quantity: quantity)

                    let (itemWarranty, itemSerial, consumedExtraLines) = scanItemMetadata(
                        in: lines,
                        startingAfter: index,
                        sameLineText: line,
                        purchaseDate: purchaseDate
                    )

                    items.append(
                        DetectedReceiptLineItem(
                            productName: candidateName,
                            price: itemPrice,
                            warrantyMonths: itemWarranty ?? defaultWarrantyMonths,
                            serialNumber: itemSerial,
                            suggestedCategory: guessCategory(for: candidateName)
                        )
                    )
                    index += 1 + consumedExtraLines
                    continue
                }
            }

            // Fall B: Produktname steht in Zeile i, Preis steht direkt in Zeile i+1 (typisch bei schmalen Kassenbons)
            if pricesOnLine.isEmpty && index + 1 < lines.count {
                let nextLine = lines[index + 1]
                let nextPrices = extractPrices(in: nextLine, regex: priceRegex)
                let cleanedCurrent = cleanProductName(raw: line)

                if !nextPrices.isEmpty,
                   !isNonProductLine(nextLine, merchant: merchant),
                   isPriceOrQuantityOnlyLine(nextLine, regex: priceRegex),
                   isPlausibleProductName(cleanedCurrent, merchant: merchant) {
                    let quantity = extractLeadingQuantity(from: nextLine) ?? extractLeadingQuantity(from: line)
                    let itemPrice = resolveUnitPrice(pricesOnLine: nextPrices, quantity: quantity)

                    let (itemWarranty, itemSerial, consumedExtraLines) = scanItemMetadata(
                        in: lines,
                        startingAfter: index + 1,
                        sameLineText: line + " " + nextLine,
                        purchaseDate: purchaseDate
                    )

                    items.append(
                        DetectedReceiptLineItem(
                            productName: cleanedCurrent,
                            price: itemPrice,
                            warrantyMonths: itemWarranty ?? defaultWarrantyMonths,
                            serialNumber: itemSerial,
                            suggestedCategory: guessCategory(for: cleanedCurrent)
                        )
                    )
                    index += 2 + consumedExtraLines
                    continue
                }
            }

            index += 1
        }

        // Duplikate (identischer Name + Preis) vermeiden, aber echte Mehrfach-Geräte behalten
        var uniqueItems: [DetectedReceiptLineItem] = []
        for item in items {
            let duplicate = uniqueItems.contains {
                $0.productName.lowercased() == item.productName.lowercased() && $0.price == item.price
            }
            if !duplicate {
                uniqueItems.append(item)
            }
        }

        return Array(uniqueItems.prefix(15))
    }

    /// Sucht in derselben Zeile und bis zu 2 Folgezeilen nach gerätespezifischer Garantie & Seriennummer.
    private static func scanItemMetadata(
        in lines: [String],
        startingAfter index: Int,
        sameLineText: String,
        purchaseDate: Date?
    ) -> (warrantyMonths: Int?, serialNumber: String?, consumedLines: Int) {
        var warranty = extractWarrantyMonths(inLine: sameLineText, purchaseDate: purchaseDate)
        var serial = extractSerialNumber(from: [sameLineText])
        var consumed = 0

        let lookaheadEnd = min(lines.count - 1, index + 2)
        if index + 1 <= lookaheadEnd {
            for offset in (index + 1)...lookaheadEnd {
                let subLine = lines[offset]
                let lower = subLine.lowercased()

                // Stoppen, sobald die nächste Preis-/Summenzeile beginnt
                if totalKeywords.contains(where: { lower.contains($0) }) {
                    break
                }

                var matchedMeta = false
                if warranty == nil, let foundW = extractWarrantyMonths(inLine: subLine, purchaseDate: purchaseDate) {
                    warranty = foundW
                    matchedMeta = true
                }
                if serial == nil, let foundS = extractSerialNumber(from: [subLine]) {
                    serial = foundS
                    matchedMeta = true
                }

                if matchedMeta {
                    consumed += 1
                } else {
                    break
                }
            }
        }

        return (warranty, serial, consumed)
    }

    /// Wählt bei „2 x 49.90   99.80“ den Einzelpreis (49.90) statt dem Zeilen-Gesamtpreis (99.80).
    private static func resolveUnitPrice(pricesOnLine: [Decimal], quantity: Int?) -> Decimal? {
        guard !pricesOnLine.isEmpty else { return nil }
        if pricesOnLine.count >= 2, let qty = quantity, qty > 1 {
            return pricesOnLine.first
        }
        return pricesOnLine.last
    }

    private static func extractLeadingQuantity(from line: String) -> Int? {
        let pattern = #"^\s*(\d{1,2})\s*(?:x|×|stk\.?|st\.?|pcs?)\b"#
        guard let regex = try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive]) else {
            return nil
        }
        let nsLine = line as NSString
        guard let match = regex.firstMatch(in: line, range: NSRange(location: 0, length: nsLine.length)),
              match.numberOfRanges >= 2 else {
            return nil
        }
        return Int(nsLine.substring(with: match.range(at: 1)))
    }

    private static func extractPrices(in line: String, regex: NSRegularExpression) -> [Decimal] {
        let nsLine = line as NSString
        let matches = regex.matches(in: line, range: NSRange(location: 0, length: nsLine.length))
        var values: [Decimal] = []
        for match in matches {
            let raw = nsLine.substring(with: match.range)
                .replacingOccurrences(of: "'", with: "")
                .replacingOccurrences(of: "\u{2019}", with: "")
            // Prozentangaben wie 19,00% oder 8,10% überspringen
            let endIdx = match.range.location + match.range.length
            if endIdx < nsLine.length {
                let nextChar = nsLine.substring(with: NSRange(location: endIdx, length: 1))
                if nextChar == "%" { continue }
            }
            if let value = CurrencyFormatter.parseDecimal(from: raw),
               value > 0,
               value < 100_000 {
                values.append(value)
            }
        }
        return values
    }

    private static func isPriceOrQuantityOnlyLine(_ line: String, regex: NSRegularExpression) -> Bool {
        let withoutPrices = regex.stringByReplacingMatches(
            in: line,
            range: NSRange(location: 0, length: (line as NSString).length),
            withTemplate: ""
        )
        let stripped = withoutPrices
            .replacingOccurrences(of: #"(?i)\b(chf|eur|usd|gbp|stk\.?|st\.?|pcs?|x|×|à|je)\b"#, with: "", options: .regularExpression)
            .replacingOccurrences(of: #"[€$£0-9\s.,:\-*\/%]"#, with: "", options: .regularExpression)
        return stripped.count <= 2
    }

    private static func cleanProductName(removingPricesFrom line: String, regex: NSRegularExpression) -> String {
        let nsLine = line as NSString
        let withoutPrices = regex.stringByReplacingMatches(
            in: line,
            range: NSRange(location: 0, length: nsLine.length),
            withTemplate: ""
        )
        return cleanProductName(raw: withoutPrices)
    }

    private static func cleanProductName(raw: String) -> String {
        var result = raw
        // Führende Positions-/Mengenangaben entfernen (z. B. "1x ", "2 Stk. ", "01 ")
        result = result.replacingOccurrences(
            of: #"^\s*(?:pos\.?\s*\d+[:.\s]+|\d{1,2}\s*(?:x|×|stk\.?|st\.?|pcs?)\s+)"#,
            with: "",
            options: [.regularExpression, .caseInsensitive]
        )
        // Führende Artikelnummern wie "12345678 " entfernen, falls dahinter Text folgt
        result = result.replacingOccurrences(
            of: #"^\s*\d{5,14}\s+(?=[A-Za-zÄÖÜäöü])"#,
            with: "",
            options: .regularExpression
        )
        // Nachgestellte Währungen, MwSt-Kennbuchstaben ("A", "B", "19%", "8.1%") & Garantie-Notizen entfernen
        result = result.replacingOccurrences(
            of: #"(?i)\s*(?:eur|chf|usd|gbp|€|\$|£)\s*$"#,
            with: "",
            options: .regularExpression
        )
        result = result.replacingOccurrences(
            of: #"\s+\d{1,2}[.,]\d{1,2}\s*%.*$"#,
            with: "",
            options: .regularExpression
        )
        result = result.replacingOccurrences(
            of: #"(?i)\s*[\(\[]?\s*(?:\d{1,2}\s*(?:jahre?n?|j\.?)|\d{1,3}\s*(?:monate?n?|mon\.?))\s*(?:garantie|gewährleistung|warranty)\s*[\)\]]?"#,
            with: "",
            options: .regularExpression
        )
        result = result.replacingOccurrences(
            of: #"\s+[A-D12*]\s*$"#,
            with: "",
            options: .regularExpression
        )
        result = result.replacingOccurrences(
            of: #"[\s\-·•:]+$"#,
            with: "",
            options: .regularExpression
        )
        return result.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private static func isNonProductLine(_ line: String, merchant: String?) -> Bool {
        let lower = line.lowercased()
        if nonProductLineKeywords.contains(where: { lower.contains($0) }) {
            return true
        }
        if let merchant, lower == merchant.lowercased() {
            return true
        }
        // Adresszeilen (4- oder 5-stellige PLZ oder Straße + Hausnummer)
        if line.range(of: #"(str\.|straße|strasse|weg|platz|allee|gasse)\s*\d+"#, options: [.regularExpression, .caseInsensitive]) != nil {
            return true
        }
        if line.range(of: #"^(?:CH-|DE-|AT-)?\d{4,5}\s+[A-ZÄÖÜ]"#, options: .regularExpression) != nil {
            return true
        }
        // Reine Datums- oder Zeitzeilen
        if line.range(of: #"^\s*\d{1,2}\.\d{1,2}\.\d{2,4}(?:\s+\d{1,2}:\d{2})?\s*$"#, options: .regularExpression) != nil {
            return true
        }
        return false
    }

    private static func isPlausibleProductName(_ name: String, merchant: String?) -> Bool {
        guard name.count >= 3, name.count <= 90 else { return false }
        let letterCount = name.unicodeScalars.filter { CharacterSet.letters.contains($0) }.count
        guard letterCount >= 3 else { return false }
        if let merchant, name.lowercased() == merchant.lowercased() { return false }
        if isNonProductLine(name, merchant: merchant) { return false }
        return true
    }

    // MARK: - Garantiedauer automatisch erkennen (z. B. 24 Monate, 2 Jahre, Garantie bis ...)

    static func extractWarrantyMonths(from lines: [String], purchaseDate: Date? = nil) -> Int? {
        for line in lines {
            if let months = extractWarrantyMonths(inLine: line, purchaseDate: purchaseDate) {
                return months
            }
        }
        return nil
    }

    static func extractWarrantyMonths(inLine line: String, purchaseDate: Date? = nil) -> Int? {
        let lower = line.lowercased()
        let warrantyHints = ["garantie", "gewährleistung", "warranty", "bring-in", "carry-in", "on-site", "herstellergarantie"]
        guard warrantyHints.contains(where: { lower.contains($0) }) else {
            return nil
        }

        // 1. Monate: "24 Monate Garantie", "Garantie: 36 Mon.", "Warranty 12 months", "Bring-In 24M"
        let monthPatterns = [
            #"(\d{1,3})\s*(?:monate?n?|mon\.?|months?|m\b)\s*(?:garantie|gewährleistung|herstellergarantie|warranty|bring-in|carry-in)"#,
            #"(?:garantie|gewährleistung|herstellergarantie|warranty|bring-in|carry-in)[^\d\n]{0,20}(\d{1,3})\s*(?:monate?n?|mon\.?|months?|m\b)"#
        ]
        for pattern in monthPatterns {
            if let value = firstCapturedInt(in: line, pattern: pattern),
               (1...120).contains(value) {
                return value
            }
        }

        // 2. Jahre: "2 Jahre Garantie", "Garantie: 3 J.", "5 Years Warranty"
        let yearPatterns = [
            #"(\d{1,2})\s*(?:jahre?n?|j\.?|years?|yrs?)\s*(?:garantie|gewährleistung|herstellergarantie|warranty|bring-in|carry-in)"#,
            #"(?:garantie|gewährleistung|herstellergarantie|warranty|bring-in|carry-in)[^\d\n]{0,20}(\d{1,2})\s*(?:jahre?n?|j\.?|years?|yrs?)"#
        ]
        for pattern in yearPatterns {
            if let years = firstCapturedInt(in: line, pattern: pattern),
               (1...10).contains(years) {
                return years * 12
            }
        }

        // 3. Explizites Enddatum: "Garantie bis 14.03.2028"
        if lower.contains("bis") || lower.contains("until") {
            let dates = findDates(in: line)
            if let endDate = dates.first {
                let start = purchaseDate ?? Date()
                let months = Calendar.current.dateComponents([.month], from: start, to: endDate).month ?? 0
                if (1...120).contains(months) {
                    return months
                }
            }
        }

        return nil
    }

    private static func firstCapturedInt(in line: String, pattern: String) -> Int? {
        guard let regex = try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive]) else {
            return nil
        }
        let nsLine = line as NSString
        guard let match = regex.firstMatch(in: line, range: NSRange(location: 0, length: nsLine.length)),
              match.numberOfRanges >= 2 else {
            return nil
        }
        return Int(nsLine.substring(with: match.range(at: 1)))
    }

    // MARK: - Kategorie-Vorschlag pro Gerät

    private static func guessCategory(for productName: String) -> WarrantyCategory {
        let lower = productName.lowercased()
        let electronics = ["tv", "oled", "qled", "monitor", "laptop", "macbook", "ipad", "iphone",
                           "smartphone", "handy", "kopfhörer", "airpods", "headset", "soundbar",
                           "lautsprecher", "speaker", "kamera", "ssd", "festplatte", "router",
                           "drucker", "konsole", "playstation", "xbox", "switch", "uhr", "watch",
                           "tablet", "pc", "tastatur", "maus", "sony", "samsung", "apple", "lg",
                           "garmin", "bose", "jbl", "canon", "nikon", "lenovo", "dell", "asus", "hp"]
        if electronics.contains(where: { lower.contains($0) }) { return .electronics }

        let household = ["kaffee", "espresso", "siebträger", "staubsauger", "dyson", "waschmaschine",
                         "trockner", "geschirrspüler", "kühlschrank", "mikrowelle", "toaster",
                         "mixer", "wasserkocher", "bügeleisen", "airfryer", "heissluft", "küchenmaschine",
                         "sage", "jura", "delonghi", "miele", "siemens", "philips", "braun"]
        if household.contains(where: { lower.contains($0) }) { return .household }

        let tools = ["bohrer", "akkuschrauber", "säge", "schleifer", "werkzeug", "makita",
                     "bosch", "dewalt", "metabo", "einhell", "kärcher", "hochdruckreiniger", "rasenmäher"]
        if tools.contains(where: { lower.contains($0) }) { return .tools }

        let furniture = ["stuhl", "tisch", "sofa", "bett", "schrank", "regal", "kommode",
                         "sessel", "matratze", "lampe", "leuchte", "markus"]
        if furniture.contains(where: { lower.contains($0) }) { return .furniture }

        let sports = ["fahrrad", "e-bike", "velo", "bike", "ski", "snowboard", "laufband",
                      "hometrainer", "zelt", "rucksack", "helm"]
        if sports.contains(where: { lower.contains($0) }) { return .sports }

        return .other
    }

    // MARK: - Händler erkennen

    private static func extractMerchant(from lines: [String], fullText: String) -> String? {
        let sanitizedHeader = lines.prefix(8)
            .joined(separator: "\n")
            .replacingOccurrences(of: "apple pay", with: "", options: .caseInsensitive)
        let sanitizedFull = fullText
            .replacingOccurrences(of: "apple pay", with: "", options: .caseInsensitive)

        let lowerHeader = sanitizedHeader.lowercased()
        for merchant in knownMerchants {
            if lowerHeader.contains(merchant.lowercased()) {
                return merchant
            }
        }

        let lowerFullText = sanitizedFull.lowercased()
        for merchant in knownMerchants {
            if lowerFullText.contains(merchant.lowercased()) {
                return merchant
            }
        }

        let headerCandidates = lines.prefix(6)
        for line in headerCandidates {
            let lower = line.lowercased()
            if line.count < 2 || line.count > 48 { continue }
            if merchantNoisePrefixes.contains(where: { lower.hasPrefix($0) || lower.contains($0) }) { continue }
            if line.range(of: #"\b\d{4,5}\b"#, options: .regularExpression) != nil { continue }
            if line.range(of: #"(str\.|straße|strasse|weg|platz|allee)\s*\d+"#, options: [.regularExpression, .caseInsensitive]) != nil { continue }
            let letterCount = line.unicodeScalars.filter { CharacterSet.letters.contains($0) }.count
            if letterCount < 2 { continue }

            return line
        }

        return nil
    }

    // MARK: - Kaufdatum erkennen

    private static func extractDate(from lines: [String], referenceDate: Date) -> Date? {
        let tomorrow = referenceDate.addingDays(1)
        let minDate = Calendar.current.date(from: DateComponents(year: 2000, month: 1, day: 1)) ?? .distantPast

        var keywordMatches: [Date] = []
        var generalMatches: [Date] = []

        for line in lines {
            let lower = line.lowercased()
            // Garantie-Enddatum („Garantie bis 14.03.2028“) nicht als Kaufdatum werten
            if lower.contains("garantie bis") || lower.contains("warranty until") {
                continue
            }
            let hasKeyword = dateKeywords.contains { lower.contains($0) }
            let datesInLine = findDates(in: line).filter { $0 >= minDate && $0 <= tomorrow }

            if hasKeyword {
                keywordMatches.append(contentsOf: datesInLine)
            } else {
                generalMatches.append(contentsOf: datesInLine)
            }
        }

        return keywordMatches.first ?? generalMatches.first
    }

    private static func findDates(in line: String) -> [Date] {
        var found: [Date] = []

        let patterns: [(regex: String, formats: [String])] = [
            (#"\b\d{1,2}\.\d{1,2}\.\d{4}\b"#, ["dd.MM.yyyy", "d.M.yyyy"]),
            (#"\b\d{1,2}\.\d{1,2}\.\d{2}\b"#, ["dd.MM.yy", "d.M.yy"]),
            (#"\b\d{4}-\d{2}-\d{2}\b"#, ["yyyy-MM-dd"]),
            (#"\b\d{2}/\d{2}/\d{4}\b"#, ["dd/MM/yyyy"]),
            (#"\b\d{1,2}\.\s*(Januar|Februar|März|Maerz|April|Mai|Juni|Juli|August|September|Oktober|November|Dezember|Jan|Feb|Mär|Apr|Jun|Jul|Aug|Sep|Okt|Nov|Dez)\.?\s*\d{4}\b"#, ["d. MMMM yyyy", "d. MMM yyyy"])
        ]

        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "de_DE")
        formatter.isLenient = false

        for (pattern, formats) in patterns {
            guard let regex = try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive]) else {
                continue
            }
            let nsLine = line as NSString
            let matches = regex.matches(in: line, range: NSRange(location: 0, length: nsLine.length))
            for match in matches {
                let raw = nsLine.substring(with: match.range)
                    .replacingOccurrences(of: "Maerz", with: "März", options: .caseInsensitive)
                for format in formats {
                    formatter.dateFormat = format
                    if let parsed = formatter.date(from: raw) {
                        found.append(parsed)
                        break
                    }
                }
            }
        }

        return found
    }

    // MARK: - Gesamtpreis & Währung erkennen (Fallback)

    private static func extractPriceAndCurrency(from lines: [String]) -> (Decimal?, String?) {
        let detectedCurrency = detectCurrency(in: lines.joined(separator: " "))

        guard let regex = try? NSRegularExpression(pattern: priceRegexPattern) else {
            return (nil, detectedCurrency)
        }

        var prioritizedCandidates: [Decimal] = []
        var fallbackCandidates: [Decimal] = []

        for (index, line) in lines.enumerated() {
            let lower = line.lowercased()
            let isExcluded = nonTotalKeywords.contains { lower.contains($0) }
            let isTotalLine = totalKeywords.contains { lower.contains($0) } && !isExcluded

            let previousIsTotal: Bool = {
                guard index > 0 else { return false }
                let prevLower = lines[index - 1].lowercased()
                return totalKeywords.contains { prevLower.contains($0) }
                    && !nonTotalKeywords.contains { prevLower.contains($0) }
            }()

            let values = extractPrices(in: line, regex: regex)
            for value in values {
                if isTotalLine || previousIsTotal {
                    prioritizedCandidates.append(value)
                } else if !isExcluded {
                    fallbackCandidates.append(value)
                }
            }
        }

        if let best = prioritizedCandidates.max() {
            return (best, detectedCurrency)
        }
        if let fallback = fallbackCandidates.max() {
            return (fallback, detectedCurrency)
        }
        return (nil, detectedCurrency)
    }

    private static func detectCurrency(in text: String) -> String? {
        if text.localizedCaseInsensitiveContains("CHF") || text.contains("Fr.") {
            return "CHF"
        }
        if text.contains("€") || text.localizedCaseInsensitiveContains("EUR") {
            return "EUR"
        }
        if text.contains("$") || text.localizedCaseInsensitiveContains("USD") {
            return "USD"
        }
        if text.contains("£") || text.localizedCaseInsensitiveContains("GBP") {
            return "GBP"
        }
        return nil
    }

    // MARK: - Seriennummer erkennen

    private static func extractSerialNumber(from lines: [String]) -> String? {
        let pattern = #"(?:seriennummer|serial(?:\s*no\.?|\s*number)?|s/n|sn|imei)\s*[:#]?\s*([A-Z0-9\-]{6,24})"#
        guard let regex = try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive]) else {
            return nil
        }

        for line in lines {
            let nsLine = line as NSString
            if let match = regex.firstMatch(in: line, range: NSRange(location: 0, length: nsLine.length)),
               match.numberOfRanges >= 2 {
                let candidate = nsLine.substring(with: match.range(at: 1))
                let hasDigit = candidate.rangeOfCharacter(from: .decimalDigits) != nil
                if candidate.count >= 6 && hasDigit {
                    return candidate.uppercased()
                }
            }
        }
        return nil
    }

    private static func extractExplicitProductName(from lines: [String], merchant: String?) -> String? {
        let explicitPattern = #"(?:artikel|produkt|bezeichnung|item)\s*[:\-]\s*(.{3,60})"#
        if let regex = try? NSRegularExpression(pattern: explicitPattern, options: [.caseInsensitive]) {
            for line in lines {
                let nsLine = line as NSString
                if let match = regex.firstMatch(in: line, range: NSRange(location: 0, length: nsLine.length)),
                   match.numberOfRanges >= 2 {
                    let candidate = nsLine.substring(with: match.range(at: 1))
                        .trimmingCharacters(in: .whitespacesAndNewlines)
                    if candidate.count >= 3, candidate.lowercased() != merchant?.lowercased() {
                        return candidate
                    }
                }
            }
        }
        return nil
    }
}

// MARK: - UIImage.Orientation -> CGImagePropertyOrientation

private extension CGImagePropertyOrientation {
    init(_ uiOrientation: UIImage.Orientation) {
        switch uiOrientation {
        case .up:            self = .up
        case .down:          self = .down
        case .left:          self = .left
        case .right:         self = .right
        case .upMirrored:    self = .upMirrored
        case .downMirrored:  self = .downMirrored
        case .leftMirrored:  self = .leftMirrored
        case .rightMirrored: self = .rightMirrored
        @unknown default:    self = .up
        }
    }
}
