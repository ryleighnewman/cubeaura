import Foundation

/// Cumulative time a metric spent at or above a threshold - the "how long was
/// the air actually bad" number that a snapshot value can't tell you.
public enum Exposure {
    /// Seconds within `range` where `metric` sat at or above `threshold`.
    /// Each consecutive pair of readings contributes its gap (capped at
    /// `maxGap`, so stream stalls and disconnects don't count as exposure)
    /// when the earlier reading was at or above the threshold.
    nonisolated public static func timeAbove(_ threshold: Double, metric: Metric,
                                             in history: [Reading],
                                             range: ClosedRange<Date>,
                                             maxGap: TimeInterval = 120) -> TimeInterval {
        // Iterate the slice pairwise without copying to an Array (this runs on
        // every dashboard reading update). zip avoids integer indexing, which
        // would trap on an ArraySlice whose indices are not 0-based.
        let slice = AuraChart.window(history, in: range)
        guard slice.count >= 2 else { return 0 }
        var total: TimeInterval = 0
        for (prev, next) in zip(slice, slice.dropFirst()) where metric.value(prev) >= threshold {
            let dt = next.receivedAt.timeIntervalSince(prev.receivedAt)
            total += min(max(dt, 0), maxGap)
        }
        return total
    }

    /// "0 min", "<1 min", "38 min", "2.4 h".
    nonisolated public static func label(_ seconds: TimeInterval) -> String {
        if seconds <= 0 { return "0 min" }
        if seconds < 60 { return "<1 min" }
        if seconds < 5400 { return "\(Int((seconds / 60).rounded())) min" }
        return String(format: "%.1f h", seconds / 3600)
    }
}
