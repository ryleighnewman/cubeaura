import SwiftUI

/// The headline air-quality verdict for a reading, computed once and reused by
/// the dashboard hero, the mini window, and the menu-bar extra so the
/// warming-up branch and the device color live in exactly one place.
public struct AQIVerdict {
    /// The single canonical wording for the sensor warm-up state, so it can't be
    /// re-typed with drifting casing across the UI.
    public static let warmingLabel = "Warming Up"

    public let color: Color
    public let label: String
    /// The big headline value, or "--" while the sensor is still warming up.
    public let display: String

    public init(_ reading: Reading) {
        let warming = reading.isWarmingUp
        self.color = warming ? .orange : DeviceColor.color(forAQI: reading.aqi)
        self.label = warming ? Self.warmingLabel : AirQuality.aqiLabel(reading.aqi)
        self.display = warming ? "--" : "\(reading.aqi)"
    }
}

public extension Reading {
    /// Headline verdict (color, label, display value) for this reading.
    var verdict: AQIVerdict { AQIVerdict(self) }

    /// "<formatted value> <unit>" for a metric, e.g. "1,234 ppm". The single
    /// source so the unit suffix (ppm/ppb/etc.) is never hand-concatenated.
    func display(_ metric: Metric, tempUnit: TemperatureUnit = .celsius) -> String {
        let u = metric.unit(tempUnit)
        let v = metric.formatted(self, tempUnit: tempUnit)
        return u.isEmpty ? v : "\(v) \(u)"
    }

    /// The four core glance readings in canonical order. Number+unit formatting
    /// is sourced from the metric enum (so eCO₂/TVOC carry the same grouping
    /// separators as every chart), with temperature and humidity showing their
    /// unit inline. One source of truth for the menu-bar extra and mini window.
    func glanceStats(tempUnit: TemperatureUnit) -> [(value: String, label: String)] {
        [
            (Metric.temperature.formatted(self, tempUnit: tempUnit) + Metric.temperature.unit(tempUnit), "temp"),
            (Metric.humidity.formatted(self, tempUnit: tempUnit) + Metric.humidity.unit(tempUnit), "RH"),
            (Metric.eco2.formatted(self), "eCO₂"),
            (Metric.tvoc.formatted(self), "TVOC"),
        ]
    }
}
