import Foundation

/// Air-quality severity bands, ordered from best to worst.
///
/// Pure value logic (no SwiftUI) so it can be unit-tested directly. Colors and
/// SF Symbols live in `Severity+UI.swift`.
public enum Severity: Int, CaseIterable, Comparable, Sendable {
    case good = 0
    case moderate
    case sensitive          // unhealthy for sensitive groups
    case unhealthy
    case veryUnhealthy
    case hazardous

    public static func < (lhs: Severity, rhs: Severity) -> Bool {
        lhs.rawValue < rhs.rawValue
    }

    /// Full human label.
    public var label: String {
        switch self {
        case .good: return "Good"
        case .moderate: return "Moderate"
        case .sensitive: return "Sensitive Groups"
        case .unhealthy: return "Unhealthy"
        case .veryUnhealthy: return "Very Unhealthy"
        case .hazardous: return "Hazardous"
        }
    }

    /// Compact label for chips/menubar.
    public var shortLabel: String {
        switch self {
        case .good: return "Good"
        case .moderate: return "Moderate"
        case .sensitive: return "Fair"
        case .unhealthy: return "Unhealthy"
        case .veryUnhealthy: return "Very Bad"
        case .hazardous: return "Hazardous"
        }
    }

    /// SF Symbol name representing the band.
    public var sfSymbol: String {
        switch self {
        case .good: return "leaf.fill"
        case .moderate: return "circle.fill"
        case .sensitive: return "exclamationmark.circle.fill"
        case .unhealthy: return "exclamationmark.triangle.fill"
        case .veryUnhealthy: return "aqi.high"
        case .hazardous: return "xmark.octagon.fill"
        }
    }
}

/// Classifies each metric the AirCube reports into a `Severity` band.
///
/// The AirCube's physical LED is driven by the ENS160 **UBA index** (`aqi_uba`,
/// 1-5) - that single color is the device's own verdict on the air. So the app's
/// `overall` color is anchored to that same index (green when the device is
/// green). Per-metric bands use indoor-air guidance tuned so genuinely good
/// readings render green, matching the hardware rather than harsh outdoor scales.
public enum AirQuality {

    /// German UBA index, 1 (excellent) - 5 (unhealthy). This drives the device LED.
    public static func aqiUBA(_ value: Int) -> Severity {
        switch value {
        case ...2: return .good          // 1 excellent, 2 good → green
        case 3: return .moderate         // 3 moderate → yellow
        case 4: return .sensitive        // 4 poor → orange
        default: return .unhealthy       // 5 unhealthy → red
        }
    }

    /// Scaled 0-500 index ("AQI-S"). The ENS160-derived value runs lower than
    /// outdoor EPA AQI for clean indoor air, so the green band is generous.
    public static func aqiS(_ value: Int) -> Severity {
        switch value {
        case ..<100: return .good
        case ..<150: return .moderate
        case ..<200: return .sensitive
        case ..<300: return .unhealthy
        case ..<400: return .veryUnhealthy
        default: return .hazardous
        }
    }

    /// Equivalent CO₂, ppm. Fresh outdoor air ≈ 400 ppm; < 800 is comfortable indoors.
    public static func eco2(_ ppm: Int) -> Severity {
        switch ppm {
        case ..<800: return .good
        case ..<1200: return .moderate
        case ..<1800: return .sensitive
        case ..<2500: return .unhealthy
        case ..<5000: return .veryUnhealthy
        default: return .hazardous
        }
    }

    /// Total VOC, ppb.
    public static func tvoc(_ ppb: Int) -> Severity {
        switch ppb {
        case ..<250: return .good
        case ..<700: return .moderate
        case ..<2200: return .sensitive
        case ..<5500: return .unhealthy
        default: return .veryUnhealthy
        }
    }

    /// Relative humidity comfort (% RH). 35-60% is ideal. Contiguous comparisons
    /// so a value in a former gap (e.g. 60.005%) can't fall through to red.
    public static func humidity(_ rh: Double) -> Severity {
        if rh < 25 || rh > 75 { return .unhealthy }
        if rh < 30 || rh > 68 { return .sensitive }
        if rh < 35 || rh > 60 { return .moderate }
        return .good
    }

    /// Indoor temperature comfort (°C). ~19-26 °C is ideal. Contiguous so a
    /// barely-warm room (e.g. 26.005 °C) steps to moderate, not straight to red.
    public static func temperature(_ celsius: Double) -> Severity {
        if celsius < 15 || celsius > 31 { return .unhealthy }
        if celsius < 17 || celsius > 28.5 { return .sensitive }
        if celsius < 19 || celsius > 26 { return .moderate }
        return .good
    }

    /// Canonical AirCube AQI (TVOC-derived, 0-500) - the value that drives the
    /// device LED. Bands follow the firmware's published TVOC→AQI table
    /// (0-15 Excellent, 15-50 Good, 50-100 Moderate, 100-200 Poor, 200+ Unhealthy).
    public static func aqi(_ value: Int) -> Severity {
        switch value {
        case ..<50: return .good
        case ..<100: return .moderate
        case ..<200: return .sensitive
        // The device LED saturates at red around AQI 200 and never goes
        // "worse" than that, so the canonical AQI band caps at red too.
        default: return .unhealthy
        }
    }

    /// The device's published word for a canonical AQI value. Caps at "Unhealthy"
    /// to match the LED, which never indicates anything beyond red.
    public static func aqiLabel(_ value: Int) -> String {
        switch value {
        case ..<15: return "Excellent"
        case ..<50: return "Good"
        case ..<100: return "Moderate"
        case ..<200: return "Poor"
        default: return "Unhealthy"
        }
    }

    /// The bands the device's LED actually expresses (green through red). The
    /// legend and color keys show exactly these, so the app's air-quality scale
    /// matches the hardware instead of implying off-hue "worse than red" states.
    public static let displayBands: [Severity] = [.good, .moderate, .sensitive, .unhealthy]

    /// Overall room verdict - anchored to the canonical AQI that drives the
    /// device's LED, so the app's headline always matches the hardware.
    public static func overall(_ r: Reading) -> Severity {
        aqi(r.aqi)
    }

    /// Classify any raw value for a metric, in canonical units (°C for
    /// temperature and dew point, % for humidity, ppm/ppb/index otherwise).
    /// This is the single source the chart color ramps sample, so a graph's
    /// colors always agree with the badges and tiles.
    public static func classify(_ metric: Metric, _ value: Double) -> Severity {
        switch metric {
        case .temperature: return temperature(value)
        case .humidity: return humidity(value)
        case .eco2: return eco2(Int(value.rounded()))
        case .tvoc: return tvoc(Int(value.rounded()))
        case .dewPoint: return Comfort.dewPointBand(value).severity
        case .aqi: return aqi(Int(value.rounded()))
        case .aqiUBA: return aqiUBA(Int(value.rounded()))
        case .aqiS: return aqiS(Int(value.rounded()))
        }
    }
}
