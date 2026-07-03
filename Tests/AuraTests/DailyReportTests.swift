import Testing
import Foundation
@testable import AuraKit

@Suite("Stable downsample")
struct StableDownsampleTests {
    private func series(_ n: Int, offset: Int = 0) -> [Reading] {
        (offset..<n).map { makeReading(at: Double($0), aqi: 10 + $0 % 7) }
    }

    @Test("points survive unchanged as the window slides (no re-picking)")
    func stableAcrossStream() {
        let v: (Reading) -> Double = { Double($0.aqi) }
        // ONE stream, two consecutive windows onto it (one old reading dropped,
        // one new appended) - slicing keeps the Reading ids comparable.
        let all = series(1201)
        let a = AuraChart.stableDownsample(Array(all[0..<1200]), to: 100, value: v)
        let b = AuraChart.stableDownsample(Array(all[1..<1201]), to: 100, value: v)
        // Everything kept by both runs (away from the partial edge buckets,
        // at most one quantized bucket = 50s wide here) must be IDENTICAL.
        let lo = 60.0, hi = 1140.0
        let midA = a.filter { (lo...hi).contains($0.receivedAt.timeIntervalSinceReferenceDate) }.map(\.id)
        let midB = Set(b.filter { (lo...hi).contains($0.receivedAt.timeIntervalSinceReferenceDate) }.map(\.id))
        #expect(!midA.isEmpty)
        #expect(midA.allSatisfy { midB.contains($0) })
    }

    @Test("keeps each bucket's min and max, so spikes stay drawn")
    func preservesExtremes() {
        var pts = series(1200)
        pts[600] = makeReading(at: 600, aqi: 300)   // lone spike
        pts[601] = makeReading(at: 601, aqi: 1)     // lone dip
        let out = AuraChart.stableDownsample(pts, to: 100) { Double($0.aqi) }
        #expect(out.count <= 104)   // budget + at most 2 partial edge buckets
        #expect(out.contains { $0.aqi == 300 })
        #expect(out.contains { $0.aqi == 1 })
        // Output stays in chronological order for a sane line.
        #expect(zip(out, out.dropFirst()).allSatisfy { $0.receivedAt <= $1.receivedAt })
    }

    @Test("small arrays pass through untouched")
    func passthrough() {
        let pts = series(50)
        #expect(AuraChart.stableDownsample(pts, to: 100, value: { Double($0.aqi) }).count == 50)
    }
}

@Suite("Chart y-axis stability")
struct ChartAxisStabilityTests {
    /// The decimating downsampler is not max-preserving: a lone spike can fall
    /// between the kept indices and vanish from the drawn sample. That is why the
    /// Y axis must be scaled from the full window, not the sample - otherwise the
    /// spike flickers in and out as data streams, jerking the scale up and down.
    @Test("downsample can drop a spike, so the axis must use the full window")
    func axisUsesFullWindow() {
        var pts = (0..<400).map { makeReading(at: Double($0), aqi: 10) }
        pts[1] = makeReading(at: 1, aqi: 300)             // spike at an index the decimator skips
        let sampled = AuraChart.downsample(pts, to: 50)
        #expect(sampled.map(\.aqi).max()! < 300)          // the sample loses the spike
        // A domain built from the full window still reaches the true peak.
        let vals = pts.map { Double($0.aqi) }
        let dom = SeverityRamp.stableDomain(vals.min()!, vals.max()!, floor: 0)
        #expect(dom.upperBound >= 300)
    }
}

@Suite("Daily report")
struct DailyReportTests {
    /// Readings across one day (reference date is Jan 1 2001, midnight UTC-ish);
    /// keep them inside a single local calendar day.
    private func day(_ readings: [(t: TimeInterval, aqi: Int, eco2: Int)]) -> [Reading] {
        // Anchor a few hours past local midnight so all offsets stay same-day.
        let base = Calendar.current.startOfDay(for: Date(timeIntervalSinceReferenceDate: 0))
            .addingTimeInterval(9 * 3600)
        return readings.map {
            makeReading(at: base.timeIntervalSinceReferenceDate + $0.t, aqi: $0.aqi, eco2: $0.eco2)
        }
    }

