import Foundation

/// A plain-language digest of the air quality so far today: how the day's time
/// split across the health bands, its average and peak AQI, and how long the
/// room needed ventilating. Pure and unit-tested; the dashboard renders it.
public struct DailyReport: Sendable, Equatable {
    /// One health band's share of the measured day.
    public struct Segment: Sendable, Equatable, Identifiable {
        public let severity: Severity
        public let seconds: TimeInterval
        public let fraction: Double
        public var id: Int { severity.rawValue }
    }

    public let span: ClosedRange<Date>
    public let measuredSeconds: TimeInterval
    public let averageAQI: Int
    public let peakAQI: Int
    public let peakDate: Date
    public let dominant: Severity
    public let healthyFraction: Double
    public let ventilationSeconds: TimeInterval
    /// Longest uninterrupted run of healthy (good-band) air today.
    public let longestHealthyStreak: TimeInterval
    /// Bands that held any time, ordered best to worst for a left-to-right bar.
    public let segments: [Segment]
    public let takeaway: String
    /// Average AQI over the previous calendar day, when that day has data - so
    /// the card can say whether today is cleaner. nil when there's no history yet.
    public let yesterdayAverageAQI: Int?

    /// Signed change in average AQI from yesterday to today (negative = cleaner).
    public var deltaVsYesterday: Int? {
        yesterdayAverageAQI.map { averageAQI - $0 }
    }

    /// Build a report for the calendar day of the most recent reading. Returns
    /// nil until there are at least two live (non-warmup) readings covering a
    /// little time, so a fresh session doesn't render an empty digest.
    public static func today(from history: [Reading],
                             calendar: Calendar = .current,
                             maxGap: TimeInterval = 120) -> DailyReport? {
        guard let last = history.last else { return nil }
        let dayStart = calendar.startOfDay(for: last.receivedAt)
        guard dayStart < last.receivedAt else { return nil }
        let range = dayStart...last.receivedAt
        let slice = Array(AuraChart.window(history, in: range))
        let live = slice.filter { !$0.isWarmingUp }
        guard live.count >= 2 else { return nil }

        // Time-weighted band durations: each reading's band holds until the next
        // one, with gaps capped so a stall or disconnect doesn't count as time.
        // The same pass tracks the longest uninterrupted healthy run.
        var durations: [Severity: TimeInterval] = [:]
        var longestGood: TimeInterval = 0, currentGood: TimeInterval = 0
        for (prev, next) in zip(slice, slice.dropFirst()) where !prev.isWarmingUp {
            let dt = min(max(next.receivedAt.timeIntervalSince(prev.receivedAt), 0), maxGap)
            let band = AirQuality.overall(prev)
            durations[band, default: 0] += dt
            if band == .good {
                currentGood += dt
                longestGood = max(longestGood, currentGood)
            } else {
                currentGood = 0
            }
        }
        let measured = durations.values.reduce(0, +)
        guard measured > 0 else { return nil }

        let aqis = live.map(\.aqi)
        let avg = Int((Double(aqis.reduce(0, +)) / Double(aqis.count)).rounded())
        let peak = live.max { $0.aqi < $1.aqi } ?? last
        let dominant = durations.max { $0.value < $1.value }?.key ?? .good
        let healthy = (durations[.good] ?? 0) / measured
        let vent = Exposure.timeAbove(1000, metric: .eco2, in: history, range: range)

        // Yesterday's average AQI (if the prior calendar day has any live data),
        // so the card can show whether today is trending cleaner.
        var yesterdayAvg: Int?
        if let yStart = calendar.date(byAdding: .day, value: -1, to: dayStart) {
            let yLive = AuraChart.window(history, in: yStart...dayStart).filter { !$0.isWarmingUp }
            if yLive.count >= 2 {
                let ys = yLive.map(\.aqi)
                yesterdayAvg = Int((Double(ys.reduce(0, +)) / Double(ys.count)).rounded())
            }
        }

        let segments = Severity.allCases.compactMap { sev -> Segment? in
            guard let s = durations[sev], s > 0 else { return nil }
            return Segment(severity: sev, seconds: s, fraction: s / measured)
        }.sorted { $0.severity < $1.severity }

        return DailyReport(
            span: range, measuredSeconds: measured, averageAQI: avg,
            peakAQI: peak.aqi, peakDate: peak.receivedAt, dominant: dominant,
            healthyFraction: healthy, ventilationSeconds: vent,
            longestHealthyStreak: longestGood, segments: segments,
            takeaway: makeTakeaway(dominant: dominant, healthy: healthy,
                                   peakAQI: peak.aqi, avg: avg, vent: vent),
            yesterdayAverageAQI: yesterdayAvg)
    }

    private static func makeTakeaway(dominant: Severity, healthy: Double,
                                     peakAQI: Int, avg: Double, vent: TimeInterval) -> String {
        makeTakeaway(dominant: dominant, healthy: healthy, peakAQI: peakAQI,
                     avg: Int(avg.rounded()), vent: vent)
    }

    private static func makeTakeaway(dominant: Severity, healthy: Double,
                                     peakAQI: Int, avg: Int, vent: TimeInterval) -> String {
        let peakBand = AirQuality.aqi(peakAQI)
        if healthy >= 0.9 {
            return "Clean air nearly all day - nothing to do."
        }
        if peakBand >= .unhealthy {
            return "Mostly \(dominant.label.lowercased()), but air reached \(peakBand.label.lowercased()) at its worst. Ventilating helps."
        }
        if vent >= 1800 {
            return "A fair stretch of elevated CO₂ today - fresh air would help."
        }
        if dominant <= .moderate {
            return "A comfortable day overall, averaging AQI \(avg)."
        }
        return "Air was \(dominant.label.lowercased()) for much of the day - worth a little ventilation."
    }
}
