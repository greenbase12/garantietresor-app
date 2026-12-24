import Foundation
import LocalAuthentication
import Observation

/// Verwaltet die optionale biometrische App-Sperre (Face ID / Touch ID / Gerätecode).
/// Schützt gespeicherte Belege und Seriennummern auch im iOS App Switcher.
@MainActor
@Observable
final class AppLockService {
    private(set) var isLockEnabled: Bool
    private(set) var isLocked: Bool
    private(set) var isAuthenticating: Bool = false
    private(set) var lastErrorMessage: String?

    init() {
        let enabled = UserDefaults.standard.bool(forKey: AppConfiguration.DefaultsKey.appLockEnabled)
        self.isLockEnabled = enabled
        self.isLocked = enabled
    }

    var canUseDeviceAuthentication: Bool {
        let context = LAContext()
        var error: NSError?
        return context.canEvaluatePolicy(.deviceOwnerAuthentication, error: &error)
    }

    var biometryDisplayName: String {
        let context = LAContext()
        _ = context.canEvaluatePolicy(.deviceOwnerAuthenticationWithBiometrics, error: nil)
        switch context.biometryType {
        case .faceID:  return "Face ID"
        case .touchID: return "Touch ID"
        case .opticID: return "Optic ID"
        default:       return String(localized: "Gerätecode")
        }
    }

    var biometrySymbolName: String {
        let context = LAContext()
        _ = context.canEvaluatePolicy(.deviceOwnerAuthenticationWithBiometrics, error: nil)
        switch context.biometryType {
        case .faceID:  return "faceid"
        case .touchID: return "touchid"
        case .opticID: return "opticid"
        default:       return "lock.shield"
        }
    }

    /// Aktiviert oder deaktiviert die App-Sperre. Vor dem Aktivieren wird einmalig authentifiziert,
    /// damit sich der Nutzer nie aussperrt.
    @discardableResult
    func setLockEnabled(_ enabled: Bool) async -> Bool {
        lastErrorMessage = nil

        if enabled {
            guard canUseDeviceAuthentication else {
                lastErrorMessage = String(localized: "Auf diesem Gerät ist weder Face ID/Touch ID noch ein Gerätecode eingerichtet.")
                isLockEnabled = false
                return false
            }

            let authenticated = await evaluateAuthentication(
                reason: String(localized: "Bestätige deine Identität, um die App-Sperre für GarantieTresor zu aktivieren.")
            )
            guard authenticated else {
                isLockEnabled = false
                return false
            }
            isLockEnabled = true
            isLocked = false
            UserDefaults.standard.set(true, forKey: AppConfiguration.DefaultsKey.appLockEnabled)
            return true
        } else {
            isLockEnabled = false
            isLocked = false
            UserDefaults.standard.set(false, forKey: AppConfiguration.DefaultsKey.appLockEnabled)
            return true
        }
    }

    func lockIfEnabled() {
        guard isLockEnabled else { return }
        isLocked = true
        lastErrorMessage = nil
    }

    func unlock() async {
        guard isLockEnabled, isLocked, !isAuthenticating else { return }
        lastErrorMessage = nil

        let success = await evaluateAuthentication(
            reason: String(localized: "Entsperre GarantieTresor, um deine Belege und Garantien anzuzeigen.")
        )
        if success {
            isLocked = false
        }
    }

    private func evaluateAuthentication(reason: String) async -> Bool {
        isAuthenticating = true
        defer { isAuthenticating = false }

        let context = LAContext()
        context.localizedFallbackTitle = String(localized: "Gerätecode verwenden")

        do {
            return try await context.evaluatePolicy(.deviceOwnerAuthentication, localizedReason: reason)
        } catch let error as LAError {
            switch error.code {
            case .userCancel, .systemCancel, .appCancel:
                lastErrorMessage = nil
            default:
                lastErrorMessage = error.localizedDescription
            }
            return false
        } catch {
            lastErrorMessage = error.localizedDescription
            return false
        }
    }
}
