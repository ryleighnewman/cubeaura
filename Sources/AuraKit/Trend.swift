import Foundation

/// Direction of a metric's recent movement.
public enum TrendDirection: Sendable, Equatable {
    case rising, falling, steady
}

/// A metric's change over a recent window of history, used for the small
/// "where is this heading" affordances on dashboard tiles.
public struct Trend: Sendable, Equatable {
    public let delta: Double
    public let direction: TrendDirection
    /// The actual span the delta covers (may be shorter than requested).
    public let window: TimeInterval

    /// Compare the newest reading against the oldest one inside `window`.
    /// Returns nil when history doesn't yet span at least a minute, so brand-new
    /// sessions don't show jumpy arrows. Scans only the tail of `history`.
    public static func compute(history: [Reading], metric: Metric,
                               tempUnit: TemperatureUnit = .celsius,
                               window: TimeInterval = 600) -> Trend? {
        guard let last = history.last else { return nil }
        let cutoff = last.receivedAt.addingTimeInterval(-window)

        var baseIndex = history.count - 1
        var i = history.count - 1
        while i >= 0, history[i].receivedAt >= cutoff {
            baseIndex = i
            i -= 1
        }
        let base = history[baseIndex]

        let span = last.receivedAt.timeIntervalSince(base.receivedAt)
        guard span >= 60 else { return nil }

        let delta = metric.value(last, tempUnit: tempUnit) - metric.value(base, tempUnit: tempUnit)
        let eps = epsilon(for: metric, tempUnit: tempUnit)
        let direction: TrendDirection = delta > eps ? .rising : (delta < -eps ? .falling : .steady)
        return Trend(delta: delta, direction: direction, window: span)
    }

    /// Noise floor per metric: changes smaller than this read as "steady".
    public static func epsilon(for metric: Metric, tempUnit: TemperatureUnit = .celsius) -> Double {
        switch metric {
        case .temperature, .dewPoint: return tempUnit == .fahrenheit ? 0.4 : 0.2
        case .humidity: return 1.0
        case .eco2: return 15
        case .tvoc: return 10
        case .aqi, .aqiS: return 3
        case .aqiUBA: return 0
        }
    }

    /// The delta as a signed display string in the metric's own formatting.
    public func formattedDelta(for metric: Metric) -> String {
        let sign = delta >= 0 ? "+" : "-"
        let magnitude = abs(delta)
        switch metric {
        case .temperature, .humidity, .dewPoint: return sign + Fmt.one(magnitude)
        default: return sign + Fmt.int(Int(magnitude.rounded()))
        }
    }
}
