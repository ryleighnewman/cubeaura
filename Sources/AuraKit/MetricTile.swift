import SwiftUI

/// Memoizes each metric's downsampled sparkline series. The series is a pure
/// function of (metric, unit, history), but the dashboard re-runs every tile's
/// body far more often than the history changes (chart hovers, drag gestures,
/// window resizes, a sibling tile's state). The full O(history) downsample only
/// needs to run when the history's tail id or count changes, so cache one series
/// per metric and reuse it across the other re-renders. Main-actor only, matching
/// where View bodies run.
@MainActor
private enum SparklineCache {
    private struct Key: Hashable { let unit: TemperatureUnit; let lastID: UUID?; let count: Int }
    private static var store: [Metric: (key: Key, series: [Double])] = [:]

    static func series(for metric: Metric, history: [Reading], tempUnit: TemperatureUnit) -> [Double] {
        let key = Key(unit: tempUnit, lastID: history.last?.id, count: history.count)
        if let hit = store[metric], hit.key == key { return hit.series }
        let series = metric.series(
            AuraChart.stableDownsample(history, to: 160) { metric.value($0, tempUnit: tempUnit) },
            tempUnit: tempUnit)
        store[metric] = (key, series)
        return series
    }
}

/// A restrained, Weather-style detail tile: identity-tinted label, a neutral
/// value, the status word in its severity color, the recent trend, and an
/// inline sparkline. Gas metrics show an honest warm-up state instead of
/// pretending near-zero boot readings are clean air.
public struct MetricTile: View {
    private let metric: Metric
    private let reading: Reading
    private let history: [Reading]
    private let tempUnit: TemperatureUnit

    public init(metric: Metric, reading: Reading, history: [Reading], tempUnit: TemperatureUnit = .celsius) {
        self.metric = metric
        self.reading = reading
        self.history = history
        self.tempUnit = tempUnit
    }

    private var warming: Bool { reading.isWarmingUp && metric.fromGasSensor }

    public var body: some View {
        let severity = metric.severity(reading)
        // Downsample readings before mapping: the sparkline draws at most ~120
        // points, so mapping the full (up to 20k) history every update is wasted
        // main-thread work that starves animations. Time-bucketed sampling keeps
        // the drawn points stable as readings stream (no per-second rewriggle).
        // Memoized so repeated body passes without new readings reuse the result.
        let series = SparklineCache.series(for: metric, history: history, tempUnit: tempUnit)
        GlassCard {
            VStack(alignment: .leading, spacing: Space.s) {
                HStack(spacing: 5) {
                    Image(systemName: metric.symbol)
                        .font(.caption.weight(.medium))
                        .foregroundStyle(.secondary)
                    Text(metric.name.uppercased())
                        .font(.caption.weight(.medium))
                        .foregroundStyle(.secondary)
                }

                HStack(alignment: .firstTextBaseline, spacing: 2) {
                    Text(warming ? "--" : metric.formatted(reading, tempUnit: tempUnit))
                        .font(.system(.title).weight(.medium))
                        .foregroundStyle(.primary)
                        .monospacedDigit()
                        .contentTransition(.numericText())
                        .animation(.smooth(duration: 0.35), value: metric.formatted(reading, tempUnit: tempUnit))
                    if !warming && !metric.unit(tempUnit).isEmpty {
                        Text(metric.unit(tempUnit)).font(.body).foregroundStyle(.secondary)
                    }
                    Spacer()
                }

                HStack {
                    if warming {
                        Text(AQIVerdict.warmingLabel)
                            .font(.caption2.weight(.medium))
                            .foregroundStyle(Color.orange.soft)
                    } else {
                        Text(severity.label)
                            .font(.caption2.weight(.medium))
                            .foregroundStyle(severity.color.soft)
                    }
                    Spacer()
                    if !warming, let trend = Trend.compute(history: history, metric: metric, tempUnit: tempUnit) {
                        trendLabel(trend)
                    }
                }

                if series.count >= 2 {
                    Spacer(minLength: 0)
                    Group {
                        if warming {
                            Sparkline(values: series, color: .secondary)
                        } else {
                            Sparkline(values: series, metric: metric, tempUnit: tempUnit)
                        }
                    }
                    .frame(height: 24)
                    .opacity(warming ? 0.4 : 1)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        }
        .contentShape(Rectangle())
    }

    /// Direction arrow + delta over the recent window. Tinted only when the
    /// movement is unambiguous (a gas metric rising is bad, falling is good);
    /// comfort metrics stay neutral because their ideal is a middle band.
    private func trendLabel(_ trend: Trend) -> some View {
        let symbol = switch trend.direction {
        case .rising: "arrow.up.right"
        case .falling: "arrow.down.right"
        case .steady: "arrow.right"
        }
        let color: Color = {
            guard metric.higherIsWorse else { return .secondary }
            switch trend.direction {
            case .rising: return .orange
            case .falling: return .green
            case .steady: return .secondary
            }
        }()
        return HStack(spacing: 3) {
            Image(systemName: symbol).font(.caption2.weight(.semibold))
            if trend.direction != .steady {
                Text(trend.formattedDelta(for: metric))
                    .font(.caption2.weight(.medium)).monospacedDigit()
            }
        }
        .foregroundStyle(color.soft)
        .help("Change over the last \(Int((trend.window / 60).rounded())) min")
    }
}
