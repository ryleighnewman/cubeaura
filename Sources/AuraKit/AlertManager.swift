import Foundation
import UserNotifications

/// Posts a local notification when overall air quality worsens past a threshold,
/// with a cooldown so it never spams. Safe to reference in non-app contexts
/// (tests / CLI): it no-ops when there is no app bundle.
@MainActor
public final class AlertManager {
    public static let shared = AlertManager()

    private var authorized = false
    private var lastSeverity: Severity = .good
    /// Monotonic so a backward wall-clock change can't suppress danger alerts.
    private var lastAlert: ContinuousClock.Instant?
    private let cooldown: Duration = .seconds(300)

    private init() {}

    private var canNotify: Bool { Bundle.main.bundleIdentifier != nil }

    public func requestAuthorization() {
        guard canNotify else { return }
        UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound]) { [weak self] granted, _ in
            Task { @MainActor in self?.authorized = granted }
        }
    }

    /// Reset alert history so a fresh connection session can alert again from
    /// scratch. Called on disconnect / connection loss so a persistently
    /// unhealthy room re-notifies once per new session instead of staying silent.
    public func reset() {
        lastSeverity = .good
        lastAlert = nil
    }

    /// Called for each new reading; fires only on a worsening crossing into
    /// Unhealthy-or-worse, respecting the Settings toggle and cooldown.
    ///
    /// State is delivery-driven: `lastSeverity`/`lastAlert` advance ONLY when a
    /// notification is actually posted. That way an escalation swallowed by the
    /// cooldown, or a first reading that arrives before notification
    /// authorization lands, can still fire on a later reading instead of being
    /// permanently latched away.
    public func evaluate(_ reading: Reading) {
        // Warm-up gas readings aren't real air quality (every other surface shows
        // "--"), so never alert or latch on them.
        guard !reading.isWarmingUp else { lastSeverity = .good; return }

        let enabled = UserDefaults.standard.object(forKey: "notificationsEnabled") as? Bool ?? true
        let severity = AirQuality.overall(reading)

        // Follow improvements down immediately so a later worsening can re-fire.
        if severity < lastSeverity { lastSeverity = severity }

        guard enabled, severity >= .unhealthy, severity > lastSeverity else { return }
        if let last = lastAlert, ContinuousClock().now - last < cooldown { return }

        if post(severity, reading) {
            lastAlert = ContinuousClock().now
            lastSeverity = severity
        }
    }

    /// Post a one-off informational notification (e.g. connection changes).
    public func notify(title: String, body: String) {
        guard canNotify, authorized else { return }
        let content = UNMutableNotificationContent()
        content.title = title
        content.body = body
        content.sound = .default
        let request = UNNotificationRequest(identifier: UUID().uuidString, content: content, trigger: nil)
        UNUserNotificationCenter.current().add(request)
    }

    /// Returns true only if the notification was actually enqueued (bundle
    /// present and authorized), so callers can gate their state on real delivery.
    @discardableResult
    private func post(_ severity: Severity, _ reading: Reading) -> Bool {
        guard canNotify, authorized else { return false }
        let content = UNMutableNotificationContent()
        content.title = "Air quality: \(severity.label)"
        content.body = "AQI \(reading.aqi) · eCO₂ \(reading.display(.eco2)) · TVOC \(reading.display(.tvoc))"
        content.sound = .default
        let request = UNNotificationRequest(identifier: UUID().uuidString, content: content, trigger: nil)
        UNUserNotificationCenter.current().add(request)
        return true
    }
}
