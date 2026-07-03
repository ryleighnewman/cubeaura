import SwiftUI

public extension Metric {
    /// Each metric's identity tint, used for its symbol and label so tiles are
    /// scannable at a glance (the way Weather tints its detail cards). Status
    /// semantics stay with `Severity.color`; this is identity, not judgement.
    var tint: Color {
        switch self {
        case .temperature: return .orange
        case .humidity: return .cyan
        case .eco2: return .teal
        case .tvoc: return .purple
        case .dewPoint: return .blue
        case .aqi: return .green
        case .aqiUBA: return .indigo
        case .aqiS: return .gray
        }
    }
}
