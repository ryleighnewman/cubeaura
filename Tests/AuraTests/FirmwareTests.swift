import Testing
import Foundation
@testable import AuraKit

@Suite("Firmware reference")
struct FirmwareTests {
    @Test("latest known version is a plausible semver")
    func versionFormat() {
        let parts = Firmware.latestKnown.split(separator: ".")
        #expect(parts.count == 3)
        #expect(parts.allSatisfy { Int($0) != nil })
    }

    @Test("links point at the AirCube repo over https")
    func links() {
        for url in [Firmware.releasesURL, Firmware.updateGuideURL] {
            #expect(url.scheme == "https")
            #expect(url.host == "github.com")
            #expect(url.path.contains("StuckAtPrototype/AirCube"))
        }
    }

    @Test("explanation names the USB limitation and the Zigbee path")
    func reason() {
        #expect(!Firmware.installedExplanation.isEmpty)
        #expect(Firmware.installedExplanation.contains("USB"))
        #expect(Firmware.installedExplanation.contains("Zigbee"))
    }

    @Test("installed-version label reflects whether live data is present")
    func installedLabel() {
        #expect(Firmware.installed(from: nil) == "Not reported over USB")
        #expect(Firmware.installed(from: makeReading(at: 0)) == Firmware.inferredFloor)
    }
}

/// Parse tests built from lines captured verbatim off a live AirCube, so the
/// real wire format (not an assumed one) is what we assert against.
@Suite("Real-device serial parsing")
struct RealDeviceParsingTests {
    /// Captured during boot: the ENS16x is still warming up, so its status is the
    /// string "Warming Up" and every gas value is 0. Must parse cleanly.
    @Test("warming-up boot line parses")
    func warmingUp() throws {
        let line = #"{"ens210":{"status":1,"temperature_c":24.27,"temperature_f":75.69,"humidity":41.47},"ens16x":{"status":"Warming Up","etvoc":0,"eco2":0,"aqi":0,"aqi_s":0,"aqi_uba":0},"timestamp":630}"#
        let r = try #require(Reading.parse(line: line))
        #expect(r.ens16xStatus == "Warming Up")
        #expect(r.aqi == 0)
        #expect(r.eco2 == 0)
        #expect(r.etvoc == 0)
        #expect(r.deviceUptimeMs == 630)
        #expect(r.temperatureC == 24.27)
    }

    /// Steady-state line (status "OK") from the same device.
    @Test("steady-state OK line parses")
    func steadyState() throws {
        let line = #"{"ens210":{"status":1,"temperature_c":23.94,"temperature_f":75.10,"humidity":42.44},"ens16x":{"status":"OK","etvoc":21,"eco2":467,"aqi":4,"aqi_s":99,"aqi_uba":1},"timestamp":158950990}"#
        let r = try #require(Reading.parse(line: line))
        #expect(r.ens16xStatus == "OK")
        #expect(r.aqi == 4)
        #expect(r.aqiS == 99)
        #expect(r.aqiUBA == 1)
        #expect(r.eco2 == 467)
    }
}
