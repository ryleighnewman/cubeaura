import SwiftUI

/// A plain-language read on how a metric has behaved over a span: a one-line
/// headline plus a sentence of detail (average, range, when it was worst, where
/// it's heading). Pure value logic so it can be unit-tested.
public struct MetricNarrative: Sendable, Equatable {
    public let headline: String
    public let detail: String
    public let severity: Severity
}

public enum GraphSummary {

    /// Build the narrative for `metric` over `readings` (optionally clipped to
    /// `range`). Returns nil until there are at least two usable readings.
    /// Gas-sensor warm-up readings are excluded so a fresh boot doesn't skew it.
    public static func narrative(for metric: Metric, readings: [Reading],
                                 tempUnit: TemperatureUnit = .celsius,
                                 range: ClosedRange<Date>? = nil) -> MetricNarrative? {
        let scoped = range.map { Array(AuraChart.window(readings, in: $0)) } ?? readings
        let pts = metric.fromGasSensor ? scoped.filter { !$0.isWarmingUp } : scoped
        guard pts.count >= 2 else { return nil }

        // One pass in reading order (preserving the exact left-to-right sum) for
        // the display/canonical averages, the display min/max, and the good-band
        // share, instead of allocating two temporary arrays and scanning ~7 times.
        var sumDisplay = 0.0, sumCanon = 0.0
        var lo = Double.greatestFiniteMagnitude, hi = -Double.greatestFiniteMagnitude
        var goodCount = 0
        for p in pts {
            let d = metric.value(p, tempUnit: tempUnit)
            sumDisplay += d
            sumCanon += metric.value(p, tempUnit: .celsius)
            if d < lo { lo = d }
            if d > hi { hi = d }
            if metric.severity(p) == .good { goodCount += 1 }
        }
        let n = Double(pts.count)
        let avg = sumDisplay / n
        let canonAvg = sumCanon / n
        let avgSeverity = AirQuality.classify(metric, canonAvg)

        // Share of readings that sit in the healthy (good) band.
        let goodPct = Int((Double(goodCount) / n * 100).rounded())

        // The reading that mattered most: the worst moment by severity, breaking
        // ties toward the more extreme value.
        let worst = pts.max { a, b in
            let sa = metric.severity(a).rawValue, sb = metric.severity(b).rawValue
            if sa != sb { return sa < sb }
            return abs(metric.value(a) - mid(metric)) < abs(metric.value(b) - mid(metric))
        }
        let worstSeverity = worst.map { metric.severity($0) } ?? avgSeverity

        let span = (pts.last!.receivedAt.timeIntervalSince(pts.first!.receivedAt))
        let multiDay = span > 86400

        // Headline.
        let headline = "\(subject(metric)) has been \(qualifier(metric, avgSeverity))."

        // Detail sentences.
        var parts: [String] = ["Averaged \(fmt(avg, metric))\(unitSuffix(metric, tempUnit))."]
        if hi - lo > tickEpsilon(metric) {
            parts.append("Ranged \(fmt(lo, metric)) to \(fmt(hi, metric)).")
        }
        if let worst, worstSeverity > .good, metric.higherIsWorse {
            parts.append("Worst was \(fmt(metric.value(worst, tempUnit: tempUnit), metric))\(unitSuffix(metric, tempUnit)) at \(timeLabel(worst.receivedAt, multiDay: multiDay)).")
        }
        if let trend = Trend.compute(history: pts, metric: metric, tempUnit: tempUnit, window: span) {
            parts.append(trendPhrase(metric, trend.direction))
        }
        if goodPct >= 5 && goodPct <= 95 {
            parts.append("Healthy \(goodPct)% of the time.")
        }

        return MetricNarrative(headline: headline, detail: parts.joined(separator: " "),
                               severity: avgSeverity)
    }

