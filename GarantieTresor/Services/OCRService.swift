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

    // MARK: - Vision Core (robuste Zeilen-Rekonstruktion auch bei leicht schrägen Fotos)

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

    /// Gruppiert nebeneinanderliegende Textboxen (Produktname links + Preis rechts) anhand
    /// ihrer vertikalen Überlappung / Zeilenmitte zu einer gemeinsamen Zeile – auch bei leicht schrägen Belegen.
    private static func reconstructVisualLines(from observations: [VNRecognizedTextObservation]) -> [String] {
        struct Token {
            let text: String
            let minX: CGFloat
            let minY: CGFloat
            let maxY: CGFloat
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
            return Token(
                text: text,
                minX: box.minX,
                minY: box.minY,
                maxY: box.maxY,
                midY: box.midY,
                height: box.height
            )
        }

        // Vision: y=1 oben, y=0 unten -> von oben nach unten sortieren
        let sortedByY = tokens.sorted { $0.midY > $1.midY }
        var rows: [[Token]] = []

        for token in sortedByY {
            var bestRowIndex: Int? = nil
            var bestDistance: CGFloat = .greatestFiniteMagnitude

            for (rowIdx, row) in rows.enumerated() {
                let rowMidY = row.map(\.midY).reduce(0, +) / CGFloat(row.count)
                let rowHeight = row.map(\.height).reduce(0, +) / CGFloat(row.count)
                let distance = abs(rowMidY - token.midY)
                let tolerance = max(max(rowHeight, token.height) * 0.95, 0.018)

                // Prüfen, ob Token vertikal auf derselben Zeile liegt (und nicht horizontal komplett überlappt)
                let verticalOverlap = row.contains { existing in
                    min(existing.maxY, token.maxY) - max(existing.minY, token.minY) > 0
                }
                if (distance <= tolerance || verticalOverlap), distance < bestDistance {
                    bestDistance = distance
                    bestRowIndex = rowIdx
                }
            }

            if let rowIdx = bestRowIndex {
                rows[rowIdx].append(token)
            } else {
                rows.append([token])
            }
        }

        // Zeilen selbst von oben nach unten, Tokens innerhalb einer Zeile von links nach rechts sortieren
        let orderedRows = rows.sorted { lhs, rhs in
            let lMid = lhs.map(\.midY).reduce(0, +) / CGFloat(lhs.count)
            let rMid = rhs.map(\.midY).reduce(0, +) / CGFloat(rhs.count)
            return lMid > rMid
        }

        return orderedRows.map { row in
            row.sorted { $0.minX < $1.minX }
                .map(\.text)
                .joined(separator: " ")
        }
    }
}

