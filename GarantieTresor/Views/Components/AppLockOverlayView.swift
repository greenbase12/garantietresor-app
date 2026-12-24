import SwiftUI

/// Vollbild-Datenschutz-Overlay bei aktiver Face-ID-/Touch-ID-Sperre.
struct AppLockOverlayView: View {
    @Environment(AppLockService.self) private var appLock

    var body: some View {
        ZStack {
            Color(.systemBackground)
                .ignoresSafeArea()

            VStack(spacing: 22) {
                ZStack {
                    Circle()
                        .fill(Color.accentColor.opacity(0.14))
                        .frame(width: 88, height: 88)
                    Image(systemName: appLock.biometrySymbolName)
                        .font(.system(size: 38))
                        .foregroundStyle(.tint)
                }
                .accessibilityHidden(true)

                VStack(spacing: 6) {
                    Text(AppConfiguration.appName)
                        .font(.title2.bold())
                    Text(String(localized: "Deine Belege sind geschützt."))
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                }

                if let errorMessage = appLock.lastErrorMessage {
                    Text(errorMessage)
                        .font(.footnote)
                        .foregroundStyle(.red)
                        .multilineTextAlignment(.center)
                        .padding(.horizontal, 24)
                }

                Button {
                    Task {
                        await appLock.unlock()
                    }
                } label: {
                    if appLock.isAuthenticating {
                        ProgressView()
                            .frame(minWidth: 160)
                    } else {
                        Label(
                            String(localized: "Mit \(appLock.biometryDisplayName) entsperren"),
                            systemImage: appLock.biometrySymbolName
                        )
                        .fontWeight(.semibold)
                    }
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.large)
                .disabled(appLock.isAuthenticating)
            }
            .padding(32)
        }
        .task {
            await appLock.unlock()
        }
    }
}
