import SwiftUI

/// Colors a chart's vertical axis by air quality: every Y position gets the
/// color of the severity band that value falls in, so lines and fills read as
/// "green where good, red where bad" at the exact heights where that's true.
/// Band-shaped comfort metrics work too - humidity shades red at the dry
/// bottom, green through the comfortable middle, and red again up high.
/// Because stops are anchored to real values, a zoomed-in chart of clean air
/// stays green instead of stretching a full green-to-red ramp across it.
public enum SeverityRamp {

    /// (location 0...1 from plot bottom to top, severity) sampled across the
    /// displayed Y domain. Pure math, unit-tested; the gradient builders below
    /// just map severities to colors.
    nonisolated public static func sampledSeverities(
        for metric: Metric, in domain: ClosedRange<Double>,
        samples: Int = 33, tempUnit: TemperatureUnit = .celsius
    ) -> [(location: Double, severity: Severity)] {
        let lo = domain.lowerBound, hi = domain.upperBound
        guard hi > lo, samples >= 2 else {
            let s = AirQuality.classify(metric, canonical(lo, metric, tempUnit))
            return [(0, s), (1, s)]
        }
        return (0..<samples).map { i in
            let f = Double(i) / Double(samples - 1)
            let display = lo + f * (hi - lo)
            return (f, AirQuality.classify(metric, canonical(display, metric, tempUnit)))
        }
    }

    /// Displayed values come back to canonical units before classification
    /// (the severity tables are defined in °C).
    nonisolated static func canonical(_ value: Double, _ metric: Metric, _ tempUnit: TemperatureUnit) -> Double {
        switch metric {
        case .temperature, .dewPoint:
            return tempUnit == .fahrenheit ? (value - 32) * 5 / 9 : value
        default:
            return value
        }
    }

    /// Gradient stops for the sampled ramp, optionally dimmed for area fills.
    public static func stops(for metric: Metric, in domain: ClosedRange<Double>,
                             tempUnit: TemperatureUnit = .celsius,
                             opacity: Double = 1) -> [Gradient.Stop] {
        sampledSeverities(for: metric, in: domain, tempUnit: tempUnit).map {
            Gradient.Stop(color: $0.severity.color.opacity(opacity), location: $0.location)
        }
    }

    /// Vertical line gradient (plot bottom to top) anchored to the Y domain.
    public static func lineGradient(for metric: Metric, in domain: ClosedRange<Double>,
                                    tempUnit: TemperatureUnit = .celsius) -> LinearGradient {
        LinearGradient(stops: stops(for: metric, in: domain, tempUnit: tempUnit),
                       startPoint: .bottom, endPoint: .top)
    }

    /// The same ramp at fill strength, for the area under the line.
    public static func areaGradient(for metric: Metric, in domain: ClosedRange<Double>,
                                    tempUnit: TemperatureUnit = .celsius,
                                    opacity: Double = 0.16) -> LinearGradient {
        LinearGradient(stops: stops(for: metric, in: domain, tempUnit: tempUnit, opacity: opacity),
                       startPoint: .bottom, endPoint: .top)
    }

    /// Pad a raw data range so lines don't hug the plot edges. Also gives a
    /// sensible span when every sample carries the same value.
    nonisolated public static func paddedDomain(_ lo: Double, _ hi: Double,
                                                fraction: Double = 0.08,
                                                floor: Double? = nil) -> ClosedRange<Double> {
        func clampLower(_ v: Double) -> Double { floor.map { max($0, v) } ?? v }
        guard hi > lo else {
            let pad = max(abs(lo) * 0.05, 1)
            return clampLower(lo - pad)...(lo + pad)
        }
        let pad = (hi - lo) * fraction
        return clampLower(lo - pad)...(hi + pad)
    }

    /// Round a rough step to the nearest 1 / 2 / 5 x 10^n, so axis gridlines land
    /// on human numbers.
    nonisolated public static func niceStep(_ rough: Double) -> Double {
        guard rough > 0, rough.isFinite else { return 1 }
        let mag = pow(10, (log10(rough)).rounded(.down))
        let norm = rough / mag                 // in [1, 10)
        let nice: Double = norm < 1.5 ? 1 : (norm < 3 ? 2 : (norm < 7 ? 5 : 10))
        return nice * mag
    }

    /// A y-domain that snaps its bounds outward to a "nice" grid instead of
    /// hugging the exact visible min/max. This keeps a live chart's axis STILL:
    /// reading-to-reading wiggles no longer rescale it every frame - it only
    /// steps when the data actually crosses one of the round gridlines. Use this
    /// (not `paddedDomain`) for streaming charts so the scale reads as steady.
    nonisolated public static func stableDomain(_ lo: Double, _ hi: Double,
                                                floor: Double? = nil) -> ClosedRange<Double> {
        func clampLower(_ v: Double) -> Double { floor.map { max($0, v) } ?? v }
        guard lo.isFinite, hi.isFinite else { return clampLower(0)...1 }
        // Flat data: center it in a nice band so it isn't a line pinned to an edge.
        guard hi > lo else {
            let step = niceStep(max(abs(lo), 1) * 0.2)
            let lower = clampLower((lo / step).rounded(.down) * step - step)
            let upper = (hi / step).rounded(.up) * step + step
            return lower...(max(upper, lower + step))
        }
        // ~3 divisions of headroom, quantized so the axis stays put across noise.
        let step = niceStep((hi - lo) / 3)
        var lower = (lo / step).rounded(.down) * step
        var upper = (hi / step).rounded(.up) * step
        // Keep at least a sliver of margin so the trace never touches an edge.
        if lo - lower < step * 0.001 { lower -= step }
        if upper - hi < step * 0.001 { upper += step }
        lower = clampLower(lower)
        if upper <= lower { upper = lower + step }
        return lower...upper
    }
}
