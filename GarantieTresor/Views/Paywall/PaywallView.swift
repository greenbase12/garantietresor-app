import StoreKit
import SwiftUI

/// App-Store-konforme StoreKit-2-Paywall für den Einmalkauf „GarantieMaster Pro“.
/// Zeigt immer Live-Preise, Lade-/Offline-Zustand und einen klar sichtbaren „Käufe wiederherstellen“-Button.
struct PaywallView: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(StoreKitService.self) private var storeKit

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 24) {
                    headerSection
                    featureListSection
                    purchaseActionSection
                    footerSection
                }
                .padding(20)
            }
            .background(Color(.systemGroupedBackground))
            .navigationTitle(String(localized: "GarantieMaster Pro"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(String(localized: "Schließen")) {
                        dismiss()
                    }
                }
            }
            .task {
                if storeKit.proProduct == nil {
                    await storeKit.loadProducts()
                }
            }
            .onChange(of: storeKit.isProUnlocked) { _, unlocked in
                if unlocked {
                    dismiss()
                }
            }
        }
    }

    // MARK: - Header

    private var headerSection: some View {
        VStack(spacing: 12) {
            ZStack {
                Circle()
                    .fill(Color.accentColor.opacity(0.15))
                    .frame(width: 76, height: 76)
                Image(systemName: "shield.lefthalf.filled.badge.checkmark")
                    .font(.system(size: 36))
                    .foregroundStyle(.tint)
            }
            .accessibilityHidden(true)

            Text(String(localized: "Einmal zahlen. Dauerhaft sicher."))
                .font(.title2.bold())
                .multilineTextAlignment(.center)

            Text(String(localized: "Kein Abo, kein Benutzerkonto, volle Privatsphäre auf deinem Gerät."))
                .font(.subheadline)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
        }
        .padding(.top, 8)
    }

    // MARK: - Vorteile

    private var featureListSection: some View {
        VStack(alignment: .leading, spacing: 14) {
            PaywallFeatureRow(
                symbolName: "infinity",
                tint: .blue,
                title: String(localized: "Unbegrenzte Belege"),
                subtitle: String(localized: "Speichere beliebig viele Produkte, Kassenbons und Rechnungen statt maximal \(AppConfiguration.freeItemLimit).")
            )

            PaywallFeatureRow(
                symbolName: "doc.richtext.fill",
                tint: .orange,
                title: String(localized: "Garantiefall-PDF-Export"),
                subtitle: String(localized: "Erstelle mit einem Tipp ein versandfertiges PDF aus Produktdaten und Belegseiten.")
            )

            PaywallFeatureRow(
                symbolName: "externaldrive.badge.checkmark",
                tint: .teal,
                title: String(localized: "Komplettes Daten-Backup"),
                subtitle: String(localized: "Exportiere jederzeit alle Garantiedaten zusätzlich als strukturiertes JSON-Backup.")
            )

            PaywallFeatureRow(
                symbolName: "heart.fill",
                tint: .pink,
                title: String(localized: "Unabhängige Entwicklung unterstützen"),
                subtitle: String(localized: "Ein fairer Einmalkauf unterstützt laufende Pflege und zukünftige iOS-Updates.")
            )
        }
        .padding(16)
        .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
    }

    // MARK: - Kauf & Offline-Zustand

    private var purchaseActionSection: some View {
        VStack(spacing: 12) {
            if storeKit.isProUnlocked {
                Label(String(localized: "Pro ist bereits freigeschaltet"), systemImage: "checkmark.seal.fill")
                    .font(.headline)
                    .foregroundStyle(.green)
                    .padding()
            } else if storeKit.isLoadingProducts {
                VStack(spacing: 8) {
                    ProgressView()
                    Text(String(localized: "Preis wird vom App Store geladen …"))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                .padding()
            } else if let product = storeKit.proProduct {
                Button {
                    Task {
                        await storeKit.purchasePro()
                    }
                } label: {
                    HStack {
                        if storeKit.isPurchasing {
                            ProgressView()
                                .tint(.white)
                        } else {
                            Text(String(localized: "Pro freischalten – \(product.displayPrice)"))
                                .fontWeight(.semibold)
                        }
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 6)
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.large)
                .disabled(storeKit.isPurchasing || storeKit.isRestoring)

                Text(String(localized: "Einmalkauf · Familienfreigabe unterstützt · Kein Abo"))
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
            } else {
                // Sauberer Offline-/Fallback-Zustand mit erneutem Ladeversuch
                VStack(spacing: 10) {
                    Label(
                        String(localized: "Produkt derzeit nicht erreichbar"),
                        systemImage: "wifi.exclamationmark"
                    )
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(.orange)

                    Text(String(localized: "Bitte prüfe deine Internetverbindung und lade die Kaufoption erneut."))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.center)

                    Button(String(localized: "Erneut laden")) {
                        Task {
                            await storeKit.loadProducts()
                        }
                    }
                    .buttonStyle(.bordered)
                }
                .padding()
                .frame(maxWidth: .infinity)
                .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 12))
            }

            if let infoMessage = storeKit.infoMessage {
                Text(infoMessage)
                    .font(.footnote)
                    .foregroundStyle(.green)
                    .multilineTextAlignment(.center)
            }

            if let error = storeKit.lastError, storeKit.proProduct != nil {
                Text(error.localizedDescription)
                    .font(.footnote)
                    .foregroundStyle(.red)
                    .multilineTextAlignment(.center)
            }
        }
    }

    // MARK: - Restore Purchases (Pflichtanforderung für App Review)

    private var footerSection: some View {
        VStack(spacing: 10) {
            Button {
                Task {
                    await storeKit.restorePurchases()
                }
            } label: {
                if storeKit.isRestoring {
                    ProgressView()
                } else {
                    Text(String(localized: "Käufe wiederherstellen"))
                        .font(.subheadline.weight(.medium))
                }
            }
            .disabled(storeKit.isPurchasing || storeKit.isRestoring)

            Link(String(localized: "Datenschutzerklärung"), destination: AppConfiguration.privacyPolicyURL)
                .font(.caption)
                .foregroundStyle(.secondary)
        }
        .padding(.top, 4)
    }
}

private struct PaywallFeatureRow: View {
    let symbolName: String
    let tint: Color
    let title: String
    let subtitle: String

    var body: some View {
        HStack(alignment: .top, spacing: 14) {
            Image(systemName: symbolName)
                .font(.title3)
                .foregroundStyle(tint)
                .frame(width: 28)
                .accessibilityHidden(true)

            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(.primary)
                Text(subtitle)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
    }
}
