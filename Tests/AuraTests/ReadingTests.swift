import Testing
import Foundation
@testable import AuraKit

@Suite("Reading parsing")
struct ReadingTests {
    let sample = #"{"ens210":{"status":1,"temperature_c":25.82,"temperature_f":78.47,"humidity":36.37},"ens16x":{"status":"OK","etvoc":59,"eco2":583,"aqi":13,"aqi_s":86,"aqi_uba":1},"timestamp":1810330}"#

    @Test("parses every field from a real device line")
    func parsesAllFields() throws {
        let r = try #require(Reading.parse(line: sample))
        #expect(r.ens210Status == 1)
        #expect(r.temperatureC == 25.82)
        #expect(r.temperatureF == 78.47)
        #expect(r.humidity == 36.37)
        #expect(r.ens16xStatus == "OK")
        #expect(r.etvoc == 59)
        #expect(r.eco2 == 583)
        #expect(r.aqi == 13)
        #expect(r.aqiS == 86)
        #expect(r.aqiUBA == 1)
        #expect(r.deviceUptimeMs == 1810330)
    }

    @Test("tolerates noise surrounding the JSON object")
    func toleratesNoise() throws {
        let noisy = "I (123) main: junk " + sample + " <- trailing"
        let r = try #require(Reading.parse(line: noisy))
        #expect(r.eco2 == 583)
        #expect(r.aqiS == 86)
    }

    @Test("rejects ESP-IDF log lines (no JSON)")
    func rejectsLogLines() {
        #expect(Reading.parse(line: "I (1810675) ens210: 301.0K 27.8C 82.1F") == nil)
        #expect(Reading.parse(line: "I (1810685) main: === Sensor Data ===") == nil)
        #expect(Reading.parse(line: "I (1810685) ens16x: aqi: 86") == nil)
    }

    @Test("rejects malformed or incomplete JSON")
    func rejectsMalformed() {
        #expect(Reading.parse(line: "{ not json }") == nil)
        #expect(Reading.parse(line: #"{"ens210":{"status":1}}"#) == nil)
        #expect(Reading.parse(line: "") == nil)
    }

    @Test("temperature(in:) selects the right unit")
    func temperatureUnit() throws {
        let r = try #require(Reading.parse(line: sample))
        #expect(r.temperature(in: .celsius) == 25.82)
        // Derived via the shared C->F formula (25.82 * 9/5 + 32), so every screen
        // agrees; the device's separately-reported temperatureF (78.47) is only
        // used in the raw diagnostic panel.
        #expect(abs(r.temperature(in: .fahrenheit) - 78.476) < 1e-9)
    }

    @Test("Reading round-trips through Codable")
    func codableRoundTrip() throws {
        let r = try #require(Reading.parse(line: sample))
        let data = try JSONEncoder().encode(r)
        let back = try JSONDecoder().decode(Reading.self, from: data)
        #expect(back == r)
    }
}
