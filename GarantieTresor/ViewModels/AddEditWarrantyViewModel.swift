import Foundation
import Observation
import PhotosUI
import SwiftData
import SwiftUI
import UIKit

/// Repräsentiert einen noch nicht persistierten oder bereits gespeicherten Anhang im Formular.
struct DraftAttachment: Identifiable {
    let id: UUID
    let existingAttachmentID: UUID?
    let metadata: StoredAttachmentMetadata
    let previewImage: UIImage?
    let isNewlyCreated: Bool
}

/// Garantie-Laufzeit-Presets für schnelle Auswahl im Formular.
enum WarrantyDurationPreset: Hashable, CaseIterable, Identifiable {
    case months6
    case months12
    case months24
    case months36
    case months60
    case custom

    var id: Self { self }

    var months: Int? {
        switch self {
        case .months6:  6
        case .months12: 12
        case .months24: 24
        case .months36: 36
        case .months60: 60
        case .custom:   nil
        }
    }

    var localizedTitle: String {
        switch self {
        case .months6:  String(localized: "6 Monate")
        case .months12: String(localized: "12 Monate")
        case .months24: String(localized: "24 Monate")
        case .months36: String(localized: "36 Monate")
        case .months60: String(localized: "5 Jahre")
        case .custom:   String(localized: "Eigenes Datum")
        }
    }

    static func from(months: Int?) -> WarrantyDurationPreset {
        switch months {
        case 6:  .months6
        case 12: .months12
        case 24: .months24
        case 36: .months36
        case 60: .months60
        default: .custom
        }
    }
}

/// Ergebnis beim gleichzeitigen Anlegen mehrerer erkannter Geräte von einem Sammelbeleg.
enum BatchSaveOutcome: Equatable {
    case saved(count: Int)
    case paywallRequired
    case failed
}

/// ViewModel für das Erstellen und Bearbeiten eines Belegs inkl. Kamera-Scan, Foto-/PDF-Import und OCR.
@MainActor
@Observable
final class AddEditWarrantyViewModel {
    let existingItem: WarrantyItem?

    // Formularfelder
    var productName: String = ""
    var category: WarrantyCategory = .electronics
    var merchantName: String = ""
    var purchaseDate: Date = Date()
    var durationPreset: WarrantyDurationPreset = .months24
    var customWarrantyEndDate: Date = Date().addingMonths(24)

    var hasReturnDeadline: Bool = false
    var returnDeadline: Date = Date().addingDays(14)

    var priceInput: String = ""
    var currencyCode: String = Locale.current.currency?.identifier ?? "EUR"
    var serialNumber: String = ""
    var notes: String = ""

    // Erinnerungen
    var remindersEnabled: Bool = true
    var selectedReminderOffsets: Set<Int> = [30, 7, 1]
    var returnReminderEnabled: Bool = true

    // Anhänge & OCR
    var attachments: [DraftAttachment] = []
    private var attachmentsMarkedForDeletion: [(fileName: String, thumbName: String?)] = []
    var ocrExtractedText: String = ""
    var ocrSuggestion: OCRResult? = nil
    var detectedLineItems: [DetectedReceiptLineItem] = []
    var isProcessingDocument: Bool = false
    var isSaving: Bool = false
    private(set) var didSave: Bool = false
    var activeError: AppError? = nil

    static let availableReminderOffsets: [Int] = [60, 30, 14, 7, 1]

    var isEditing: Bool { existingItem != nil }

    var effectiveWarrantyEndDate: Date {
        if let months = durationPreset.months {
            return purchaseDate.addingMonths(months)
        }
        return customWarrantyEndDate
    }

    var canSave: Bool {
        !productName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && !isSaving && !isProcessingDocument
    }

