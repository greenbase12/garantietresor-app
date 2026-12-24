import SwiftUI
import UIKit

/// Lädt Beleg-Thumbnails zuerst sofort aus dem RAM-Cache und ansonsten asynchron im Hintergrund,
/// damit Listen-Scrollen und Live-Suche nie durch Disk-I/O auf dem Main Thread stocken.
struct ThumbnailImageView<Placeholder: View>: View {
    let attachment: ReceiptAttachment
    let fileStorage: FileStorageService
    @ViewBuilder let placeholder: () -> Placeholder

    @State private var image: UIImage?

    var body: some View {
        Group {
            if let resolvedImage = image ?? fileStorage.cachedThumbnail(for: attachment.fileName) {
                Image(uiImage: resolvedImage)
                    .resizable()
                    .scaledToFill()
            } else {
                placeholder()
            }
        }
        .task(id: attachment.fileName) {
            if let cached = fileStorage.cachedThumbnail(for: attachment.fileName) {
                image = cached
            } else {
                let syncedData = attachment.syncedFileData
                image = await fileStorage.loadThumbnailAsync(
                    thumbnailFileName: attachment.thumbnailFileName,
                    originalFileName: attachment.fileName,
                    fileType: attachment.fileType,
                    fallbackSyncedData: syncedData
                )
            }
        }
    }
}
