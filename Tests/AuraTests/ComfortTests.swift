import Testing
@testable import AuraKit

@Suite("Comfort math")
struct ComfortTests {
    @Test("dew point matches the Magnus formula")
    func dewPoint() {
        // 25 °C / 40% RH → ≈ 10.5 °C dew point.
        #expect(abs(Comfort.dewPoint(tempC: 25, humidity: 40) - 10.5) < 0.6)
        // Higher humidity → higher dew point.
        #expect(Comfort.dewPoint(tempC: 25, humidity: 80) > Comfort.dewPoint(tempC: 25, humidity: 40))
    }

    @Test("absolute humidity is in a sane range")
    func absoluteHumidity() {
        // 25 °C / 40% RH → ≈ 9.2 g/m³.
        #expect(abs(Comfort.absoluteHumidity(tempC: 25, humidity: 40) - 9.2) < 0.9)
    }

    @Test("dew point comfort bands")
    func bands() {
        #expect(Comfort.dewPointBand(11).severity == .good)
        #expect(Comfort.dewPointBand(11).label == "Comfortable")
        #expect(Comfort.dewPointBand(25).label == "Oppressive")
    }
}
