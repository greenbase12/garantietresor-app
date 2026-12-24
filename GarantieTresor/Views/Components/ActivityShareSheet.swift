import SwiftUI
import UIKit

/// Wrapper für `UIActivityViewController` zum Teilen dynamisch erzeugter PDF- oder JSON-Dateien.
struct ActivityShareSheet: UIViewControllerRepresentable {
    let items: [Any]

    func makeUIViewController(context: Context) -> UIActivityViewController {
        UIActivityViewController(activityItems: items, applicationActivities: nil)
    }

    func updateUIViewController(_ uiViewController: UIActivityViewController, context: Context) {}
}
