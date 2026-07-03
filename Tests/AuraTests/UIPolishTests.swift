import Testing
import Foundation
@testable import AuraKit

/// A reading in the gas sensor's post-boot warm-up state, mirroring the line
/// captured off live hardware: status "Warming Up", near-zero gas values.
private func warmingReading(at t: TimeInterval = 0) -> Reading {
    Reading(receivedAt: Date(timeIntervalSinceReferenceDate: t),
            deviceUptimeMs: Int(t * 1000), ens210Status: 1,
            temperatureC: 24.27, temperatureF: 75.69, humidity: 41.47,
            ens16xStatus: "Warming Up", etvoc: 0, eco2: 0, aqi: 0, aqiS: 0, aqiUBA: 0)
}

@Suite("Warm-up state")
struct WarmUpTests {
    @Test("isWarmingUp tracks the ENS16x status string")
    func flag() {
        #expect(warmingReading().isWarmingUp)
        #expect(!makeReading(at: 0).isWarmingUp)
    }

    @Test("insight never claims clean air while warming up")
    @MainActor func insight() {
        let insight = InsightBanner.insight(for: warmingReading())
        #expect(insight.symbol == "hourglass")
        #expect(insight.severity == .moderate)
        #expect(insight.message.contains("arming up"))
    }

    @Test("gas metrics come from the warming sensor, comfort metrics don't")
    func gasMetricFlags() {
        for metric in [Metric.eco2, .tvoc, .aqi, .aqiS, .aqiUBA] {
            #expect(metric.fromGasSensor)
            #expect(metric.higherIsWorse)
        }
        for metric in [Metric.temperature, .humidity, .dewPoint] {
            #expect(!metric.fromGasSensor)
            #expect(!metric.higherIsWorse)
        }
    }
}

@Suite("Trend computation")
struct TrendTests {
    @Test("rising, falling, and steady are classified with the noise floor")
    func directions() throws {
        let rising = [makeReading(at: 0, eco2: 500), makeReading(at: 300, eco2: 530),
                      makeReading(at: 600, eco2: 580)]
        let r = try #require(Trend.compute(history: rising, metric: .eco2))
        #expect(r.direction == .rising)
        #expect(r.delta == 80)

        let falling = [makeReading(at: 0, eco2: 700), makeReading(at: 600, eco2: 600)]
        let f = try #require(Trend.compute(history: falling, metric: .eco2))
        #expect(f.direction == .falling)

        let steady = [makeReading(at: 0, eco2: 500), makeReading(at: 600, eco2: 510)]
        let s = try #require(Trend.compute(history: steady, metric: .eco2))
        #expect(s.direction == .steady)
    }

    @Test("requires at least a minute of history")
    func tooShort() {
        let brief = [makeReading(at: 0, eco2: 500), makeReading(at: 30, eco2: 700)]
        #expect(Trend.compute(history: brief, metric: .eco2) == nil)
        #expect(Trend.compute(history: [], metric: .eco2) == nil)
    }

    @Test("uses only readings inside the window")
    func windowed() throws {
        // Old spike outside the 600s window must not affect the baseline.
        let readings = [makeReading(at: 0, eco2: 2000),
                        makeReading(at: 700, eco2: 500),
                        makeReading(at: 1300, eco2: 520)]
        let t = try #require(Trend.compute(history: readings, metric: .eco2, window: 600))
        #expect(t.delta == 20)
        #expect(t.window == 600)
    }

    @Test("formatted delta carries sign and metric precision")
    func formatting() {
        let up = Trend(delta: 12.4, direction: .rising, window: 600)
        #expect(up.formattedDelta(for: .eco2) == "+12")
        let down = Trend(delta: -1.27, direction: .falling, window: 600)
        #expect(down.formattedDelta(for: .temperature) == "-1.3")
    }
}

