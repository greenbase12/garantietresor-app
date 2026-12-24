import Foundation
import PDFKit
import UIKit

/// Exportiert einzelne Garantiefälle als versandfertiges PDF (Deckblatt + Belegseiten)
/// sowie alle Einträge als strukturiertes JSON-Backup.
final class ExportService: Sendable {

    // MARK: - Garantiefall-PDF (Deckblatt + angehängte Belege)

    @MainActor
    func createClaimPDF(
        for item: WarrantyItem,
        fileStorage: FileStorageService
    ) throws -> URL {
        let coverData = renderSummaryCoverPage(for: item)
        guard let outputDocument = PDFDocument(data: coverData) else {
            throw AppError.exportFailed(String(localized: "PDF-Deckblatt konnte nicht erstellt werden."))
        }

        // Alle Beleg-Anhänge (Bilder & PDFs) direkt hinter das Deckblatt hängen
        for attachment in item.sortedAttachments {
            switch attachment.fileType {
            case .jpeg:
                if let image = fileStorage.loadImage(fileName: attachment.fileName, fallbackSyncedData: attachment.syncedFileData),
                   let page = PDFPage(image: image) {
                    outputDocument.insert(page, at: outputDocument.pageCount)
                }
            case .pdf:
                if let attachedPDF = fileStorage.loadPDFDocument(fileName: attachment.fileName, fallbackSyncedData: attachment.syncedFileData) {
                    for index in 0..<attachedPDF.pageCount {
                        if let page = attachedPDF.page(at: index) {
                            outputDocument.insert(page, at: outputDocument.pageCount)
                        }
                    }
                }
            }
        }

        let safeName = sanitizedFileName(item.productName.isEmpty ? "Garantiebeleg" : item.productName)
        let exportURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("\(safeName)_Garantie.pdf")

        guard outputDocument.write(to: exportURL) else {
            throw AppError.exportFailed(String(localized: "PDF-Datei konnte nicht geschrieben werden."))
        }
        return exportURL
    }

    /// Erzeugt eine kompakte Text-Zusammenfassung zum schnellen Teilen (z. B. per Mail/Nachricht).
    @MainActor
    func createPlainTextSummary(for item: WarrantyItem) -> String {
        let dateFormatter = DateFormatter()
        dateFormatter.dateStyle = .medium
        dateFormatter.timeStyle = .none

        var lines: [String] = [
            "\(AppConfiguration.appName) – \(item.productName)",
            "----------------------------------------",
            "\(String(localized: "Kategorie")): \(item.category.localizedTitle)"
        ]

        if !item.merchantName.isEmpty {
            lines.append("\(String(localized: "Händler")): \(item.merchantName)")
        }
        lines.append("\(String(localized: "Kaufdatum")): \(dateFormatter.string(from: item.purchaseDate))")
        lines.append("\(String(localized: "Garantie bis")): \(dateFormatter.string(from: item.warrantyEndDate)) (\(item.remainingDaysLabel()))")

        if let returnDeadline = item.returnDeadline {
            lines.append("\(String(localized: "Rückgabefrist")): \(dateFormatter.string(from: returnDeadline))")
        }
        if let price = item.formattedPrice {
            lines.append("\(String(localized: "Kaufpreis")): \(price)")
        }
        if !item.serialNumber.isEmpty {
            lines.append("\(String(localized: "Seriennummer")): \(item.serialNumber)")
        }
        if !item.notes.isEmpty {
            lines.append("\(String(localized: "Notizen")): \(item.notes)")
        }

        return lines.joined(separator: "\n")
    }

    // MARK: - JSON-Backup aller Metadaten

    @MainActor
    func createBackupJSON(for items: [WarrantyItem]) throws -> URL {
        let backupPayload = WarrantyBackupDocument(
            exportedAt: Date(),
            appVersion: Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "1.0",
            items: items.map { item in
                WarrantyBackupItem(
                    id: item.id,
                    productName: item.productName,
                    category: item.categoryRaw,
                    merchantName: item.merchantName,
                    purchaseDate: item.purchaseDate,
                    warrantyDurationMonths: item.warrantyDurationMonths,
                    warrantyEndDate: item.warrantyEndDate,
                    returnDeadline: item.returnDeadline,
                    priceAmount: item.priceAmount,
                    currencyCode: item.currencyCode,
                    serialNumber: item.serialNumber,
                    notes: item.notes,
                    reminderOffsetsDays: item.reminderOffsetsDays,
                    attachmentFileNames: item.sortedAttachments.map(\.fileName)
                )
            }
        )

        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        encoder.dateEncodingStrategy = .iso8601

        do {
            let data = try encoder.encode(backupPayload)
            let formatter = DateFormatter()
            formatter.dateFormat = "yyyy-MM-dd"
            let dateStamp = formatter.string(from: Date())
            let url = FileManager.default.temporaryDirectory
                .appendingPathComponent("GarantieTresor_Backup_\(dateStamp).json")
            try data.write(to: url, options: .atomic)
            return url
        } catch {
            throw AppError.exportFailed(error.localizedDescription)
        }
    }

    // MARK: - A4 Deckblatt rendern

