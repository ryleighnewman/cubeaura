import Testing
import Foundation
@testable import AuraKit

/// Build a reading at an explicit time with controllable values.
func makeReading(at t: TimeInterval, aqi: Int = 10, eco2: Int = 500, tvoc: Int = 50,
                 tempC: Double = 22, humidity: Double = 45, aqiS: Int = 50, aqiUBA: Int = 1) -> Reading {
    Reading(receivedAt: Date(timeIntervalSinceReferenceDate: t),
            deviceUptimeMs: Int(t * 1000), ens210Status: 1,
            temperatureC: tempC, temperatureF: tempC * 9 / 5 + 32, humidity: humidity,
            ens16xStatus: "OK", etvoc: tvoc, eco2: eco2, aqi: aqi, aqiS: aqiS, aqiUBA: aqiUBA)
}

@Suite("Recording sessions")
struct RecordingSessionTests {
    @Test("count, duration, average, peak")
    func stats() {
        let readings = [makeReading(at: 0, aqi: 10), makeReading(at: 100, aqi: 30),
                        makeReading(at: 200, aqi: 20), makeReading(at: 300, aqi: 60)]
        let s = RecordingSession(name: "t",
                                 startedAt: Date(timeIntervalSinceReferenceDate: 0),
                                 endedAt: Date(timeIntervalSinceReferenceDate: 300),
                                 readings: readings)
        #expect(s.count == 4)
        #expect(s.duration == 300)
        #expect(s.averageAQI == 30)   // (10+30+20+60)/4
        #expect(s.peakAQI == 60)
    }

    @Test("duration label formats")
    func durationLabels() {
        func label(_ seconds: TimeInterval) -> String {
            RecordingSession(name: "t", startedAt: Date(timeIntervalSinceReferenceDate: 0),
                             endedAt: Date(timeIntervalSinceReferenceDate: seconds), readings: []).durationLabel
        }
        #expect(label(45) == "45s")
        #expect(label(300) == "5m 0s")
        #expect(label(3700) == "1h 1m")
    }

    @Test("empty session is safe; bad air raises worst severity")
    func severity() {
        let empty = RecordingSession(name: "e", startedAt: Date(timeIntervalSinceReferenceDate: 0),
                                     endedAt: Date(timeIntervalSinceReferenceDate: 0), readings: [])
        #expect(empty.averageAQI == 0)
        #expect(empty.peakAQI == 0)
        #expect(empty.worstSeverity == .good)

        // worstSeverity follows AirQuality.overall, which keys off the canonical AQI.
        let bad = RecordingSession(name: "b", startedAt: Date(timeIntervalSinceReferenceDate: 0),
                                   endedAt: Date(timeIntervalSinceReferenceDate: 10),
                                   readings: [makeReading(at: 0, aqi: 300)])
        #expect(bad.worstSeverity > .good)
    }

    @Test("round-trips through Codable (persistence)")
    func codable() throws {
        let s = RecordingSession(name: "3D print", startedAt: Date(timeIntervalSinceReferenceDate: 0),
                                 endedAt: Date(timeIntervalSinceReferenceDate: 60),
                                 readings: [makeReading(at: 0), makeReading(at: 30)])
        let data = try JSONEncoder().encode(s)
        let back = try JSONDecoder().decode(RecordingSession.self, from: data)
        #expect(back == s)
    }
}

@Suite("Metric metadata")
struct MetricMetadataTests {
    @Test("units")
    func units() {
        #expect(Metric.eco2.unit() == "ppm")
        #expect(Metric.tvoc.unit() == "ppb")
        #expect(Metric.humidity.unit() == "%")
        #expect(Metric.temperature.unit(.celsius) == "°C")
        #expect(Metric.temperature.unit(.fahrenheit) == "°F")
        #expect(Metric.aqi.unit() == "")
    }

    @Test("unitFull explains jargon, blank when self-evident")
    func unitFull() {
        #expect(Metric.eco2.unitFull.contains("parts per million"))
        #expect(Metric.tvoc.unitFull.contains("parts per billion"))
        #expect(Metric.temperature.unitFull.isEmpty)
    }

