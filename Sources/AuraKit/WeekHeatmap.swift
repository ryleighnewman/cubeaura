import SwiftUI

/// Bucketed hourly averages for the heatmap: up to seven day rows of 24 hours.
public struct WeekHeatmapData: Equatable, Sendable {
    public let days: [Date]          // startOfDay, oldest first
    public let cells: [[Double?]]    // [day][hour 0-23], nil = no data
}

/// A week-at-a-glance grid of the device's stored history: one row per day,
/// one cell per hour, colored by the quality band of that hour's average.
/// Patterns pop instantly - the yellow column at 18:00 every evening is
/// dinner cooking; clicking a cell zooms the graph to that hour.
public struct WeekHeatmap: View {
    /// Raw timestamped values; both device flash slots and this Mac's own
    /// readings reduce to this, so the two panes share one heatmap.
    private let samples: [(date: Date, value: Double)]
    private let metric: Metric
    private let tempUnit: TemperatureUnit
    private let onSelectHour: ((ClosedRange<Date>) -> Void)?

    public init(slots: [HistorySlot], metric: Metric, tempUnit: TemperatureUnit = .celsius,
                onSelectHour: ((ClosedRange<Date>) -> Void)? = nil) {
        self.samples = slots.compactMap { slot in
            slot.band(for: metric).map { (slot.date, $0.avg) }
        }
        self.metric = metric
        self.tempUnit = tempUnit
        self.onSelectHour = onSelectHour
    }

    /// The same heatmap over locally recorded readings (the Data pane).
    public init(readings: [Reading], metric: Metric, tempUnit: TemperatureUnit = .celsius,
                onSelectHour: ((ClosedRange<Date>) -> Void)? = nil) {
        self.samples = readings.map { ($0.receivedAt, metric.value($0)) }
        self.metric = metric
        self.tempUnit = tempUnit
        self.onSelectHour = onSelectHour
    }

    /// Average each hour's slot averages, keep the most recent 7 days.
    nonisolated public static func buckets(slots: [HistorySlot], metric: Metric,
                                           calendar: Calendar = .current) -> WeekHeatmapData {
        buckets(samples: slots.compactMap { slot in
            slot.band(for: metric).map { (slot.date, $0.avg) }
        }, calendar: calendar)
    }

    /// Hour-of-day averages over arbitrary timestamped values.
    nonisolated public static func buckets(samples: [(date: Date, value: Double)],
                                           calendar: Calendar = .current) -> WeekHeatmapData {
        var sums: [Date: [Int: (sum: Double, n: Int)]] = [:]
        for sample in samples {
            let day = calendar.startOfDay(for: sample.date)
            let hour = calendar.component(.hour, from: sample.date)
            var dayMap = sums[day] ?? [:]
            let cur = dayMap[hour] ?? (0, 0)
            dayMap[hour] = (cur.sum + sample.value, cur.n + 1)
            sums[day] = dayMap
        }
        let days = Array(sums.keys.sorted().suffix(7))
        let cells = days.map { day in
            (0..<24).map { hour -> Double? in
                guard let c = sums[day]?[hour], c.n > 0 else { return nil }
                return c.sum / Double(c.n)
            }
        }
        return WeekHeatmapData(days: days, cells: cells)
    }

    public var body: some View {
        let data = Self.buckets(samples: samples)
        VStack(alignment: .leading, spacing: 3) {
            ForEach(Array(data.days.enumerated()), id: \.element) { dayIndex, day in
                HStack(spacing: 3) {
                    Text(day, format: .dateTime.weekday(.abbreviated))
                        .font(.caption2).foregroundStyle(.secondary)
                        .frame(width: 34, alignment: .leading)
                        .help(day.formatted(date: .abbreviated, time: .omitted))
                    ForEach(0..<24, id: \.self) { hour in
                        cell(data.cells[dayIndex][hour], day: day, hour: hour)
                    }
                }
            }
            HStack(spacing: 3) {
                Color.clear.frame(width: 34, height: 1)
                ForEach(0..<24, id: \.self) { hour in
                    Text(hour % 6 == 0 ? "\(hour)" : "")
                        .font(.caption2).foregroundStyle(.tertiary)
                        .frame(maxWidth: .infinity)
                }
            }
        }
    }

    @ViewBuilder
    private func cell(_ value: Double?, day: Date, hour: Int) -> some View {
        let shape = RoundedRectangle(cornerRadius: 2.5, style: .continuous)
        if let value {
            let severity = AirQuality.classify(metric, value)
            Button {
                // Use calendar arithmetic, not raw seconds, so the framed hour is
                // correct across DST transitions.
                let cal = Calendar.current
                if let start = cal.date(bySettingHour: hour, minute: 0, second: 0, of: day),
                   let end = cal.date(byAdding: .hour, value: 1, to: start) {
                    onSelectHour?(start...end)
                }
            } label: {
                shape.fill(severity.color.opacity(0.85))
                    .frame(maxWidth: .infinity)
                    .frame(height: 16)
                    .contentShape(shape)
            }
            .buttonStyle(.plain)
            .focusEffectDisabled()
            .help("\(day.formatted(.dateTime.weekday(.wide))) \(hour):00 - avg \(display(value))\(metric.unit(tempUnit)) (\(severity.label))")
            .accessibilityLabel("\(day.formatted(.dateTime.weekday(.wide))) \(hour):00, average \(display(value))\(metric.unit(tempUnit)), \(severity.label)")
        } else {
            shape.fill(.secondary.opacity(0.10))
                .frame(maxWidth: .infinity)
                .frame(height: 16)
                // Empty hours carry no data; keep them out of the VoiceOver sweep.
                .accessibilityHidden(true)
        }
    }

    private func display(_ celsiusValue: Double) -> String {
        let v = metric == .temperature ? tempUnit.convert(celsiusValue) : celsiusValue
        return metric.format(v)
    }
}