    @MainActor
    private func renderSummaryCoverPage(for item: WarrantyItem) -> Data {
        let pageRect = CGRect(x: 0, y: 0, width: 595.2, height: 841.8) // DIN A4 @ 72 DPI
        let renderer = UIGraphicsPDFRenderer(bounds: pageRect)

        let dateFormatter = DateFormatter()
        dateFormatter.dateStyle = .long
        dateFormatter.timeStyle = .none

        return renderer.pdfData { context in
            context.beginPage()

            let margin: CGFloat = 48
            var y: CGFloat = 52
            let contentWidth = pageRect.width - margin * 2

            // Explizite Druckfarben verwenden (nicht UIColor.label), damit der PDF-Export
            // auch im Dark Mode lesbar schwarz auf weiß gerendert wird.
            let titleAttrs: [NSAttributedString.Key: Any] = [
                .font: UIFont.systemFont(ofSize: 22, weight: .bold),
                .foregroundColor: UIColor.black
            ]
            let subtitleAttrs: [NSAttributedString.Key: Any] = [
                .font: UIFont.systemFont(ofSize: 12, weight: .medium),
                .foregroundColor: UIColor.darkGray
            ]
            let labelAttrs: [NSAttributedString.Key: Any] = [
                .font: UIFont.systemFont(ofSize: 12, weight: .semibold),
                .foregroundColor: UIColor.darkGray
            ]
            let valueAttrs: [NSAttributedString.Key: Any] = [
                .font: UIFont.systemFont(ofSize: 13, weight: .regular),
                .foregroundColor: UIColor.black
            ]

            // Header
            let header = "\(AppConfiguration.appName) – \(String(localized: "Garantie-Nachweis"))"
            header.draw(in: CGRect(x: margin, y: y, width: contentWidth, height: 20), withAttributes: subtitleAttrs)
            y += 24

            let productTitle = item.productName.isEmpty ? String(localized: "Unbenanntes Produkt") : item.productName
            let titleHeight = Self.measureHeight(of: productTitle, width: contentWidth, attributes: titleAttrs)
            productTitle.draw(in: CGRect(x: margin, y: y, width: contentWidth, height: titleHeight), withAttributes: titleAttrs)
            y += titleHeight + 14

            // Trennlinie
            let linePath = UIBezierPath()
            linePath.move(to: CGPoint(x: margin, y: y))
            linePath.addLine(to: CGPoint(x: pageRect.width - margin, y: y))
            UIColor(white: 0.82, alpha: 1.0).setStroke()
            linePath.lineWidth = 1
            linePath.stroke()
            y += 20

            // Metadaten-Tabelle
            var rows: [(String, String)] = [
                (String(localized: "Kategorie"), item.category.localizedTitle),
                (String(localized: "Händler"), item.merchantName.isEmpty ? "–" : item.merchantName),
                (String(localized: "Kaufdatum"), dateFormatter.string(from: item.purchaseDate)),
                (String(localized: "Garantie bis"), "\(dateFormatter.string(from: item.warrantyEndDate)) (\(item.remainingDaysLabel()))"),
                (String(localized: "Status"), item.status().localizedTitle)
            ]

            if let returnDeadline = item.returnDeadline {
                rows.append((String(localized: "Rückgabefrist"), dateFormatter.string(from: returnDeadline)))
            }
            if let price = item.formattedPrice {
                rows.append((String(localized: "Kaufpreis"), price))
            }
            if !item.serialNumber.isEmpty {
                rows.append((String(localized: "Seriennummer"), item.serialNumber))
            }

            let labelWidth: CGFloat = 150
            let valueWidth = contentWidth - labelWidth
            for (label, value) in rows {
                let rowHeight = max(
                    22,
                    Self.measureHeight(of: value, width: valueWidth, attributes: valueAttrs)
                )
                label.draw(in: CGRect(x: margin, y: y, width: labelWidth, height: rowHeight), withAttributes: labelAttrs)
                value.draw(in: CGRect(x: margin + labelWidth, y: y, width: valueWidth, height: rowHeight), withAttributes: valueAttrs)
                y += rowHeight + 8
            }

            // Notizen
            if !item.notes.isEmpty {
                y += 12
                String(localized: "Notizen").draw(
                    in: CGRect(x: margin, y: y, width: contentWidth, height: 20),
                    withAttributes: labelAttrs
                )
                y += 22
                let availableNotesHeight = max(60, pageRect.height - 64 - y)
                let notesRect = CGRect(x: margin, y: y, width: contentWidth, height: availableNotesHeight)
                item.notes.draw(in: notesRect, withAttributes: valueAttrs)
            }

            // Footer
            let footer = String(localized: "Erstellt am \(dateFormatter.string(from: Date())) mit \(AppConfiguration.appName)")
            footer.draw(
                in: CGRect(x: margin, y: pageRect.height - 44, width: contentWidth, height: 18),
                withAttributes: subtitleAttrs
            )
        }
    }

    private static func measureHeight(
        of text: String,
        width: CGFloat,
        attributes: [NSAttributedString.Key: Any]
    ) -> CGFloat {
        let rect = (text as NSString).boundingRect(
            with: CGSize(width: width, height: .greatestFiniteMagnitude),
            options: [.usesLineFragmentOrigin, .usesFontLeading],
            attributes: attributes,
            context: nil
        )
        return ceil(rect.height)
    }

    private func sanitizedFileName(_ input: String) -> String {
        let allowed = CharacterSet.alphanumerics.union(CharacterSet(charactersIn: "-_"))
        let cleaned = input.unicodeScalars.map { allowed.contains($0) ? Character($0) : "_" }
        return String(cleaned.prefix(40))
    }
}

// MARK: - Backup-DTOs

private struct WarrantyBackupDocument: Codable {
    let exportedAt: Date
    let appVersion: String
    let items: [WarrantyBackupItem]
}

private struct WarrantyBackupItem: Codable {
    let id: UUID
    let productName: String
    let category: String
    let merchantName: String
    let purchaseDate: Date
    let warrantyDurationMonths: Int?
    let warrantyEndDate: Date
    let returnDeadline: Date?
    let priceAmount: Decimal?
    let currencyCode: String
    let serialNumber: String
    let notes: String
    let reminderOffsetsDays: [Int]
    let attachmentFileNames: [String]
}
