import Foundation
import SwiftData

/// Dateityp eines gespeicherten Beleg-Anhangs.
enum AttachmentFileType: String, Codable, Sendable {
    case jpeg
    case pdf

    var fileExtension: String {
        switch self {
        case .jpeg: "jpg"
        case .pdf:  "pdf"
        }
    }
}

/// Referenz auf eine komprimiert im App-Container gespeicherte Datei (Bild oder PDF).
/// Speichert optional die bereits komprimierte Datei über `@Attribute(.externalStorage)` (CKAsset),
/// damit Belege bei aktiviertem privatem iCloud-Sync auch auf Zweitgeräten verfügbar sind,
/// ohne die SQLite-Datenbank aufzublähen.
@Model
final class ReceiptAttachment {
    var id: UUID = UUID()
    /// Relativer Dateiname im Attachments-Verzeichnis (z. B. "<uuid>.jpg")
    var fileName: String = ""
    /// Optionales kleines Vorschau-Thumbnail im Thumbnails-Verzeichnis
    var thumbnailFileName: String? = nil
    var fileTypeRaw: String = AttachmentFileType.jpeg.rawValue
    var title: String = ""
    var fileSizeBytes: Int64 = 0
    var sortOrder: Int = 0
    var createdAt: Date = Date()

    /// Ausgelagerter Binärspeicher außerhalb der SQLite-DB (wird bei CloudKit automatisch als CKAsset synchronisiert)
    @Attribute(.externalStorage)
    var syncedFileData: Data? = nil

    var warrantyItem: WarrantyItem? = nil

    init(
        id: UUID = UUID(),
        fileName: String,
        thumbnailFileName: String? = nil,
        fileType: AttachmentFileType,
        title: String = "",
        fileSizeBytes: Int64 = 0,
        sortOrder: Int = 0,
        syncedFileData: Data? = nil
    ) {
        self.id = id
        self.fileName = fileName
        self.thumbnailFileName = thumbnailFileName
        self.fileTypeRaw = fileType.rawValue
        self.title = title
        self.fileSizeBytes = fileSizeBytes
        self.sortOrder = sortOrder
        self.syncedFileData = syncedFileData
        self.createdAt = Date()
    }

    var fileType: AttachmentFileType {
        get { AttachmentFileType(rawValue: fileTypeRaw) ?? .jpeg }
        set { fileTypeRaw = newValue.rawValue }
    }
}