@Suite("Live badge staleness")
struct LiveBadgeTests {
    @Test("stale once three cadences (min 4s) pass")
    func staleness() {
        #expect(!LiveBadge.isStale(age: 3.9, cadenceMs: 1000))
        #expect(LiveBadge.isStale(age: 4.1, cadenceMs: 1000))
        #expect(!LiveBadge.isStale(age: 10, cadenceMs: 5000))
        #expect(LiveBadge.isStale(age: 16, cadenceMs: 5000))
    }

    @Test("age label scales through seconds, minutes, hours")
    func ageLabel() {
        #expect(LiveBadge.ageLabel(5) == "5s ago")
        #expect(LiveBadge.ageLabel(90) == "1m ago")
        #expect(LiveBadge.ageLabel(7200) == "2h ago")
    }
}

@Suite("LED scale bar")
struct LEDScaleBarTests {
    @Test("fraction maps and clamps the AQI onto the bar")
    func fraction() {
        #expect(LEDScaleBar.fraction(forAQI: 0) == 0)
        #expect(LEDScaleBar.fraction(forAQI: 100) == 0.5)
        #expect(LEDScaleBar.fraction(forAQI: 200) == 1)
        #expect(LEDScaleBar.fraction(forAQI: 450) == 1)
        #expect(LEDScaleBar.fraction(forAQI: -5) == 0)
    }
}

@Suite("Exposure accounting")
struct ExposureTests {
    private func range(_ lo: TimeInterval, _ hi: TimeInterval) -> ClosedRange<Date> {
        Date(timeIntervalSinceReferenceDate: lo)...Date(timeIntervalSinceReferenceDate: hi)
    }

    @Test("sums the time spent at or above the threshold")
    func basic() {
        let readings = (0..<5).map { makeReading(at: Double($0) * 60, eco2: 1200) }
        #expect(Exposure.timeAbove(1000, metric: .eco2, in: readings, range: range(0, 240)) == 240)
    }

    @Test("only segments that start above the threshold count")
    func mixed() {
        let values = [600, 1200, 1200, 600, 1200]
        let readings = values.enumerated().map { makeReading(at: Double($0.offset) * 60, eco2: $0.element) }
        #expect(Exposure.timeAbove(1000, metric: .eco2, in: readings, range: range(0, 240)) == 120)
    }

    @Test("stream gaps are capped so disconnects don't count as exposure")
    func gapCapped() {
        let readings = [makeReading(at: 0, eco2: 1500), makeReading(at: 600, eco2: 1500)]
        #expect(Exposure.timeAbove(1000, metric: .eco2, in: readings, range: range(0, 600)) == 120)
    }

    @Test("labels scale from zero through minutes to hours")
    func labels() {
        #expect(Exposure.label(0) == "0 min")
        #expect(Exposure.label(30) == "<1 min")
        #expect(Exposure.label(1800) == "30 min")
        #expect(Exposure.label(7200) == "2.0 h")
    }
}

@Suite("Week heatmap bucketing")
struct WeekHeatmapTests {
    private var utc: Calendar {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = TimeZone(identifier: "UTC")!
        return cal
    }

    private func slot(aqiAvg: Int, hoursAfterEpoch: Double) -> HistorySlot {
        HistorySlot(position: 0, seq: 0,
                    tempAvg: 22, tempMin: 21, tempMax: 23,
                    humAvg: 45, humMin: 44, humMax: 46,
                    aqiAvg: aqiAvg, aqiMin: aqiAvg, aqiMax: aqiAvg,
                    eco2Avg: 500, eco2Min: 480, eco2Max: 520,
                    etvocAvg: 50, etvocMin: 40, etvocMax: 60,
                    date: Date(timeIntervalSince1970: hoursAfterEpoch * 3600))
    }

    @Test("slots in the same hour average into one cell")
    func averaging() throws {
        let slots = [slot(aqiAvg: 10, hoursAfterEpoch: 14.1),
                     slot(aqiAvg: 20, hoursAfterEpoch: 14.6),
                     slot(aqiAvg: 40, hoursAfterEpoch: 15.2)]
        let data = WeekHeatmap.buckets(slots: slots, metric: .aqi, calendar: utc)
        try #require(data.days.count == 1)
        #expect(data.cells[0][14] == 15)
        #expect(data.cells[0][15] == 40)
        #expect(data.cells[0][13] == nil)
    }

