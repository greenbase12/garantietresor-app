import Foundation
import PDFKit
import UIKit

/// Metadaten einer erfolgreich im App-Container gespeicherten Datei.
struct StoredAttachmentMetadata: Sendable {
    let fileName: String
    let thumbnailFileName: String?
    let fileType: AttachmentFileType
    let fileSizeBytes: Int64
    let title: String
    let sortOrder: Int
}

/// Verwaltet komprimierte Bilder, PDFs und Thumbnails lokal im App-Container
/// (`Application Support/GarantieTresor/...`), statt große Blobs in SwiftData zu speichern.
final class FileStorageService: Sendable {
    private let attachmentsDirectoryURL: URL
    private let thumbnailsDirectoryURL: URL
    /// Thread-sicherer RAM-Cache für Thumbnails (verhindert Disk-I/O auf dem Main Thread beim Scrollen)
    nonisolated(unsafe) private let thumbnailCache: NSCache<NSString, UIImage> = {
        let cache = NSCache<NSString, UIImage>()
        cache.countLimit = 120
        return cache
    }()

    init(baseDirectory: URL? = nil) {
        let root: URL
        if let baseDirectory {
            root = baseDirectory
        } else {
            let appSupport = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
                ?? FileManager.default.temporaryDirectory
            root = appSupport.appendingPathComponent(AppConfiguration.appName, isDirectory: true)
        }

        self.attachmentsDirectoryURL = root.appendingPathComponent("Attachments", isDirectory: true)
        self.thumbnailsDirectoryURL = root.appendingPathComponent("Thumbnails", isDirectory: true)

        try? ensureDirectoriesExist()
    }

    // MARK: - Verzeichnis-Setup

    private func ensureDirectoriesExist() throws {
        let fm = FileManager.default
        if !fm.fileExists(atPath: attachmentsDirectoryURL.path) {
            try fm.createDirectory(at: attachmentsDirectoryURL, withIntermediateDirectories: true)
        }
        if !fm.fileExists(atPath: thumbnailsDirectoryURL.path) {
            try fm.createDirectory(at: thumbnailsDirectoryURL, withIntermediateDirectories: true)
        }

        // Thumbnails sind abgeleitete Caches -> vom iCloud-Gerätebackup ausschließen.
        // Originale in Attachments bleiben bewusst im Gerätebackup erhalten.
        var thumbURL = thumbnailsDirectoryURL
        var resourceValues = URLResourceValues()
        resourceValues.isExcludedFromBackup = true
        try? thumbURL.setResourceValues(resourceValues)
    }

    // MARK: - Speichern (Bild)

