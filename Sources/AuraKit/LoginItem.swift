import ServiceManagement
import os

/// Start-at-login support via the modern ServiceManagement API (macOS 13+).
/// `SMAppService.mainApp` registers the app itself as a login item, managed by
/// the system in Settings > General > Login Items. No privileged helper and no
/// extra entitlement are needed, so this stays sandbox-safe for the App Store.
public enum LoginItem {
    private static let log = Logger(subsystem: "com.aura.monitor", category: "LoginItem")

    /// Whether CubeAura is set to open at login. `.requiresApproval` counts as on:
    /// the app is registered and the user just needs to approve it in System
    /// Settings, so the switch shouldn't read as off.
    public static var isEnabled: Bool {
        switch SMAppService.mainApp.status {
        case .enabled, .requiresApproval: return true
        default: return false
        }
    }

    /// Register or unregister the app as a login item. Returns whether the change
    /// was applied without error so the caller can revert the switch on failure.
    /// Already being in the requested state is a harmless no-op.
    @discardableResult
    public static func setEnabled(_ enabled: Bool) -> Bool {
        do {
            let status = SMAppService.mainApp.status
            if enabled {
                guard status != .enabled else { return true }
                try SMAppService.mainApp.register()
            } else {
                guard status == .enabled else { return true }
                try SMAppService.mainApp.unregister()
            }
            return true
        } catch {
            log.error("Could not \(enabled ? "enable" : "disable", privacy: .public) launch at login: \(error.localizedDescription, privacy: .public)")
            return false
        }
    }
}
