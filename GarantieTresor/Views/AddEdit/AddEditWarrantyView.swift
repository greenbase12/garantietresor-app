import PhotosUI
import SwiftData
import SwiftUI
import UIKit
import UniformTypeIdentifiers

/// Formular zum Hinzufügen und Bearbeiten eines Produkts inkl. Kamera-Scan, Foto-/PDF-Import & OCR.
struct AddEditWarrantyView: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.modelContext) private var modelContext
    @Environment(\.appServices) private var services
    @Environment(StoreKitService.self) private var storeKit

    @Query private var existingItems: [WarrantyItem]

    @State private var viewModel: AddEditWarrantyViewModel
    @State private var isShowingScanner = false
    @State private var isShowingPDFImporter = false
    @State private var isShowingPaywall = false
    @State private var selectedPhotoItems: [PhotosPickerItem] = []

    private let supportedCurrencies = ["EUR", "CHF", "USD", "GBP"]

    init(existingItem: WarrantyItem? = nil, fileStorage: FileStorageService) {
        _viewModel = State(
            initialValue: AddEditWarrantyViewModel(existingItem: existingItem, fileStorage: fileStorage)
        )
    }

    var body: some View {
        NavigationStack {
            Form {
                if let suggestion = viewModel.ocrSuggestion {
                    Section {
                        OCRSuggestionBanner(
                            result: suggestion,
                            detectedItems: viewModel.detectedLineItems,
                            fallbackCurrencyCode: viewModel.currencyCode,
                            isEditingSingleItem: viewModel.isEditing,
                            onApplySingle: { viewModel.applyOCRSuggestions(overwriteExisting: true) },
                            onToggleItem: { viewModel.toggleDetectedLineItem($0) },
                            onUpdateItemWarranty: { id, months in
                                viewModel.updateDetectedItemWarranty(id, months: months)
                            },
                            onPickSingleItem: { viewModel.applySingleDetectedItem($0) },
                            onCreateAllSelected: {
                                Task {
                                    let outcome = await viewModel.saveSelectedBatchItems(
                                        modelContext: modelContext,
                                        services: services,
                                        storeKit: storeKit,
                                        existingTotalCount: existingItems.count
                                    )
                                    switch outcome {
                                    case .saved:
                                        dismiss()
                                    case .paywallRequired:
                                        isShowingPaywall = true
                                    case .failed:
                                        break
                                    }
                                }
                            },
                            onDismiss: { viewModel.dismissOCRSuggestion() }
                        )
                    }
                }

                attachmentsSection

                if !viewModel.ocrExtractedText.isEmpty {
                    Section {
                        DisclosureGroup(String(localized: "Erkannten Belegtext anzeigen")) {
                            VStack(alignment: .leading, spacing: 8) {
                                if viewModel.ocrSuggestion == nil {
                                    Button {
                                        viewModel.reparseExtractedText()
                                    } label: {
                                        Label(String(localized: "Geräte erneut erkennen"), systemImage: "sparkles")
                                            .font(.caption.weight(.semibold))
                                    }
                                    .buttonStyle(.bordered)
                                    .controlSize(.small)
                                }

                                Text(viewModel.ocrExtractedText)
                                    .font(.caption.monospaced())
                                    .foregroundStyle(.secondary)
                                    .textSelection(.enabled)
                                    .padding(.vertical, 4)
                            }
                        }
                    }
                }

                productDetailsSection
                warrantyDurationSection
                returnDeadlineSection
                additionalInfoSection
                remindersSection
            }
            .navigationTitle(viewModel.isEditing ? String(localized: "Beleg bearbeiten") : String(localized: "Neuer Beleg"))
            .navigationBarTitleDisplayMode(.inline)
            .interactiveDismissDisabled(viewModel.isProcessingDocument || viewModel.isSaving)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(String(localized: "Abbrechen")) {
                        viewModel.cleanupUnsavedFiles(services: services)
                        dismiss()
                    }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button(String(localized: "Speichern")) {
                        Task {
                            let saved = await viewModel.save(modelContext: modelContext, services: services)
                            if saved {
                                dismiss()
                            }
                        }
                    }
                    .fontWeight(.semibold)
                    .disabled(!viewModel.canSave)
                }
            }
            .fullScreenCover(isPresented: $isShowingScanner) {
                DocumentScannerView(
                    onScanCompleted: { images in
                        isShowingScanner = false
                        Task {
                            await viewModel.handleScannedImages(images, services: services)
                        }
                    },
                    onCancel: {
                        isShowingScanner = false
                    },
                    onError: { error in
                        isShowingScanner = false
                        viewModel.activeError = .storageFailed(error.localizedDescription)
                    }
                )
                .ignoresSafeArea()
            }
            .fileImporter(
                isPresented: $isShowingPDFImporter,
                allowedContentTypes: [.pdf],
                allowsMultipleSelection: false
            ) { result in
                switch result {
                case .success(let urls):
                    if let url = urls.first {
                        Task {
                            await viewModel.handleImportedPDF(url: url, services: services)
                        }
                    }
                case .failure(let error):
                    viewModel.activeError = .storageFailed(error.localizedDescription)
                }
            }
            .onChange(of: selectedPhotoItems) { _, newItems in
                guard !newItems.isEmpty else { return }
                let itemsToLoad = newItems
                selectedPhotoItems = []
                Task {
                    await viewModel.handleSelectedPhotos(itemsToLoad, services: services)
                }
            }
            .onDisappear {
                viewModel.cleanupUnsavedFiles(services: services)
            }
            .sheet(isPresented: $isShowingPaywall) {
                PaywallView()
            }
            .alert(
                String(localized: "Hinweis"),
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
    }

    // MARK: - Sektionen

    private var attachmentsSection: some View {
        Section {
            if !viewModel.attachments.isEmpty {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 12) {
                        ForEach(viewModel.attachments) { draft in
                            attachmentThumbnailCard(draft)
                        }
                    }
                    .padding(.vertical, 4)
                }
            }

            if viewModel.isProcessingDocument {
                HStack(spacing: 10) {
                    ProgressView()
                    Text(String(localized: "Beleg wird komprimiert & lokal analysiert …"))
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                }
            }

            // 1. Kamera-Scan
            Button {
                isShowingScanner = true
            } label: {
                Label(String(localized: "Beleg mit Kamera scannen"), systemImage: "doc.viewfinder")
            }
            .disabled(!DocumentScannerView.isSupported || viewModel.isProcessingDocument)

            // 2. Foto-Import
            PhotosPicker(
                selection: $selectedPhotoItems,
                maxSelectionCount: 5,
                matching: .images
            ) {
                Label(String(localized: "Foto aus Mediathek wählen"), systemImage: "photo.on.rectangle")
            }
            .disabled(viewModel.isProcessingDocument)

            // 3. PDF-Import
            Button {
                isShowingPDFImporter = true
            } label: {
                Label(String(localized: "PDF-Rechnung importieren"), systemImage: "doc.richtext")
            }
            .disabled(viewModel.isProcessingDocument)
        } header: {
            Text(String(localized: "Beleg / Rechnung"))
        } footer: {
            if !DocumentScannerView.isSupported {
                Text(String(localized: "Der Kamera-Scanner ist auf diesem Gerät nicht verfügbar. Du kannst stattdessen Fotos oder PDFs importieren."))
            } else {
                Text(String(localized: "Texterkennung läuft vollständig offline auf deinem Gerät."))
            }
        }
    }

    private func attachmentThumbnailCard(_ draft: DraftAttachment) -> some View {
        ZStack(alignment: .topTrailing) {
            Group {
                if let preview = draft.previewImage {
                    Image(uiImage: preview)
                        .resizable()
                        .scaledToFill()
                } else {
                    ZStack {
                        Color(.secondarySystemFill)
                        Image(systemName: draft.metadata.fileType == .pdf ? "doc.richtext" : "photo")
                            .font(.title2)
                            .foregroundStyle(.secondary)
                    }
                }
            }
            .frame(width: 84, height: 108)
            .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
            .overlay(alignment: .bottomLeading) {
                if draft.metadata.fileType == .pdf {
                    Text("PDF")
                        .font(.caption2.bold())
                        .padding(.horizontal, 5)
                        .padding(.vertical, 2)
                        .background(.ultraThinMaterial, in: Capsule())
                        .padding(4)
                }
            }

            Button {
                viewModel.removeAttachment(draft, services: services)
            } label: {
                Image(systemName: "xmark.circle.fill")
                    .font(.title3)
                    .symbolRenderingMode(.palette)
                    .foregroundStyle(.white, .red)
            }
            .offset(x: 6, y: -6)
            .accessibilityLabel(String(localized: "Anhang entfernen"))
        }
        .padding(.top, 4)
        .padding(.trailing, 4)
    }

    private var productDetailsSection: some View {
        Section(String(localized: "Produktdetails")) {
            TextField(String(localized: "Produktname *"), text: $viewModel.productName)
                .textInputAutocapitalization(.sentences)

            Picker(String(localized: "Kategorie"), selection: $viewModel.category) {
                ForEach(WarrantyCategory.allCases) { category in
                    Label(category.localizedTitle, systemImage: category.symbolName)
                        .tag(category)
                }
            }

            TextField(String(localized: "Händler / Shop"), text: $viewModel.merchantName)
                .textInputAutocapitalization(.words)

            DatePicker(
                String(localized: "Kaufdatum"),
                selection: $viewModel.purchaseDate,
                in: ...Date().addingDays(1),
                displayedComponents: .date
            )
            .onChange(of: viewModel.purchaseDate) { _, _ in
                viewModel.synchronizeDatesWithPurchaseDate()
            }
        }
    }

    private var warrantyDurationSection: some View {
        Section {
            Picker(String(localized: "Garantiedauer"), selection: $viewModel.durationPreset) {
                ForEach(WarrantyDurationPreset.allCases) { preset in
                    Text(preset.localizedTitle).tag(preset)
                }
            }
            .onChange(of: viewModel.durationPreset) { _, newPreset in
                if let months = newPreset.months {
                    viewModel.customWarrantyEndDate = viewModel.purchaseDate.addingMonths(months)
                }
            }

            if viewModel.durationPreset == .custom {
                DatePicker(
                    String(localized: "Garantie-Enddatum"),
                    selection: $viewModel.customWarrantyEndDate,
                    in: viewModel.purchaseDate...,
                    displayedComponents: .date
                )
            } else {
                LabeledContent(String(localized: "Garantie endet am")) {
                    Text(viewModel.effectiveWarrantyEndDate.formatted(date: .long, time: .omitted))
                        .foregroundStyle(.secondary)
                }
            }
        } header: {
            Text(String(localized: "Garantie"))
        }
    }

    private var returnDeadlineSection: some View {
        Section(String(localized: "Rückgabefrist (optional)")) {
            Toggle(String(localized: "Rückgabefrist erfassen"), isOn: $viewModel.hasReturnDeadline)

            if viewModel.hasReturnDeadline {
                DatePicker(
                    String(localized: "Rückgabe möglich bis"),
                    selection: $viewModel.returnDeadline,
                    in: viewModel.purchaseDate...,
                    displayedComponents: .date
                )

                Toggle(String(localized: "An Rückgabefrist erinnern"), isOn: $viewModel.returnReminderEnabled)
            }
        }
    }

    private var additionalInfoSection: some View {
        Section(String(localized: "Weitere Angaben")) {
            HStack {
                TextField(String(localized: "Kaufpreis (z. B. 149,99)"), text: $viewModel.priceInput)
                    .keyboardType(.decimalPad)

                Picker(String(localized: "Währung"), selection: $viewModel.currencyCode) {
                    ForEach(supportedCurrencies, id: \.self) { code in
                        Text(code).tag(code)
                    }
                }
                .labelsHidden()
                .pickerStyle(.menu)
            }

            TextField(String(localized: "Seriennummer / IMEI"), text: $viewModel.serialNumber)
                .textInputAutocapitalization(.characters)
                .autocorrectionDisabled()

            TextField(String(localized: "Notizen (z. B. Zubehör, Garantiebedingungen)"), text: $viewModel.notes, axis: .vertical)
                .lineLimit(3...6)
        }
    }

    private var remindersSection: some View {
        Section {
            Toggle(String(localized: "Vor Ablauf erinnern"), isOn: $viewModel.remindersEnabled)

            if viewModel.remindersEnabled {
                VStack(alignment: .leading, spacing: 8) {
                    Text(String(localized: "Erinnerungszeitpunkte"))
                        .font(.subheadline)
                        .foregroundStyle(.secondary)

                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 95), spacing: 8)], spacing: 8) {
                        ForEach(AddEditWarrantyViewModel.availableReminderOffsets, id: \.self) { days in
                            let selected = viewModel.selectedReminderOffsets.contains(days)
                            Button {
                                viewModel.toggleReminderOffset(days)
                            } label: {
                                Text(days == 1 ? String(localized: "1 Tag") : String(localized: "\(days) Tage"))
                                    .font(.subheadline.weight(.medium))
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
            }
        } header: {
            Text(String(localized: "Erinnerungen"))
        } footer: {
            Text(String(localized: "Lokale Mitteilungen werden jeweils um 09:00 Uhr auf diesem Gerät ausgelöst."))
        }
    }
}
