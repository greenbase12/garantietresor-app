import SwiftData
import SwiftUI
import UIKit

/// Detailansicht eines Produkts inkl. Beleg-Vorschau mit Zoom, Metadaten, Erinnerungen & Export.
struct WarrantyDetailView: View {
    let item: WarrantyItem

    @Environment(\.dismiss) private var dismiss
    @Environment(\.modelContext) private var modelContext
    @Environment(\.appServices) private var services
    @Environment(StoreKitService.self) private var storeKit

    @State private var viewModel = WarrantyDetailViewModel()
    @State private var didCopySerial = false

    private var status: WarrantyStatus {
        item.status()
    }

    var body: some View {
        List {
            statusHeaderSection
            attachmentsSection
            metadataSection
            remindersSection
            exportSection
            dangerSection
        }
        .listStyle(.insetGrouped)
        .navigationTitle(item.productName)
        .navigationBarTitleDisplayMode(.large)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button(String(localized: "Bearbeiten")) {
                    viewModel.isShowingEditSheet = true
                }
            }
        }
        .sheet(isPresented: $viewModel.isShowingEditSheet) {
            AddEditWarrantyView(existingItem: item, fileStorage: services.fileStorage)
        }
        .sheet(item: $viewModel.selectedAttachmentForZoom) { attachment in
            DocumentZoomView(attachment: attachment)
        }
        .sheet(isPresented: $viewModel.isShowingPaywall) {
            PaywallView()
        }
        .sheet(isPresented: $viewModel.isShowingPDFShareSheet) {
            if let pdfURL = viewModel.exportedPDFURL {
                ActivityShareSheet(items: [pdfURL])
            }
        }
        .confirmationDialog(
            String(localized: "Beleg dauerhaft löschen?"),
            isPresented: $viewModel.isShowingDeleteConfirmation,
            titleVisibility: .visible
        ) {
            Button(String(localized: "Löschen"), role: .destructive) {
                if viewModel.delete(item: item, modelContext: modelContext, services: services) {
                    dismiss()
                }
            }
            Button(String(localized: "Abbrechen"), role: .cancel) {}
        } message: {
            Text(String(localized: "Der Eintrag, alle gespeicherten Belegdateien und geplante Erinnerungen werden entfernt."))
        }
        .alert(
            String(localized: "Fehler"),
            isPresented: Binding(
                get: { viewModel.activeError != nil },
                set: { if !$0 { viewModel.activeError = nil } }
            ),
            presenting: viewModel.activeError
        ) { _ in
            Button(String(localized: "OK"), role: .cancel) {}
        } message: { error in
            Text(error.localizedDescription)
        }
    }

    // MARK: - Sektionen

    private var statusHeaderSection: some View {
        Section {
            VStack(alignment: .leading, spacing: 10) {
                HStack {
                    StatusBadgeView(status: status)
                    Spacer()
                    Label(item.category.localizedTitle, systemImage: item.category.symbolName)
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                }

                Text(item.remainingDaysLabel())
                    .font(.title2.bold())
                    .foregroundStyle(status == .expired ? .secondary : status.color)

                Text(String(localized: "Garantie bis \(item.warrantyEndDate.formatted(date: .long, time: .omitted))"))
                    .font(.subheadline)
                    .foregroundStyle(.secondary)

                if let returnDeadline = item.returnDeadline {
                    Divider()
                    HStack {
                        Label(String(localized: "Rückgabefrist"), systemImage: "arrow.uturn.backward.circle")
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                        Spacer()
                        Text(returnDeadline.formatted(date: .abbreviated, time: .omitted))
                            .font(.subheadline.weight(.medium))
                    }
                }
            }
            .padding(.vertical, 4)
        }
    }

    private var attachmentsSection: some View {
        Section(String(localized: "Gespeicherte Belege")) {
            let attachments = item.sortedAttachments
            if attachments.isEmpty {
                Label(String(localized: "Kein Beleg angehängt"), systemImage: "doc.badge.plus")
                    .foregroundStyle(.secondary)
            } else {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 12) {
                        ForEach(attachments) { attachment in
                            Button {
                                viewModel.selectedAttachmentForZoom = attachment
                            } label: {
                                attachmentPreviewTile(attachment)
                            }
                            .buttonStyle(.plain)
                            .accessibilityLabel(String(localized: "Beleg vergrößern"))
                            .accessibilityHint(String(localized: "Öffnet die Vollbildansicht mit Zoom"))
                        }
                    }
                    .padding(.vertical, 4)
                }
            }
        }
    }

    private func attachmentPreviewTile(_ attachment: ReceiptAttachment) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            ThumbnailImageView(attachment: attachment, fileStorage: services.fileStorage) {
                ZStack {
                    Color(.secondarySystemFill)
                    Image(systemName: attachment.fileType == .pdf ? "doc.richtext" : "photo")
                        .font(.title)
                        .foregroundStyle(.secondary)
                }
            }
            .frame(width: 120, height: 156)
            .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .strokeBorder(Color.primary.opacity(0.1), lineWidth: 1)
            )
            .overlay(alignment: .bottomTrailing) {
                Image(systemName: "arrow.up.left.and.arrow.down.right")
                    .font(.caption2.bold())
                    .padding(6)
                    .background(.ultraThinMaterial, in: Circle())
                    .padding(6)
            }

            Text(attachment.title.isEmpty ? (attachment.fileType == .pdf ? "PDF" : String(localized: "Beleg")) : attachment.title)
                .font(.caption)
                .foregroundStyle(.secondary)
                .lineLimit(1)
                .frame(width: 120, alignment: .leading)
        }
    }

    private var metadataSection: some View {
        Section(String(localized: "Details")) {
            if !item.merchantName.isEmpty {
                LabeledContent(String(localized: "Händler"), value: item.merchantName)
            }

            LabeledContent(
                String(localized: "Kaufdatum"),
                value: item.purchaseDate.formatted(date: .long, time: .omitted)
            )

            if let months = item.warrantyDurationMonths {
                LabeledContent(String(localized: "Garantiedauer"), value: String(localized: "\(months) Monate"))
            } else {
                LabeledContent(String(localized: "Garantiedauer"), value: String(localized: "Benutzerdefiniert"))
            }

            if let price = item.formattedPrice {
                LabeledContent(String(localized: "Kaufpreis"), value: price)
            }

            if !item.serialNumber.isEmpty {
                HStack {
                    LabeledContent(String(localized: "Seriennummer"), value: item.serialNumber)
                    Button {
                        UIPasteboard.general.string = item.serialNumber
                        didCopySerial = true
                        Task {
                            try? await Task.sleep(for: .seconds(1.8))
                            didCopySerial = false
                        }
                    } label: {
                        Image(systemName: didCopySerial ? "checkmark" : "doc.on.doc")
                            .font(.caption)
                            .foregroundStyle(didCopySerial ? .green : .accentColor)
                    }
                    .buttonStyle(.borderless)
                    .sensoryFeedback(.success, trigger: didCopySerial)
                    .accessibilityLabel(
                        didCopySerial
                            ? String(localized: "Seriennummer kopiert")
                            : String(localized: "Seriennummer kopieren")
                    )
                }
            }

            if !item.notes.isEmpty {
                VStack(alignment: .leading, spacing: 4) {
                    Text(String(localized: "Notizen"))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    Text(item.notes)
                        .font(.body)
                }
                .padding(.vertical, 2)
            }
        }
    }

    private var remindersSection: some View {
        Section(String(localized: "Erinnerungen")) {
            Toggle(
                String(localized: "Garantie-Erinnerungen aktiv"),
                isOn: Binding(
                    get: { item.remindersEnabled },
                    set: { newValue in
                        Task {
                            await viewModel.toggleReminders(
                                for: item,
                                enabled: newValue,
                                modelContext: modelContext,
                                services: services
                            )
                        }
                    }
                )
            )

            if item.remindersEnabled && !item.reminderOffsetsDays.isEmpty {
                let scheduleText = item.reminderOffsetsDays
                    .map { $0 == 1 ? String(localized: "1 Tag") : String(localized: "\($0) Tage") }
                    .joined(separator: ", ")
                LabeledContent(String(localized: "Vorlaufzeit"), value: scheduleText)
            }
        }
    }

    private var exportSection: some View {
        Section(String(localized: "Garantiefall & Teilen")) {
            Button {
                viewModel.exportClaimPDF(for: item, storeKit: storeKit, services: services)
            } label: {
                HStack {
                    Label(String(localized: "Als Garantiefall-PDF exportieren"), systemImage: "doc.richtext")
                    Spacer()
                    if !storeKit.isProUnlocked {
                        Text("PRO")
                            .font(.caption2.bold())
                            .padding(.horizontal, 6)
                            .padding(.vertical, 2)
                            .background(Color.orange.opacity(0.2), in: Capsule())
                            .foregroundStyle(.orange)
                    }
                }
            }

            ShareLink(item: services.export.createPlainTextSummary(for: item)) {
                Label(String(localized: "Zusammenfassung als Text teilen"), systemImage: "square.and.arrow.up")
            }
        }
    }

    private var dangerSection: some View {
        Section {
            Button(role: .destructive) {
                viewModel.isShowingDeleteConfirmation = true
            } label: {
                Label(String(localized: "Beleg löschen"), systemImage: "trash")
            }
        }
    }
}
