import Foundation
import SwiftUI

/// Bündelt die zustandslosen Kern-Services für saubere Dependency Injection per SwiftUI Environment.
struct AppServices: Sendable {
    let fileStorage: FileStorageService
    let ocr: OCRService
    let notifications: NotificationService
    let export: ExportService

    static let live = AppServices(
        fileStorage: FileStorageService(),
        ocr: OCRService(),
        notifications: NotificationService(),
        export: ExportService()
    )
}

private struct AppServicesKey: EnvironmentKey {
    static let defaultValue: AppServices = .live
}

extension EnvironmentValues {
    var appServices: AppServices {
        get { self[AppServicesKey.self] }
        set { self[AppServicesKey.self] = newValue }
    }
}
