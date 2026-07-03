import Foundation

/// App-wide notifications so menu commands (in the executable) can drive the
/// main window (in AuraKit) without tight coupling.
public extension Notification.Name {
    static let auraSelectPane = Notification.Name("auraSelectPane")
    static let auraOpenMini = Notification.Name("auraOpenMini")
    static let auraReconnect = Notification.Name("auraReconnect")
    static let auraDisconnect = Notification.Name("auraDisconnect")
    /// Jump to the Data pane zoomed around a moment in time (object: Date).
    static let auraShowInData = Notification.Name("auraShowInData")
}

/// Switch to the Data pane and frame it around `date`. Posts the pane switch
/// first, then the zoom request a beat later so the Data view is mounted and
/// listening when the zoom arrives.
@MainActor
public func auraJumpToData(around date: Date) {
    NotificationCenter.default.post(name: .auraSelectPane, object: AuraPane.trends.rawValue)
    DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) {
        NotificationCenter.default.post(name: .auraShowInData, object: date)
    }
}
