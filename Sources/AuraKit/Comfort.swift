import Foundation

/// Derived comfort metrics computed from temperature + humidity.
public enum Comfort {
    /// Dew point in °C (Magnus formula).
    public static func dewPoint(tempC: Double, humidity: Double) -> Double {
        let a = 17.62, b = 243.12
        let rh = max(min(humidity, 100), 1) / 100
        let alpha = (a * tempC) / (b + tempC) + log(rh)
        return (b * alpha) / (a - alpha)
    }

    /// Absolute humidity in g/m³.
    public static func absoluteHumidity(tempC: Double, humidity: Double) -> Double {
        let rh = max(min(humidity, 100), 0)
        let numerator = 6.112 * exp((17.67 * tempC) / (tempC + 243.5)) * rh * 2.1674
        return numerator / (273.15 + tempC)
    }

    /// Human comfort assessment from the dew point (°C).
    public static func dewPointBand(_ td: Double) -> (label: String, severity: Severity) {
        switch td {
        case ..<10: return ("Dry", .moderate)
        case ..<13: return ("Comfortable", .good)
        case ..<16: return ("Pleasant", .good)
        case ..<18: return ("Sticky", .moderate)
        case ..<21: return ("Humid", .sensitive)
        case ..<24: return ("Muggy", .unhealthy)
        // Cap at red so the dew-point chart stays within the device's 4-band
        // scale (no off-legend deep red).
        default: return ("Oppressive", .unhealthy)
        }
    }
}
