import Testing
import Foundation
@testable import AuraKit

@Suite("History archive")
struct HistoryArchiveTests {
    private func reading(at unix: TimeInterval, tempC: Double = 22, humidity: Double = 50,
                         eco2: Int = 600, tvoc: Int = 100, aqi: Int = 40) -> Reading {
        Reading(receivedAt: Date(timeIntervalSince1970: unix), deviceUptimeMs: 0,
                ens210Status: 0, temperatureC: tempC, temperatureF: tempC * 9 / 5 + 32,
                humidity: humidity, ens16xStatus: "OK", etvoc: tvoc, eco2: eco2,
                aqi: aqi, aqiS: aqi, aqiUBA: 1)
    }

    @Test("minuteFloor snaps to the start of the minute")
    func minuteFloor() {
        let floored = HistoryArchive.minuteFloor(Date(timeIntervalSince1970: 125.9))
        #expect(floored.timeIntervalSince1970 == 120)
    }

    @Test("a minute of readings aggregates to min/avg/max")
    func aggregation() {
        let readings = [
            reading(at: 60, tempC: 20, aqi: 10),
            reading(at: 61, tempC: 22, aqi: 20),
            reading(at: 62, tempC: 24, aqi: 60),
        ]
        let line = HistoryArchive.line(for: readings)
        #expect(line != nil)
        let cols = line!.split(separator: ",").map(String.init)
        #expect(cols.count == 11)
        #expect(cols[1] == "60")          // minute bucket
        #expect(cols[2] == "20.00")       // temp min
        #expect(cols[3] == "22.00")       // temp avg
        #expect(cols[4] == "24.00")       // temp max
        #expect(cols[8] == "10")          // aqi min
        #expect(cols[9] == "30")          // aqi avg
        #expect(cols[10] == "60")         // aqi max
    }

    @Test("empty bucket yields no line")
    func emptyBucket() {
        #expect(HistoryArchive.line(for: []) == nil)
    }

    @Test("prune keeps the header and rows at or after the cutoff")
    func pruneFilter() {
        let rows = [
            HistoryArchive.header,
            "2020-01-01T00:01:00Z,60,20.00,20.00,20.00,50.0,600,100,10,10,10",
            "2020-01-01T00:02:00Z,120,20.00,20.00,20.00,50.0,600,100,10,10,10",
            "2020-01-01T00:03:00Z,180,20.00,20.00,20.00,50.0,600,100,10,10,10",
        ]
        let kept = HistoryArchive.rowsKeeping(rows, cutoffUnix: 120)
        #expect(kept.count == 3)
        #expect(kept[0] == HistoryArchive.header)
        #expect(kept[1].hasPrefix("2020-01-01T00:02"))
        #expect(kept[2].hasPrefix("2020-01-01T00:03"))
    }

    @Test("garbage rows are dropped, not kept forever")
    func garbageRows() {
        let kept = HistoryArchive.rowsKeeping(["not,a,timestamp", "", "x"], cutoffUnix: 0)
        #expect(kept.isEmpty)
    }
}
