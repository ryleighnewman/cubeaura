import Foundation

/// User-selectable temperature unit. The device reports both °C and °F, so this
/// just chooses which to display.
public enum TemperatureUnit: String, CaseIterable, Sendable, Identifiable {
    case celsius
    case fahrenheit

    public var id: String { rawValue }
    public var symbol: String { self == .celsius ? "°C" : "°F" }
    public var label: String { self == .celsius ? "Celsius" : "Fahrenheit" }

    /// Convert a Celsius value to this unit. The single source for the C→F
    /// formula that the dew-point, threshold, and summary code all need.
    public func convert(_ celsius: Double) -> Double {
        self == .fahrenheit ? celsius * 9 / 5 + 32 : celsius
    }
}

public extension Reading {
    func temperature(in unit: TemperatureUnit) -> Double {
        // Derive F from C via the shared formula so every user-facing surface
        // agrees to the last digit (history/summary already compute it), instead
        // of mixing the device's separately-reported temperatureF here.
        unit == .celsius ? temperatureC : unit.convert(temperatureC)
    }
}

/// Small formatting helpers shared across screens.
public enum Fmt {
    public static func int(_ v: Int) -> String { v.formatted() }
    public static func one(_ v: Double) -> String { String(format: "%.1f", v) }
    public static func two(_ v: Double) -> String { String(format: "%.2f", v) }

    /// Compact span label for a duration in seconds (seconds, minutes, hours,
    /// days). The single source for chart Δt chips and zoom-window labels.
    public static func span(_ seconds: Double) -> String {
        let t = Int(seconds)
        if t < 90 { return "\(t)s" }
        if t < 5400 { return "\(t / 60)m" }
        if t < 172800 { return String(format: "%.1fh", seconds / 3600) }
        return String(format: "%.1fd", seconds / 86400)
    }

    /// Device uptime (ms) → compact human string.
    public static func uptime(_ ms: Int) -> String {
        let totalSeconds = ms / 1000
        let h = totalSeconds / 3600
        let m = (totalSeconds % 3600) / 60
        let s = totalSeconds % 60
        if h > 0 { return "\(h)h \(m)m" }
        if m > 0 { return "\(m)m \(s)s" }
        return "\(s)s"
    }
}