    init(existingItem: WarrantyItem? = nil, fileStorage: FileStorageService) {
        self.existingItem = existingItem

        if let item = existingItem {
            self.productName = item.productName
            self.category = item.category
            self.merchantName = item.merchantName
            self.purchaseDate = item.purchaseDate
            self.durationPreset = WarrantyDurationPreset.from(months: item.warrantyDurationMonths)
            self.customWarrantyEndDate = item.warrantyEndDate
            if let deadline = item.returnDeadline {
                self.hasReturnDeadline = true
                self.returnDeadline = deadline
            }
            if let amount = item.priceAmount {
                self.priceInput = amount.formatted(.number.precision(.fractionLength(2)))
            }
            self.currencyCode = item.currencyCode
            self.serialNumber = item.serialNumber
            self.notes = item.notes
            self.ocrExtractedText = item.ocrExtractedText
            self.remindersEnabled = item.remindersEnabled
            self.selectedReminderOffsets = Set(item.reminderOffsetsDays)
            self.returnReminderEnabled = item.returnReminderEnabled

            self.attachments = item.sortedAttachments.map { att in
                let thumb = fileStorage.loadThumbnail(
                    thumbnailFileName: att.thumbnailFileName,
                    originalFileName: att.fileName,
                    fileType: att.fileType,
                    fallbackSyncedData: att.syncedFileData
                )
                return DraftAttachment(
                    id: att.id,
                    existingAttachmentID: att.id,
                    metadata: StoredAttachmentMetadata(
                        fileName: att.fileName,
                        thumbnailFileName: att.thumbnailFileName,
                        fileType: att.fileType,
                        fileSizeBytes: att.fileSizeBytes,
                        title: att.title,
                        sortOrder: att.sortOrder
                    ),
                    previewImage: thumb,
                    isNewlyCreated: false
                )
            }
        } else {
            // Standardwerte aus den Nutzer-Einstellungen übernehmen
            let defaultMonths = UserDefaults.standard.integer(forKey: AppConfiguration.DefaultsKey.defaultWarrantyMonths)
            let resolvedMonths = defaultMonths > 0 ? defaultMonths : AppConfiguration.defaultWarrantyMonths
            self.durationPreset = WarrantyDurationPreset.from(months: resolvedMonths)
            self.customWarrantyEndDate = Date().addingMonths(resolvedMonths)

            let defaultOffsetsCSV = UserDefaults.standard.string(forKey: AppConfiguration.DefaultsKey.defaultReminderOffsetsCSV)
                ?? WarrantyItem.encodeReminderOffsets(AppConfiguration.defaultReminderOffsetsDays)
            let parsedOffsets = WarrantyItem.decodeReminderOffsets(defaultOffsetsCSV)
            self.selectedReminderOffsets = Set(parsedOffsets.isEmpty ? AppConfiguration.defaultReminderOffsetsDays : parsedOffsets)
        }
    }

    // MARK: - Dokumenten-Import & OCR

    func handleScannedImages(_ images: [UIImage], services: AppServices) async {
        guard !images.isEmpty else { return }
        isProcessingDocument = true
        defer { isProcessingDocument = false }

        do {
            for image in images {
                let order = attachments.count
                let title = String(localized: "Scan Seite \(order + 1)")
                let meta = try await services.fileStorage.saveImage(image, title: title, sortOrder: order)
                let thumb = services.fileStorage.loadThumbnail(
                    thumbnailFileName: meta.thumbnailFileName,
                    originalFileName: meta.fileName,
                    fileType: .jpeg
                )
                attachments.append(
                    DraftAttachment(
                        id: UUID(),
                        existingAttachmentID: nil,
                        metadata: meta,
                        previewImage: thumb,
                        isNewlyCreated: true
                    )
                )
            }

            let ocrResult = try await services.ocr.recognizeText(inImages: images)
            handleOCRResult(ocrResult)
        } catch let error as AppError {
            activeError = error
        } catch {
            activeError = .storageFailed(error.localizedDescription)
        }
    }