// MARK: - Reiner, Unit-testbarer Beleg-Parser (DACH / CH / EN, Multi-Produkt & Garantie)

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
        "kaufbeleg", "receipt", "invoice", "www.", "http",
        "ust-id", "steuernummer", "mwst-nr", "che-", "filiale",
        "kasse", "bediener", "datum", "uhrzeit", "signatur", "vielen dank", "willkommen"
    ]

    private static let totalKeywords: [String] = [
        "gesamtbetrag", "rechnungsbetrag", "endbetrag", "zu zahlen", "gesamtsumme",
        "summe", "gesamt", "total", "brutto", "ec-karte", "kartenzahlung",
        "girocard", "mastercard", "visa", "apple pay", "twint", "postfinance",
        "barzahlung", "betrag"
    ]

    private static let nonTotalKeywords: [String] = [
        "mwst", "mehrwertsteuer", "netto", "rückgeld", "wechselgeld",
        "rabatt", "ersparnis", "skonto", "zwischensumme", "subtotal", "pfand",
        "rundung", "rundungsdifferenz"
    ]

    /// Ganze Phrasen, die nie eine Produktzeile sind (sichere Teilstring-Prüfung)
    private static let nonProductPhrases: [String] = [
        "gesamtbetrag", "rechnungsbetrag", "endbetrag", "zu zahlen", "gesamtsumme",
        "zwischensumme", "subtotal", "mehrwertsteuer", "rückgeld", "wechselgeld",
        "ersparnis", "skonto", "gutschein", "coupon", "barzahlung", "kartenzahlung",
        "ec-karte", "girocard", "mastercard", "apple pay", "postfinance", "paypal",
        "klarna", "bezahlt", "gegeben", "zahlung", "versandkosten", "lieferkosten",
        "kleinmengenzuschlag", "rundung", "kassenbon", "quittung", "kaufbeleg",
        "kundenbeleg", "rechnungsdatum", "kaufdatum", "bestelldatum", "belegdatum",
        "uhrzeit", "filiale", "bediener", "signatur", "mwst-nr", "ust-id",
        "steuernummer", "telefon", "www.", "http", "vielen dank", "auf wiedersehen",
        "garantiebedingungen", "umtausch", "rückgabe", "einzelpreis", "artikelnummer",
        "art.-nr", "seriennummer", "zahlungsmittel", "mwst-satz", "inkl. mwst",
        "exkl. mwst", "kreditkarte", "debitkarte", "kontaktlos", "beleg-nr",
        "bon-nr", "rechnungsnummer", "bestellnummer", "kundennummer", "lieferschein",
        "abholung", "lieferadresse", "rechnungsadresse",
        "recyclingbeitrag", "recyclinggebühr", "recyclinggebuehr", "vorbez.",
        "vorgezogene recycling", "vorgezogener recycling", "entsorgungsgebühr",
        "superpunkte", "punktestand", "supercard", "cumulus", "payback", "treuepunkte",
        "gar.mt", "gar. mt", "garantie mt", "besten dank", "kassabon aufbewahren",
        "garantieschein", "nachbesserungsrecht", "mwst-nummer"
    ]

    /// Kurze Schlüsselwörter, die NUR als eigenes Wort (`\b...\b`) ausgeschlossen werden,
    /// damit z. B. „Fust“ (ust), „Intel“ (tel), „Jeans“ (ean) oder „Privat“ (vat) NICHT blockiert werden!
    private static let nonProductWholeWordsPattern =
        #"(?i)\b(?:summe|gesamt|total|brutto|netto|mwst|ust|tax|vat|rabatt|porto|versand|pfand|bar|visa|maestro|amex|twint|datum|kasse|rechnung|beleg|tse|uid|iban|bic|tel|fax|ean|pos|menge|stk|preis|s/n|sn|imei|vrb|vrg|swico|sens|retour)\b"#

    private static let dateKeywords: [String] = [
        "kaufdatum", "belegdatum", "rechnungsdatum", "bestelldatum", "datum", "date", "vom"
    ]

    /// Erkennt DE/CH/US-Preise inkl. Schweizer/deutscher Ganzzahl-Schreibweise (`299.-`, `299,-`, `1'149.00`, `1.299,99`, `49,95`).
    /// Wichtig: Kein `\s` als Tausendertrennzeichen (verhindert z. B. `24 499.95` -> `24499.95`),
    /// keine Datums-Fragmente (`06.05.2026`), und direktes `’` statt `\u{2019}` (ICU-Regex-konform).
    private static let priceRegexPattern =
        #"(?<![\d.])(-?\d{1,3}(?:[.,'’]\d{3})*(?:[.,]\d{2}|[.,][-–—])|-?\d+(?:[.,]\d{2}|[.,][-–—]))(?!(?:\d|[.,]\d))"#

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

    // MARK: - Mehrere Geräte & Einzelpreise erkennen (1-, 2- und 3-zeilige Layouts)

    private static func extractLineItems(
        from lines: [String],
        merchant: String?,
        defaultWarrantyMonths: Int?,
        purchaseDate: Date?
    ) -> [DetectedReceiptLineItem] {
        guard let priceRegex = try? NSRegularExpression(pattern: priceRegexPattern) else {
            return []
        }

        // Alles nach einer klaren Zahlungs-/Summenzeile (z. B. „Total 1'299.00“) ignorieren,
        // damit Fußzeilen-Infos keine Fake-Geräte erzeugen.
        let bodyEndIndex = findReceiptBodyEndIndex(in: lines)
        let bodyLines = Array(lines.prefix(bodyEndIndex))
        let warrantyColumnUnit = detectWarrantyColumnHeader(in: bodyLines)

        var items: [DetectedReceiptLineItem] = []
        var index = 0

        while index < bodyLines.count {
            let line = bodyLines[index]

            if isNonProductLine(line, merchant: merchant) {
                index += 1
                continue
            }

            let priceMatches = extractPositivePriceMatches(in: line, regex: priceRegex)
            let pricesOnLine = priceMatches.map(\.value)

            // Fall A: Produktname und Einzelpreis stehen auf derselben Zeile
            if let firstPriceMatch = priceMatches.first {
                let (prefixNameSource, columnarWarranty) = extractColumnarWarrantyAndNamePrefix(
                    from: line,
                    firstPriceRange: firstPriceMatch.range,
                    columnUnit: warrantyColumnUnit
                )
                let cleanedFromPrefix = cleanProductName(raw: prefixNameSource)
                let candidateName: String
                if isPlausibleProductName(cleanedFromPrefix, merchant: merchant) {
                    candidateName = cleanedFromPrefix
                } else {
                    candidateName = cleanProductName(removingPricesFrom: line, regex: priceRegex)
                }

                if isPlausibleProductName(candidateName, merchant: merchant) {
                    let quantity = extractLeadingQuantity(from: line)
                    let itemPrice = resolveUnitPrice(pricesOnLine: pricesOnLine, quantity: quantity)

                    let (scannedWarranty, itemSerial, consumedExtraLines) = scanItemMetadata(
                        in: bodyLines,
                        startingAfter: index,
                        sameLineText: line,
                        purchaseDate: purchaseDate
                    )

                    items.append(
                        DetectedReceiptLineItem(
                            productName: candidateName,
                            price: itemPrice,
                            warrantyMonths: columnarWarranty ?? scannedWarranty ?? defaultWarrantyMonths,
                            serialNumber: itemSerial,
                            suggestedCategory: guessCategory(for: candidateName)
                        )
                    )
                    index += 1 + consumedExtraLines
                    continue
                }
            }

            // Fall B: Produktname steht in Zeile i, Preis steht in Zeile i+1 oder i+2
            // (z. B. wenn Menge / Art.-Nr. / Garantie zwischen Name und Preis steht)
            if pricesOnLine.isEmpty {
                let cleanedCurrent = cleanProductName(raw: line)
                if isPlausibleProductName(cleanedCurrent, merchant: merchant) {
                    if let match = findPriceInFollowingLines(
                        lines: bodyLines,
                        nameIndex: index,
                        regex: priceRegex,
                        merchant: merchant,
                        purchaseDate: purchaseDate
                    ) {
                        let (extraWarranty, extraSerial, consumedAfterPrice) = scanItemMetadata(
                            in: bodyLines,
                            startingAfter: match.priceLineIndex,
                            sameLineText: line,
                            purchaseDate: purchaseDate
                        )

                        items.append(
                            DetectedReceiptLineItem(
                                productName: cleanedCurrent,
                                price: match.unitPrice,
                                warrantyMonths: match.inlineWarranty ?? extraWarranty ?? defaultWarrantyMonths,
                                serialNumber: match.inlineSerial ?? extraSerial,
                                suggestedCategory: guessCategory(for: cleanedCurrent)
                            )
                        )
                        index = match.priceLineIndex + 1 + consumedAfterPrice
                        continue
                    }
                }
            }

            index += 1
        }

        // Echte Duplikate filtern
        var uniqueItems: [DetectedReceiptLineItem] = []
        for item in items {
            let duplicate = uniqueItems.contains {
                $0.productName.lowercased() == item.productName.lowercased() && $0.price == item.price
            }
            if !duplicate {
                uniqueItems.append(item)
            }
        }

        return Array(uniqueItems.prefix(20))
    }

    private struct MultiLinePriceMatch {
        let priceLineIndex: Int
        let unitPrice: Decimal
        let inlineWarranty: Int?
        let inlineSerial: String?
    }

    private static func findPriceInFollowingLines(
        lines: [String],
        nameIndex: Int,
        regex: NSRegularExpression,
        merchant: String?,
        purchaseDate: Date?
    ) -> MultiLinePriceMatch? {
        let maxLookahead = min(lines.count - 1, nameIndex + 3)
        guard nameIndex + 1 <= maxLookahead else { return nil }

        var foundWarranty: Int? = extractWarrantyMonths(inLine: lines[nameIndex], purchaseDate: purchaseDate)
        var foundSerial: String? = extractSerialNumber(from: [lines[nameIndex]])

        for idx in (nameIndex + 1)...maxLookahead {
            let candidate = lines[idx]
            let lower = candidate.lowercased()

            // Wenn eine Summenzeile erreicht wird, nicht weiter vorwärts suchen
            if totalKeywords.contains(where: { lower.contains($0) }) {
                return nil
            }

            if foundWarranty == nil, let w = extractWarrantyMonths(inLine: candidate, purchaseDate: purchaseDate) {
                foundWarranty = w
            }
            if foundSerial == nil, let s = extractSerialNumber(from: [candidate]) {
                foundSerial = s
            }

            let prices = extractPositivePrices(in: candidate, regex: regex)
            if !prices.isEmpty {
                // Nur akzeptieren, wenn diese Zeile eine Preis-/Mengenzeile ist (kein neues Produkt!)
                if isPriceOrQuantityOnlyLine(candidate, regex: regex) {
                    let qty = extractLeadingQuantity(from: candidate) ?? extractLeadingQuantity(from: lines[nameIndex])
                    if let unitPrice = resolveUnitPrice(pricesOnLine: prices, quantity: qty) {
                        return MultiLinePriceMatch(
                            priceLineIndex: idx,
                            unitPrice: unitPrice,
                            inlineWarranty: foundWarranty,
                            inlineSerial: foundSerial
                        )
                    }
                } else {
                    // Diese Zeile ist bereits der nächste eigenständige Artikel
                    return nil
                }
            }

            // Wenn eine Zwischenzeile selbst ein komplett anderes Produkt ist (kein Meta/EAN/Menge/Garantie), abbrechen
            let isMetaBetween = isArticleCodeOrMetaLine(candidate)
                || extractWarrantyMonths(inLine: candidate, purchaseDate: purchaseDate) != nil
                || extractSerialNumber(from: [candidate]) != nil
                || isPriceOrQuantityOnlyLine(candidate, regex: regex)
            if !isMetaBetween && isPlausibleProductName(cleanProductName(raw: candidate), merchant: merchant) {
                return nil
            }
        }

        return nil
    }

    private static func isArticleCodeOrMetaLine(_ line: String) -> Bool {
        let lower = line.lowercased()
        if lower.contains("art.") || lower.contains("ean") || lower.contains("sku")
            || lower.contains("garantie") || lower.contains("warranty") || lower.contains("bring-in")
            || lower.contains("stk") || lower.contains("menge") {
            return true
        }
        // Reine Artikelnummern / Barcodes (überwiegend Ziffern)
        let digits = line.unicodeScalars.filter { CharacterSet.decimalDigits.contains($0) }.count
        let letters = line.unicodeScalars.filter { CharacterSet.letters.contains($0) }.count
        return digits >= 5 && letters <= 3
    }

    /// Findet den Beginn des Summen-/Zahlungsblocks am Ende des Bons.
    private static func findReceiptBodyEndIndex(in lines: [String]) -> Int {
        let stopMarkers = [
            "gesamtbetrag", "rechnungsbetrag", "endbetrag", "zu zahlen",
            "gesamtsumme", "total chf", "total eur", "summe eur", "summe chf"
        ]
        for (idx, line) in lines.enumerated() where idx >= 2 {
            let lower = line.lowercased()
            if stopMarkers.contains(where: { lower.contains($0) }) {
                return idx
            }
            if line.range(of: #"(?i)^\s*(?:total|summe|gesamt)\b"#, options: .regularExpression) != nil {
                return idx
            }
        }
        return lines.count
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

    private enum WarrantyColumnUnit {
        case months
        case years
    }

    private struct PriceMatch {
        let value: Decimal
        let range: NSRange
    }

    /// Erkennt tabellarische Garantie-Spaltenüberschriften wie `Gar.Mt.`, `Gar. Mon.`, `Garantie Mt.` oder `Gar.J.`.
    private static func detectWarrantyColumnHeader(in lines: [String]) -> WarrantyColumnUnit? {
        for line in lines {
            if line.range(
                of: #"(?i)\bgar(?:antie)?\.?\s*(?:mt|mte|mon|monate?)\.?|\bgar\.\s*m\.?"#,
                options: .regularExpression
            ) != nil {
                return .months
            }
            if line.range(
                of: #"(?i)\bgar(?:antie)?\.?\s*(?:j|jr|jahre?)\.?"#,
                options: .regularExpression
            ) != nil {
                return .years
            }
        }
        return nil
    }

    /// Extrahiert eine tabellarische Garantiespalte direkt vor dem ersten Preis auf derselben Zeile,
    /// z. B. `"10645399 Novamatic CL 1220 24 499.95 1"` -> `("10645399 Novamatic CL 1220", 24)`.
    private static func extractColumnarWarrantyAndNamePrefix(
        from line: String,
        firstPriceRange: NSRange,
        columnUnit: WarrantyColumnUnit?
    ) -> (nameSource: String, warrantyMonths: Int?) {
        let nsLine = line as NSString
        let prefix = nsLine.substring(to: firstPriceRange.location)
            .trimmingCharacters(in: .whitespacesAndNewlines)
        let suffix = nsLine.substring(from: firstPriceRange.location + firstPriceRange.length)
            .trimmingCharacters(in: .whitespacesAndNewlines)

        guard let regex = try? NSRegularExpression(pattern: #"^(.*?\S)\s+(\d{1,3})$"#),
              let match = regex.firstMatch(in: prefix, range: NSRange(location: 0, length: (prefix as NSString).length)),
              match.numberOfRanges >= 3 else {
            return (prefix, nil)
        }

        let nsPrefix = prefix as NSString
        let nameWithoutWarranty = nsPrefix.substring(with: match.range(at: 1))
        let numberString = nsPrefix.substring(with: match.range(at: 2))
        guard let number = Int(numberString) else {
            return (prefix, nil)
        }

        if let unit = columnUnit {
            switch unit {
            case .months where (1...120).contains(number):
                return (nameWithoutWarranty, number)
            case .years where (1...10).contains(number):
                return (nameWithoutWarranty, number * 12)
            default:
                return (prefix, nil)
            }
        }

        // Fallback ohne sichtbare Kopfzeile (z. B. abgeschnittener Foto-Ausschnitt):
        // Nur bei typischer Garantielaufzeit + nachgestellter MwSt-Gruppenziffer (`1`/`2`/`A`/`B`)
        let standardWarrantyMonths: Set<Int> = [6, 12, 18, 24, 36, 48, 60]
        let hasTaxGroupSuffix = suffix.range(of: #"^[12A-D*]$"#, options: .regularExpression) != nil
        if hasTaxGroupSuffix && standardWarrantyMonths.contains(number) {
            return (nameWithoutWarranty, number)
        }

        return (prefix, nil)
    }

    private static func extractPositivePrices(in line: String, regex: NSRegularExpression) -> [Decimal] {
        extractPositivePriceMatches(in: line, regex: regex).map(\.value)
    }

    private static func extractPositivePriceMatches(in line: String, regex: NSRegularExpression) -> [PriceMatch] {
        let nsLine = line as NSString
        let matches = regex.matches(in: line, range: NSRange(location: 0, length: nsLine.length))
        var values: [PriceMatch] = []
        for match in matches {
            var raw = nsLine.substring(with: match.range)
                .replacingOccurrences(of: "'", with: "")
                .replacingOccurrences(of: "’", with: "")
                .replacingOccurrences(of: " ", with: "")

            // Rabatte / negative Beträge (-20.00) ignorieren
            if raw.hasPrefix("-") { continue }

            // Schweizer / deutsche Ganzzahl-Schreibweise normalisieren: "299.-" / "299,-" -> "299.00"
            raw = raw.replacingOccurrences(of: #"[.,][-–—]$"#, with: ".00", options: .regularExpression)

            // Prozentangaben wie 19,00% oder 8,10% überspringen
            let endIdx = match.range.location + match.range.length
            if endIdx < nsLine.length {
                let nextChar = nsLine.substring(with: NSRange(location: endIdx, length: 1))
                if nextChar == "%" { continue }
            }

            if let value = CurrencyFormatter.parseDecimal(from: raw),
               value > 0,
               value < 100_000 {
                values.append(PriceMatch(value: value, range: match.range))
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
            .replacingOccurrences(of: #"(?i)\b(chf|eur|usd|gbp|fr\.?|stk\.?|st\.?|pcs?|x|×|à|je|inkl\.?|mwst|a|b|c)\b"#, with: "", options: .regularExpression)
            .replacingOccurrences(of: #"[€$£0-9\s.,:\-*\/%–—]"#, with: "", options: .regularExpression)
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
        // Führende Positions-/Mengenangaben entfernen (z. B. "1x ", "2 Stk. ", "Pos. 1 ")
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
        // Nachgestellte Währungen, MwSt-Kennbuchstaben & Garantie-Notizen entfernen
        result = result.replacingOccurrences(
            of: #"(?i)\s*(?:eur|chf|usd|gbp|fr\.?|€|\$|£)\s*$"#,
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
        if nonProductPhrases.contains(where: { lower.contains($0) }) {
            return true
        }
        if line.range(of: nonProductWholeWordsPattern, options: .regularExpression) != nil {
            // Ausnahme: Wenn eine Zeile „Garantie“ + Produkt + Preis enthält, nicht allein wegen „stk“ ausschließen;
            // reine Summen/Steuer/Zahlungs-Wörter schließen wir aber konsequent aus.
            let strictlyExcluded = #"(?i)\b(?:summe|gesamt|total|brutto|netto|mwst|ust|tax|vat|rabatt|porto|versand|pfand|bar|visa|maestro|amex|twint|datum|kasse|rechnung|beleg|tse|uid|iban|bic|tel|fax|ean|s/n|imei|vrb|vrg|swico|sens|retour)\b"#
            if line.range(of: strictlyExcluded, options: .regularExpression) != nil {
                return true
            }
        }
        if let merchant, lower == merchant.lowercased() {
            return true
        }
        // Händler-Kopfzeile (z. B. "Digitec Galaxus AG", "MediaMarkt TV-HiFi GmbH")
        if line.range(of: #"(?i)\b(?:gmbh|ag|sa|sarl|kg|ohg|inc\.?|ltd\.?)\b"#, options: .regularExpression) != nil {
            return true
        }
        // Adresszeilen (PLZ oder Straße + Hausnummer)
        if line.range(of: #"(str\.|straße|strasse|weg|platz|allee|gasse)\s*\d+"#, options: [.regularExpression, .caseInsensitive]) != nil {
            return true
        }
        if line.range(of: #"^(?:CH-|DE-|AT-)?\d{4,5}\s+[A-ZÄÖÜ]"#, options: .regularExpression) != nil {
            return true
        }
        // Reine Datums-/Zeitzeilen
        if line.range(of: #"^\s*\d{1,2}\.\d{1,2}\.\d{2,4}(?:\s+\d{1,2}:\d{2})?\s*$"#, options: .regularExpression) != nil {
            return true
        }
        return false
    }

    private static func isPlausibleProductName(_ name: String, merchant: String?) -> Bool {
        guard name.count >= 3, name.count <= 95 else { return false }
        let letterCount = name.unicodeScalars.filter { CharacterSet.letters.contains($0) }.count
        guard letterCount >= 3 else { return false }
        if let merchant, name.lowercased() == merchant.lowercased() { return false }
        if isNonProductLine(name, merchant: merchant) { return false }
        // Reine Garantie-Zeile ("24 Monate Garantie") ist kein Produktname
        if extractWarrantyMonths(inLine: name, purchaseDate: nil) != nil && name.count < 32 {
            return false
        }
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
                           "garmin", "bose", "jbl", "canon", "nikon", "lenovo", "dell", "asus", "hp", "sonos", "philips"]
        if electronics.contains(where: { lower.contains($0) }) { return .electronics }

        let household = ["kaffee", "espresso", "siebträger", "staubsauger", "dyson", "waschmaschine",
                         "trockner", "geschirrspüler", "kühlschrank", "mikrowelle", "toaster",
                         "mixer", "wasserkocher", "bügeleisen", "airfryer", "heissluft", "küchenmaschine",
                         "sage", "jura", "delonghi", "miele", "siemens", "braun", "nespresso", "thermomix",
                         "novamatic", "klimagerät", "klima", "hot air", "luftentfeuchter", "ventilator",
                         "heizlüfter", "kochfeld", "backofen", "dampfgarer"]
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
        let upperBound = referenceDate.addingDays(2)
        let minDate = Calendar.current.date(from: DateComponents(year: 2000, month: 1, day: 1)) ?? .distantPast

        var keywordMatches: [Date] = []
        var generalMatches: [Date] = []

        for line in lines {
            let lower = line.lowercased()
            if lower.contains("garantie bis") || lower.contains("warranty until") {
                continue
            }
            let hasKeyword = dateKeywords.contains { lower.contains($0) }
            let datesInLine = findDates(in: line).filter { $0 >= minDate && $0 <= upperBound }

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

            let values = extractPositivePrices(in: line, regex: regex)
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
