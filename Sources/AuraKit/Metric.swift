import Foundation

/// Every numeric statistic the AirCube exposes (plus derived ones), with a
/// uniform interface so the UI can render, chart, classify, and drill into any
/// of them generically.
public enum Metric: String, CaseIterable, Identifiable, Sendable, Codable {
    case temperature
    case humidity
    case eco2
    case tvoc
    case dewPoint   // derived from temperature + humidity
    case aqi        // canonical AirCube AQI (TVOC-derived) - drives the device LED
    case aqiUBA
    case aqiS       // legacy ENS161 AQI-S

    public var id: String { rawValue }

    public var name: String {
        switch self {
        case .temperature: "Temperature"
        case .humidity: "Humidity"
        case .eco2: "eCO₂"
        case .tvoc: "TVOC"
        case .dewPoint: "Dew Point"
        case .aqi: "Air Quality"
        case .aqiUBA: "UBA Index"
        case .aqiS: "AQI-S"
        }
    }

    public var subtitle: String {
        switch self {
        case .temperature: "ENS210"
        case .humidity: "ENS210"
        case .eco2: "Equivalent CO₂"
        case .tvoc: "Total VOC"
        case .dewPoint: "Derived comfort"
        case .aqi: "AirCube AQI · TVOC"
        case .aqiUBA: "ENS160 · 1-5"
        case .aqiS: "ENS161 legacy · 0-500"
        }
    }

    public var explanation: String {
        switch self {
        case .temperature: "Ambient air temperature from the ENS210 sensor. Most people feel comfortable between about 20 and 24°C (68 to 75°F)."
        case .humidity: "Relative humidity - how much moisture the air holds versus its maximum, as a percent. 40-60% is comfortable."
        case .eco2: "Equivalent CO₂ in parts per million, estimated from VOC levels. ~400 ppm is fresh outdoor air; over 1000 ppm means it's time to ventilate."
        case .tvoc: "Total volatile organic compounds in parts per billion - gases released by materials, cleaning products, cooking, and people."
        case .dewPoint: "The temperature at which the air would saturate with moisture. Higher dew points feel muggier."
        case .aqi: "The AirCube's air-quality index (0-500), derived from VOC levels. This is the value that drives the device's LED color."
        case .aqiUBA: "The German UBA air-quality index, from 1 (excellent) to 5 (unhealthy), reported by the ENS160 sensor."
        case .aqiS: "A legacy 0-500 air-quality scale from the ENS161 sensor, kept for reference."
        }
    }

    public var symbol: String {
        switch self {
        case .temperature: "thermometer.medium"
        case .humidity: "humidity.fill"
        case .eco2: "carbon.dioxide.cloud.fill"
        case .tvoc: "aqi.medium"
        case .dewPoint: "drop.fill"
        case .aqi: "gauge.open.with.lines.needle.33percent"
        case .aqiUBA: "leaf.fill"
        case .aqiS: "gauge.medium"
        }
    }

    public func unit(_ tempUnit: TemperatureUnit = .celsius) -> String {
        switch self {
        case .temperature, .dewPoint: tempUnit.symbol
        case .humidity: "%"
        case .eco2: "ppm"
        case .tvoc: "ppb"
        case .aqi, .aqiUBA, .aqiS: ""
        }
    }

    /// The unit spelled out in plain language, for people who don't recognize the
    /// abbreviation. Empty when the unit needs no explanation (e.g. degrees).
    public var unitFull: String {
        switch self {
        case .temperature, .dewPoint: ""
        case .humidity: "percent relative humidity"
        case .eco2: "ppm - parts per million"
        case .tvoc: "ppb - parts per billion"
        case .aqi: "index from 0 to 500"
        case .aqiUBA: "index from 1 (best) to 5 (worst)"
        case .aqiS: "index from 0 to 500"
        }
    }

    /// The Wikipedia article that best defines this reading's concept.
    public var wikipediaURL: URL? {
        let slug: String
        switch self {
        case .temperature: slug = "Temperature"
        case .humidity:    slug = "Humidity"
        case .eco2:        slug = "Carbon_dioxide"
        case .tvoc:        slug = "Volatile_organic_compound"
        case .dewPoint:    slug = "Dew_point"
        case .aqi:         slug = "Air_quality_index"
        case .aqiUBA:      slug = "Indoor_air_quality"
        case .aqiS:        slug = "Air_quality_index"
        }
        return URL(string: "https://en.wikipedia.org/wiki/\(slug)")
    }

    /// Wikipedia article for the unit itself, when the unit is jargon worth a
    /// definition (parts-per notation for ppm / ppb). Nil when the unit is plain.
    public var unitWikipediaURL: URL? {
        switch self {
        case .eco2, .tvoc: return URL(string: "https://en.wikipedia.org/wiki/Parts-per_notation")
        default: return nil
        }
    }

    public func value(_ r: Reading, tempUnit: TemperatureUnit = .celsius) -> Double {
        switch self {
        case .temperature: return r.temperature(in: tempUnit)
        case .humidity: return r.humidity
        case .eco2: return Double(r.eco2)
        case .tvoc: return Double(r.etvoc)
        case .dewPoint:
            return tempUnit.convert(Comfort.dewPoint(tempC: r.temperatureC, humidity: r.humidity))
        case .aqi: return Double(r.aqi)
        case .aqiUBA: return Double(r.aqiUBA)
        case .aqiS: return Double(r.aqiS)
        }
    }

