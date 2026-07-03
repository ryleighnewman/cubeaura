import Testing
import Foundation
@testable import AuraKit

@Suite("Downsample keeps endpoints")
struct DownsampleTests {
    @Test("AuraChart.downsample includes the first and last reading")
    func auraChart() {
        let readings = (0..<1000).map { makeReading(at: Double($0), aqi: $0) }
        let ds = AuraChart.downsample(readings, to: 450)
        #expect(ds.count == 450)
        #expect(ds.first?.aqi == 0)
        #expect(ds.last?.aqi == 999)   // the newest sample is no longer dropped
    }

    @Test("Sparkline.downsample includes the first and last value")
    func sparkline() {
        let v = (0..<300).map { Double($0) }
        let ds = Sparkline.downsample(v, to: 120)
        #expect(ds.first == 0)
        #expect(ds.last == 299)
    }
}

@Suite("Severity band contiguity")
struct BandContiguityTests {
    @Test("former humidity gaps no longer jump to red")
    func humidityGaps() {
        #expect(AirQuality.humidity(60.005) == .moderate)   // was .unhealthy
        #expect(AirQuality.humidity(68.005) == .sensitive)  // was .unhealthy
        #expect(AirQuality.humidity(75.005) == .unhealthy)
        #expect(AirQuality.humidity(50) == .good)
        #expect(AirQuality.humidity(34.9) == .moderate)
    }

    @Test("former temperature gaps no longer jump to red")
    func temperatureGaps() {
        #expect(AirQuality.temperature(26.005) == .moderate)   // was .unhealthy
        #expect(AirQuality.temperature(28.505) == .sensitive)  // was .unhealthy
        #expect(AirQuality.temperature(22) == .good)
        #expect(AirQuality.temperature(30) == .sensitive)
        #expect(AirQuality.temperature(31.5) == .unhealthy)
    }
}

@Suite("Padded domain floor")
struct PaddedDomainFloorTests {
    @Test("non-negative metrics never pad below zero")
    func clamped() {
        #expect(SeverityRamp.paddedDomain(0, 100, floor: 0).lowerBound == 0)
        #expect(SeverityRamp.paddedDomain(5, 5, floor: 0).lowerBound >= 0)
    }

    @Test("without a floor, padding can go negative (temperature)")
    func unclamped() {
        #expect(SeverityRamp.paddedDomain(0, 100).lowerBound == -8)
    }
}

@Suite("Stable y-domain")
struct StableDomainTests {
    @Test("nice step rounds to 1/2/5 x 10^n")
    func niceStep() {
        #expect(SeverityRamp.niceStep(0.9) == 1)
        #expect(SeverityRamp.niceStep(2.4) == 2)
        #expect(SeverityRamp.niceStep(6) == 5)
        #expect(SeverityRamp.niceStep(230) == 200)
    }

    @Test("bounds snap to the nice grid and enclose the data")
    func snaps() {
        let d = SeverityRamp.stableDomain(21, 29, floor: nil)
        // step = niceStep(8/3 = 2.67) = 2; bounds land on multiples of 2.
        #expect(d.lowerBound <= 21 && d.upperBound >= 29)
        #expect(d.lowerBound.truncatingRemainder(dividingBy: 2) == 0)
        #expect(d.upperBound.truncatingRemainder(dividingBy: 2) == 0)
    }

    @Test("small reading-to-reading wiggle does NOT move the axis")
    func stableAcrossNoise() {
        // A live chart whose max drifts 486->492->489 should keep one domain,
        // where paddedDomain would produce three different ones.
        let a = SeverityRamp.stableDomain(402, 486, floor: 0)
        let b = SeverityRamp.stableDomain(404, 492, floor: 0)
        let c = SeverityRamp.stableDomain(401, 489, floor: 0)
        #expect(a == b)
        #expect(b == c)
    }

    @Test("floor still clamps the lower bound")
    func floored() {
        #expect(SeverityRamp.stableDomain(5, 40, floor: 0).lowerBound >= 0)
    }

    @Test("flat data yields a finite band around the value")
    func flat() {
        let d = SeverityRamp.stableDomain(25, 25, floor: 0)
        #expect(d.lowerBound < 25 && d.upperBound > 25)
    }
}

@Suite("Reading parse robustness")
struct ReadingParseRobustnessTests {
    private let json = #"{"ens210":{"status":1,"temperature_c":24.0,"temperature_f":75.2,"humidity":40.0},"ens16x":{"status":"OK","etvoc":10,"eco2":450,"aqi":4,"aqi_s":50,"aqi_uba":1},"timestamp":1000}"#

    @Test("a brace in the log prefix doesn't break the real JSON")
    func bracedPrefix() throws {
        let line = "I (123) {tag} sensor: " + json
        let r = try #require(Reading.parse(line: line))
        #expect(r.aqi == 4)
        #expect(r.eco2 == 450)
        #expect(r.deviceUptimeMs == 1000)
    }

    @Test("a trailing suffix after the JSON is tolerated")
    func trailingSuffix() throws {
        let r = try #require(Reading.parse(line: json + "  <-- ok}"))
        #expect(r.temperatureC == 24.0)
    }

    @Test("topLevelBraceSpans finds each balanced object and ignores braces in strings")
    func spans() {
        let spans = Reading.topLevelBraceSpans(#"{"a":1} junk {"b":"}{"}"#)
        #expect(spans.count == 2)
        #expect(String(spans[0]) == #"{"a":1}"#)
        #expect(String(spans[1]) == #"{"b":"}{"}"#)   // the }{ inside the string didn't split it
    }
}