    /// Narrative for the device's aggregated history (min/avg/max slots).
    public static func narrative(forSlots slots: [HistorySlot], metric: Metric,
                                 tempUnit: TemperatureUnit = .celsius) -> MetricNarrative? {
        let bands = slots.compactMap { slot -> (Date, avg: Double, min: Double, max: Double)? in
            guard let b = slot.band(for: metric) else { return nil }
            return (slot.date, b.avg, b.min, b.max)
        }
        guard bands.count >= 2 else { return nil }

        let canonAvg = bands.map(\.avg).reduce(0, +) / Double(bands.count)
        let avgSeverity = AirQuality.classify(metric, canonAvg)
        let loCanon = bands.map(\.min).min() ?? 0
        let hiCanon = bands.map(\.max).max() ?? 0
        let span = bands.last!.0.timeIntervalSince(bands.first!.0)
        let multiDay = span > 86400

        let headline = "\(subject(metric)) has been \(qualifier(metric, avgSeverity))."
        var parts: [String] = ["Averaged \(fmt(disp(canonAvg, metric, tempUnit), metric))\(unitSuffix(metric, tempUnit))."]
        if hiCanon - loCanon > tickEpsilon(metric) {
            parts.append("Ranged \(fmt(disp(loCanon, metric, tempUnit), metric)) to \(fmt(disp(hiCanon, metric, tempUnit), metric)).")
        }
        if metric.higherIsWorse, let worst = bands.max(by: { $0.max < $1.max }),
           AirQuality.classify(metric, worst.max) > .good {
            parts.append("Peaked at \(fmt(disp(worst.max, metric, tempUnit), metric))\(unitSuffix(metric, tempUnit)) around \(timeLabel(worst.0, multiDay: multiDay)).")
        }
        if let first = bands.first?.avg, let last = bands.last?.avg {
            let delta = last - first
            let direction: TrendDirection = abs(delta) <= Trend.epsilon(for: metric)
                ? .steady : (delta > 0 ? .rising : .falling)
            parts.append(trendPhrase(metric, direction))
        }
        return MetricNarrative(headline: headline, detail: parts.joined(separator: " "),
                               severity: avgSeverity)
    }

    /// Convert a canonical (°C) value to the display unit when needed.
    private static func disp(_ canonical: Double, _ m: Metric, _ u: TemperatureUnit) -> Double {
        (m == .temperature || m == .dewPoint) ? u.convert(canonical) : canonical
    }

    // MARK: - Phrasing

    private static func subject(_ m: Metric) -> String {
        switch m {
        case .aqi: return "Air quality"
        case .eco2: return "CO₂"
        case .tvoc: return "VOCs"
        case .aqiUBA: return "The UBA index"
        case .aqiS: return "AQI-S"
        default: return m.name
        }
    }

    /// A friendly word for the average band, metric-aware for the good case.
    private static func qualifier(_ m: Metric, _ s: Severity) -> String {
        guard s == .good else {
            switch s {
            case .moderate: return "moderate"
            case .sensitive: return "elevated"
            case .unhealthy: return "unhealthy"
            case .veryUnhealthy: return "very unhealthy"
            case .hazardous: return "hazardous"
            case .good: return "good"
            }
        }
        switch m {
        case .temperature, .dewPoint: return "comfortable"
        case .humidity: return "comfortable"
        case .eco2: return "fresh"
        case .tvoc: return "low"
        default: return "good"
        }
    }

    private static func trendPhrase(_ m: Metric, _ direction: TrendDirection) -> String {
        switch direction {
        case .steady: return "Holding steady."
        case .rising: return m.higherIsWorse ? "Trending up (worsening)." : "Trending up."
        case .falling: return m.higherIsWorse ? "Trending down (improving)." : "Trending down."
        }
    }

    // MARK: - Helpers

    /// The center of a comfort metric's ideal band, used to break worst-moment
    /// ties toward the more extreme reading.
    private static func mid(_ m: Metric) -> Double {
        switch m {
        case .temperature: return 22
        case .humidity: return 47
        case .dewPoint: return 12
        default: return .greatestFiniteMagnitude * 0 // gas metrics: 0, so larger = worse
        }
    }

    private static func tickEpsilon(_ m: Metric) -> Double {
        switch m {
        case .temperature, .dewPoint, .humidity: return 0.1
        default: return 0.5
        }
    }

    private static func unitSuffix(_ m: Metric, _ u: TemperatureUnit) -> String {
        let unit = m.unit(u)
        return unit.isEmpty ? "" : (m == .humidity ? unit : " \(unit)")
    }

    private static func fmt(_ v: Double, _ m: Metric) -> String { m.format(v) }

    private static func timeLabel(_ date: Date, multiDay: Bool) -> String {
        multiDay ? date.formatted(.dateTime.month().day().hour().minute())
                 : date.formatted(.dateTime.hour().minute())
    }
}

/// Renders a `MetricNarrative` as a compact, calm status line for a graph card.
public struct GraphSummaryView: View {
    private let narrative: MetricNarrative
    public init(_ narrative: MetricNarrative) { self.narrative = narrative }

    public var body: some View {
        HStack(alignment: .top, spacing: 8) {
            Circle().fill(narrative.severity.color)
                .frame(width: 8, height: 8)
                .padding(.top, 4)
            VStack(alignment: .leading, spacing: 2) {
                Text(narrative.headline)
                    .font(.callout.weight(.medium))
                    .foregroundStyle(.primary)
                Text(narrative.detail)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 0)
        }
    }
}
