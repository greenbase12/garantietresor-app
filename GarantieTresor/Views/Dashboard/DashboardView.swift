import SwiftData
import SwiftUI

/// Hauptansicht mit Produktliste, Status-Übersicht, Suche, Kategorie-Filter und Sortierung.
struct DashboardView: View {
    @Environment(\.modelContext) private var modelContext
    @Environment(\.appServices) private var services
    @Environment(StoreKitService.self) private var storeKit
    @Environment(NotificationRouter.self) private var notificationRouter

    @Query(sort: \WarrantyItem.warrantyEndDate, order: .forward)
    private var allItems: [WarrantyItem]

    @State private var viewModel = DashboardViewModel()
    @State private var navigationPath: [WarrantyItem] = []

    private var displayedItems: [WarrantyItem] {
        viewModel.filteredAndSorted(items: allItems)
    }

    private var expiringSoonCount: Int {
        allItems.filter { $0.status() == .expiringSoon }.count
    }

    private var activeCount: Int {
        allItems.filter { $0.status() == .active }.count
    }

    var body: some View {
        NavigationStack(path: $navigationPath) {
            Group {
                if allItems.isEmpty {
                    emptyLibraryView
                } else {
                    contentListView
                }
            }
            .navigationDestination(for: WarrantyItem.self) { item in
                WarrantyDetailView(item: item)
            }
            .navigationTitle(AppConfiguration.appName)
            .searchable(
                text: $viewModel.searchText,
                placement: .navigationBarDrawer(displayMode: .automatic),
                prompt: String(localized: "Produkt, Händler, Seriennummer oder Belegtext …")
            )
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    if !allItems.isEmpty {
                        sortMenu
                    }
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Button {
                        viewModel.handleAddButtonTap(currentItemCount: allItems.count, storeKit: storeKit)
                    } label: {
                        Label(String(localized: "Beleg hinzufügen"), systemImage: "plus")
                    }
                    .accessibilityLabel(String(localized: "Neuen Beleg hinzufügen"))
                }
            }
            .sheet(isPresented: $viewModel.isShowingAddSheet) {
                AddEditWarrantyView(fileStorage: services.fileStorage)
            }
            .sheet(isPresented: $viewModel.isShowingPaywall) {
                PaywallView()
            }
            .onAppear {
                handlePendingNotificationNavigation()
            }
            .onChange(of: notificationRouter.pendingItemID) { _, _ in
                handlePendingNotificationNavigation()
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
    }

    // MARK: - Liste & Filter

    private var contentListView: some View {
        List {
            // Kompakte Status-Karten (antippbar als Schnellfilter)
            Section {
                summaryHeader
                    .listRowInsets(EdgeInsets(top: 8, leading: 16, bottom: 8, trailing: 16))
                    .listRowBackground(Color.clear)

                CategoryFilterBarView(selectedCategory: $viewModel.selectedCategory)
                    .listRowInsets(EdgeInsets(top: 0, leading: 0, bottom: 4, trailing: 0))
                    .listRowBackground(Color.clear)
            }
            .listRowSeparator(.hidden)

            // Freemium-Hinweis (nur wenn nicht Pro und nahe oder am Limit)
            if !storeKit.isProUnlocked && allItems.count >= AppConfiguration.freeItemLimit - 2 {
                Section {
                    freeTierBanner
                }
            }

            // Gefilterte Produktliste oder „Keine Treffer“
            if displayedItems.isEmpty {
                Section {
                    ContentUnavailableView {
                        Label(String(localized: "Keine passenden Belege"), systemImage: "magnifyingglass")
                    } description: {
                        Text(String(localized: "Passe deine Suche oder die aktiven Filter an."))
                    } actions: {
                        Button(String(localized: "Filter zurücksetzen")) {
                            viewModel.resetFilters()
                        }
                        .buttonStyle(.borderedProminent)
                    }
                    .listRowBackground(Color.clear)
                }
            } else {
                Section {
                    ForEach(displayedItems) { item in
                        NavigationLink(value: item) {
                            WarrantyRowView(item: item)
                        }
                        .swipeActions(edge: .trailing, allowsFullSwipe: false) {
                            Button(role: .destructive) {
                                viewModel.deleteItem(item, modelContext: modelContext, services: services)
                            } label: {
                                Label(String(localized: "Löschen"), systemImage: "trash")
                            }
                        }
                    }
                } header: {
                    Text(String(localized: "\(displayedItems.count) Belege"))
                }
            }
        }
        .listStyle(.insetGrouped)
    }

