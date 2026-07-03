import SwiftUI

/// Reproduces the AirCube firmware's exact LED color so the app's headline color
/// matches the physical device. The firmware maps the canonical AQI (TVOC-derived)
/// to an HSV hue: pure green (120°) at AQI ≤ 10, linearly down to red (0°) at AQI ≥ 200.
/// (See firmware `aqi_to_hue()` in main.c.)
public enum DeviceColor {
    private static let greenHue = 120.0 / 360.0   // 0.3333…
    private static let aqiGreenThreshold = 10.0
    private static let aqiMax = 200.0

    /// Hue (0…1) the device LED would show for a given canonical AQI.
    public static func hue(forAQI aqi: Int) -> Double {
        let value = Double(max(0, min(aqi, Int(aqiMax))))
        if value <= aqiGreenThreshold { return greenHue }
        let ratio = (value - aqiGreenThreshold) / (aqiMax - aqiGreenThreshold)
        return greenHue * (1.0 - ratio)            // green → red
    }

    /// The exact color the AirCube LED shows for this AQI.
    public static func color(forAQI aqi: Int) -> Color {
        Color(hue: hue(forAQI: aqi), saturation: 0.95, brightness: 0.92)
    }

    public static func color(for reading: Reading) -> Color {
        color(forAQI: reading.aqi)
    }

    public static func gradient(forAQI aqi: Int) -> LinearGradient {
        let c = color(forAQI: aqi)
        return LinearGradient(colors: [c.opacity(0.82), c],
                              startPoint: .topLeading, endPoint: .bottomTrailing)
    }
}
