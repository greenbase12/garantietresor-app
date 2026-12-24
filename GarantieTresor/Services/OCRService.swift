import Foundation
import ImageIO
import PDFKit
import UIKit
import Vision

/// Strukturierte Vorschläge aus der lokalen Offline-Texterkennung.
struct OCRResult: Sendable, Equatable {
    let rawText: String
    let suggestedMerchant: String?
    let suggestedPurchaseDate: Date?
    let suggestedPrice: Decimal?
    let suggestedCurrencyCode: String?
    let suggestedProductName: String?
    let suggestedSerialNumber: String?

    var hasAnySuggestion: Bool {
        suggestedMerchant != nil
            || suggestedPurchaseDate != nil
            || suggestedPrice != nil
            || suggestedProductName != nil
            || suggestedSerialNumber != nil
    }
}

/// Führt lokale Offline-Texterkennung via Vision (`VNRecognizeTextRequest`)
/// bzw. PDFKit-Textextraktion durch und schlägt Felder für das Formular vor.
final class OCRService: Sendable {

    // MARK: - Bilder (Kamera-Scan / Fotos)

    func recognizeText(in image: UIImage) async throws -> OCRResult {
        try await recognizeText(inImages: [image])
    }

    func recognizeText(inImages images: [UIImage]) async throws -> OCRResult {
        guard !images.isEmpty else {
            throw AppError.invalidDocument
        }

        // Maximal die ersten 3 Seiten analysieren, um Speicher & Zeit schlank zu halten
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

            // 1. Eingebetteten Text bei digitalen Rechnungen (Amazon, Apple, MediaMarkt usw.) direkt lesen
            let embeddedText = (document.string ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            if embeddedText.count >= 25 {
                let lines = embeddedText
                    .components(separatedBy: .newlines)
                    .map { $0.trimmingCharacters(in: .whitespaces) }
                    .filter { !$0.isEmpty }
                return ReceiptTextParser.parse(lines: lines)
            }

            // 2. Fallback: Gescanntes Bild-PDF -> erste 2 Seiten rendern & per Vision erkennen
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

    // MARK: - Vision Core

    private static func performVisionOCR(on image: UIImage) throws -> [String] {
        guard let cgImage = image.cgImage else {
            throw AppError.invalidDocument
        }

        let orientation = CGImagePropertyOrientation(image.imageOrientation)
        let request = VNRecognizeTextRequest()
        request.recognitionLevel = .accurate
        request.usesLanguageCorrection = true
        request.recognitionLanguages = ["de-DE", "en-US"]

        let handler = VNImageRequestHandler(cgImage: cgImage, orientation: orientation, options: [:])
        do {
            try handler.perform([request])
        } catch {
            throw AppError.ocrFailed(error.localizedDescription)
        }

        let observations = request.results ?? []
        return observations
            .compactMap { $0.topCandidates(1).first?.string.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
    }
}

// MARK: - Reiner, Unit-testbarer Beleg-Parser (DE / EN)

enum ReceiptTextParser {
    private static let knownMerchants: [String] = [
        "MediaMarkt", "Media Markt", "Saturn", "Amazon", "Apple Store", "Apple Retail",
        "Apple Distribution", "IKEA", "OBI", "Bauhaus", "Hornbach", "toom", "Hagebau",
        "dm-drogerie markt", "Rossmann", "Müller", "ALDI", "Lidl", "REWE", "EDEKA",
        "Kaufland", "OTTO", "Zalando", "Cyberport", "Notebooksbilliger", "Alternate",
        "Mindfactory", "Coolblue", "Galaxus", "Digitec", "Decathlon", "expert",
        "EURONICS", "Conrad", "Thomann", "Tchibo", "XXXLutz", "Poco", "Roller",
        "Höffner", "Baur", "Netto", "Penny", "Globus", "Fielmann", "Apollo", "Deichmann"
    ]

    private static let merchantNoisePrefixes: [String] = [
        "kassenbon", "quittung", "rechnung", "beleg", "kundenbeleg", "kopie",
        "kaufbeleg", "receipt", "invoice", "tel", "fax", "www.", "http",
        "ust-id", "ust.", "steuernummer", "filiale", "kasse", "bediener",
        "datum", "uhrzeit", "tse", "signatur", "vielen dank", "willkommen"
    ]

    private static let totalKeywords: [String] = [
        "gesamtbetrag", "rechnungsbetrag", "endbetrag", "zu zahlen", "gesamtsumme",
        "summe", "gesamt", "total", "brutto", "ec-karte", "kartenzahlung",
        "girocard", "mastercard", "visa", "apple pay", "barzahlung", "betrag"
    ]

    private static let nonTotalKeywords: [String] = [
        "mwst", "ust", "mehrwertsteuer", "netto", "rückgeld", "wechselgeld",
        "rabatt", "ersparnis", "skonto", "zwischensumme", "subtotal", "tax", "vat", "pfand"
    ]

    private static let dateKeywords: [String] = [
        "kaufdatum", "belegdatum", "rechnungsdatum", "bestelldatum", "datum", "date", "vom"
    ]

    static func parse(lines: [String], referenceDate: Date = Date()) -> OCRResult {
        let cleanedLines = lines
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }

        let rawText = cleanedLines.joined(separator: "\n")
        let merchant = extractMerchant(from: cleanedLines, fullText: rawText)
        let purchaseDate = extractDate(from: cleanedLines, referenceDate: referenceDate)
        let (price, currency) = extractPriceAndCurrency(from: cleanedLines)
        let serialNumber = extractSerialNumber(from: cleanedLines)
        let productName = extractProductName(from: cleanedLines, merchant: merchant)

        return OCRResult(
            rawText: rawText,
            suggestedMerchant: merchant,
            suggestedPurchaseDate: purchaseDate,
            suggestedPrice: price,
            suggestedCurrencyCode: currency,
            suggestedProductName: productName,
            suggestedSerialNumber: serialNumber
        )
    }

    // MARK: - Händler erkennen

    private static func extractMerchant(from lines: [String], fullText: String) -> String? {
        // Zahlungsarten wie „Apple Pay“ entfernen, damit sie nie als Händler „Apple“ erkannt werden.
        let sanitizedHeader = lines.prefix(8)
            .joined(separator: "\n")
            .replacingOccurrences(of: "apple pay", with: "", options: .caseInsensitive)
        let sanitizedFull = fullText
            .replacingOccurrences(of: "apple pay", with: "", options: .caseInsensitive)

        // 1a. Bekannte Händler zuerst im Kopfbereich suchen (höchste Präzision)
        let lowerHeader = sanitizedHeader.lowercased()
        for merchant in knownMerchants {
            if lowerHeader.contains(merchant.lowercased()) {
                return merchant
            }
        }

        // 1b. Danach im gesamten Beleg suchen
        let lowerFullText = sanitizedFull.lowercased()
        for merchant in knownMerchants {
            if lowerFullText.contains(merchant.lowercased()) {
                return merchant
            }
        }

        // 2. Erste saubere Kopfzeile verwenden (ohne Adresse, PLZ, Steuernummer, reine Zahlen)
        let headerCandidates = lines.prefix(6)
        for line in headerCandidates {
            let lower = line.lowercased()
            if line.count < 2 || line.count > 48 { continue }
            if merchantNoisePrefixes.contains(where: { lower.hasPrefix($0) || lower.contains($0) }) { continue }
            // Adresszeilen (5-stellige PLZ oder Straße + Hausnummer) überspringen
            if line.range(of: #"\b\d{5}\b"#, options: .regularExpression) != nil { continue }
            if line.range(of: #"(str\.|straße|strasse|weg|platz|allee)\s*\d+"#, options: [.regularExpression, .caseInsensitive]) != nil { continue }
            // Reine Zahlen / Preise / Daten überspringen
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

        // Muster: dd.MM.yyyy / d.M.yyyy, dd.MM.yy, yyyy-MM-dd, dd/MM/yyyy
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

    // MARK: - Kaufpreis & Währung erkennen

    private static func extractPriceAndCurrency(from lines: [String]) -> (Decimal?, String?) {
        let detectedCurrency = detectCurrency(in: lines.joined(separator: " "))

        // Muster für Geldbeträge: 1.299,99 | 49,95 | 129.00
        let pattern = #"(?<!\d)(\d{1,3}(?:[.,]\d{3})*[.,]\d{2}|\d+[.,]\d{2})(?!\d)"#
        guard let regex = try? NSRegularExpression(pattern: pattern) else {
            return (nil, detectedCurrency)
        }

        var prioritizedCandidates: [Decimal] = []
        var fallbackCandidates: [Decimal] = []

        for (index, line) in lines.enumerated() {
            let lower = line.lowercased()
            let isExcluded = nonTotalKeywords.contains { lower.contains($0) }
            let isTotalLine = totalKeywords.contains { lower.contains($0) } && !isExcluded

            // Manchmal steht "SUMME" in Zeile i und der Betrag direkt in Zeile i+1
            let previousIsTotal: Bool = {
                guard index > 0 else { return false }
                let prevLower = lines[index - 1].lowercased()
                return totalKeywords.contains { prevLower.contains($0) }
                    && !nonTotalKeywords.contains { prevLower.contains($0) }
            }()

            let nsLine = line as NSString
            let matches = regex.matches(in: line, range: NSRange(location: 0, length: nsLine.length))
            for match in matches {
                let raw = nsLine.substring(with: match.range)
                guard let value = CurrencyFormatter.parseDecimal(from: raw),
                      value > 0,
                      value < 1_000_000 else {
                    continue
                }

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
        if text.contains("€") || text.localizedCaseInsensitiveContains("EUR") {
            return "EUR"
        }
        if text.localizedCaseInsensitiveContains("CHF") {
            return "CHF"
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

    // MARK: - Konservativer Produktname-Vorschlag

    private static func extractProductName(from lines: [String], merchant: String?) -> String? {
        // Nur vorschlagen, wenn eine klare Artikel-/Bezeichnungszeile erkennbar ist (lieber leer als Müll).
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
