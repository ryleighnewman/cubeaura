import Foundation

public extension Reading {
    /// CSV header matching `csvRow`. With diagnostics it adds the device uptime
    /// and sensor-status columns the Console/history export keeps; without, it is
    /// the lean per-session schema. One source so the two exporters can never
    /// drift on column set or order.
    static func csvHeader(includeDiagnostics: Bool) -> String {
        includeDiagnostics
            ? "timestamp,deviceUptimeMs,ens210Status,temperatureC,temperatureF,humidity,ens16xStatus,etvoc,eco2,aqi,aqiS,aqiUBA"
            : "timestamp,temperatureC,temperatureF,humidity,etvoc,eco2,aqi,aqiS,aqiUBA"
    }

    /// One CSV data row in the exact column order of `csvHeader(includeDiagnostics:)`.
    func csvRow(includeDiagnostics: Bool, iso: ISO8601DateFormatter) -> String {
        let ts = iso.string(from: receivedAt)
        let status = Reading.csvField(ens16xStatus)
        return includeDiagnostics
            ? "\(ts),\(deviceUptimeMs),\(ens210Status),\(temperatureC),\(temperatureF),\(humidity),\(status),\(etvoc),\(eco2),\(aqi),\(aqiS),\(aqiUBA)"
            : "\(ts),\(temperatureC),\(temperatureF),\(humidity),\(etvoc),\(eco2),\(aqi),\(aqiS),\(aqiUBA)"
    }

    /// RFC-4180 quoting for a free-text field, so a status string containing a
    /// comma/quote/newline can't tear or misalign the row.
    static func csvField(_ s: String) -> String {
        guard s.contains(",") || s.contains("\"") || s.contains("\n") else { return s }
        return "\"" + s.replacingOccurrences(of: "\"", with: "\"\"") + "\""
    }
}

public extension Sequence where Element == Reading {
    /// Full CSV document (header + rows) for these readings.
    func csvDocument(includeDiagnostics: Bool) -> String {
        let iso = ISO8601DateFormatter()
        var out = Reading.csvHeader(includeDiagnostics: includeDiagnostics) + "\n"
        for r in self { out += r.csvRow(includeDiagnostics: includeDiagnostics, iso: iso) + "\n" }
        return out
    }
}
