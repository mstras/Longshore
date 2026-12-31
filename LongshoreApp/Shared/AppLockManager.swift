import SwiftUI
import LocalAuthentication
import Observation

// MARK: - Device auth capability

enum DeviceAuthAvailability: Equatable, Sendable {
    case faceID
    case touchID
    case passcodeOnly
    case unavailable

    var label: String {
        switch self {
        case .faceID:       return "Face ID"
        case .touchID:      return "Touch ID"
        case .passcodeOnly: return "Device Passcode"
        case .unavailable:  return "Biometrics / Passcode"
        }
    }

    var symbolName: String {
        switch self {
        case .faceID:       return "faceid"
        case .touchID:      return "touchid"
        case .passcodeOnly: return "lock.fill"
        case .unavailable:  return "lock.slash"
        }
    }
}

// MARK: - App Lock Manager

/// Client-side Face ID / Touch ID (with device-passcode fallback) app lock.
/// Stores only the boolean preference in `UserDefaults`; server secrets remain
/// strictly in Keychain.
@MainActor
@Observable
final class AppLockManager {
    static let shared = AppLockManager()
    static let enabledKey = "longshore.security.biometricLock"

    private(set) var isEnabled: Bool
    private(set) var isLocked: Bool
    private(set) var isPrivacyObscured: Bool = false
    private(set) var isAuthenticating: Bool = false
    var authErrorMessage: String?

    /// Prevents the system Face ID sheet's transient `.inactive` scenePhase
    /// from re-triggering the privacy shield / unlock prompt while toggling ON.
    private var isAuthenticatingForToggle = false

    private init() {
        let enabled = UserDefaults.standard.bool(forKey: Self.enabledKey)
        self.isEnabled = enabled
        self.isLocked = enabled
    }

    func availability() -> DeviceAuthAvailability {
        let context = LAContext()
        var error: NSError?
        guard context.canEvaluatePolicy(.deviceOwnerAuthentication, error: &error) else {
            return .unavailable
        }
        switch context.biometryType {
        case .faceID:  return .faceID
        case .touchID: return .touchID
        default:       return .passcodeOnly
        }
    }

    /// Requires a live biometric / passcode check before turning lock ON so
    /// users can never lock themselves out on an unsupported or broken setup.
    func enableWithAuthentication() async -> Bool {
        guard availability() != .unavailable else { return false }
        isAuthenticatingForToggle = true
        authErrorMessage = nil
        defer { isAuthenticatingForToggle = false }

        let context = LAContext()
        do {
            let ok = try await context.evaluatePolicy(
                .deviceOwnerAuthentication,
                localizedReason: "Verify your identity to enable App Lock."
            )
            if ok {
                isEnabled = true
                UserDefaults.standard.set(true, forKey: Self.enabledKey)
                isLocked = false
                isPrivacyObscured = false
                Haptics.notify(.success)
                return true
            }
            return false
        } catch {
            Haptics.notify(.error)
            return false
        }
    }

    func disable() {
        isEnabled = false
        UserDefaults.standard.set(false, forKey: Self.enabledKey)
        isLocked = false
        isPrivacyObscured = false
        authErrorMessage = nil
    }

    func lockForBackground() {
        guard isEnabled else { return }
        isLocked = true
        isPrivacyObscured = true
        authErrorMessage = nil
    }

    func handleScenePhaseChange(_ phase: ScenePhase) {
        switch phase {
        case .background:
            lockForBackground()
        case .inactive:
            if isEnabled && !isAuthenticating && !isAuthenticatingForToggle {
                isPrivacyObscured = true
            }
        case .active:
            isPrivacyObscured = false
            if isEnabled && isLocked && !isAuthenticating {
                Task { _ = await self.authenticate() }
            }
        @unknown default:
            break
        }
    }

    @discardableResult
    func authenticate() async -> Bool {
        guard isLocked, !isAuthenticating else { return !isLocked }
        isAuthenticating = true
        authErrorMessage = nil
        defer { isAuthenticating = false }

        let context = LAContext()
        do {
            let ok = try await context.evaluatePolicy(
                .deviceOwnerAuthentication,
                localizedReason: "Unlock Longshore"
            )
            if ok {
                isLocked = false
                isPrivacyObscured = false
                Haptics.notify(.success)
                return true
            }
            authErrorMessage = "Authentication failed. Tap Unlock to try again."
            return false
        } catch let laError as LAError {
            switch laError.code {
            case .userCancel, .appCancel, .systemCancel:
                authErrorMessage = "Authentication cancelled. Tap Unlock to try again."
            default:
                authErrorMessage = laError.localizedDescription
            }
            isLocked = true
            return false
        } catch {
            authErrorMessage = error.localizedDescription
            isLocked = true
            return false
        }
    }
}

// MARK: - Lock & Privacy Shield Overlay

struct AppLockOverlayView: View {
    var lockManager: AppLockManager

    private var authInfo: DeviceAuthAvailability {
        lockManager.availability()
    }

    var body: some View {
        ZStack {
            ScreenBackground()

            VStack(spacing: Theme.Spacing.xl) {
                VStack(spacing: Theme.Spacing.md) {
                    AppBrandIcon(size: 84, cornerRadius: 20)
                    Text("Longshore")
                        .font(.system(.largeTitle, design: .rounded).weight(.bold))
                        .foregroundStyle(.primary)
                }

                if lockManager.isLocked {
                    VStack(spacing: Theme.Spacing.md) {
                        Text("Locked")
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(.secondary)

                        if let msg = lockManager.authErrorMessage {
                            Text(msg)
                                .font(.caption)
                                .foregroundStyle(.secondary)
                                .multilineTextAlignment(.center)
                                .padding(.horizontal, Theme.Spacing.xl)
                        }

                        Button {
                            Haptics.impact(.light)
                            Task { _ = await lockManager.authenticate() }
                        } label: {
                            HStack(spacing: 8) {
                                if lockManager.isAuthenticating {
                                    ProgressView()
                                        .controlSize(.small)
                                        .tint(Theme.Color.accentInk)
                                } else {
                                    Image(systemName: authInfo.symbolName)
                                        .font(.body.weight(.semibold))
                                }
                                Text("Unlock with \(authInfo.label)")
                                    .font(.body.weight(.semibold))
                            }
                            .frame(minWidth: 220)
                        }
                        .buttonStyle(.borderedProminent)
                        .controlSize(.large)
                        .disabled(lockManager.isAuthenticating)
                    }
                }
            }
            .padding(Theme.Spacing.xl)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .ignoresSafeArea()
        .task {
            if lockManager.isLocked && !lockManager.isAuthenticating {
                _ = await lockManager.authenticate()
            }
        }
    }
}
