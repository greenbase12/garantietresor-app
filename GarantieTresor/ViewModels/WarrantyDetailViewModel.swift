import Foundation
import Observation
import SwiftData

/// Verwaltet Export (Garantiefall-PDF & Text), Bearbeitung, Erinnerungen und Löschen in der Detailansicht.
@MainActor
@Observable
final class WarrantyDetailViewModel {
    var isShowingEditSheet: Bool = false
    var isShowingPaywall: Bool = false
    var isShowingDeleteConfirmation: Bool = false
    var selectedAttachmentForZoom: ReceiptAttachment? = nil

    var exportedPDFURL: URL? = nil
    var isShowingPDFShareSheet: Bool = false
    var activeError: AppError? = nil

    func exportClaimPDF(
        for item: WarrantyItem,
        storeKit: StoreKitService,
        services: AppServices
    ) {
        guard storeKit.isProUnlocked else {
            isShowingPaywall = true
            return
        }

        do {
            let pdfURL = try services.export.createClaimPDF(for: item, fileStorage: services.fileStorage)
            exportedPDFURL = pdfURL
            isShowingPDFShareSheet = true
        } catch let error as AppError {
            activeError = error
        } catch {
            activeError = .exportFailed(error.localizedDescription)
        }
    }

    func toggleReminders(
        for item: WarrantyItem,
        enabled: Bool,
        modelContext: ModelContext,
        services: AppServices
    ) async {
        if enabled {
            let status = await services.notifications.authorizationStatus()
            if status == .notDetermined {
                let granted = (try? await services.notifications.requestAuthorization()) ?? false
                if !granted {
                    activeError = .notificationPermissionDenied
                    return
                }
            } else if status == .denied {
                activeError = .notificationPermissionDenied
                return
            }
        }

        item.remindersEnabled = enabled
        item.updatedAt = Date()
        try? modelContext.save()

        let snapshot = WarrantyReminderSnapshot(item: item)
        await services.notifications.rescheduleNotifications(for: snapshot)
    }

    func delete(
        item: WarrantyItem,
        modelContext: ModelContext,
        services: AppServices
    ) -> Bool {
        let itemID = item.id
        let files = item.sortedAttachments.map { ($0.fileName, $0.thumbnailFileName) }

        modelContext.delete(item)
        do {
            try modelContext.save()
        } catch {
            activeError = .storageFailed(error.localizedDescription)
            return false
        }

        for (fileName, thumbName) in files {
            services.fileStorage.deleteFiles(fileName: fileName, thumbnailFileName: thumbName)
        }

        Task {
            await services.notifications.cancelNotifications(for: itemID)
        }
        return true
    }
}