    func handleSelectedPhotos(_ pickerItems: [PhotosPickerItem], services: AppServices) async {
        guard !pickerItems.isEmpty else { return }
        isProcessingDocument = true
        defer { isProcessingDocument = false }

        var loadedImages: [UIImage] = []

        do {
            for pickerItem in pickerItems {
                guard let data = try await pickerItem.loadTransferable(type: Data.self),
                      let image = UIImage(data: data) else {
                    continue
                }
                loadedImages.append(image)

                let order = attachments.count
                let title = String(localized: "Foto \(order + 1)")
                let meta = try await services.fileStorage.saveImage(image, title: title, sortOrder: order)
                let thumb = services.fileStorage.loadThumbnail(
                    thumbnailFileName: meta.thumbnailFileName,
                    originalFileName: meta.fileName,
                    fileType: .jpeg
                )
                attachments.append(
                    DraftAttachment(
                        id: UUID(),
                        existingAttachmentID: nil,
                        metadata: meta,
                        previewImage: thumb,
                        isNewlyCreated: true
                    )
                )
            }

            if !loadedImages.isEmpty {
                let ocrResult = try await services.ocr.recognizeText(inImages: loadedImages)
                handleOCRResult(ocrResult)
            }
        } catch let error as AppError {
            activeError = error
        } catch {
            activeError = .storageFailed(error.localizedDescription)
        }
    }

    func handleImportedPDF(url: URL, services: AppServices) async {
        isProcessingDocument = true
        defer { isProcessingDocument = false }

        do {
            let order = attachments.count
            let meta = try await services.fileStorage.savePDF(from: url, sortOrder: order)
            let thumb = services.fileStorage.loadThumbnail(
                thumbnailFileName: meta.thumbnailFileName,
                originalFileName: meta.fileName,
                fileType: .pdf
            )
            attachments.append(
                DraftAttachment(
                    id: UUID(),
                    existingAttachmentID: nil,
                    metadata: meta,
                    previewImage: thumb,
                    isNewlyCreated: true
                )
            )

            let savedURL = services.fileStorage.fileURL(for: meta.fileName)
            let ocrResult = try await services.ocr.recognizeText(inPDFAt: savedURL)
            handleOCRResult(ocrResult)
        } catch let error as AppError {
            activeError = error
        } catch {
            activeError = .storageFailed(error.localizedDescription)
        }
    }

    private func handleOCRResult(_ result: OCRResult) {
        if !result.rawText.isEmpty {
            if ocrExtractedText.isEmpty {
                ocrExtractedText = result.rawText
            } else {
                ocrExtractedText += "\n\n" + result.rawText
            }
        }

        guard result.hasAnySuggestion else { return }

        ocrSuggestion = result
        detectedLineItems = result.detectedLineItems

        // Gemeinsame Kopfdaten (Händler, Kaufdatum, Währung) direkt automatisch vorbelegen
        if let merchant = result.suggestedMerchant,
           merchantName.trimmingCharacters(in: .whitespaces).isEmpty {
            merchantName = merchant
        }
        if let currency = result.suggestedCurrencyCode {
            currencyCode = currency
        }
        if let date = result.suggestedPurchaseDate, !isEditing {
            purchaseDate = date
            synchronizeDatesWithPurchaseDate()
        }

        // Bei Einzelbeleg ALLE erkannten Produktdaten (Name, Einzelpreis, Garantie, Kategorie, S/N)
        // direkt automatisch in noch leere Felder übernehmen!
        if !result.hasMultipleItems {
            if let product = result.suggestedProductName,
               productName.trimmingCharacters(in: .whitespaces).isEmpty {
                productName = product
            }
            if let firstCategory = result.detectedLineItems.first?.suggestedCategory,
               firstCategory != .other,
               !isEditing {
                category = firstCategory
            }
            if let price = result.suggestedPrice,
               priceInput.trimmingCharacters(in: .whitespaces).isEmpty {
                priceInput = price.formatted(.number.precision(.fractionLength(2)))
            }
            if let months = result.suggestedWarrantyMonths {
                applyWarrantyDuration(months: months)
            }
            if let serial = result.suggestedSerialNumber,
               serialNumber.trimmingCharacters(in: .whitespaces).isEmpty {
                serialNumber = serial
            }
        }
    }