    private var summaryHeader: some View {
        HStack(spacing: 10) {
            SummaryMetricCard(
                title: String(localized: "Aktiv"),
                count: activeCount,
                color: .green,
                symbolName: "checkmark.shield.fill",
                isSelected: viewModel.selectedStatus == .active
            ) {
                viewModel.selectedStatus = (viewModel.selectedStatus == .active) ? nil : .active
            }

            SummaryMetricCard(
                title: String(localized: "Bald fällig"),
                count: expiringSoonCount,
                color: .orange,
                symbolName: "exclamationmark.triangle.fill",
                isSelected: viewModel.selectedStatus == .expiringSoon
            ) {
                viewModel.selectedStatus = (viewModel.selectedStatus == .expiringSoon) ? nil : .expiringSoon
            }

            SummaryMetricCard(
                title: String(localized: "Abgelaufen"),
                count: allItems.count - activeCount - expiringSoonCount,
                color: .red,
                symbolName: "xmark.shield.fill",
                isSelected: viewModel.selectedStatus == .expired
            ) {
                viewModel.selectedStatus = (viewModel.selectedStatus == .expired) ? nil : .expired
            }
        }
    }

    private var freeTierBanner: some View {
        Button {
            viewModel.isShowingPaywall = true
        } label: {
            HStack(spacing: 12) {
                Image(systemName: "crown.fill")
                    .font(.title3)
                    .foregroundStyle(.orange)

                VStack(alignment: .leading, spacing: 2) {
                    Text(String(localized: "\(allItems.count) von \(AppConfiguration.freeItemLimit) kostenlosen Belegen genutzt"))
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(.primary)
                    Text(String(localized: "Upgrade auf Pro für unbegrenzte Belege, PDF-Export & iCloud-Sync"))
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

    private var sortMenu: some View {
        Menu {
            Picker(String(localized: "Sortieren nach"), selection: $viewModel.sortOption) {
                ForEach(SortOption.allCases) { option in
                    Label(option.localizedTitle, systemImage: option.symbolName)
                        .tag(option)
                }
            }
        } label: {
            Label(String(localized: "Sortieren"), systemImage: "arrow.up.arrow.down")
        }
        .accessibilityLabel(String(localized: "Sortierung wählen: \(viewModel.sortOption.localizedTitle)"))
    }

    private func handlePendingNotificationNavigation() {
        guard let targetID = notificationRouter.pendingItemID else { return }
        if let match = allItems.first(where: { $0.id == targetID }) {
            navigationPath = [match]
        }
        notificationRouter.consumePendingItemID()
    }

    // MARK: - Empty State

    private var emptyLibraryView: some View {
        ContentUnavailableView {
            Label(String(localized: "Noch keine Belege"), systemImage: "doc.text.viewfinder")
        } description: {
            Text(String(localized: "Scanne deinen ersten Kassenbon oder importiere eine PDF-Rechnung. Alle Daten bleiben privat auf deinem Gerät."))
        } actions: {
            Button {
                viewModel.handleAddButtonTap(currentItemCount: allItems.count, storeKit: storeKit)
            } label: {
                Label(String(localized: "Ersten Beleg hinzufügen"), systemImage: "plus")
            }
            .buttonStyle(.borderedProminent)
            .controlSize(.large)
        }
    }
}

private struct SummaryMetricCard: View {
    let title: String
    let count: Int
    let color: Color
    let symbolName: String
    let isSelected: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            VStack(alignment: .leading, spacing: 6) {
                HStack {
                    Image(systemName: symbolName)
                        .foregroundStyle(color)
                    Spacer()
                    Text("\(count)")
                        .font(.title3.bold())
                        .foregroundStyle(.primary)
                }
                Text(title)
                    .font(.caption.weight(.medium))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
            .padding(10)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(
                isSelected ? color.opacity(0.16) : Color(.secondarySystemGroupedBackground),
                in: RoundedRectangle(cornerRadius: 12, style: .continuous)
            )
            .overlay(
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .strokeBorder(isSelected ? color : Color.clear, lineWidth: 1.5)
            )
        }
        .buttonStyle(.plain)
        .accessibilityElement(children: .combine)
        .accessibilityLabel(String(localized: "\(title): \(count) Belege"))
        .accessibilityAddTraits(isSelected ? [.isSelected] : [])
    }
}