    @Test("keeps only the most recent seven days, oldest first")
    func sevenDays() throws {
        let slots = (0..<9).map { day in slot(aqiAvg: day + 1, hoursAfterEpoch: Double(day) * 24 + 12) }
        let data = WeekHeatmap.buckets(slots: slots, metric: .aqi, calendar: utc)
        try #require(data.days.count == 7)
        #expect(data.days == data.days.sorted())
        // Days 0 and 1 dropped: the first kept cell carries day 2's value (3).
        #expect(data.cells[0][12] == 3)
        #expect(data.cells[6][12] == 9)
    }
}

@Suite("Severity color ramp")
struct SeverityRampTests {
    @Test("classify agrees with the per-metric band tables")
    func classify() {
        #expect(AirQuality.classify(.humidity, 20) == .unhealthy)
        #expect(AirQuality.classify(.humidity, 50) == .good)
        #expect(AirQuality.classify(.humidity, 80) == .unhealthy)
        #expect(AirQuality.classify(.temperature, 10) == .unhealthy)
        #expect(AirQuality.classify(.temperature, 22) == .good)
        #expect(AirQuality.classify(.temperature, 30) == .sensitive)
        #expect(AirQuality.classify(.eco2, 500) == .good)
        #expect(AirQuality.classify(.eco2, 2000) == .unhealthy)
        #expect(AirQuality.classify(.tvoc, 100) == .good)
        #expect(AirQuality.classify(.aqi, 30) == .good)
        #expect(AirQuality.classify(.aqiS, 120) == .moderate)
        #expect(AirQuality.classify(.aqiUBA, 3) == .moderate)
        // Dew point caps at red ("Oppressive") to match the 4-band scale.
        #expect(AirQuality.classify(.dewPoint, 25) == .unhealthy)
    }

    @Test("humidity ramp is band-shaped: bad, good, bad")
    func humidityBandShape() throws {
        let ramp = SeverityRamp.sampledSeverities(for: .humidity, in: 0...100)
        let first = try #require(ramp.first)
        let last = try #require(ramp.last)
        let mid = ramp[ramp.count / 2]
        #expect(first.severity == .unhealthy)
        #expect(mid.severity == .good)
        #expect(last.severity == .unhealthy)
        #expect(first.location == 0)
        #expect(last.location == 1)
        #expect(ramp.map(\.location) == ramp.map(\.location).sorted())
    }

    @Test("zoomed-in clean air stays green instead of fading to red")
    func cleanAirStaysGreen() {
        let ramp = SeverityRamp.sampledSeverities(for: .eco2, in: 400...500)
        #expect(ramp.allSatisfy { $0.severity == .good })
    }

    @Test("Fahrenheit domains classify through the celsius tables")
    func fahrenheit() {
        let ramp = SeverityRamp.sampledSeverities(for: .temperature, in: 32...104,
                                                  samples: 9, tempUnit: .fahrenheit)
        #expect(ramp.first?.severity == .unhealthy)   // 32F = 0C, far too cold
        #expect(ramp[4].severity == .good)            // 68F = 20C, comfortable
    }

    @Test("degenerate domains produce a flat two-stop ramp")
    func flatDomain() {
        let ramp = SeverityRamp.sampledSeverities(for: .eco2, in: 500...500)
        #expect(ramp.count == 2)
        #expect(ramp[0].severity == ramp[1].severity)
    }

    @Test("padded domain widens ranges and survives equal bounds")
    func padding() {
        let padded = SeverityRamp.paddedDomain(0, 100)
        #expect(padded.lowerBound == -8)
        #expect(padded.upperBound == 108)
        let flat = SeverityRamp.paddedDomain(50, 50)
        #expect(flat.contains(50))
        #expect(flat.upperBound > flat.lowerBound)
    }
}
