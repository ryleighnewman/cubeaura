import AppKit

/// Where CubeAura shows its icon: the Dock, the menu bar, or both. The Dock
/// half works by switching the activation policy (.regular <-> .accessory);
/// the menu bar half is the MenuBarExtra's isInserted binding in AuraApp.
public enum AppPresence {
    public static let dockKey = "showDockIcon"
    public static let menuBarKey = "showMenuBarIcon"

    /// Defaults read with a true default (key absent = shown).
    public static func isOn(_ key: String) -> Bool {
        UserDefaults.standard.object(forKey: key) == nil
            ? true
            : UserDefaults.standard.bool(forKey: key)
    }

    /// Show or hide the Dock icon. Hiding keeps the app fully running (windows,
    /// menu bar item, serial connection) - it just becomes a menu-bar-style app.
    public static func applyDockIcon(_ show: Bool) {
        NSApp.setActivationPolicy(show ? .regular : .accessory)
        if show {
            // Re-activating after .accessory keeps the windows in front.
            NSApp.activate(ignoringOtherApps: false)
        }
    }

    /// Apply the persisted Dock preference (called once at launch).
    public static func applyPersistedDockIcon() {
        applyDockIcon(isOn(dockKey))
    }
}
