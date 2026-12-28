import SwiftData
import SwiftUI

/// Einstellungen: Pro-Upgrade & Restore, Standardwerte, iCloud-Sync, Backup, Datenschutz & Kontakt.
struct SettingsView: View {
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.appServices) private var services
    @Environment(StoreKitService.self) private var storeKit
    @Environment(AppLockService.self) private var appLock

    @Query(sort: \WarrantyItem.createdAt, order: .reverse)
    private var allItems: [WarrantyItem]

    @State private var viewModel = SettingsViewModel()

    private let warrantyMonthOptions = [6, 12, 24, 36, 60]

    var body: some View {
        NavigationStack {
            Form {
                proSection
                securitySection
                defaultsSection
                notificationsSection
                syncAndDataSection
                legalAndSupportSection
            }
            .navigationTitle(String(localized: "Einstellungen"))
            .task {
                await viewModel.refreshStatus(services: services)
            }
            .onChange(of: scenePhase) { _, newPhase in
                if newPhase == .active {
                    Task {
                        await viewModel.refreshStatus(services: services)
                    }
                }
            }
            .sheet(isPresented: $viewModel.isShowingPaywall) {
                PaywallView()
            }
            .sheet(isPresented: $viewModel.isShowingPrivacySheet) {
                PrivacyPolicyView()
            }
            .sheet(isPresented: $viewModel.isShowingBackupShareSheet) {
                if let url = viewModel.exportedBackupURL {
                    ActivityShareSheet(items: [url])
                }
            }
            .alert(viewModel.alertTitle, isPresented: $viewModel.isShowingAlert) {
                Button(String(localized: "OK"), role: .cancel) {}
            } message: {
                Text(viewModel.alertMessage)
            }
        }
    }

    // MARK: - Pro & Restore

    private var proSection: some View {
        Section(String(localized: "GarantieMaster Pro")) {
            if storeKit.isProUnlocked {
                HStack(spacing: 12) {
                    Image(systemName: "checkmark.seal.fill")
                        .font(.title2)
                        .foregroundStyle(.green)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(String(localized: "Pro aktiv"))
                            .font(.headline)
                        Text(String(localized: "Unbegrenzte Belege, PDF-Export & Backup freigeschaltet."))
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
            } else {
                Button {
                    viewModel.isShowingPaywall = true
                } label: {
                    HStack(spacing: 12) {
                        Image(systemName: "crown.fill")
                            .font(.title2)
                            .foregroundStyle(.orange)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(String(localized: "Auf Pro upgraden"))
                                .font(.headline)
                                .foregroundStyle(.primary)
                            Text(String(localized: "Einmalkauf – kein Abo (\(allItems.count)/\(AppConfiguration.freeItemLimit) kostenlose Belege genutzt)"))
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                        Spacer()
                        Image(systemName: "chevron.right")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(.tertiary)
                    }
                }
                .buttonStyle(.plain)
            }

            Button {
                Task {
                    await viewModel.restorePurchases(storeKit: storeKit)
                }
            } label: {
                HStack {
                    Label(String(localized: "Käufe wiederherstellen"), systemImage: "arrow.clockwise")
                    Spacer()
                    if storeKit.isRestoring {
                        ProgressView()
                    }
                }
            }
            .disabled(storeKit.isRestoring)
        }
    }

    // MARK: - Sicherheit (Face ID / Touch ID)

    private var securitySection: some View {
        Section {
            Toggle(
                isOn: Binding(
                    get: { appLock.isLockEnabled },
                    set: { newValue in
                        Task {
                            _ = await appLock.setLockEnabled(newValue)
                        }
                    }
                )
            ) {
                Label(
                    String(localized: "Mit \(appLock.biometryDisplayName) schützen"),
                    systemImage: appLock.biometrySymbolName
                )
            }
            .disabled(!appLock.canUseDeviceAuthentication && !appLock.isLockEnabled)

            if let errorMessage = appLock.lastErrorMessage {
                Text(errorMessage)
                    .font(.caption)
                    .foregroundStyle(.red)
            }
        } header: {
            Text(String(localized: "Sicherheit"))
        } footer: {
            Text(String(localized: "Sperrt GarantieMaster automatisch im Hintergrund und schützt Belege im App-Umschalter."))
        }
    }

    // MARK: - Standardwerte

    private var defaultsSection: some View {
        Section {
            Picker(String(localized: "Standard-Garantiedauer"), selection: $viewModel.defaultWarrantyMonths) {
                ForEach(warrantyMonthOptions, id: \.self) { months in
                    Text(months == 60 ? String(localized: "5 Jahre") : String(localized: "\(months) Monate"))
                        .tag(months)
                }
            }

            VStack(alignment: .leading, spacing: 8) {
                Text(String(localized: "Standard-Erinnerungen vor Ablauf"))
                    .font(.subheadline)

                LazyVGrid(columns: [GridItem(.adaptive(minimum: 88), spacing: 8)], spacing: 8) {
                    ForEach(AddEditWarrantyViewModel.availableReminderOffsets, id: \.self) { days in
                        let selected = viewModel.defaultReminderOffsets.contains(days)
                        Button {
                            viewModel.toggleDefaultReminderOffset(days)
                        } label: {
                            Text(days == 1 ? String(localized: "1 Tag") : String(localized: "\(days) Tage"))
                                .font(.caption.weight(.semibold))
                                .frame(maxWidth: .infinity)
                                .padding(.vertical, 7)
                                .foregroundStyle(selected ? .white : .primary)
                                .background(
                                    selected ? Color.accentColor : Color(.tertiarySystemFill),
                                    in: RoundedRectangle(cornerRadius: 8, style: .continuous)
                                )
                        }
                        .buttonStyle(.plain)
                        .accessibilityAddTraits(selected ? [.isSelected] : [])
                    }
                }
            }
            .padding(.vertical, 4)
        } header: {
            Text(String(localized: "Standardwerte für neue Belege"))
        }
    }

    // MARK: - Mitteilungen

    private var notificationsSection: some View {
        Section {
            LabeledContent(String(localized: "Mitteilungsstatus")) {
                Text(notificationStatusLabel)
                    .foregroundStyle(viewModel.notificationStatus == .authorized ? .green : .secondary)
            }

            if viewModel.notificationStatus == .authorized {
                LabeledContent(String(localized: "Geplante Erinnerungen")) {
                    Text(String(localized: "\(viewModel.pendingNotificationsCount) aktiv"))
                        .foregroundStyle(.secondary)
                }
            }

            if viewModel.notificationStatus != .authorized {
                Button {
                    Task {
                        await viewModel.requestNotificationPermissionOrOpenSettings(
                            items: allItems,
                            services: services
                        )
                        await viewModel.refreshStatus(services: services)
                    }
                } label: {
                    Label(
                        viewModel.notificationStatus == .notDetermined
                            ? String(localized: "Mitteilungen aktivieren")
                            : String(localized: "In iOS-Einstellungen öffnen"),
                        systemImage: "bell.badge"
                    )
                }
            }

            Button {
                Task {
                    await viewModel.sendTestNotification(items: allItems, services: services)
                }
            } label: {
                Label(String(localized: "Test-Mitteilung senden"), systemImage: "bell.and.waves.left.and.right")
            }
        } header: {
            Text(String(localized: "Benachrichtigungen"))
        } footer: {
            Text(String(localized: "Erinnert dich automatisch auf iPhone und iPad um 09:00 Uhr (z. B. 30, 7 und 1 Tag vor Ablauf) und zeigt bald ablaufende Garantien als App-Badge."))
        }
    }

    private var notificationStatusLabel: String {
        switch viewModel.notificationStatus {
        case .authorized, .provisional, .ephemeral:
            String(localized: "Aktiv")
        case .denied:
            String(localized: "Deaktiviert")
        case .notDetermined:
            String(localized: "Noch nicht angefragt")
        @unknown default:
            String(localized: "Unbekannt")
        }
    }

    // MARK: - iCloud & Backup

    private var syncAndDataSection: some View {
        Section {
            Toggle(
                isOn: Binding(
                    get: { viewModel.iCloudSyncEnabled },
                    set: { viewModel.setICloudSync($0) }
                )
            ) {
                Label(String(localized: "Privater iCloud-Sync"), systemImage: "icloud")
            }

            LabeledContent(String(localized: "iCloud-Status")) {
                Text(iCloudStatusLabel)
                    .foregroundStyle(iCloudStatusColor)
            }

            Button {
                viewModel.exportBackup(items: allItems, services: services)
            } label: {
                Label(String(localized: "Alle Daten als JSON exportieren"), systemImage: "square.and.arrow.up")
            }
            .disabled(allItems.isEmpty)

            LabeledContent(String(localized: "Beleg-Speicherbedarf"), value: viewModel.formattedStorageUsage)
        } header: {
            Text(String(localized: "Daten & Sicherung"))
        } footer: {
            Text(String(localized: "Deine Belege und Quittungen werden automatisch verschlüsselt über dein privates Apple-iCloud-Konto gesichert – so bleiben sie auch bei Gerätewechsel oder Neuinstallation erhalten."))
        }
    }

    private var iCloudStatusLabel: String {
        switch viewModel.iCloudAccountState {
        case .checking:
            String(localized: "Wird geprüft …")
        case .available:
            String(localized: "Aktiv (Privates iCloud-Konto)")
        case .noAccount:
            String(localized: "Nicht bei iCloud angemeldet")
        case .restrictedOrUnavailable:
            String(localized: "Derzeit nur lokal verfügbar")
        case .disabledByUser:
            String(localized: "Aus (Nur lokal)")
        }
    }

    private var iCloudStatusColor: Color {
        switch viewModel.iCloudAccountState {
        case .available: .green
        case .noAccount: .orange
        default: .secondary
        }
    }

    // MARK: - Datenschutz, Support & App-Info

    private var legalAndSupportSection: some View {
        Section(String(localized: "Datenschutz & Support")) {
            Button {
                viewModel.isShowingPrivacySheet = true
            } label: {
                Label(String(localized: "Datenschutzerklärung"), systemImage: "hand.raised")
            }

            Button {
                viewModel.openSupportEmail()
            } label: {
                Label(String(localized: "Kontakt & Feedback"), systemImage: "envelope")
            }

            LabeledContent(String(localized: "App-Version"), value: viewModel.appVersionDisplay)
        }
    }
}