    /// Skaliert ein Bild auf max. 1800 px, komprimiert als JPEG und erzeugt ein Thumbnail.
    func saveImage(
        _ image: UIImage,
        title: String = "",
        sortOrder: Int = 0
    ) async throws -> StoredAttachmentMetadata {
        try await Task.detached(priority: .userInitiated) { [self] in
            try ensureDirectoriesExist()

            let resized = Self.downscaledImage(image, maxDimension: AppConfiguration.maxImageDimension)
            guard let jpegData = resized.jpegData(compressionQuality: AppConfiguration.jpegCompressionQuality) else {
                throw AppError.storageFailed(String(localized: "JPEG-Kompression fehlgeschlagen."))
            }

            let id = UUID().uuidString
            let fileName = "\(id).jpg"
            let fileURL = attachmentsDirectoryURL.appendingPathComponent(fileName)

            do {
                try jpegData.write(
                    to: fileURL,
                    options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication]
                )
            } catch {
                throw AppError.storageFailed(error.localizedDescription)
            }

            let thumbFileName = saveThumbnail(from: resized, baseID: id)

            return StoredAttachmentMetadata(
                fileName: fileName,
                thumbnailFileName: thumbFileName,
                fileType: .jpeg,
                fileSizeBytes: Int64(jpegData.count),
                title: title,
                sortOrder: sortOrder
            )
        }.value
    }

    /// Speichert rohe Bilddaten (z. B. aus `PhotosPicker`) komprimiert im Container.
    func saveImageData(
        _ data: Data,
        title: String = "",
        sortOrder: Int = 0
    ) async throws -> StoredAttachmentMetadata {
        guard let image = UIImage(data: data) else {
            throw AppError.invalidDocument
        }
        return try await saveImage(image, title: title, sortOrder: sortOrder)
    }

    // MARK: - Speichern (PDF)

    /// Kopiert eine ausgewählte PDF-Datei sicher in den App-Container und erzeugt ein Seiten-Thumbnail.
    func savePDF(
        from sourceURL: URL,
        title: String? = nil,
        sortOrder: Int = 0
    ) async throws -> StoredAttachmentMetadata {
        try await Task.detached(priority: .userInitiated) { [self] in
            let didStartAccessing = sourceURL.startAccessingSecurityScopedResource()
            defer {
                if didStartAccessing {
                    sourceURL.stopAccessingSecurityScopedResource()
                }
            }

            let data: Data
            do {
                data = try Data(contentsOf: sourceURL)
            } catch {
                throw AppError.storageFailed(error.localizedDescription)
            }

            let fallbackTitle = sourceURL.deletingPathExtension().lastPathComponent
            return try savePDFDataSync(data, title: title ?? fallbackTitle, sortOrder: sortOrder)
        }.value
    }

    func savePDFData(
        _ data: Data,
        title: String = "",
        sortOrder: Int = 0
    ) async throws -> StoredAttachmentMetadata {
        try await Task.detached(priority: .userInitiated) { [self] in
            try savePDFDataSync(data, title: title, sortOrder: sortOrder)
        }.value
    }

    private func savePDFDataSync(
        _ data: Data,
        title: String,
        sortOrder: Int
    ) throws -> StoredAttachmentMetadata {
        try ensureDirectoriesExist()

        guard let pdfDocument = PDFDocument(data: data), pdfDocument.pageCount > 0 else {
            throw AppError.invalidDocument
        }

        let id = UUID().uuidString
        let fileName = "\(id).pdf"
        let destinationURL = attachmentsDirectoryURL.appendingPathComponent(fileName)

        do {
            try data.write(
                to: destinationURL,
                options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication]
            )
        } catch {
            throw AppError.storageFailed(error.localizedDescription)
        }

        var thumbFileName: String? = nil
        if let firstPage = pdfDocument.page(at: 0),
           let rendered = Self.renderPDFPage(firstPage, maxDimension: AppConfiguration.thumbnailMaxDimension) {
            thumbFileName = saveThumbnail(from: rendered, baseID: id)
        }

        return StoredAttachmentMetadata(
            fileName: fileName,
            thumbnailFileName: thumbFileName,
            fileType: .pdf,
            fileSizeBytes: Int64(data.count),
            title: title,
            sortOrder: sortOrder
        )
    }

    // MARK: - Lesen & URLs

    func fileURL(for fileName: String) -> URL {
        attachmentsDirectoryURL.appendingPathComponent(fileName)
    }

    func thumbnailURL(for thumbnailFileName: String) -> URL {
        thumbnailsDirectoryURL.appendingPathComponent(thumbnailFileName)
    }

    func fileExists(fileName: String) -> Bool {
        FileManager.default.fileExists(atPath: fileURL(for: fileName).path)
    }

    /// Dupliziert eine gespeicherte Belegdatei (inkl. Thumbnail), damit mehrere aus einem
    /// Sammelbeleg erzeugte Geräte unabhängig voneinander gelöscht werden können.
    func duplicateAttachmentFile(from source: StoredAttachmentMetadata) -> StoredAttachmentMetadata? {
        let fm = FileManager.default
        let sourceFileURL = fileURL(for: source.fileName)
        guard fm.fileExists(atPath: sourceFileURL.path) else { return nil }

        let newID = UUID().uuidString
        let newFileName = "\(newID).\(source.fileType.fileExtension)"
        let destinationFileURL = fileURL(for: newFileName)

        do {
            try fm.copyItem(at: sourceFileURL, to: destinationFileURL)
        } catch {
            return nil
        }

        var newThumbName: String? = nil
        if let srcThumb = source.thumbnailFileName {
            let srcThumbURL = thumbnailURL(for: srcThumb)
            let dstThumbName = "\(newID)_thumb.jpg"
            let dstThumbURL = thumbnailURL(for: dstThumbName)
            if fm.fileExists(atPath: srcThumbURL.path),
               (try? fm.copyItem(at: srcThumbURL, to: dstThumbURL)) != nil {
                newThumbName = dstThumbName
            }
        }

        return StoredAttachmentMetadata(
            fileName: newFileName,
            thumbnailFileName: newThumbName,
            fileType: source.fileType,
            fileSizeBytes: source.fileSizeBytes,
            title: source.title,
            sortOrder: source.sortOrder
        )
    }

    /// Liest die komprimierten Rohdaten für CloudKit-ExternalStorage (begrenzt auf `maxCloudSyncAttachmentBytes`).
    func loadRawDataForCloudSync(fileName: String) -> Data? {
        let url = fileURL(for: fileName)
        guard let data = try? Data(contentsOf: url),
              data.count <= AppConfiguration.maxCloudSyncAttachmentBytes else {
            return nil
        }
        return data
    }

    /// Stellt eine per iCloud/CloudKit synchronisierte Datei lokal im App-Container wieder her,
    /// falls sie auf diesem Gerät noch nicht auf Disk liegt.
    @discardableResult
    func materializeSyncedFileIfNeeded(fileName: String, syncedData: Data?) -> Bool {
        if fileExists(fileName: fileName) {
            return true
        }
        guard let syncedData, !syncedData.isEmpty else {
            return false
        }
        try? ensureDirectoriesExist()
        let url = fileURL(for: fileName)
        do {
            try syncedData.write(
                to: url,
                options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication]
            )
            return true
        } catch {
            return false
        }
    }

    func loadImage(fileName: String, fallbackSyncedData: Data? = nil) -> UIImage? {
        _ = materializeSyncedFileIfNeeded(fileName: fileName, syncedData: fallbackSyncedData)
        let url = fileURL(for: fileName)
        guard let data = try? Data(contentsOf: url) else { return nil }
        return UIImage(data: data)
    }

    func loadPDFDocument(fileName: String, fallbackSyncedData: Data? = nil) -> PDFDocument? {
        _ = materializeSyncedFileIfNeeded(fileName: fileName, syncedData: fallbackSyncedData)
        return PDFDocument(url: fileURL(for: fileName))
    }

    /// Schneller, nicht-blockierender RAM-Cache-Zugriff für SwiftUI-Views.
    func cachedThumbnail(for originalFileName: String) -> UIImage? {
        thumbnailCache.object(forKey: originalFileName as NSString)
    }

    /// Lädt das Thumbnail asynchron im Hintergrund und legt es im RAM-Cache ab.
    func loadThumbnailAsync(
        thumbnailFileName: String?,
        originalFileName: String,
        fileType: AttachmentFileType,
        fallbackSyncedData: Data? = nil
    ) async -> UIImage? {
        if let cached = cachedThumbnail(for: originalFileName) {
            return cached
        }
        return await Task.detached(priority: .utility) { [self] in
            self.loadThumbnail(
                thumbnailFileName: thumbnailFileName,
                originalFileName: originalFileName,
                fileType: fileType,
                fallbackSyncedData: fallbackSyncedData
            )
        }.value
    }

    /// Lädt das Thumbnail oder generiert es bei Bedarf aus der Originaldatei (bzw. iCloud-Daten) neu.
    func loadThumbnail(
        thumbnailFileName: String?,
        originalFileName: String,
        fileType: AttachmentFileType,
        fallbackSyncedData: Data? = nil
    ) -> UIImage? {
        if let cached = cachedThumbnail(for: originalFileName) {
            return cached
        }

        if let thumbnailFileName {
            let url = thumbnailURL(for: thumbnailFileName)
            if let data = try? Data(contentsOf: url), let image = UIImage(data: data) {
                thumbnailCache.setObject(image, forKey: originalFileName as NSString)
                return image
            }
        }

        // Fallback: Thumbnail aus lokalem Original oder iCloud-SyncedData erzeugen
        let baseID = (originalFileName as NSString).deletingPathExtension
        switch fileType {
        case .jpeg:
            guard let original = loadImage(fileName: originalFileName, fallbackSyncedData: fallbackSyncedData) else { return nil }
            let thumb = Self.downscaledImage(original, maxDimension: AppConfiguration.thumbnailMaxDimension)
            _ = saveThumbnail(from: thumb, baseID: baseID)
            thumbnailCache.setObject(thumb, forKey: originalFileName as NSString)
            return thumb
        case .pdf:
            guard let doc = loadPDFDocument(fileName: originalFileName, fallbackSyncedData: fallbackSyncedData),
                  let page = doc.page(at: 0),
                  let thumb = Self.renderPDFPage(page, maxDimension: AppConfiguration.thumbnailMaxDimension) else {
                return nil
            }
            _ = saveThumbnail(from: thumb, baseID: baseID)
            thumbnailCache.setObject(thumb, forKey: originalFileName as NSString)
            return thumb
        }
    }

    // MARK: - Löschen & Speicherpflege

    func deleteFiles(fileName: String, thumbnailFileName: String?) {
        thumbnailCache.removeObject(forKey: fileName as NSString)
        let fm = FileManager.default
        let attachmentPath = fileURL(for: fileName)
        if fm.fileExists(atPath: attachmentPath.path) {
            try? fm.removeItem(at: attachmentPath)
        }
        if let thumbnailFileName {
            let thumbPath = thumbnailURL(for: thumbnailFileName)
            if fm.fileExists(atPath: thumbPath.path) {
                try? fm.removeItem(at: thumbPath)
            }
        }
    }

    /// Berechnet den aktuell belegten Speicherplatz (Originale + Thumbnails) in Bytes.
    func totalStorageUsedBytes() -> Int64 {
        directorySize(at: attachmentsDirectoryURL) + directorySize(at: thumbnailsDirectoryURL)
    }

    /// Entfernt verwaiste Dateien, die keinem `ReceiptAttachment` mehr zugeordnet sind.
    func cleanupOrphanedFiles(referencedFileNames: Set<String>, referencedThumbnailNames: Set<String>) {
        removeUnreferencedFiles(in: attachmentsDirectoryURL, keeping: referencedFileNames)
        removeUnreferencedFiles(in: thumbnailsDirectoryURL, keeping: referencedThumbnailNames)
    }

    // MARK: - Private Bild- & PDF-Helfer

    private func saveThumbnail(from image: UIImage, baseID: String) -> String? {
        let thumb = Self.downscaledImage(image, maxDimension: AppConfiguration.thumbnailMaxDimension)
        guard let data = thumb.jpegData(compressionQuality: AppConfiguration.thumbnailCompressionQuality) else {
            return nil
        }
        let thumbFileName = "\(baseID)_thumb.jpg"
        let thumbURL = thumbnailsDirectoryURL.appendingPathComponent(thumbFileName)
        do {
            try data.write(
                to: thumbURL,
                options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication]
            )
            return thumbFileName
        } catch {
            return nil
        }
    }

    private static func downscaledImage(_ image: UIImage, maxDimension: CGFloat) -> UIImage {
        let size = image.size
        guard size.width > 0, size.height > 0 else { return image }

        let longestEdge = max(size.width, size.height)
        let scaleFactor = longestEdge > maxDimension ? (maxDimension / longestEdge) : 1.0
        let targetSize = CGSize(
            width: floor(size.width * scaleFactor),
            height: floor(size.height * scaleFactor)
        )

        let format = UIGraphicsImageRendererFormat()
        format.scale = 1.0
        format.opaque = true

        let renderer = UIGraphicsImageRenderer(size: targetSize, format: format)
        return renderer.image { context in
            UIColor.white.setFill()
            context.fill(CGRect(origin: .zero, size: targetSize))
            image.draw(in: CGRect(origin: .zero, size: targetSize))
        }
    }

    static func renderPDFPage(_ page: PDFPage, maxDimension: CGFloat) -> UIImage? {
        let bounds = page.bounds(for: .mediaBox)
        guard bounds.width > 0, bounds.height > 0 else { return nil }

        let scale = min(maxDimension / bounds.width, maxDimension / bounds.height)
        let targetSize = CGSize(
            width: max(1, floor(bounds.width * scale)),
            height: max(1, floor(bounds.height * scale))
        )

        let format = UIGraphicsImageRendererFormat()
        format.scale = 1.0
        format.opaque = true

        let renderer = UIGraphicsImageRenderer(size: targetSize, format: format)
        return renderer.image { context in
            UIColor.white.setFill()
            context.fill(CGRect(origin: .zero, size: targetSize))

            context.cgContext.saveGState()
            context.cgContext.translateBy(x: 0, y: targetSize.height)
            context.cgContext.scaleBy(x: scale, y: -scale)
            page.draw(with: .mediaBox, to: context.cgContext)
            context.cgContext.restoreGState()
        }
    }

    private func directorySize(at url: URL) -> Int64 {
        let fm = FileManager.default
        guard let contents = try? fm.contentsOfDirectory(
            at: url,
            includingPropertiesForKeys: [.fileSizeKey],
            options: [.skipsHiddenFiles]
        ) else {
            return 0
        }

        return contents.reduce(into: Int64(0)) { total, fileURL in
            if let values = try? fileURL.resourceValues(forKeys: [.fileSizeKey]),
               let fileSize = values.fileSize {
                total += Int64(fileSize)
            }
        }
    }

    private func removeUnreferencedFiles(in directory: URL, keeping validNames: Set<String>) {
        let fm = FileManager.default
        guard let contents = try? fm.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil) else {
            return
        }
        for fileURL in contents where !validNames.contains(fileURL.lastPathComponent) {
            try? fm.removeItem(at: fileURL)
        }
    }
}
