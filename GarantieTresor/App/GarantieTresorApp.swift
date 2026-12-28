import SwiftData
import SwiftUI

@main
struct GarantieTresorApp: App {
    @State private var storeKitService = StoreKitService()
    @State private var appLockService = AppLockService()
    @State private var notificationRouter = NotificationRouter()
    private let services = AppServices.live
    private let modelContainer: ModelContainer

    init() {
        Self.registerDefaultSettings()
        self.modelContainer = Self.makeModelContainer()
    }

    var body: some Scene {
        WindowGroup {
            RootTabView()
                .environment(storeKitService)
                .environment(appLockService)
                .environment(notificationRouter)
                .environment(\.appServices, services)
        }
        .modelContainer(modelContainer)
    }

    // MARK: - Defaults & SwiftData Container

    private static func registerDefaultSettings() {
        UserDefaults.standard.register(defaults: [
            AppConfiguration.DefaultsKey.defaultWarrantyMonths: AppConfiguration.defaultWarrantyMonths,
            AppConfiguration.DefaultsKey.defaultReminderOffsetsCSV: WarrantyItem.encodeReminderOffsets(
                AppConfiguration.defaultReminderOffsetsDays
            ),
            AppConfiguration.DefaultsKey.iCloudSyncEnabled: true,
            AppConfiguration.DefaultsKey.appLockEnabled: false
        ])
    }

    private static func makeModelContainer() -> ModelContainer {
        let schema = Schema([
            WarrantyItem.self,
            ReceiptAttachment.self
        ])

        let isRunningTests = ProcessInfo.processInfo.environment["XCTestConfigurationFilePath"] != nil
        #if targetEnvironment(simulator)
        let wantsCloudKit = false
        #else
        let wantsCloudKit = !isRunningTests && UserDefaults.standard.bool(forKey: AppConfiguration.DefaultsKey.iCloudSyncEnabled)
        #endif

        if wantsCloudKit {
            let cloudConfig = ModelConfiguration(
                schema: schema,
                isStoredInMemoryOnly: false,
                cloudKitDatabase: .private(AppConfiguration.cloudKitContainerIdentifier)
            )
            if let container = try? ModelContainer(for: schema, configurations: [cloudConfig]) {
                return container
            }
        }

        // Lokaler Standard-Container (kein Backend, kein Login-Zwang)
        let localConfig = ModelConfiguration(
            schema: schema,
            isStoredInMemoryOnly: false,
            cloudKitDatabase: .none
        )

        do {
            return try ModelContainer(for: schema, configurations: [localConfig])
        } catch {
            // Letzter Fallback auf In-Memory, damit die App im Fehlerfall nicht sofort abstürzt
            let fallbackConfig = ModelConfiguration(schema: schema, isStoredInMemoryOnly: true)
            do {
                return try ModelContainer(for: schema, configurations: [fallbackConfig])
            } catch {
                fatalError("SwiftData ModelContainer konnte nicht initialisiert werden: \(error)")
            }
        }
    }
}