    @Test("wikipedia links are metric-specific and well-formed")
    func wikipedia() {
        #expect(Metric.eco2.wikipediaURL?.absoluteString == "https://en.wikipedia.org/wiki/Carbon_dioxide")
        #expect(Metric.tvoc.wikipediaURL?.absoluteString.contains("Volatile_organic_compound") == true)
        #expect(Metric.eco2.unitWikipediaURL?.absoluteString.contains("Parts-per_notation") == true)
        #expect(Metric.aqi.unitWikipediaURL == nil)
        for m in Metric.allCases { #expect(m.wikipediaURL != nil) }
    }

    @Test("no em or en dashes in user-facing metric strings")
    func noFancyDashes() {
        for m in Metric.allCases {
            for s in [m.name, m.subtitle, m.explanation, m.unitFull] {
                #expect(!s.contains("—"))
                #expect(!s.contains("–"))
            }
        }
    }

    @Test("metric value respects the temperature unit")
    func value() {
        let r = makeReading(at: 0, tempC: 20)   // tempF = 68
        #expect(Metric.temperature.value(r, tempUnit: .celsius) == 20)
        #expect(Metric.temperature.value(r, tempUnit: .fahrenheit) == 68)
        #expect(Metric.eco2.value(r) == 500)
        #expect(Metric.aqi.formatted(r) == "10")
    }
}

@Suite("Chart math")
struct ChartMathTests {
    @Test("downsample hits the target count, preserves order, leaves small arrays")
    func downsample() {
        let pts = (0..<1000).map { makeReading(at: Double($0)) }
        let ds = AuraChart.downsample(pts, to: 100)
        #expect(ds.count == 100)
        #expect(ds.first?.receivedAt == pts.first?.receivedAt)
        #expect(zip(ds, ds.dropFirst()).allSatisfy { $0.receivedAt <= $1.receivedAt })
        #expect(AuraChart.downsample((0..<50).map { makeReading(at: Double($0)) }, to: 100).count == 50)
    }

    @Test("nearest finds the closest reading by time")
    func nearest() {
        let pts = [makeReading(at: 0), makeReading(at: 10), makeReading(at: 20), makeReading(at: 30)]
        #expect(AuraChart.nearest(Date(timeIntervalSinceReferenceDate: 12), in: pts)?.receivedAt
                == Date(timeIntervalSinceReferenceDate: 10))
        #expect(AuraChart.nearest(Date(timeIntervalSinceReferenceDate: 26), in: pts)?.receivedAt
                == Date(timeIntervalSinceReferenceDate: 30))
        #expect(AuraChart.nearest(Date(), in: []) == nil)
    }

    @Test("niceStride coarsens as the window widens")
    func niceStride() {
        #expect(AuraChart.niceStride(20).component == .second)
        #expect(AuraChart.niceStride(600).component == .minute)
        #expect(AuraChart.niceStride(14000).component == .hour)
        #expect(AuraChart.niceStride(100000).component == .day)
    }

    @Test("binary-search window matches a linear filter")
    func window() {
        let pts = (0..<200).map { makeReading(at: Double($0)) }
        let range = Date(timeIntervalSinceReferenceDate: 50)...Date(timeIntervalSinceReferenceDate: 99)
        let win = Array(AuraChart.window(pts, in: range))
        let filtered = pts.filter { range.contains($0.receivedAt) }
        #expect(win.map(\.receivedAt) == filtered.map(\.receivedAt))
        #expect(win.count == 50)
        let outside = Date(timeIntervalSinceReferenceDate: 1000)...Date(timeIntervalSinceReferenceDate: 2000)
        #expect(AuraChart.window(pts, in: outside).isEmpty)
    }
}

@Suite("XLSX export")
struct XLSXExportTests {
    @Test("builds a valid zip carrying the data and an embedded chart")
    func build() {
        let data = XLSXExport.build(
            chartTitle: "AQI", categoryAxis: "Time", valueAxis: "AQI",
            categories: ["12:00", "12:01", "12:02"],
            columns: [XLSXExport.Column(header: "AQI", values: [10, 20, 15])],
            chartColumnIndex: 0)
        #expect(data.count > 500)
        #expect(Array(data.prefix(4)) == [0x50, 0x4B, 0x03, 0x04])   // PK\x03\x04 local header
        let text = String(decoding: data, as: UTF8.self)
        #expect(text.contains("[Content_Types].xml"))
        #expect(text.contains("xl/charts/chart1.xml"))
        #expect(text.contains("<c:lineChart>"))
        #expect(text.contains("<c:v>20</c:v>"))    // a value reached the chart cache
        #expect(!text.contains("—"))
    }

    @Test("end-of-central-directory record is present")
    func eocd() {
        let data = XLSXExport.build(chartTitle: "t", categoryAxis: "x", valueAxis: "y",
                                    categories: ["a"], columns: [.init(header: "v", values: [1])],
                                    chartColumnIndex: 0)
        let b = Array(data)
        var found = false
        var i = 0
        while i + 3 < b.count {
            if b[i] == 0x50, b[i+1] == 0x4B, b[i+2] == 0x05, b[i+3] == 0x06 { found = true; break }
            i += 1
        }
        #expect(found)
    }

