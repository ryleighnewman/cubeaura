import Testing
import Foundation
@testable import AuraKit

private func d(_ t: TimeInterval) -> Date { Date(timeIntervalSinceReferenceDate: t) }

@Suite("Chart window pan/zoom")
struct ChartWindowTests {
    @Test("pan shifts the window and clamps to the data bounds")
    func pan() {
        let bounds = d(0)...d(1000)
        let win = d(400)...d(500)
        #expect(ChartWindow.panned(win, by: 50, within: bounds) == d(450)...d(550))

        let atEnd = ChartWindow.panned(win, by: 10_000, within: bounds)
        #expect(atEnd.upperBound == d(1000))
        #expect(atEnd.lowerBound == d(900))   // width preserved

        let atStart = ChartWindow.panned(win, by: -10_000, within: bounds)
        #expect(atStart.lowerBound == d(0))
        #expect(atStart.upperBound == d(100))
    }

    @Test("zoom scales width, clamps to bounds, never below minWidth")
    func zoom() {
        let bounds = d(0)...d(1000)
        let zin = ChartWindow.zoomed(d(0)...d(1000), factor: 0.5, anchorFraction: 0.5, within: bounds)
        #expect(abs(zin.upperBound.timeIntervalSince(zin.lowerBound) - 500) < 0.001)

        let zout = ChartWindow.zoomed(d(400)...d(600), factor: 100, anchorFraction: 0.5, within: bounds)
        #expect(zout == bounds)

        let tiny = ChartWindow.zoomed(d(0)...d(1000), factor: 0.0001, anchorFraction: 0.5, within: bounds, minWidth: 10)
        #expect(tiny.upperBound.timeIntervalSince(tiny.lowerBound) >= 10)
    }

    @Test("zoom anchored at the right edge keeps that edge fixed")
    func zoomAnchor() {
        let bounds = d(0)...d(1000)
        let z = ChartWindow.zoomed(d(0)...d(1000), factor: 0.5, anchorFraction: 1.0, within: bounds)
        #expect(z.upperBound == d(1000))
        #expect(abs(z.lowerBound.timeIntervalSinceReferenceDate - 500) < 0.001)
    }
}

@Suite("Device-consistent severity cap")
struct SeverityCapTests {
    @Test("AQI never classifies worse than red")
    func aqiCap() {
        #expect(AirQuality.aqi(50) == .moderate)
        #expect(AirQuality.aqi(150) == .sensitive)
        #expect(AirQuality.aqi(250) == .unhealthy)
        #expect(AirQuality.aqi(9999) == .unhealthy)
        #expect(AirQuality.aqiLabel(9999) == "Unhealthy")
    }

    @Test("display bands are exactly the four LED bands")
    func bands() {
        #expect(AirQuality.displayBands == [.good, .moderate, .sensitive, .unhealthy])
    }
}

@Suite("Graph narrative")
struct GraphNarrativeTests {
    @Test("summarizes a clean run")
    func clean() throws {
        let readings = (0..<20).map { makeReading(at: Double($0) * 60, aqi: 8) }
        let n = try #require(GraphSummary.narrative(for: .aqi, readings: readings))
        #expect(n.severity == .good)
        #expect(n.headline.contains("Air quality"))
        #expect(n.detail.contains("Averaged"))
    }

    @Test("returns nil with too little data")
    func sparse() {
        #expect(GraphSummary.narrative(for: .aqi, readings: [makeReading(at: 0)]) == nil)
    }

    @Test("flags an elevated peak")
    func peak() throws {
        var readings = (0..<20).map { makeReading(at: Double($0) * 60, eco2: 500) }
        readings.append(makeReading(at: 20 * 60, eco2: 2000))
        let n = try #require(GraphSummary.narrative(for: .eco2, readings: readings))
        #expect(n.detail.contains("Worst"))
    }

    @Test("slot-based narrative works for device history")
    func slots() throws {
        let base = Date(timeIntervalSince1970: 0)
        let slots = (0..<10).map { i in
            HistorySlot(position: i, seq: i,
                        tempAvg: 22, tempMin: 21, tempMax: 23,
                        humAvg: 45, humMin: 44, humMax: 46,
                        aqiAvg: 8, aqiMin: 5, aqiMax: 12,
                        eco2Avg: 500, eco2Min: 480, eco2Max: 520,
                        etvocAvg: 40, etvocMin: 30, etvocMax: 50,
                        date: base.addingTimeInterval(Double(i) * 300))
        }
        let n = try #require(GraphSummary.narrative(forSlots: slots, metric: .aqi))
        #expect(n.severity == .good)
        #expect(n.detail.contains("Averaged"))
    }
}
