import PDFKit
import SwiftUI
import UIKit

/// Vollbild-Vorschau für gescannte Belege (Pinch-to-Zoom & Doppeltipp) sowie PDF-Rechnungen.
struct DocumentZoomView: View {
    let attachment: ReceiptAttachment
    @Environment(\.dismiss) private var dismiss
    @Environment(\.appServices) private var services

    private var fileURL: URL {
        services.fileStorage.fileURL(for: attachment.fileName)
    }

    var body: some View {
        NavigationStack {
            Group {
                switch attachment.fileType {
                case .jpeg:
                    if let image = services.fileStorage.loadImage(
                        fileName: attachment.fileName,
                        fallbackSyncedData: attachment.syncedFileData
                    ) {
                        ZoomableImageView(image: image)
                            .ignoresSafeArea(edges: .bottom)
                    } else {
                        missingFileView
                    }
                case .pdf:
                    if let document = services.fileStorage.loadPDFDocument(
                        fileName: attachment.fileName,
                        fallbackSyncedData: attachment.syncedFileData
                    ) {
                        PDFKitDocumentView(document: document)
                            .ignoresSafeArea(edges: .bottom)
                    } else {
                        missingFileView
                    }
                }
            }
            .background(Color(.systemBackground))
            .navigationTitle(attachment.title.isEmpty ? String(localized: "Beleg") : attachment.title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(String(localized: "Schließen")) {
                        dismiss()
                    }
                }
                ToolbarItem(placement: .topBarTrailing) {
                    if services.fileStorage.materializeSyncedFileIfNeeded(
                        fileName: attachment.fileName,
                        syncedData: attachment.syncedFileData
                    ) {
                        ShareLink(item: fileURL) {
                            Label(String(localized: "Teilen"), systemImage: "square.and.arrow.up")
                        }
                    }
                }
            }
        }
    }

    private var missingFileView: some View {
        ContentUnavailableView(
            String(localized: "Beleg nicht gefunden"),
            systemImage: "exclamationmark.triangle",
            description: Text(String(localized: "Die gespeicherte Datei ist auf diesem Gerät nicht mehr vorhanden."))
        )
    }
}

// MARK: - Natives Pinch-to-Zoom & Doppeltipp für Bilder (UIScrollView)

private struct ZoomableImageView: UIViewRepresentable {
    let image: UIImage

    func makeCoordinator() -> Coordinator {
        Coordinator()
    }

    func makeUIView(context: Context) -> UIScrollView {
        let scrollView = UIScrollView()
        scrollView.delegate = context.coordinator
        scrollView.minimumZoomScale = 1.0
        scrollView.maximumZoomScale = 5.0
        scrollView.showsHorizontalScrollIndicator = false
        scrollView.showsVerticalScrollIndicator = false
        scrollView.bouncesZoom = true
        scrollView.backgroundColor = .systemBackground

        let imageView = UIImageView(image: image)
        imageView.contentMode = .scaleAspectFit
        imageView.translatesAutoresizingMaskIntoConstraints = false
        scrollView.addSubview(imageView)

        NSLayoutConstraint.activate([
            imageView.leadingAnchor.constraint(equalTo: scrollView.contentLayoutGuide.leadingAnchor),
            imageView.trailingAnchor.constraint(equalTo: scrollView.contentLayoutGuide.trailingAnchor),
            imageView.topAnchor.constraint(equalTo: scrollView.contentLayoutGuide.topAnchor),
            imageView.bottomAnchor.constraint(equalTo: scrollView.contentLayoutGuide.bottomAnchor),
            imageView.widthAnchor.constraint(equalTo: scrollView.frameLayoutGuide.widthAnchor),
            imageView.heightAnchor.constraint(equalTo: scrollView.frameLayoutGuide.heightAnchor)
        ])

        context.coordinator.imageView = imageView

        let doubleTap = UITapGestureRecognizer(
            target: context.coordinator,
            action: #selector(Coordinator.handleDoubleTap(_:))
        )
        doubleTap.numberOfTapsRequired = 2
        scrollView.addGestureRecognizer(doubleTap)

        return scrollView
    }

    func updateUIView(_ uiView: UIScrollView, context: Context) {
        context.coordinator.imageView?.image = image
    }

    final class Coordinator: NSObject, UIScrollViewDelegate {
        weak var imageView: UIImageView?

        func viewForZooming(in scrollView: UIScrollView) -> UIView? {
            imageView
        }

        @objc func handleDoubleTap(_ gesture: UITapGestureRecognizer) {
            guard let scrollView = gesture.view as? UIScrollView else { return }
            if scrollView.zoomScale > 1.05 {
                scrollView.setZoomScale(1.0, animated: true)
            } else {
                let point = gesture.location(in: imageView)
                let size = CGSize(
                    width: scrollView.bounds.width / 2.5,
                    height: scrollView.bounds.height / 2.5
                )
                let origin = CGPoint(x: point.x - size.width / 2, y: point.y - size.height / 2)
                scrollView.zoom(to: CGRect(origin: origin, size: size), animated: true)
            }
        }
    }
}

// MARK: - PDFKit-Ansicht

private struct PDFKitDocumentView: UIViewRepresentable {
    let document: PDFDocument

    func makeUIView(context: Context) -> PDFView {
        let pdfView = PDFView()
        pdfView.document = document
        pdfView.autoScales = true
        pdfView.displayMode = .singlePageContinuous
        pdfView.displayDirection = .vertical
        pdfView.backgroundColor = .systemBackground
        return pdfView
    }

    func updateUIView(_ uiView: PDFView, context: Context) {
        if uiView.document !== document {
            uiView.document = document
        }
    }
}
