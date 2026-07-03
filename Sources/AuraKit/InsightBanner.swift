import SwiftUI

/// An actionable, plain-language recommendation derived from the latest reading.
public struct InsightBanner: View {
    private let reading: Reading
    public init(reading: Reading) { self.reading = reading }

    public var body: some View {
        let insight = Self.insight(for: reading)
        HStack(spacing: 12) {
            Image(systemName: insight.symbol)
                .font(.title2)
                .foregroundStyle(insight.severity.color)
            Text(insight.message)
                .font(.callout.weight(.medium))
                .foregroundStyle(.primary)
            Spacer(minLength: 0)
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(insight.severity.color.opacity(0.12),
                    in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .strokeBorder(insight.severity.color.opacity(0.25), lineWidth: 1)
        )
    }

    public struct Insight: Sendable {
        public let message: String
        public let symbol: String
        public let severity: Severity
    }

    public static func insight(for r: Reading) -> Insight {
        if r.isWarmingUp {
            return Insight(message: "Gas sensor warming up - air quality readings will stabilize in about a minute.",
                           symbol: "hourglass", severity: .moderate)
        }
        if AirQuality.eco2(r.eco2) >= .sensitive {
            return Insight(message: "CO₂ is elevated - open a window or improve ventilation.",
                           symbol: "wind", severity: AirQuality.eco2(r.eco2))
        }
        if AirQuality.tvoc(r.etvoc) >= .sensitive {
            return Insight(message: "VOCs are elevated - ventilate and check for sources.",
                           symbol: "aqi.medium", severity: AirQuality.tvoc(r.etvoc))
        }
        if AirQuality.humidity(r.humidity) >= .sensitive {
            return r.humidity < 30
                ? Insight(message: "Air is dry - a humidifier would help comfort.",
                          symbol: "humidity", severity: AirQuality.humidity(r.humidity))
                : Insight(message: "Humidity is high - consider a dehumidifier.",
                          symbol: "humidity.fill", severity: AirQuality.humidity(r.humidity))
        }
        switch AirQuality.overall(r) {
        case .good:
            return Insight(message: "Air quality is clean and healthy.",
                           symbol: "leaf.fill", severity: .good)
        case .moderate:
            return Insight(message: "Air quality is acceptable.",
                           symbol: "wind", severity: .moderate)
        default:
            return Insight(message: "Air quality needs attention - ventilate the room.",
                           symbol: "exclamationmark.triangle.fill", severity: AirQuality.overall(r))
        }
    }
}
