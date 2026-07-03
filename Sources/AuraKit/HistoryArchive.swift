import Foundation

/// The long-term local archive. The AirCube's own flash keeps 7 days and
/// `history.json` keeps only the recent full-detail window, so this file is
/// what makes years of data possible: one CSV row per completed minute
/// (min/avg/max of the key metrics), appended as the app runs.
///
/// Append-only on purpose: a year of minutes is ~40 MB, a decade ~400 MB, and
/// nothing is ever rewritten except a prune down to the retention setting.
/// It's a plain CSV next to history.json, so "Show in Finder" surfaces it and
/// it opens directly in Numbers or Excel.
public final class HistoryArchive {
    /// UserDefaults key for retention, in days. 0 means keep forever.
    public static let retentionKey = "historyRetentionDays"
    /// Default retention: ten years.
    public static let defaultRetentionDays = 3652

    static let header = "date,unix_seconds,temp_c_min,temp_c_avg,temp_c_max,humidity_avg,eco2_avg,tvoc_avg,aqi_min,aqi_avg,aqi_max"

    /// Readings for the minute currently in progress; flushed when it completes.
    private var bucketStart: Date?
    private var bucket: [Reading] = []
    private static let queue = DispatchQueue(label: "CubeAura.archive", qos: .utility)

    public init() {}

    // MARK: - Locations

    /// The app's data folder (also holds history.json and sessions.json).
    public static var folderURL: URL? {
        guard let dir = try? FileManager.default.url(for: .applicationSupportDirectory,
                                                     in: .userDomainMask,
                                                     appropriateFor: nil, create: true) else { return nil }
        let appDir = dir.appendingPathComponent("Aura", isDirectory: true)
        try? FileManager.default.createDirectory(at: appDir, withIntermediateDirectories: true)
        return appDir
    }

    public static var fileURL: URL? {
        folderURL?.appendingPathComponent("archive.csv")
    }

    /// Total size of the data folder, for the Settings usage readout.
    public static func folderSizeBytes() -> Int64 {
        guard let folder = folderURL,
              let files = try? FileManager.default.contentsOfDirectory(
                  at: folder, includingPropertiesForKeys: [.fileSizeKey]) else { return 0 }
        return files.reduce(0) { total, url in
            total + Int64((try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0)
        }
    }

    // MARK: - Recording

    /// Feed every live reading. When a minute completes, its aggregate row is
    /// appended to the archive off the main thread.
    public func record(_ reading: Reading) {
        let minute = Self.minuteFloor(reading.receivedAt)
        if bucketStart == nil { bucketStart = minute }
        if minute != bucketStart {
            flush()
            bucketStart = minute
        }
        bucket.append(reading)
    }

    /// Write out the in-progress minute (called on minute rollover and on quit,
    /// so a quit mid-minute still lands the partial bucket).
    public func flush() {
        guard !bucket.isEmpty, let line = Self.line(for: bucket) else { bucket = []; return }
        bucket = []
        Self.queue.async { Self.append(line) }
    }

    static func minuteFloor(_ date: Date) -> Date {
        Date(timeIntervalSince1970: (date.timeIntervalSince1970 / 60).rounded(.down) * 60)
    }

    /// One CSV row aggregating a minute of readings. Pure, for tests.
    static func line(for readings: [Reading]) -> String? {
        guard let first = readings.first else { return nil }
        let minute = minuteFloor(first.receivedAt)
        let temps = readings.map(\.temperatureC)
        let aqis = readings.map(\.aqi)
        func avg(_ xs: [Double]) -> Double { xs.reduce(0, +) / Double(xs.count) }
        let iso = ISO8601DateFormatter().string(from: minute)
        return [
            iso,
            String(Int(minute.timeIntervalSince1970)),
            String(format: "%.2f", temps.min() ?? 0),
            String(format: "%.2f", avg(temps)),
            String(format: "%.2f", temps.max() ?? 0),
            String(format: "%.1f", avg(readings.map(\.humidity))),
            String(Int(avg(readings.map { Double($0.eco2) }).rounded())),
            String(Int(avg(readings.map { Double($0.etvoc) }).rounded())),
            String(aqis.min() ?? 0),
            String(Int(avg(aqis.map(Double.init)).rounded())),
            String(aqis.max() ?? 0),
        ].joined(separator: ",")
    }

    /// Append one row, creating the file with its header first if needed.
    private static func append(_ line: String) {
        guard let url = fileURL else { return }
        let fm = FileManager.default
        if !fm.fileExists(atPath: url.path) {
            try? (header + "\n").write(to: url, atomically: true, encoding: .utf8)
        }
        guard let handle = try? FileHandle(forWritingTo: url) else { return }
        defer { try? handle.close() }
        _ = try? handle.seekToEnd()
        try? handle.write(contentsOf: Data((line + "\n").utf8))
    }

    // MARK: - Retention

    /// The retention setting, with the ten-year default when unset.
    public static var retentionDays: Int {
        let stored = UserDefaults.standard.object(forKey: retentionKey) as? Int
        return stored ?? defaultRetentionDays
    }

    /// Which rows survive a prune. Pure, for tests: keeps the header and every
    /// row whose unix_seconds (column 2) is at or after the cutoff.
    static func rowsKeeping(_ rows: [String], cutoffUnix: TimeInterval) -> [String] {
        rows.filter { row in
            if row.isEmpty { return false }
            if row.hasPrefix("date,") { return true }
            let cols = row.split(separator: ",", maxSplits: 2)
            guard cols.count >= 2, let ts = TimeInterval(cols[1]) else { return false }
            return ts >= cutoffUnix
        }
    }

    /// Drop rows older than the retention window (0 = keep forever). Runs off
    /// the main thread; the rewrite is atomic so a crash can't corrupt the file.
    public static func prune(retentionDays: Int = retentionDays, now: Date = Date()) {
        guard retentionDays > 0, let url = fileURL else { return }
        queue.async {
            guard let content = try? String(contentsOf: url, encoding: .utf8) else { return }
            let cutoff = now.timeIntervalSince1970 - Double(retentionDays) * 86_400
            let rows = content.split(separator: "\n", omittingEmptySubsequences: true).map(String.init)
            let kept = rowsKeeping(rows, cutoffUnix: cutoff)
            guard kept.count < rows.count else { return }
            try? (kept.joined(separator: "\n") + "\n").write(to: url, atomically: true, encoding: .utf8)
        }
    }
}