    @Test("needs at least two live readings")
    func needsData() {
        #expect(DailyReport.today(from: []) == nil)
        #expect(DailyReport.today(from: day([(0, 10, 500)])) == nil)
    }

    @Test("segments cover the day and sum to one")
    func segmentsSumToOne() throws {
        // 10 min good, then 10 min at a worse band.
        let r = day([(0, 8, 500), (600, 8, 500), (600, 120, 500), (1200, 120, 500)])
        let report = try #require(DailyReport.today(from: r))
        let total = report.segments.map(\.fraction).reduce(0, +)
        #expect(abs(total - 1.0) < 0.001)
        #expect(report.segments.count >= 1)
        // Ordered best-to-worst.
        #expect(report.segments == report.segments.sorted { $0.severity < $1.severity })
    }

    @Test("average and peak reflect the data")
    func averageAndPeak() throws {
        let r = day([(0, 10, 500), (300, 20, 500), (600, 90, 500), (900, 30, 500)])
        let report = try #require(DailyReport.today(from: r))
        #expect(report.peakAQI == 90)
        #expect(report.averageAQI == 38)   // (10+20+90+30)/4 = 37.5 -> 38
    }

    @Test("clean day reads as healthy")
    func cleanDay() throws {
        let r = day((0...20).map { (Double($0) * 60, 6, 450) })
        let report = try #require(DailyReport.today(from: r))
        #expect(report.dominant == .good)
        #expect(report.healthyFraction > 0.9)
        #expect(report.takeaway.contains("Clean air"))
    }

    @Test("longest healthy streak measures the best continuous run")
    func healthyStreak() throws {
        // Readings 60s apart (under the 120s cap, so gaps count fully): ~10 min
        // good, then ~3 min bad, then ~4 min good. Longest run is the first.
        var pts: [(t: TimeInterval, aqi: Int, eco2: Int)] = []
        for t in stride(from: 0, through: 600, by: 60) { pts.append((Double(t), 8, 500)) }
        for t in stride(from: 660, through: 840, by: 60) { pts.append((Double(t), 120, 500)) }
        for t in stride(from: 900, through: 1140, by: 60) { pts.append((Double(t), 8, 500)) }
        let report = try #require(DailyReport.today(from: day(pts)))
        // First run is ~660s; it must not span across the bad stretch (~240s run).
        #expect(report.longestHealthyStreak >= 540)
        #expect(report.longestHealthyStreak < 780)
    }

    @Test("compares today's average to yesterday's")
    func vsYesterday() throws {
        let base = Calendar.current.startOfDay(for: Date(timeIntervalSinceReferenceDate: 0))
            .addingTimeInterval(9 * 3600)
        func at(_ t: TimeInterval, _ aqi: Int) -> Reading {
            makeReading(at: base.timeIntervalSinceReferenceDate + t, aqi: aqi)
        }
        let yesterday = [at(-86400, 60), at(-86400 + 300, 60), at(-86400 + 600, 60)]
        let today = [at(0, 20), at(300, 20), at(600, 20)]
        let report = try #require(DailyReport.today(from: yesterday + today))
        #expect(report.yesterdayAverageAQI == 60)
        #expect(report.averageAQI == 20)
        #expect(report.deltaVsYesterday == -40)   // today is cleaner
    }

    @Test("no prior-day data means no comparison")
    func noYesterday() throws {
        let r = day((0...10).map { (Double($0) * 60, 15, 500) })
        let report = try #require(DailyReport.today(from: r))
        #expect(report.yesterdayAverageAQI == nil)
        #expect(report.deltaVsYesterday == nil)
    }

    @Test("a disconnect gap is capped, not counted as hours in-band")
    func capsGaps() throws {
        // Two readings 10 min apart, then a 6-hour gap, then two more.
        let r = day([(0, 10, 500), (600, 10, 500), (600 + 21600, 10, 500), (600 + 21600 + 600, 10, 500)])
        let report = try #require(DailyReport.today(from: r))
        // Without capping this would be ~6h; the 120s cap keeps it well under an hour.
        #expect(report.measuredSeconds < 3600)
    }
}