    func applyWarrantyDuration(months: Int) {
        let preset = WarrantyDurationPreset.from(months: months)
        durationPreset = preset
        customWarrantyEndDate = purchaseDate.addingMonths(months)
    }

    func toggleDetectedLineItem(_ id: UUID) {
        guard let idx = detectedLineItems.firstIndex(where: { $0.id == id }) else { return }
        detectedLineItems[idx].isSelected.toggle()
    }

    func updateDetectedItemName(_ id: UUID, name: String) {
        guard let idx = detectedLineItems.firstIndex(where: { $0.id == id }) else { return }
        detectedLineItems[idx].productName = name
    }

    func updateDetectedItemWarranty(_ id: UUID, months: Int?) {
        guard let idx = detectedLineItems.firstIndex(where: { $0.id == id }) else { return }
        detectedLineItems[idx].warrantyMonths = months
    }

    /// Analysiert den bereits erkannten Belegtext erneut (z. B. falls das Banner ausgeblendet wurde).
    func reparseExtractedText() {
        let lines = ocrExtractedText
            .components(separatedBy: .newlines)
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
        guard !lines.isEmpty else { return }
        let parsed = ReceiptTextParser.parse(lines: lines)
        ocrSuggestion = parsed
        detectedLineItems = parsed.detectedLineItems
    }

    /// Übernimmt genau ein ausgewähltes Gerät aus einem Sammelbeleg ins Formular (mit dessen Einzelpreis & Garantie).
    func applySingleDetectedItem(_ item: DetectedReceiptLineItem) {
        productName = item.productName
        if item.suggestedCategory != .other {
            category = item.suggestedCategory
        }
        if let price = item.price {
            priceInput = price.formatted(.number.precision(.fractionLength(2)))
        }
        if let months = item.warrantyMonths ?? ocrSuggestion?.suggestedWarrantyMonths {
            applyWarrantyDuration(months: months)
        }
        if let serial = item.serialNumber {
            serialNumber = serial
        }
        if let merchant = ocrSuggestion?.suggestedMerchant,
           merchantName.trimmingCharacters(in: .whitespaces).isEmpty {
            merchantName = merchant
        }
        if let date = ocrSuggestion?.suggestedPurchaseDate {
            purchaseDate = date
            if let months = item.warrantyMonths ?? ocrSuggestion?.suggestedWarrantyMonths {
                applyWarrantyDuration(months: months)
            } else {
                synchronizeDatesWithPurchaseDate()
            }
        }
        if let currency = ocrSuggestion?.suggestedCurrencyCode {
            currencyCode = currency
        }
        ocrSuggestion = nil
        detectedLineItems = []
    }

    /// Übernimmt die erkannten OCR-Vorschläge in leere bzw. relevante Formularfelder (Einzelbeleg).
    func applyOCRSuggestions(overwriteExisting: Bool = false) {
        guard let suggestion = ocrSuggestion else { return }

        if let merchant = suggestion.suggestedMerchant,
           overwriteExisting || merchantName.trimmingCharacters(in: .whitespaces).isEmpty {
            merchantName = merchant
        }
        if let product = suggestion.suggestedProductName,
           overwriteExisting || productName.trimmingCharacters(in: .whitespaces).isEmpty {
            productName = product
        }
        if let firstCategory = suggestion.detectedLineItems.first?.suggestedCategory,
           firstCategory != .other {
            category = firstCategory
        }
        if let date = suggestion.suggestedPurchaseDate {
            purchaseDate = date
            synchronizeDatesWithPurchaseDate()
        }
        if let months = suggestion.suggestedWarrantyMonths {
            applyWarrantyDuration(months: months)
        }
        if let price = suggestion.suggestedPrice,
           overwriteExisting || priceInput.trimmingCharacters(in: .whitespaces).isEmpty {
            priceInput = price.formatted(.number.precision(.fractionLength(2)))
        }
        if let currency = suggestion.suggestedCurrencyCode {
            currencyCode = currency
        }
        if let serial = suggestion.suggestedSerialNumber,
           overwriteExisting || serialNumber.trimmingCharacters(in: .whitespaces).isEmpty {
            serialNumber = serial
        }

        ocrSuggestion = nil
        detectedLineItems = []
    }

