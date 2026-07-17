import SwiftUI

/// The day's air-quality story at a glance: a one-line takeaway, a proportion
/// bar showing how the day split across the health bands, the key numbers, and
/// how the air feels right now (comfort verdict, dew point, absolute humidity).
public struct TodayDigestCard: View {
    private let report: DailyReport
    private let latest: Reading?
    private let tempUnit: TemperatureUnit

    public init(report: DailyReport, latest: Reading? = nil,
                tempUnit: TemperatureUnit = .celsius) {
        self.report = report
        self.latest = latest
        self.tempUnit = tempUnit
    }

    public var body: some View {
        GlassCard(padding: 11) {
            VStack(alignment: .leading, spacing: 6) {
                HStack(spacing: Space.s) {
                    Label("Today", systemImage: "sun.max").font(.headline)
                        .help(report.takeaway)
                    Spacer(minLength: 0)
                    comparisonChip
                }

                // Band bar (small) on the left, the day's numbers beside it on
                // the right: one compact row instead of two stacked ones.
                HStack(alignment: .center, spacing: 14) {
                    VStack(alignment: .leading, spacing: 4) {
                        bandBar.accessibilityLabel(bandBarDescription)
                        bandLegend
                    }
                    .frame(maxWidth: .infinity)
                    HStack(spacing: 0) {
                        MetricStat(value: "AQI \(report.averageAQI)", label: "average")
                        divider
                        MetricStat(value: "\(report.peakAQI)", label: "peak")
                        divider
                        MetricStat(value: Exposure.label(report.ventilationSeconds), label: "ventilate")
                    }
                    .frame(maxWidth: .infinity)
                }

                if let latest { Spacer(minLength: 0); comfortRow(latest) }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        }
    }

    // MARK: - Comfort (how the air feels right now, in small boxes)

    private func comfortRow(_ r: Reading) -> some View {
        let td = Comfort.dewPoint(tempC: r.temperatureC, humidity: r.humidity)
        let ah = Comfort.absoluteHumidity(tempC: r.temperatureC, humidity: r.humidity)
        let band = Comfort.dewPointBand(td)
        return HStack(spacing: 8) {
            comfortBox(band.severity <= .moderate ? "face.smiling" : "face.dashed",
                       "Feels", band.label, tint: band.severity.color.soft)
            comfortBox("drop.fill", "Dew Point",
                       Fmt.one(tempUnit.convert(td)) + tempUnit.symbol, tint: nil)
            comfortBox("humidity", "Abs. Humidity", Fmt.one(ah) + " g/m³", tint: nil)
        }
        .accessibilityElement(children: .combine)
    }

    private func comfortBox(_ icon: String, _ label: String, _ value: String,
                            tint: Color?) -> some View {
        HStack(spacing: 7) {
            Image(systemName: icon)
                .font(.caption)
                .foregroundStyle(tint ?? .secondary)
                .frame(width: 15)
            VStack(alignment: .leading, spacing: 1) {
                Text(label.uppercased()).font(.system(size: 9, weight: .medium))
                    .foregroundStyle(.secondary).lineLimit(1)
                Text(value).font(.callout.weight(.semibold)).monospacedDigit()
                    .foregroundStyle(tint ?? .primary).lineLimit(1)
            }
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 10).padding(.vertical, 5)
        .background(Color.secondary.opacity(0.06),
                    in: RoundedRectangle(cornerRadius: 9, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 9, style: .continuous)
            .stroke(Color.secondary.opacity(0.12), lineWidth: 0.5))
    }

    /// A single rounded bar whose colored spans are proportional to the time the
    /// day spent in each band, reading left (healthy) to right (worse).
    private var bandBar: some View {
        GeometryReader { geo in
            HStack(spacing: 0) {
                ForEach(report.segments) { seg in
                    seg.severity.color.opacity(0.78)
                        .frame(width: max(3, geo.size.width * seg.fraction))
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .clipShape(Capsule(style: .continuous))
            .overlay(Capsule(style: .continuous).strokeBorder(.white.opacity(0.10), lineWidth: 0.5))
        }
        .frame(height: 9)
    }

    /// Colored dots + band name + share, so the bar reads as data (e.g. a clean
    /// all-green day says "Good 100%" instead of an unexplained green bar).
    private var bandLegend: some View {
        HStack(spacing: 10) {
            ForEach(report.segments) { seg in
                HStack(spacing: 4) {
                    Circle().fill(seg.severity.color.soft).frame(width: 7, height: 7)
                    Text("\(seg.severity.label) \(Int((seg.fraction * 100).rounded()))%")
                        .font(.caption2).foregroundStyle(.secondary).lineLimit(1)
                }
            }
            Spacer(minLength: 0)
        }
    }

    private var bandBarDescription: Text {
        let parts = report.segments.map {
            "\($0.severity.label) \(Int(($0.fraction * 100).rounded())) percent"
        }
        return Text("Time by air quality: " + parts.joined(separator: ", "))
    }

    private var divider: some View {
        Rectangle().fill(.secondary.opacity(0.18)).frame(width: 1, height: 22)
    }

    /// A small pill comparing today's average AQI to yesterday's, when the prior
    /// day has data. Green when today is cleaner, amber when worse (calm palette,
    /// never red).
    @ViewBuilder private var comparisonChip: some View {
        if let delta = report.deltaVsYesterday {
            let same = delta == 0
            let cleaner = delta < 0
            let tint: Color = same ? .secondary : (cleaner ? .green : .orange)
            HStack(spacing: 3) {
                Image(systemName: same ? "equal" : (cleaner ? "arrow.down.right" : "arrow.up.right"))
                    .font(.caption2.weight(.bold))
                Text(same ? "same as yesterday"
                          : "\(abs(delta)) \(cleaner ? "cleaner" : "higher") than yesterday")
                    .font(.caption.weight(.medium))
            }
            .foregroundStyle(tint.soft)
            .padding(.horizontal, 8).padding(.vertical, 3)
            .background(tint.opacity(0.12), in: Capsule())
            .help("Today's average AQI \(report.averageAQI) vs yesterday's \(report.yesterdayAverageAQI ?? report.averageAQI)")
        }
    }
}
