import Testing
@testable import AuraKit

@Suite("Air-quality classification")
struct AirQualityTests {
    @Test("canonical AQI bands match the device's published table")
    func aqiBands() {
        #expect(AirQuality.aqi(5) == .good)
        #expect(AirQuality.aqi(40) == .good)
        #expect(AirQuality.aqi(75) == .moderate)
        #expect(AirQuality.aqi(150) == .sensitive)
        #expect(AirQuality.aqi(250) == .unhealthy)
        // Capped at red to match the device LED, which never goes worse.
        #expect(AirQuality.aqi(400) == .unhealthy)
        #expect(AirQuality.aqiLabel(5) == "Excellent")
        #expect(AirQuality.aqiLabel(40) == "Good")
        #expect(AirQuality.aqiLabel(75) == "Moderate")
        #expect(AirQuality.aqiLabel(150) == "Poor")
    }

    @Test("device LED hue: green when clean, red when bad")
    func deviceHue() {
        #expect(DeviceColor.hue(forAQI: 5) == 120.0 / 360.0)   // pure green
        #expect(DeviceColor.hue(forAQI: 200) == 0.0)           // pure red
        #expect(DeviceColor.hue(forAQI: 350) == 0.0)           // clamped to red
        let mid = DeviceColor.hue(forAQI: 105)                 // ~halfway → yellow
        #expect(mid > 0.12 && mid < 0.22)
    }

    @Test("UBA index 1–5")
    func ubaBands() {
        #expect(AirQuality.aqiUBA(1) == .good)
        #expect(AirQuality.aqiUBA(2) == .good)
        #expect(AirQuality.aqiUBA(3) == .moderate)
        #expect(AirQuality.aqiUBA(4) == .sensitive)
        #expect(AirQuality.aqiUBA(5) == .unhealthy)
    }

    @Test("AQI-S legacy bands")
    func aqiSBands() {
        #expect(AirQuality.aqiS(50) == .good)
        #expect(AirQuality.aqiS(120) == .moderate)
        #expect(AirQuality.aqiS(180) == .sensitive)
        #expect(AirQuality.aqiS(250) == .unhealthy)
    }

    @Test("eCO₂ ppm bands (good below 800)")
    func eco2Bands() {
        #expect(AirQuality.eco2(640) == .good)
        #expect(AirQuality.eco2(800) == .moderate)
        #expect(AirQuality.eco2(1500) == .sensitive)
        #expect(AirQuality.eco2(2000) == .unhealthy)
        #expect(AirQuality.eco2(3000) == .veryUnhealthy)
        #expect(AirQuality.eco2(6000) == .hazardous)
    }

    @Test("TVOC ppb bands")
    func tvocBands() {
        #expect(AirQuality.tvoc(90) == .good)
        #expect(AirQuality.tvoc(300) == .moderate)
        #expect(AirQuality.tvoc(1000) == .sensitive)
        #expect(AirQuality.tvoc(3000) == .unhealthy)
    }

    @Test("humidity comfort (35–60% is good)")
    func humidityBands() {
        #expect(AirQuality.humidity(50) == .good)
        #expect(AirQuality.humidity(32) == .moderate)
        #expect(AirQuality.humidity(27) == .sensitive)
        #expect(AirQuality.humidity(10) == .unhealthy)
    }

    @Test("temperature comfort (19–26 °C is good)")
    func temperatureBands() {
        #expect(AirQuality.temperature(22) == .good)
        #expect(AirQuality.temperature(25.8) == .good)
        #expect(AirQuality.temperature(18) == .moderate)
        #expect(AirQuality.temperature(16) == .sensitive)
        #expect(AirQuality.temperature(5) == .unhealthy)
    }

    @Test("Severity is ordered and complete")
    func ordering() {
        #expect(Severity.good < Severity.hazardous)
        #expect(max(Severity.good, Severity.unhealthy) == .unhealthy)
        #expect(Severity.allCases.count == 6)
    }

    @Test("overall follows the canonical AQI that drives the device LED")
    func overall() {
        let good = Reading(deviceUptimeMs: 0, ens210Status: 1, temperatureC: 25.8, temperatureF: 78.4,
                           humidity: 35, ens16xStatus: "OK", etvoc: 90, eco2: 640, aqi: 20, aqiS: 126, aqiUBA: 2)
        #expect(AirQuality.overall(good) == .good)

        let bad = Reading(deviceUptimeMs: 0, ens210Status: 1, temperatureC: 25, temperatureF: 77,
                          humidity: 50, ens16xStatus: "OK", etvoc: 3000, eco2: 2200, aqi: 250, aqiS: 220, aqiUBA: 5)
        #expect(AirQuality.overall(bad) == .unhealthy)
    }
}