    func dismissOCRSuggestion() {
        ocrSuggestion = nil
        detectedLineItems = []
    }

    /// Legt für alle ausgewählten Geräte eines Sammelbelegs jeweils einen eigenen `WarrantyItem`-Eintrag
    /// mit individuellem Preis, eigener erkannter Garantiedauer und eigener Belegkopie an.
    func saveSelectedBatchItems(
        modelContext: ModelContext,
        services: AppServices,
        storeKit: StoreKitService,
        existingTotalCount: Int
    ) async -> BatchSaveOutcome {
        let selectedItems = detectedLineItems.filter {
            $0.isSelected && !$0.productName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        }
        guard !selectedItems.isEmpty else { return .failed }

        if !storeKit.isProUnlocked && (existingTotalCount + selectedItems.count > AppConfiguration.freeItemLimit) {
            return .paywallRequired
        }

        isSaving = true
        defer { isSaving = false }

        let resolvedMerchant = (merchantName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            ? (ocrSuggestion?.suggestedMerchant ?? "")
            : merchantName.trimmingCharacters(in: .whitespacesAndNewlines))
        let resolvedPurchaseDate = ocrSuggestion?.suggestedPurchaseDate ?? purchaseDate
        let resolvedCurrency = ocrSuggestion?.suggestedCurrencyCode ?? currencyCode
        let resolvedReturnDeadline = hasReturnDeadline ? returnDeadline : nil
        let sortedOffsets = Array(selectedReminderOffsets).sorted(by: >)
        let fallbackMonths = ocrSuggestion?.suggestedWarrantyMonths
            ?? durationPreset.months
            ?? AppConfiguration.defaultWarrantyMonths

        var createdItems: [WarrantyItem] = []

        for (itemIndex, detected) in selectedItems.enumerated() {
            let itemMonths = detected.warrantyMonths ?? fallbackMonths
            let itemEndDate = resolvedPurchaseDate.addingMonths(itemMonths)

            let newItem = WarrantyItem(
                productName: detected.productName.trimmingCharacters(in: .whitespacesAndNewlines),
                category: detected.suggestedCategory,
                merchantName: resolvedMerchant,
                purchaseDate: resolvedPurchaseDate,
                warrantyDurationMonths: itemMonths,
                warrantyEndDate: itemEndDate,
                returnDeadline: resolvedReturnDeadline,
                priceAmount: detected.price,
                currencyCode: resolvedCurrency,
                serialNumber: detected.serialNumber ?? "",
                notes: notes.trimmingCharacters(in: .whitespacesAndNewlines),
                ocrExtractedText: ocrExtractedText,
                remindersEnabled: remindersEnabled,
                reminderOffsetsDays: sortedOffsets,
                returnReminderEnabled: returnReminderEnabled
            )
            modelContext.insert(newItem)

            // Belegdateien anhängen: Eintrag #0 nutzt die Originaldateien, Einträge #1..N bekommen
            // unabhängige Kopien, damit späteres Löschen eines Geräts keinen anderen Beleg zerstört.
            for (attIndex, draft) in attachments.enumerated() {
                let effectiveMeta: StoredAttachmentMetadata
                if itemIndex == 0 {
                    effectiveMeta = draft.metadata
                } else if let copy = services.fileStorage.duplicateAttachmentFile(from: draft.metadata) {
                    effectiveMeta = copy
                } else {
                    continue
                }

                let syncedData = services.fileStorage.loadRawDataForCloudSync(fileName: effectiveMeta.fileName)
                let attachment = ReceiptAttachment(
                    fileName: effectiveMeta.fileName,
                    thumbnailFileName: effectiveMeta.thumbnailFileName,
                    fileType: effectiveMeta.fileType,
                    title: effectiveMeta.title,
                    fileSizeBytes: effectiveMeta.fileSizeBytes,
                    sortOrder: attIndex,
                    syncedFileData: syncedData
                )
                attachment.warrantyItem = newItem
                if newItem.attachments == nil {
                    newItem.attachments = [attachment]
                } else {
                    newItem.attachments?.append(attachment)
                }
            }

            createdItems.append(newItem)
        }

        do {
            try modelContext.save()
        } catch {
            activeError = .storageFailed(error.localizedDescription)
            return .failed
        }

        if remindersEnabled || (hasReturnDeadline && returnReminderEnabled) {
            let status = await services.notifications.authorizationStatus()
            if status == .notDetermined {
                _ = try? await services.notifications.requestAuthorization()
            }
        }
        for created in createdItems {
            let snapshot = WarrantyReminderSnapshot(item: created)
            await services.notifications.rescheduleNotifications(for: snapshot)
        }

        didSave = true
        return .saved(count: createdItems.count)
    }

