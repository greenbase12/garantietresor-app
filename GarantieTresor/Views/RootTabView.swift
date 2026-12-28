import SwiftData
import SwiftUI

/// Hauptnavigation der App mit klarem Fokus auf Übersicht & Einstellungen.
/// Synchronisiert beim Aktivwerden lokale Erinnerungen, schützt per Face ID und routet Push-Deep-Links.
struct RootTabView: View {
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.appServices) private var services
    @Environment(AppLockService.self) private var appLock
    @Environment(NotificationRouter.self) private var notificationRouter
    @Query private var allItems: [WarrantyItem]

    @State private var selectedTab: Tab = .dashboard

    enum Tab: Hashable {
        case dashboard
        case settings
    }

    var body: some View {
        ZStack {
            TabView(selection: $selectedTab) {
                DashboardView()
                    .tabItem {
                        Label(String(localized: "Übersicht"), systemImage: "shield.lefthalf.filled")
                    }
                    .tag(Tab.dashboard)

                SettingsView()
                    .tabItem {
                        Label(String(localized: "Einstellungen"), systemImage: "gearshape")
                    }
                    .tag(Tab.settings)
            }
            .blur(radius: appLock.isLocked ? 14 : 0)
            .allowsHitTesting(!appLock.isLocked)

            if appLock.isLocked {
                AppLockOverlayView()
                    .transition(.opacity)
            }
        }
        .animation(.easeInOut(duration: 0.2), value: appLock.isLocked)
        .onChange(of: notificationRouter.pendingItemID) { _, newID in
            if newID != nil {
                selectedTab = .dashboard
            }
        }
        .onChange(of: allItems.count) { _, _ in
            let snapshots = allItems.map(WarrantyReminderSnapshot.init)
            Task {
                await services.notifications.rescheduleAllNotifications(for: snapshots)
            }
        }
        .onChange(of: scenePhase) { _, newPhase in
            switch newPhase {
            case .background:
                appLock.lockIfEnabled()
            case .active:
                let snapshots = allItems.map(WarrantyReminderSnapshot.init)
                Task {
                    await services.notifications.rescheduleAllNotifications(for: snapshots)
                }
            default:
                break
            }
        }
    }
}