    @Test("survives non-finite values (NaN / infinity)")
    func nonFinite() {
        let data = XLSXExport.build(chartTitle: "t", categoryAxis: "x", valueAxis: "y",
                                    categories: ["a", "b"],
                                    columns: [.init(header: "v", values: [.nan, .infinity])],
                                    chartColumnIndex: 0)
        #expect(data.count > 100)
        #expect(Array(data.prefix(2)) == [0x50, 0x4B])
        #expect(!String(decoding: data, as: UTF8.self).contains("nan"))
    }
}

@Suite("Formatting")
struct FormattingTests {
    @Test("number formatters")
    func numbers() {
        #expect(Fmt.int(42) == "42")
        #expect(Fmt.one(3.14159) == "3.1")
        #expect(Fmt.two(3.14159) == "3.14")
        #expect(Fmt.one(10) == "10.0")
    }

    @Test("uptime compacts to h / m / s")
    func uptime() {
        #expect(Fmt.uptime(0) == "0s")
        #expect(Fmt.uptime(5_000) == "5s")
        #expect(Fmt.uptime(65_000) == "1m 5s")
        #expect(Fmt.uptime(3_661_000) == "1h 1m")
    }

    @Test("temperature unit selection")
    func tempUnit() {
        #expect(TemperatureUnit.celsius.symbol == "°C")
        #expect(TemperatureUnit.fahrenheit.symbol == "°F")
        let r = makeReading(at: 0, tempC: 20)
        #expect(r.temperature(in: .celsius) == 20)
        #expect(r.temperature(in: .fahrenheit) == 68)
    }

    @Test("sparkline downsample caps the point count")
    func sparkline() {
        #expect(Sparkline.downsample(Array(repeating: 1.0, count: 500), to: 120).count == 120)
        #expect(Sparkline.downsample([1, 2, 3], to: 120).count == 3)
    }
}

@Suite("Device color mapping")
struct DeviceColorMappingTests {
    private let greenHue = 120.0 / 360.0

    @Test("green at low AQI, red at high, clamped at both ends")
    func hue() {
        #expect(abs(DeviceColor.hue(forAQI: 5) - greenHue) < 1e-9)
        #expect(DeviceColor.hue(forAQI: 10) == DeviceColor.hue(forAQI: 5))   // boundary
        #expect(DeviceColor.hue(forAQI: 0) == DeviceColor.hue(forAQI: 5))    // clamps low
        #expect(DeviceColor.hue(forAQI: 200) == 0)                           // red
        #expect(DeviceColor.hue(forAQI: 300) == 0)                           // clamps high
    }

    @Test("hue decreases monotonically as AQI worsens")
    func monotonic() {
        let s = stride(from: 10, through: 200, by: 10).map { DeviceColor.hue(forAQI: $0) }
        #expect(zip(s, s.dropFirst()).allSatisfy { $0 >= $1 })
        #expect(abs(DeviceColor.hue(forAQI: 105) - greenHue * 0.5) < 0.02)   // midpoint
    }
}

@Suite("AQI labels")
struct AQILabelTests {
    @Test("labels match the device's published words")
    func labels() {
        #expect(AirQuality.aqiLabel(5) == "Excellent")
        #expect(AirQuality.aqiLabel(14) == "Excellent")
        #expect(AirQuality.aqiLabel(15) == "Good")
        #expect(AirQuality.aqiLabel(80) == "Moderate")
        #expect(AirQuality.aqiLabel(150) == "Poor")
        #expect(AirQuality.aqiLabel(250) == "Unhealthy")
        // Capped at "Unhealthy" to match the device LED (no worse-than-red state).
        #expect(AirQuality.aqiLabel(400) == "Unhealthy")
    }
}

@Suite("Insight banner")
@MainActor
struct InsightBannerTests {
    @Test("clean air reads as healthy")
    func clean() {
        let i = InsightBanner.insight(for: makeReading(at: 0, aqi: 5, eco2: 450, tvoc: 30, humidity: 45))
        #expect(i.severity == .good)
        #expect(i.message.contains("clean and healthy"))
    }

    @Test("elevated CO2 is called out")
    func co2() {
        let i = InsightBanner.insight(for: makeReading(at: 0, aqi: 5, eco2: 2500, tvoc: 30, humidity: 45))
        #expect(i.message.contains("CO₂"))
        #expect(i.severity >= .sensitive)
    }

    @Test("elevated VOCs are called out")
    func voc() {
        let i = InsightBanner.insight(for: makeReading(at: 0, aqi: 5, eco2: 450, tvoc: 2500, humidity: 45))
        #expect(i.message.contains("VOC"))
    }

    @Test("bad AQI prompts ventilation")
    func badAir() {
        let i = InsightBanner.insight(for: makeReading(at: 0, aqi: 250, eco2: 450, tvoc: 30, humidity: 45))
        #expect(i.severity >= .unhealthy)
        #expect(i.message.contains("attention"))
    }
}