    // MARK: - Anhänge verwalten & Aufräumen bei Abbruch

    func removeAttachment(_ draft: DraftAttachment, services: AppServices) {
        attachments.removeAll { $0.id == draft.id }
        if draft.isNewlyCreated {
            services.fileStorage.deleteFiles(
                fileName: draft.metadata.fileName,
                thumbnailFileName: draft.metadata.thumbnailFileName
            )
        } else {
            attachmentsMarkedForDeletion.append((draft.metadata.fileName, draft.metadata.thumbnailFileName))
        }
    }

    /// Stellt sicher, dass Enddatum und Rückgabefrist nie vor dem Kaufdatum liegen.
    func synchronizeDatesWithPurchaseDate() {
        if let months = durationPreset.months {
            customWarrantyEndDate = purchaseDate.addingMonths(months)
        } else if customWarrantyEndDate < purchaseDate {
            customWarrantyEndDate = purchaseDate
        }
        if returnDeadline < purchaseDate {
            returnDeadline = purchaseDate.addingDays(14)
        }
    }

    /// Entfernt neu erzeugte, aber nicht gespeicherte Dateien, falls das Sheet verworfen wird.
    func cleanupUnsavedFiles(services: AppServices) {
        guard !didSave else { return }
        for draft in attachments where draft.isNewlyCreated {
            services.fileStorage.deleteFiles(
                fileName: draft.metadata.fileName,
                thumbnailFileName: draft.metadata.thumbnailFileName
            )
        }
    }

    func toggleReminderOffset(_ days: Int) {
        if selectedReminderOffsets.contains(days) {
            selectedReminderOffsets.remove(days)
        } else {
            selectedReminderOffsets.insert(days)
        }
    }

    // MARK: - Speichern

