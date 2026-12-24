import Foundation
import Observation
import StoreKit

/// Ergebnis eines „Käufe wiederherstellen“-Vorgangs für klares Nutzer-Feedback.
enum RestorePurchaseResult: Equatable, Sendable {
    case restored
    case nothingToRestore
    case failed(AppError)
}

/// StoreKit-2-Service für den Einmalkauf „GarantieTresor Pro“.
/// Behandelt Transaktions-Updates, JWS-Verifikation, Offline-Zustände und Restore sauber.
@MainActor
@Observable
final class StoreKitService {
    private(set) var proProduct: Product?
    private(set) var isProUnlocked: Bool = false
    private(set) var isLoadingProducts: Bool = false
    private(set) var isPurchasing: Bool = false
    private(set) var isRestoring: Bool = false
    private(set) var lastError: AppError?
    private(set) var infoMessage: String?

    @ObservationIgnored
    nonisolated(unsafe) private var transactionListenerTask: Task<Void, Never>?

    init() {
        transactionListenerTask = startTransactionListener()
        Task {
            await refreshEntitlements()
            await loadProducts()
        }
    }

    deinit {
        transactionListenerTask?.cancel()
    }

    // MARK: - Freemium-Helfer

    func canAddMoreItems(currentCount: Int) -> Bool {
        isProUnlocked || currentCount < AppConfiguration.freeItemLimit
    }

    func remainingFreeSlots(currentCount: Int) -> Int {
        guard !isProUnlocked else { return .max }
        return max(0, AppConfiguration.freeItemLimit - currentCount)
    }

    var formattedProPrice: String? {
        proProduct?.displayPrice
    }

    // MARK: - Produkte laden

    func loadProducts() async {
        guard !isLoadingProducts else { return }
        isLoadingProducts = true
        lastError = nil
        defer { isLoadingProducts = false }

        do {
            let products = try await Product.products(for: [AppConfiguration.proProductID])
            proProduct = products.first(where: { $0.id == AppConfiguration.proProductID })
            if proProduct == nil {
                lastError = .storeProductUnavailable
            }
        } catch {
            // Offline-Zustand oder fehlende StoreKit-Konfiguration abfangen, ohne abzustürzen
            proProduct = nil
            lastError = .storeProductUnavailable
        }
    }

    // MARK: - Kauf durchführen

    @discardableResult
    func purchasePro() async -> Bool {
        if proProduct == nil {
            await loadProducts()
        }
        guard let product = proProduct else {
            lastError = .storeProductUnavailable
            return false
        }

        isPurchasing = true
        lastError = nil
        infoMessage = nil
        defer { isPurchasing = false }

        do {
            let result = try await product.purchase()
            switch result {
            case .success(let verification):
                let transaction = try verify(verification)
                await transaction.finish()
                await refreshEntitlements()
                infoMessage = String(localized: "Vielen Dank! GarantieTresor Pro ist jetzt freigeschaltet.")
                return true

            case .userCancelled:
                return false

            case .pending:
                infoMessage = String(localized: "Dein Kauf wartet auf Bestätigung (z. B. Familienfreigabe). Pro wird automatisch aktiviert, sobald er freigegeben wurde.")
                return false

            @unknown default:
                lastError = .storePurchaseFailed(String(localized: "Unbekannter Kaufstatus."))
                return false
            }
        } catch let error as AppError {
            lastError = error
            return false
        } catch {
            lastError = .storePurchaseFailed(error.localizedDescription)
            return false
        }
    }

    // MARK: - Käufe wiederherstellen (App-Store-Pflicht)

    @discardableResult
    func restorePurchases() async -> RestorePurchaseResult {
        isRestoring = true
        lastError = nil
        infoMessage = nil
        defer { isRestoring = false }

        do {
            try await AppStore.sync()
            await refreshEntitlements()
            if isProUnlocked {
                infoMessage = String(localized: "Dein Pro-Kauf wurde erfolgreich wiederhergestellt.")
                return .restored
            } else {
                infoMessage = String(localized: "Für diese Apple-ID wurde kein früherer Pro-Kauf gefunden.")
                return .nothingToRestore
            }
        } catch {
            let appError = AppError.storePurchaseFailed(error.localizedDescription)
            lastError = appError
            return .failed(appError)
        }
    }

    // MARK: - Entitlements & Transaktions-Listener

    func refreshEntitlements() async {
        var unlocked = false
        for await result in Transaction.currentEntitlements {
            guard case .verified(let transaction) = result else { continue }
            if transaction.productID == AppConfiguration.proProductID,
               transaction.revocationDate == nil {
                unlocked = true
            }
        }
        isProUnlocked = unlocked
    }

    func clearMessages() {
        lastError = nil
        infoMessage = nil
    }

    private func startTransactionListener() -> Task<Void, Never> {
        Task.detached(priority: .background) { [weak self] in
            for await result in Transaction.updates {
                guard let self else { return }
                if case .verified(let transaction) = result {
                    await transaction.finish()
                    await self.refreshEntitlements()
                }
            }
        }
    }

    private func verify<T>(_ result: VerificationResult<T>) throws -> T {
        switch result {
        case .verified(let safeValue):
            return safeValue
        case .unverified:
            throw AppError.storeVerificationFailed
        }
    }
}
