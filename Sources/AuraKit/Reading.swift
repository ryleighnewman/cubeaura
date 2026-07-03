import Foundation

/// One fully-parsed sensor reading from the AirCube.
///
/// Captures *every* field the device emits over serial, including all three
/// air-quality scales (`aqi`, `aqiS`, `aqiUBA`) and the raw sensor status codes.
public struct Reading: Identifiable, Codable, Sendable, Hashable {
    public let id: UUID
    /// Host time when the line was received (used for charting/history). Mutable
    /// so the store can clamp it to preserve ascending order across a backward
    /// host-clock jump (the chart's binary search depends on monotonic time).
    public var receivedAt: Date
    /// Device-reported timestamp - milliseconds of device uptime.
    public let deviceUptimeMs: Int

    // MARK: ENS210 - temperature & humidity
    public let ens210Status: Int
    public let temperatureC: Double
    public let temperatureF: Double
    public let humidity: Double

    // MARK: ENS16x - gas sensor
    public let ens16xStatus: String
    /// Equivalent total volatile organic compounds, ppb.
    public let etvoc: Int
    /// Equivalent CO₂, ppm.
    public let eco2: Int
    /// ENS160 raw AQI value.
    public let aqi: Int
    /// Scaled 0-500 air-quality index ("AQI-S"), EPA-style.
    public let aqiS: Int
    /// German UBA air-quality index, 1 (excellent) - 5 (unhealthy).
    public let aqiUBA: Int

    public init(
        id: UUID = UUID(),
        receivedAt: Date = Date(),
        deviceUptimeMs: Int,
        ens210Status: Int,
        temperatureC: Double,
        temperatureF: Double,
        humidity: Double,
        ens16xStatus: String,
        etvoc: Int,
        eco2: Int,
        aqi: Int,
        aqiS: Int,
        aqiUBA: Int
    ) {
        self.id = id
        self.receivedAt = receivedAt
        self.deviceUptimeMs = deviceUptimeMs
        self.ens210Status = ens210Status
        self.temperatureC = temperatureC
        self.temperatureF = temperatureF
        self.humidity = humidity
        self.ens16xStatus = ens16xStatus
        self.etvoc = etvoc
        self.eco2 = eco2
        self.aqi = aqi
        self.aqiS = aqiS
        self.aqiUBA = aqiUBA
    }
}

public extension Reading {
    /// True while the ENS16x gas sensor is still stabilizing after power-on.
    /// The firmware reports the literal status "Warming Up" and near-zero gas
    /// values during this window (confirmed against live boot captures), so gas
    /// readings must not be presented as a real air-quality verdict yet.
    /// Temperature and humidity come from the separate ENS210 and stay valid.
    var isWarmingUp: Bool { ens16xStatus != "OK" }
}

// MARK: - Wire format & parsing

extension Reading {
    /// The exact on-the-wire JSON shape emitted by the AirCube firmware.
    private struct Wire: Decodable {
        struct ENS210: Decodable {
            let status: Int
            let temperature_c: Double
            let temperature_f: Double
            let humidity: Double
        }
        struct ENS16x: Decodable {
            let status: String
            let etvoc: Int
            let eco2: Int
            let aqi: Int
            let aqi_s: Int
            let aqi_uba: Int
        }
        let ens210: ENS210
        let ens16x: ENS16x
        let timestamp: Int
    }

    /// Parse one serial line into a `Reading`, or return `nil` if the line is a
    /// non-JSON log line (the firmware interleaves ESP-IDF logs with JSON).
    ///
    /// Try each balanced top-level `{ … }` object in the line (respecting string
    /// contents) and return the first that decodes as a sensor reading. This
    /// tolerates a log prefix that itself contains braces, a trailing suffix, and
    /// nested objects - which a naive first-`{`/last-`}` slice would not.
    public static func parse(line: String, receivedAt: Date = Date()) -> Reading? {
        for slice in topLevelBraceSpans(line) {
            guard let data = String(slice).data(using: .utf8),
                  let wire = try? JSONDecoder().decode(Wire.self, from: data) else { continue }
            return Reading(
                receivedAt: receivedAt,
                deviceUptimeMs: wire.timestamp,
                ens210Status: wire.ens210.status,
                temperatureC: wire.ens210.temperature_c,
                temperatureF: wire.ens210.temperature_f,
                humidity: wire.ens210.humidity,
                ens16xStatus: wire.ens16x.status,
                etvoc: wire.ens16x.etvoc,
                eco2: wire.ens16x.eco2,
                aqi: wire.ens16x.aqi,
                aqiS: wire.ens16x.aqi_s,
                aqiUBA: wire.ens16x.aqi_uba
            )
        }
        return nil
    }

    /// Every balanced, top-level `{ … }` object in the line, in order. Braces and
    /// quotes inside JSON strings are ignored via a tiny string/escape state
    /// machine, so an object isn't closed early by a `}` inside a string value.
    static func topLevelBraceSpans(_ line: String) -> [Substring] {
        var spans: [Substring] = []
        var depth = 0, inString = false, escaped = false
        var startIdx: String.Index?
        var i = line.startIndex
        while i < line.endIndex {
            let c = line[i]
            // Backslash is only an escape INSIDE a JSON string; outside one it is
            // an ordinary character and must not swallow the next (e.g. a `{`).
            if inString {
                if escaped {
                    escaped = false
                } else if c == "\\" {
                    escaped = true
                } else if c == "\"" {
                    inString = false
                }
            } else if c == "\"" {
                inString = true
            } else if c == "{" {
                if depth == 0 { startIdx = i }
                depth += 1
            } else if c == "}", depth > 0 {
                depth -= 1
                if depth == 0, let s = startIdx { spans.append(line[s...i]); startIdx = nil }
            }
            i = line.index(after: i)
        }
        return spans
    }
}