    @discardableResult
    func save(modelContext: ModelContext, services: AppServices) async -> Bool {
        let trimmedProduct = productName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedProduct.isEmpty else { return false }

        isSaving = true
        defer { isSaving = false }

        let parsedPrice = CurrencyFormatter.parseDecimal(from: priceInput)
        let resolvedEndDate = effectiveWarrantyEndDate
        let resolvedReturnDeadline = hasReturnDeadline ? returnDeadline : nil
        let sortedOffsets = Array(selectedReminderOffsets).sorted(by: >)

        let targetItem: WarrantyItem
        if let existingItem {
            targetItem = existingItem
            targetItem.productName = trimmedProduct
            targetItem.category = category
            targetItem.merchantName = merchantName.trimmingCharacters(in: .whitespacesAndNewlines)
            targetItem.purchaseDate = purchaseDate
            targetItem.warrantyDurationMonths = durationPreset.months
            targetItem.warrantyEndDate = resolvedEndDate
            targetItem.returnDeadline = resolvedReturnDeadline
            targetItem.priceAmount = parsedPrice
            targetItem.currencyCode = currencyCode
            targetItem.serialNumber = serialNumber.trimmingCharacters(in: .whitespacesAndNewlines)
            targetItem.notes = notes.trimmingCharacters(in: .whitespacesAndNewlines)
            targetItem.ocrExtractedText = ocrExtractedText
            targetItem.remindersEnabled = remindersEnabled
            targetItem.reminderOffsetsDays = sortedOffsets
            targetItem.returnReminderEnabled = returnReminderEnabled
            targetItem.updatedAt = Date()

            // Entfernte Anhänge aus SwiftData löschen
            let keptIDs = Set(attachments.compactMap(\.existingAttachmentID))
            for att in existingItem.sortedAttachments where !keptIDs.contains(att.id) {
                modelContext.delete(att)
            }
        } else {
            targetItem = WarrantyItem(
                productName: trimmedProduct,
                category: category,
                merchantName: merchantName.trimmingCharacters(in: .whitespacesAndNewlines),
                purchaseDate: purchaseDate,
                warrantyDurationMonths: durationPreset.months,
                warrantyEndDate: resolvedEndDate,
                returnDeadline: resolvedReturnDeadline,
                priceAmount: parsedPrice,
                currencyCode: currencyCode,
                serialNumber: serialNumber.trimmingCharacters(in: .whitespacesAndNewlines),
                notes: notes.trimmingCharacters(in: .whitespacesAndNewlines),
                ocrExtractedText: ocrExtractedText,
                remindersEnabled: remindersEnabled,
                reminderOffsetsDays: sortedOffsets,
                returnReminderEnabled: returnReminderEnabled
            )
            modelContext.insert(targetItem)
        }

        // Neue Anhänge verknüpfen & Reihenfolge aktualisieren
        for (index, draft) in attachments.enumerated() {
            if draft.isNewlyCreated {
                let syncedData = services.fileStorage.loadRawDataForCloudSync(fileName: draft.metadata.fileName)
                let attachment = ReceiptAttachment(
                    fileName: draft.metadata.fileName,
                    thumbnailFileName: draft.metadata.thumbnailFileName,
                    fileType: draft.metadata.fileType,
                    title: draft.metadata.title,
                    fileSizeBytes: draft.metadata.fileSizeBytes,
                    sortOrder: index,
                    syncedFileData: syncedData
                )
                attachment.warrantyItem = targetItem
                if targetItem.attachments == nil {
                    targetItem.attachments = [attachment]
                } else {
                    targetItem.attachments?.append(attachment)
                }
            } else if let existingAtt = targetItem.attachments?.first(where: { $0.id == draft.existingAttachmentID }) {
                existingAtt.sortOrder = index
            }
        }

        do {
            try modelContext.save()
        } catch {
            activeError = .storageFailed(error.localizedDescription)
            return false
        }

        // Gelöschte Dateien erst nach erfolgreichem DB-Save entfernen
        for (fileName, thumbName) in attachmentsMarkedForDeletion {
            services.fileStorage.deleteFiles(fileName: fileName, thumbnailFileName: thumbName)
        }
        attachmentsMarkedForDeletion.removeAll()

        // Lokale Erinnerungen anfragen & planen
        if remindersEnabled || (hasReturnDeadline && returnReminderEnabled) {
            let status = await services.notifications.authorizationStatus()
            if status == .notDetermined {
                _ = try? await services.notifications.requestAuthorization()
            }
        }
        let snapshot = WarrantyReminderSnapshot(item: targetItem)
        await services.notifications.rescheduleNotifications(for: snapshot)

        didSave = true
        return true
    }
}
