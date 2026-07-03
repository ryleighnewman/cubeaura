import Foundation

/// The device's live configuration (LED brightness + sensor cadence).
public struct DeviceConfig: Sendable, Equatable {
    public var intensity: Double        // 0…1 LED brightness
    public var readoutPeriodMs: Int
}

/// Metadata about the device's on-flash history ring buffer.
public struct DeviceHistoryInfo: Sendable, Equatable {
    public var entries: Int
    public var capacity: Int
    public var slotBytes: Int
    public var windowSeconds: Double    // aggregation window per slot
}

/// One aggregated history slot read from the device's flash (a time window with
/// min/avg/max for each metric). Temperature/humidity are decoded from x100 ints.
public struct HistorySlot: Identifiable, Sendable, Equatable {
    public let position: Int            // 0 = oldest in the returned set
    public let seq: Int
    public let tempAvg, tempMin, tempMax: Double
    public let humAvg, humMin, humMax: Double
    public let aqiAvg, aqiMin, aqiMax: Int
    public let eco2Avg, eco2Min, eco2Max: Int
    public let etvocAvg, etvocMin, etvocMax: Int
    public var date: Date

    public var id: Int { position }
}

// MARK: - Wire envelopes for device responses

struct ConfigEnvelope: Decodable {
    struct Body: Decodable { let intensity: Double; let readout_period: Int }
    let config: Body
}

struct HistoryInfoEnvelope: Decodable {
    struct Body: Decodable { let entries: Int; let capacity: Int; let slot_bytes: Int; let window_us: Int64 }
    let history_info: Body
}

struct HistoryPageEnvelope: Decodable {
    struct Slot: Decodable {
        let seq: Int
        let t_a, t_n, t_x: Int
        let h_a, h_n, h_x: Int
        let q_a, q_n, q_x: Int
        let c_a, c_n, c_x: Int
        let v_a, v_n, v_x: Int
    }
    let history: [Slot]
    let start: Int
    let count: Int
}

public extension HistorySlot {
    /// (avg, min, max) for a metric the device aggregates (temperature in °C).
    /// Returns nil for metrics the device doesn't store in history.
    func band(for metric: Metric) -> (avg: Double, min: Double, max: Double)? {
        switch metric {
        case .temperature: return (tempAvg, tempMin, tempMax)
        case .humidity: return (humAvg, humMin, humMax)
        case .aqi: return (Double(aqiAvg), Double(aqiMin), Double(aqiMax))
        case .eco2: return (Double(eco2Avg), Double(eco2Min), Double(eco2Max))
        case .tvoc: return (Double(etvocAvg), Double(etvocMin), Double(etvocMax))
        default: return nil
        }
    }
}
