import Foundation

/// A named, time-bounded recording of air-quality readings, e.g. one captured
/// during a 3D print. Saved sessions persist across launches.
public struct RecordingSession: Identifiable, Codable, Sendable, Hashable {
    public let id: UUID
    public var name: String
    public let startedAt: Date
    public let endedAt: Date
    public var readings: [Reading]

    public init(id: UUID = UUID(), name: String, startedAt: Date, endedAt: Date, readings: [Reading]) {
        self.id = id
        self.name = name
        self.startedAt = startedAt
        self.endedAt = endedAt
        self.readings = readings
    }

    public var duration: TimeInterval { max(0, endedAt.timeIntervalSince(startedAt)) }
    public var count: Int { readings.count }

    public var averageAQI: Int {
        // Exclude warm-up sentinel zeros so a session that began right after
        // power-on isn't skewed toward 0. Peak/worst intentionally stay over all.
        let valid = readings.filter { !$0.isWarmingUp }
        guard !valid.isEmpty else { return 0 }
        let sum = valid.reduce(0) { $0 + $1.aqi }
        return Int((Double(sum) / Double(valid.count)).rounded())
    }

    public var peakAQI: Int { readings.map(\.aqi).max() ?? 0 }

    /// The worst overall severity reached during the session.
    public var worstSeverity: Severity {
        readings.map { AirQuality.overall($0) }.max() ?? .good
    }

    /// A short "1h 23m" style duration label.
    public var durationLabel: String { Fmt.uptime(Int(duration * 1000)) }

    /// "Jun 28, 3:14 PM · 1h 23m · 412 readings" - the one-line session summary
    /// shared by the recorder's active header and the saved-session detail.
    public var subtitle: String {
        "\(startedAt.formatted(date: .abbreviated, time: .shortened)) · \(durationLabel) · \(count) readings"
    }
}