    public func formatted(_ r: Reading, tempUnit: TemperatureUnit = .celsius) -> String {
        switch self {
        case .temperature: Fmt.one(r.temperature(in: tempUnit))
        case .humidity: Fmt.one(r.humidity)
        case .eco2: Fmt.int(r.eco2)
        case .tvoc: Fmt.int(r.etvoc)
        case .dewPoint: Fmt.one(value(r, tempUnit: tempUnit))
        case .aqi: Fmt.int(r.aqi)
        case .aqiUBA: "\(r.aqiUBA)"
        case .aqiS: Fmt.int(r.aqiS)
        }
    }

    /// Format a raw value of this metric for display: one decimal for the
    /// continuous comfort metrics, a grouped integer for the rest. The single
    /// source for the per-metric decimal-vs-integer rule that the stat rows,
    /// charts, heatmap, and graph summaries all share.
    public func format(_ v: Double) -> String {
        switch self {
        case .temperature, .humidity, .dewPoint: return Fmt.one(v)
        default: return Fmt.int(Int(v.rounded()))
        }
    }

    /// The chart Y-axis title and export column label: "Name" or "Name (unit)".
    public func axisLabel(_ tempUnit: TemperatureUnit = .celsius) -> String {
        let u = unit(tempUnit)
        return u.isEmpty ? name : "\(name) (\(u))"
    }

    public func severity(_ r: Reading) -> Severity {
        switch self {
        case .temperature: AirQuality.temperature(r.temperatureC)
        case .humidity: AirQuality.humidity(r.humidity)
        case .eco2: AirQuality.eco2(r.eco2)
        case .tvoc: AirQuality.tvoc(r.etvoc)
        case .dewPoint: Comfort.dewPointBand(Comfort.dewPoint(tempC: r.temperatureC, humidity: r.humidity)).severity
        case .aqi: AirQuality.aqi(r.aqi)
        case .aqiUBA: AirQuality.aqiUBA(r.aqiUBA)
        case .aqiS: AirQuality.aqiS(r.aqiS)
        }
    }

    public var gaugeRange: ClosedRange<Double> {
        switch self {
        case .temperature: 0...40
        case .humidity: 0...100
        case .eco2: 400...2000
        case .tvoc: 0...1000
        case .dewPoint: 0...30
        case .aqi: 0...200
        case .aqiUBA: 1...5
        case .aqiS: 0...300
        }
    }

    /// Threshold boundary lines (where severity steps up) for chart overlays.
    public func thresholds(tempUnit: TemperatureUnit = .celsius) -> [MetricThreshold] {
        func conv(_ c: Double) -> Double { tempUnit.convert(c) }
        switch self {
        case .aqi:  return [.init(value: 50, severity: .moderate), .init(value: 100, severity: .sensitive), .init(value: 200, severity: .unhealthy)]
        case .eco2: return [.init(value: 800, severity: .moderate), .init(value: 1200, severity: .sensitive), .init(value: 1800, severity: .unhealthy)]
        case .tvoc: return [.init(value: 250, severity: .moderate), .init(value: 700, severity: .sensitive), .init(value: 2200, severity: .unhealthy)]
        case .dewPoint: return [.init(value: conv(16), severity: .moderate), .init(value: conv(18), severity: .sensitive), .init(value: conv(21), severity: .unhealthy)]
        default: return []
        }
    }

    /// Primary environmental cards.
    public static var primary: [Metric] { [.temperature, .humidity, .eco2, .tvoc] }
    /// The three air-quality index variants (canonical first).
    public static var indices: [Metric] { [.aqi, .aqiUBA, .aqiS] }

    /// Metrics measured by the ENS16x gas sensor, which reads near-zero while
    /// warming up after power-on. Temperature/humidity (ENS210) stay valid.
    public var fromGasSensor: Bool {
        switch self {
        case .eco2, .tvoc, .aqi, .aqiS, .aqiUBA: return true
        case .temperature, .humidity, .dewPoint: return false
        }
    }

    /// Whether a rising value unambiguously means worse air. Comfort metrics
    /// (temperature, humidity, dew point) have an ideal middle band instead.
    public var higherIsWorse: Bool { fromGasSensor }

    /// The lowest physically-meaningful value, used to stop a chart's padded Y
    /// axis from dipping into impossible negative territory. Temperature and dew
    /// point can legitimately go below zero, so they have no floor.
    public var valueFloor: Double? {
        switch self {
        case .temperature, .dewPoint: return nil
        default: return 0
        }
    }

    public func series(_ history: [Reading], tempUnit: TemperatureUnit = .celsius) -> [Double] {
        history.map { value($0, tempUnit: tempUnit) }
    }

    /// min, mean, population standard deviation, max, and count of a value
    /// series. One source for the stat rows so the Data pane and the metric
    /// detail sheet cannot drift apart.
    public static func summaryStats(_ series: [Double]) -> (min: Double, mean: Double, std: Double, max: Double, n: Int) {
        let n = series.count
        guard n > 0 else { return (0, 0, 0, 0, 0) }
        // Sum (in array order, so the mean is bit-for-bit identical) plus min/max
        // in a single pass; std still needs its own pass once the mean is known.
        var sum = 0.0, lo = series[0], hi = series[0]
        for v in series {
            sum += v
            if v < lo { lo = v }
            if v > hi { hi = v }
        }
        let mean = sum / Double(n)
        let std = (series.reduce(0) { $0 + ($1 - mean) * ($1 - mean) } / Double(n)).squareRoot()
        return (lo, mean, std, hi, n)
    }
}

/// A severity boundary used to draw threshold lines on charts.
public struct MetricThreshold: Identifiable, Sendable {
    public let value: Double
    public let severity: Severity
    public var id: Double { value }
}
