import Foundation
import Observation
import SwiftData

/// Verwaltet Suche, Kategorie-Filter, Status-Filter, Sortierung und Löschvorgänge im Dashboard.
@MainActor
@Observable
final class DashboardViewModel {
    var searchText: String = ""
    var selectedCategory: WarrantyCategory? = nil
    var selectedStatus: WarrantyStatus? = nil
    var sortOption: SortOption = .expiringSoon

    var isShowingAddSheet: Bool = false
    var isShowingPaywall: Bool = false
    var activeError: AppError? = nil

    var hasActiveFilters: Bool {
        !searchText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            || selectedCategory != nil
            || selectedStatus != nil
    }

    func resetFilters() {
        searchText = ""
        selectedCategory = nil
        selectedStatus = nil
    }

    /// Filtert und sortiert die geladenen SwiftData-Einträge nach den aktiven Dashboard-Kriterien.
    func filteredAndSorted(items: [WarrantyItem]) -> [WarrantyItem] {
        let query = searchText.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()

        let filtered = items.filter { item in
            if let selectedCategory, item.category != selectedCategory {
                return false
            }
            if let selectedStatus, item.status() != selectedStatus {
                return false
            }
            if !query.isEmpty {
                let haystack = [
                    item.productName,
                    item.merchantName,
                    item.serialNumber,
                    item.notes,
                    item.category.localizedTitle,
                    item.ocrExtractedText
                ]
                .joined(separator: " ")
                .lowercased()

                if !haystack.contains(query) {
                    return false
                }
            }
            return true
        }

        return filtered.sorted { lhs, rhs in
            switch sortOption {
            case .expiringSoon:
                // Aktive & bald ablaufende Garantien zuerst, bereits abgelaufene ans Ende
                let lhsExpired = lhs.daysRemaining() < 0
                let rhsExpired = rhs.daysRemaining() < 0
                if lhsExpired != rhsExpired {
                    return !lhsExpired
                }
                if lhs.warrantyEndDate != rhs.warrantyEndDate {
                    return lhs.warrantyEndDate < rhs.warrantyEndDate
                }
                return lhs.productName.localizedCaseInsensitiveCompare(rhs.productName) == .orderedAscending

            case .purchaseDateNewest:
                return lhs.purchaseDate > rhs.purchaseDate

            case .purchaseDateOldest:
                return lhs.purchaseDate < rhs.purchaseDate

            case .nameAscending:
                return lhs.productName.localizedCaseInsensitiveCompare(rhs.productName) == .orderedAscending

            case .category:
                if lhs.category.localizedTitle != rhs.category.localizedTitle {
                    return lhs.category.localizedTitle.localizedCaseInsensitiveCompare(rhs.category.localizedTitle) == .orderedAscending
                }
                return lhs.warrantyEndDate < rhs.warrantyEndDate
            }
        }
    }

    /// Prüft das Freemium-Limit und öffnet entweder den Scan-/Hinzufügen-Flow oder die Paywall.
    func handleAddButtonTap(currentItemCount: Int, storeKit: StoreKitService) {
        if storeKit.canAddMoreItems(currentCount: currentItemCount) {
            isShowingAddSheet = true
        } else {
            isShowingPaywall = true
        }
    }

    /// Löscht einen Artikel sauber inkl. gespeicherter Belegdateien und lokaler Benachrichtigungen.
    func deleteItem(
        _ item: WarrantyItem,
        modelContext: ModelContext,
        services: AppServices
    ) {
        let itemID = item.id
        let filePairs = item.sortedAttachments.map { ($0.fileName, $0.thumbnailFileName) }

        modelContext.delete(item)
        do {
            try modelContext.save()
        } catch {
            activeError = .storageFailed(error.localizedDescription)
            return
        }

        for (fileName, thumbName) in filePairs {
            services.fileStorage.deleteFiles(fileName: fileName, thumbnailFileName: thumbName)
        }

        Task {
            await services.notifications.cancelNotifications(for: itemID)
        }
    }
}
