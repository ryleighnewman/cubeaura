import Foundation
import Observation

/// Summary statistics for a single metric over the current history window.
public struct MetricSummary: Sendable, Equatable {
    public let min: Double
    public let max: Double
    public let avg: Double
    public let current: Double
}

/// A sustained air-quality band change: the room left one band and settled into
/// another for long enough to matter. `date` is when the shift began.
public struct BandEvent: Identifiable, Sendable, Equatable {
    public let id: UUID
    public let date: Date
    public let from: Severity
    public let to: Severity
    public var worsened: Bool { to > from }
}

/// Central observable store: owns the serial connection, the latest reading,
/// the rolling history, the raw line log, and connection state.
@MainActor
@Observable
public final class ReadingStore {

    public enum ConnectionState: Equatable, Sendable {
        case disconnected
        case connecting
        case connected
        case failed(String)
    }

    public private(set) var latest: Reading?
    public private(set) var history: [Reading] = []
    public private(set) var rawLines: [String] = []
    /// Monotonic count of every raw line ever appended (never decreases when the
    /// ring buffer trims). The Console's Clear uses this as a stable boundary.
    public private(set) var totalRawLines = 0
    public private(set) var connection: ConnectionState = .disconnected
    public private(set) var portPath: String?
    public private(set) var availablePorts: [String] = []
    public private(set) var sessionStart: Date?
    public private(set) var totalReadings: Int = 0

    // Device-side state (bidirectional serial)
    public private(set) var deviceConfig: DeviceConfig?
    public private(set) var deviceHistoryInfo: DeviceHistoryInfo?
    public private(set) var deviceHistory: [HistorySlot] = []
    public private(set) var historyLoading = false
    /// When the on-device history was last successfully read, so the Device
    /// History pane can auto-refresh once the cube has likely logged a new slot
    /// instead of freezing on the snapshot taken when the pane first opened.
    public private(set) var deviceHistoryLoadedAt: Date?
    private var historyExpected = 0
    private var pendingHistory: [HistorySlot] = []

    /// Memoized day digest. `DailyReport.today` walks the whole day's slice, and
    /// the dashboard reads it during every body pass (chart hovers, drags, window
    /// resizes, not just new readings). The history's tail id and count uniquely
    /// identify its state, so cache on that and only rebuild when it changes.
    /// `@ObservationIgnored` keeps the cache out of the observation graph so
    /// filling it inside the getter never counts as a state mutation.
    @ObservationIgnored private var todayReportCache: (id: UUID?, count: Int, report: DailyReport?)?
    public var todayReport: DailyReport? {
        let id = history.last?.id
        let count = history.count
        if let c = todayReportCache, c.id == id, c.count == count { return c.report }
        let report = DailyReport.today(from: history)
        todayReportCache = (id, count, report)
        return report
    }

    /// Stable, append-only log of sustained air-quality band changes. Built once
    /// from loaded history, then appended to as live readings arrive. It is NOT
    /// recomputed from the rolling history each render, so timestamps never jitter
    /// and old readings sliding out of the large in-memory buffer can't resurface
    /// or reorder past events. The dashboard reads this directly.
    public private(set) var bandEvents: [BandEvent] = []
    /// The band the room is currently confirmed to be in, when it settled into
    /// that band, and (if it has since left it) when that departure began. A
    /// departure only becomes an event once it has held for `bandHold`, so a
    /// brief spike doesn't log a change.
    private var bandConfirmed: Severity?
    private var bandConfirmedSince: Date?
    private var bandDepartedSince: Date?
    /// How long the air must stay out of its settled band before the shift is
    /// logged. Tuned from real data: sensor flicker lives under ~10s, while a
    /// genuine event (e.g. breathing on the cube) holds well over a minute, so
    /// 30s cleanly separates the two - responsive to real changes, deaf to noise.
    private static let bandHold: TimeInterval = 30
    private static let maxBandEvents = 200

    /// The air-quality band the room is currently settled in, and when it entered
    /// it. The History feed shows this as a live "now" row so it always reflects
    /// the present state instead of sitting empty when the air has been steady.
    public var currentBand: Severity? { bandConfirmed }
    public var currentBandSince: Date? { bandConfirmedSince }

    public var autoReconnect = true
    /// Continuously connects to the AirCube whenever one is present and the user
    /// hasn't deliberately disconnected. Covers launch, plugging the cube in
    /// after launch, and reconnecting after an unexpected drop.
    private var deviceWatch: Task<Void, Never>?
    /// Set when the user explicitly disconnects, so the watch doesn't immediately
    /// reconnect them.
    private var suppressAutoConnect = false
    /// After a failed/timed-out open, the watch waits until this instant before
    /// trying again. Bounded backoff so a kernel-wedged port isn't hammered (each
    /// attempt can leak a blocked open thread) while still auto-recovering within
    /// a few seconds once the device is healthy again - regardless of whether the
    /// device node briefly disappeared during a re-plug.
    private var connectRetryAfter: ContinuousClock.Instant?

    private let historyPageSize = 24
    private var historyRetries = 0
    /// Retries accumulated across the whole load (not reset per accepted page) so
    /// a reliably-flaky device can't retry far past the intended ceiling.
    private var historyTotalAttempts = 0
    private var historyWatchdog: Task<Void, Never>?

    public let maxHistory: Int
    public let maxRawLines: Int

    private var serial: SerialPort?
    private var readTask: Task<Void, Never>?
    /// Bumped on every connect so a superseded read task's stream-end can't tear
    /// down the connection that replaced it.
    private var connectionGeneration = 0

    // Persistence
    private let maxPersist = 20_000
    private let saveEvery = 60
    private var lastSavedCount = 0
    private let persistURL: URL? = ReadingStore.makePersistURL()
    /// Long-term minute-aggregate archive (see HistoryArchive): history.json
    /// holds the recent full-detail window, the archive holds the years.
    public let archive = HistoryArchive()
    /// Until the async history load has merged, we must not persist - an early
    /// save would write an empty array over the real file (data loss at launch).
    private var didLoadPersisted = false
    /// Serial queue so concurrent saves can't reorder and let an older snapshot
    /// win the last write.
    private static let persistQueue = DispatchQueue(label: "CubeAura.persist", qos: .utility)

    // Recording sessions
    public enum RecordingState: Equatable, Sendable { case idle, scheduled, recording, paused }
    public private(set) var recordingState: RecordingState = .idle
    public var recordingName: String = ""
    public private(set) var recordingStartedAt: Date?
    public private(set) var recordingReadings: [Reading] = []
    public private(set) var scheduledStart: Date?
    public private(set) var scheduledStop: Date?
    public private(set) var savedSessions: [RecordingSession] = []
    private var scheduleTask: Task<Void, Never>?
    private let sessionsURL: URL? = ReadingStore.makeSessionsURL()
    /// Until saved sessions have loaded, a persist would clobber the file with an
    /// empty array (data loss). Mirrors `didLoadPersisted` for history.
    private var didLoadSessions = false
    /// Stable id for the in-flight recording so a crash-recovered snapshot can be
    /// de-duplicated against an already-saved session.
    private var recordingID: UUID?
    /// The active recording is snapshotted here so a crash/quit mid-capture
    /// doesn't lose hours of readings; deleted once the recording is saved or
    /// discarded, and recovered into a saved session on the next launch.
    private let inflightURL: URL? = ReadingStore.makeInflightURL()
    public var isRecording: Bool { recordingState == .recording || recordingState == .paused }

    public init(maxHistory: Int = 100_000, maxRawLines: Int = 1000) {
        self.maxHistory = maxHistory
        self.maxRawLines = maxRawLines
        self.availablePorts = SerialPort.availablePorts()
        loadPersisted()
        loadSessions()
        if ScreenshotMode.isOn {
            // Frozen for screenshots: no serial connection, no ingestion, no
            // pruning. latest/connection are set once loadPersisted finishes.
        } else {
            startDeviceWatch()
            // Enforce the retention setting once per launch (async, off-main).
            HistoryArchive.prune()
        }
    }

    private static func makePersistURL() -> URL? {
        let fm = FileManager.default
        guard let dir = try? fm.url(for: .applicationSupportDirectory, in: .userDomainMask,
                                    appropriateFor: nil, create: true) else { return nil }
        let appDir = dir.appendingPathComponent("Aura", isDirectory: true)
        try? fm.createDirectory(at: appDir, withIntermediateDirectories: true)
        return appDir.appendingPathComponent("history.json")
    }

    /// Decode persisted history off the main actor so launch never blocks on
    /// parsing up to 20k readings, then merge it in front of anything that
    /// already streamed in while the decode ran.
    private func loadPersisted() {
        guard let url = persistURL else { didLoadPersisted = true; return }
        Task { [weak self] in
            let saved: [Reading] = await Task.detached(priority: .utility) {
                guard let data = try? Data(contentsOf: url) else { return [] }
                if let decoded = try? JSONDecoder().decode([Reading].self, from: data) { return decoded }
                // Present but undecodable: quarantine so it isn't overwritten.
                ReadingStore.quarantine(url)
                return []
            }.value
            guard let self else { return }
            if !saved.isEmpty {
                self.history = saved + self.history
                if self.history.count > self.maxHistory {
                    self.history.removeFirst(self.history.count - self.maxHistory)
                }
            }
            // Build the band-event log from the merged history. Any live readings
            // that arrived during the decode were already fed through trackBand;
            // this reset + replay folds the loaded backlog in front of them so the
            // log is consistent regardless of load ordering.
            self.rebuildBandEvents()
            // Only now is it safe to persist. `totalReadings` stays a per-session
            // counter (it is NOT seeded with the loaded backlog), so views that
            // show it next to the session duration read correctly.
            self.didLoadPersisted = true
            if ScreenshotMode.isOn {
                // Present the loaded snapshot as a live, connected reading.
                self.latest = self.history.last
                self.connection = .connected
                self.totalReadings = self.history.count
            }
        }
    }

    /// Encode the recent history window and write it off the main thread, in
    /// order, once the initial load has completed.
    public func persistNow() {
        guard didLoadPersisted, let url = persistURL else { return }
        let snapshot = Array(history.suffix(maxPersist))
        lastSavedCount = totalReadings
        Self.persistQueue.async {
            guard let data = try? JSONEncoder().encode(snapshot) else { return }
            try? data.write(to: url, options: .atomic)
        }
    }

    /// Synchronous flush for the quit path ONLY. `willTerminate` fires right
    /// before `exit()` and AppKit does not drain our dispatch queue, so the async
    /// persist would race process death and lose the last unsaved readings/session
    /// it exists to protect. Runs behind `persistQueue.sync` so it also orders
    /// after any in-flight async write. Never call this on the hot path.
    public func flushOnQuit() {
        // Land the in-progress archive minute so a quit loses nothing.
        archive.flush()
        if didLoadPersisted, let url = persistURL {
            let snapshot = Array(history.suffix(maxPersist))
            lastSavedCount = totalReadings
            Self.persistQueue.sync {
                if let data = try? JSONEncoder().encode(snapshot) {
                    try? data.write(to: url, options: .atomic)
                }
            }
        }
        if didLoadSessions, let url = sessionsURL {
            let snapshot = savedSessions
            Self.persistQueue.sync {
                if let data = try? JSONEncoder().encode(snapshot) {
                    try? data.write(to: url, options: .atomic)
                }
            }
        }
        // Snapshot any in-flight recording so a quit mid-capture is recoverable.
        persistInflight()
    }

    /// A persisted file that exists but fails to decode is renamed aside (never
    /// deleted) so corrupt/incompatible data is preserved for recovery and can
    /// never be silently overwritten by the next atomic write.
    nonisolated private static func quarantine(_ url: URL) {
        let stamp = ISO8601DateFormatter().string(from: Date()).replacingOccurrences(of: ":", with: "-")
        let dest = url.deletingPathExtension()
            .appendingPathExtension("corrupt-\(stamp).json")
        try? FileManager.default.moveItem(at: url, to: dest)
    }

    /// Re-scan for available serial devices.
    public func refreshPorts() {
        availablePorts = SerialPort.availablePorts()
    }

    /// The AirCube among available ports. Only a real USB serial device counts -
    /// never fall back to an arbitrary port (e.g. a Bluetooth or debug console
    /// port), which would "connect" and then wait forever for readings that
    /// never come.
    public var suggestedPort: String? {
        availablePorts.first { $0.contains("usbmodem") || $0.contains("usbserial") }
    }

    public var isConnected: Bool {
        if case .connected = connection { return true }
        return false
    }

    public func connect(to path: String, baud: Int = 115200) {
        teardown()   // bumps connectionGeneration, invalidating any in-flight open
        suppressAutoConnect = false
        connection = .connecting
        portPath = path
        let generation = connectionGeneration

        // Open OFF the main thread, with a hard timeout. A flaky or
        // half-disconnected USB serial device can wedge open() in the kernel; on
        // the main actor that froze the whole UI, and even off-thread a wedged
        // open would strand us in ".connecting" forever (the watch skips while
        // connecting, so it never recovers). The timeout fails the attempt so the
        // watch retries once the device is healthy again.
        Task { @MainActor [weak self] in
            let outcome = await ReadingStore.openWithTimeout(path: path, baud: baud, seconds: 4)

            guard let self else { outcome.port?.close(); return }
            // A newer connect() or a disconnect superseded this attempt.
            guard generation == self.connectionGeneration else { outcome.port?.close(); return }

            guard let port = outcome.port else {
                // Back off so the watch won't hammer a wedged node (and leak a
                // blocked open() thread) every 2s; it retries after the cooldown.
                self.connectRetryAfter = ContinuousClock().now + .seconds(8)
                self.connection = .failed(outcome.error ?? "Could not open \(path)")
                return
            }
            self.connectRetryAfter = nil
            self.serial = port
            self.connection = .connected
            // Anchor the session start once so reconnects preserve it.
            if self.sessionStart == nil { self.sessionStart = Date() }
            self.readTask = Task { [weak self] in
                for await line in port.lines() { self?.ingest(line) }
                self?.handleStreamEnd(generation: generation)
            }
            self.requestConfig()
            self.requestHistoryInfo()
        }
    }

    /// One-shot resume guard so the open/timeout race resolves the continuation
    /// exactly once.
    private final class ResumeGate: @unchecked Sendable {
        private let lock = NSLock()
        private var done = false
        func claim() -> Bool { lock.lock(); defer { lock.unlock() }; if done { return false }; done = true; return true }
    }

    /// Open a serial port with a hard timeout. If the kernel wedges open() on a
    /// flaky device, the attempt is abandoned (the blocked task unwinds on its
    /// own once the device settles) and a timeout is reported, so the caller never
    /// waits forever.
    private nonisolated static func openWithTimeout(path: String, baud: Int,
                                                    seconds: Double) async -> (port: SerialPort?, error: String?) {
        let gate = ResumeGate()
        return await withCheckedContinuation { cont in
            Task.detached(priority: .userInitiated) {
                let port = SerialPort()
                let result: (SerialPort?, String?)
                do { try port.open(path: path, baud: baud); result = (port, nil) }
                catch { result = (nil, error.localizedDescription) }
                if gate.claim() { cont.resume(returning: result) } else { port.close() }
            }
            Task {
                try? await Task.sleep(for: .seconds(seconds))
                if gate.claim() { cont.resume(returning: (nil, "Timed out opening \(path)")) }
            }
        }
    }

    /// User-initiated disconnect: stays disconnected until they reconnect.
    public func disconnect() {
        suppressAutoConnect = true
        connectRetryAfter = nil
        teardown()
        // A new connection session should be able to alert from scratch.
        AlertManager.shared.reset()
        switch connection {
        case .connected, .connecting: connection = .disconnected
        default: break
        }
    }

    /// Tear down the serial connection without changing the auto-connect intent
    /// (used both by `connect` for its fresh start and by `disconnect`).
    private func teardown() {
        // Invalidate any in-flight (possibly still-opening) connection attempt so
        // its completion can't revive a connection the user just tore down.
        connectionGeneration += 1
        readTask?.cancel()
        readTask = nil
        serial?.close()
        serial = nil
        commandQueue.removeAll()
        historyLoading = false
        persistNow()
    }

    private func startDeviceWatch() {
        deviceWatch?.cancel()
        deviceWatch = Task { @MainActor [weak self] in
            while !Task.isCancelled {
                if let self, self.autoReconnect, !self.suppressAutoConnect {
                    // Only start a connect when idle: never while one is already
                    // connecting (its open runs off-thread) or connected, or we'd
                    // stack redundant open attempts every 2s.
                    switch self.connection {
                    case .disconnected, .failed:
                        self.refreshPorts()
                        let backingOff = self.connectRetryAfter.map { ContinuousClock().now < $0 } ?? false
                        if !backingOff, let port = self.suggestedPort {
                            self.connect(to: port)
                        }
                    case .connecting, .connected:
                        break
                    }
                }
                try? await Task.sleep(for: .seconds(2))
            }
        }
    }

    private func ingest(_ line: String) {
        rawLines.append(line)
        totalRawLines += 1
        if rawLines.count > maxRawLines + 256 {
            rawLines.removeFirst(rawLines.count - maxRawLines)
        }
        guard var reading = Reading.parse(line: line) else {
            handleControl(line)
            return
        }
        // Preserve ascending receivedAt across a backward host-clock jump; the
        // chart's binary search over history requires monotonic time.
        if let last = history.last, reading.receivedAt < last.receivedAt {
            reading.receivedAt = last.receivedAt
        }
        latest = reading
        totalReadings += 1
        history.append(reading)
        archive.record(reading)
        // Trim in chunks: removeFirst is O(n), so trimming every reading shifts the
        // whole array each time once full. A small slack amortizes it to ~O(1).
        if history.count > maxHistory + 1024 {
            history.removeFirst(history.count - maxHistory)
        }
        trackBand(reading)

        if recordingState == .recording {
            recordingReadings.append(reading)
            // Throttled snapshot so a crash mid-capture loses at most saveEvery
            // readings, not the whole (possibly hours-long) recording.
            if recordingReadings.count % saveEvery == 0 { persistInflight() }
        }

        if totalReadings - lastSavedCount >= saveEvery {
            persistNow()
        }
    }

    // MARK: - Air-quality band history

    /// Feed one reading through the band state machine, appending a `BandEvent`
    /// only when a departure from the confirmed band has held for `bandHold`.
    /// Runs once per reading and keeps its state between calls, so events are
    /// stable and appear in real time (not recomputed each render). Warm-up
    /// readings are skipped so boot noise can't fabricate a change. `from` is
    /// always the previous confirmed band and `to` the new one, so no event is
    /// ever "moderate -> moderate".
    private func trackBand(_ r: Reading) {
        guard !r.isWarmingUp else { return }
        let band = AirQuality.aqi(r.aqi)
        guard let confirmed = bandConfirmed else {
            bandConfirmed = band           // first real reading anchors the band
            bandConfirmedSince = r.receivedAt
            bandDepartedSince = nil
            return
        }
        if band == confirmed {
            bandDepartedSince = nil         // settled back into the band; no change
            return
        }
        // Out of the confirmed band. Time the departure from when it began; a
        // climbing spike (moderate -> sensitive -> unhealthy) settles on the band
        // it lands in because `band` is re-read each call.
        if bandDepartedSince == nil { bandDepartedSince = r.receivedAt }
        guard let since = bandDepartedSince,
              r.receivedAt.timeIntervalSince(since) >= Self.bandHold else { return }
        bandEvents.append(BandEvent(id: UUID(), date: since, from: confirmed, to: band))
        if bandEvents.count > Self.maxBandEvents {
            bandEvents.removeFirst(bandEvents.count - Self.maxBandEvents)
        }
        bandConfirmed = band
        bandConfirmedSince = since           // the new band began when it departed
        bandDepartedSince = nil
    }

    /// Rebuild the entire band-event log from the current history. Called once
    /// after the persisted backlog merges so the log reflects the loaded data,
    /// then never again - live readings only append via `trackBand`.
    private func rebuildBandEvents() {
        bandEvents.removeAll(keepingCapacity: true)
        bandConfirmed = nil
        bandConfirmedSince = nil
        bandDepartedSince = nil
        for r in history { trackBand(r) }
    }

    private func handleStreamEnd(generation: Int) {
        // A stale task (its connection was already replaced by a newer connect)
        // must not touch the live connection.
        guard generation == connectionGeneration else { return }
        if case .connected = connection {
            connection = .failed("Device disconnected")
            AlertManager.shared.notify(title: "AirCube disconnected",
                                       body: autoReconnect ? "Reconnecting automatically…" : "Connection lost.")
            // Fresh session on reconnect: let the first real crossing alert again.
            AlertManager.shared.reset()
            // The device watch picks the connection back up once the port returns
            // (suppressAutoConnect stays false because this wasn't a user disconnect).
        }
        // A drop mid-history-load would otherwise leak the watchdog and leave
        // historyLoading stuck, bricking the Device History pane.
        historyWatchdog?.cancel(); historyWatchdog = nil
        if historyLoading { historyLoading = false; pendingHistory = [] }
        serial = nil
    }

    // MARK: - Device commands & responses

    private var commandQueue: [String] = []
    private var commandPumpRunning = false

    /// Queue a command. The device only processes one buffered command per new
    /// serial read, so commands are paced out rather than sent in a burst.
    private func sendCommand(_ json: String) {
        commandQueue.append(json)
        pumpCommands()
    }

    private func pumpCommands() {
        guard !commandPumpRunning else { return }
        commandPumpRunning = true
        Task { @MainActor [weak self] in
            guard let self else { return }
            while !self.commandQueue.isEmpty {
                let cmd = self.commandQueue.removeFirst()
                self.serial?.write(cmd + "\n")
                try? await Task.sleep(for: .milliseconds(90))
            }
            self.commandPumpRunning = false
        }
    }

    public func requestConfig() { sendCommand("{\"cmd\":\"get_config\"}") }
    public func requestHistoryInfo() { sendCommand("{\"cmd\":\"get_history_info\"}") }

    /// Set the device's physical LED brightness (0…1).
    public func setLEDIntensity(_ value: Double) {
        let clamped = max(0, min(1, value))
        sendCommand("{\"cmd\":\"set_intensity\",\"value\":\(String(format: "%.2f", clamped))}")
        if var c = deviceConfig { c.intensity = clamped; deviceConfig = c }
    }

    /// Set the device's sensor readout period in milliseconds (100…10000).
    public func setReadoutPeriod(_ ms: Int) {
        let clamped = max(100, min(10000, ms))
        sendCommand("{\"cmd\":\"set_readout_period\",\"value\":\(clamped)}")
        if var c = deviceConfig { c.readoutPeriodMs = clamped; deviceConfig = c }
    }

    /// The loaded device history as it was at the moment of the last clear, so
    /// an accidental clear can be undone in the app. The cube's flash itself
    /// cannot be un-erased; this restores the app's copy of the data.
    public private(set) var lastClearedDeviceHistory: (slots: [HistorySlot], info: DeviceHistoryInfo?)?
    public var canUndoDeviceClear: Bool { !(lastClearedDeviceHistory?.slots.isEmpty ?? true) }

    public func clearDeviceHistory() {
        guard isConnected else {
            AlertManager.shared.notify(title: "Not connected",
                                       body: "Connect the AirCube to clear its stored history.")
            return
        }
        // Keep the loaded copy so the clear is undoable in the app.
        if !deviceHistory.isEmpty {
            lastClearedDeviceHistory = (deviceHistory, deviceHistoryInfo)
        }
        // Drop any queued history command so a late reply can't repopulate the
        // slot count right after the clear.
        commandQueue.removeAll { $0.contains("get_history") }
        sendCommand("{\"cmd\":\"clear_history\"}")
        // Stop any in-flight load so the watchdog can't repopulate what we cleared.
        historyWatchdog?.cancel(); historyWatchdog = nil
        historyLoading = false
        historyExpected = 0
        historyRetries = 0
        historyTotalAttempts = 0
        deviceHistory = []
        pendingHistory = []
        deviceHistoryInfo = nil
    }

    /// Bring back the app's copy of the device history dropped by the last
    /// clear. The flash stays erased on the cube; the restored data lives in
    /// the app (browsable and exportable) until a reload replaces it.
    public func restoreClearedDeviceHistory() {
        guard let snapshot = lastClearedDeviceHistory else { return }
        deviceHistory = snapshot.slots
        deviceHistoryInfo = snapshot.info
        lastClearedDeviceHistory = nil
    }

    /// Pull the device's on-flash 7-day aggregated history (min/avg/max slots).
    /// The currently-shown history is kept until the new load actually produces
    /// data, so a failed reload doesn't blank the chart.
    public func loadDeviceHistory() {
        guard isConnected, !historyLoading else { return }
        pendingHistory = []
        historyExpected = 0
        historyRetries = 0
        historyTotalAttempts = 0
        historyLoading = true
        requestHistoryInfo()   // info response triggers paging
    }

    private func handleControl(_ line: String) {
        // Scan every balanced top-level object (a naive first-{/last-} slice drops
        // valid control replies when sensor JSON is interleaved on the same line).
        let decoder = JSONDecoder()
        for span in Reading.topLevelBraceSpans(line) {
            guard let data = String(span).data(using: .utf8) else { continue }
            if let env = try? decoder.decode(ConfigEnvelope.self, from: data) {
                deviceConfig = DeviceConfig(intensity: env.config.intensity,
                                            readoutPeriodMs: env.config.readout_period)
                return
            }
            if let env = try? decoder.decode(HistoryInfoEnvelope.self, from: data) {
                let info = DeviceHistoryInfo(entries: env.history_info.entries,
                                             capacity: env.history_info.capacity,
                                             slotBytes: env.history_info.slot_bytes,
                                             windowSeconds: Double(env.history_info.window_us) / 1_000_000.0)
                deviceHistoryInfo = info
                if historyLoading { beginHistoryPaging(info) }
                return
            }
            if let env = try? decoder.decode(HistoryPageEnvelope.self, from: data) {
                appendHistoryPage(env)
                return
            }
        }
    }

    private func beginHistoryPaging(_ info: DeviceHistoryInfo) {
        historyExpected = info.entries
        pendingHistory = []
        if info.entries == 0 { historyLoading = false; return }
        requestHistoryPage(start: 0)
    }

    private func requestHistoryPage(start: Int) {
        let count = min(historyPageSize, max(0, historyExpected - start))
        guard count > 0 else { finishHistory(); return }
        sendCommand("{\"cmd\":\"get_history\",\"start\":\(start),\"count\":\(count)}")
        armHistoryWatchdog(forStart: start)
    }

    /// The device interleaves sensor JSON into big responses, which can corrupt a
    /// page. If a page doesn't arrive, retry it; give up gracefully after a few.
    private func armHistoryWatchdog(forStart start: Int) {
        historyWatchdog?.cancel()
        historyWatchdog = Task { @MainActor [weak self] in
            try? await Task.sleep(for: .seconds(2.5))
            guard let self, self.historyLoading, !Task.isCancelled else { return }
            if self.pendingHistory.count <= start {
                self.historyRetries += 1
                self.historyTotalAttempts += 1
                if self.historyRetries <= 5 && self.historyTotalAttempts <= 12 {
                    self.requestHistoryPage(start: start)
                } else {
                    self.finishHistory()
                }
            }
        }
    }

    private func appendHistoryPage(_ env: HistoryPageEnvelope) {
        guard historyLoading, env.start == pendingHistory.count else { return }
        historyRetries = 0
        for (i, slot) in env.history.enumerated() {
            pendingHistory.append(HistorySlot(
                position: env.start + i, seq: slot.seq,
                tempAvg: Double(slot.t_a) / 100, tempMin: Double(slot.t_n) / 100, tempMax: Double(slot.t_x) / 100,
                humAvg: Double(slot.h_a) / 100, humMin: Double(slot.h_n) / 100, humMax: Double(slot.h_x) / 100,
                aqiAvg: slot.q_a, aqiMin: slot.q_n, aqiMax: slot.q_x,
                eco2Avg: slot.c_a, eco2Min: slot.c_n, eco2Max: slot.c_x,
                etvocAvg: slot.v_a, etvocMin: slot.v_n, etvocMax: slot.v_x,
                date: Date()))
        }
        // Advance by slots actually received, not the device-echoed count, so a
        // truncated page (interleaved sensor JSON dropping a slot) can't overshoot
        // and stall every later page.
        let next = pendingHistory.count
        if env.history.isEmpty || next >= historyExpected {
            finishHistory()
        } else {
            requestHistoryPage(start: next)
        }
    }

    private func finishHistory() {
        historyWatchdog?.cancel()
        historyWatchdog = nil
        historyLoading = false
        // A failed / empty load keeps whatever was already on screen.
        guard !pendingHistory.isEmpty else { return }
        let window = deviceHistoryInfo?.windowSeconds ?? 300
        let n = pendingHistory.count
        let now = Date()
        deviceHistory = pendingHistory.enumerated().map { i, slot in
            var s = slot
            s.date = now.addingTimeInterval(-Double(n - 1 - i) * window)
            return s
        }
        deviceHistoryLoadedAt = now
    }

    // MARK: - Recording control

    /// Begin recording immediately (manual start).
    public func startRecording() {
        scheduleTask?.cancel(); scheduleTask = nil
        scheduledStart = nil; scheduledStop = nil
        recordingID = UUID()
        recordingStartedAt = Date()
        recordingReadings = []
        recordingState = .recording
        persistInflight()
    }

    public func pauseRecording() {
        if recordingState == .recording { recordingState = .paused; persistInflight() }
    }
    public func resumeRecording() {
        if recordingState == .paused { recordingState = .recording; persistInflight() }
    }

    /// Stop the active recording and save it as a named session.
    public func stopAndSaveRecording() {
        guard recordingState == .recording || recordingState == .paused else { return }
        let trimmed = recordingName.trimmingCharacters(in: .whitespacesAndNewlines)
        let session = RecordingSession(
            id: recordingID ?? UUID(),
            name: trimmed.isEmpty ? defaultSessionName() : trimmed,
            startedAt: recordingStartedAt ?? Date(),
            endedAt: Date(),
            readings: recordingReadings)
        savedSessions.insert(session, at: 0)
        persistSessions(surfaceErrors: true)
        clearInflight()
        resetRecording()
    }

    /// Discard the active or scheduled recording without saving.
    public func discardRecording() {
        scheduleTask?.cancel(); scheduleTask = nil
        clearInflight()
        resetRecording()
    }

    private func resetRecording() {
        recordingState = .idle
        recordingID = nil
        recordingStartedAt = nil
        recordingReadings = []
        scheduledStart = nil
        scheduledStop = nil
        recordingName = ""
    }

    // MARK: - In-flight recording recovery

    /// A crash-safe snapshot of the active recording.
    private struct InflightRecording: Codable {
        let id: UUID
        let name: String
        let startedAt: Date
        let readings: [Reading]
    }

    private static func makeInflightURL() -> URL? {
        makeSessionsURL()?.deletingLastPathComponent().appendingPathComponent("recording-inflight.json")
    }

    private func persistInflight() {
        guard let url = inflightURL, let id = recordingID, isRecording else { return }
        let snap = InflightRecording(id: id, name: recordingName,
                                     startedAt: recordingStartedAt ?? Date(),
                                     readings: recordingReadings)
        Self.persistQueue.async {
            if let data = try? JSONEncoder().encode(snap) {
                try? data.write(to: url, options: .atomic)
            }
        }
    }

    private func clearInflight() {
        guard let url = inflightURL else { return }
        Self.persistQueue.async { try? FileManager.default.removeItem(at: url) }
    }

    /// On launch, restore an interrupted recording as a saved session (deduped by
    /// id so an already-saved recording isn't duplicated). Called once sessions
    /// have loaded so the persist guard passes.
    private func recoverInflight() {
        guard let url = inflightURL else { return }
        Task { [weak self] in
            let snap: InflightRecording? = await Task.detached(priority: .utility) {
                guard let data = try? Data(contentsOf: url) else { return nil }
                return try? JSONDecoder().decode(InflightRecording.self, from: data)
            }.value
            guard let self else { return }
            if let snap, !snap.readings.isEmpty, !self.isRecording,
               !self.savedSessions.contains(where: { $0.id == snap.id }) {
                let name = snap.name.trimmingCharacters(in: .whitespacesAndNewlines)
                let recovered = RecordingSession(
                    id: snap.id,
                    name: (name.isEmpty ? "Recovered recording" : name + " (recovered)"),
                    startedAt: snap.startedAt,
                    endedAt: snap.readings.last?.receivedAt ?? snap.startedAt,
                    readings: snap.readings)
                self.savedSessions.insert(recovered, at: 0)
                self.persistSessions()
            }
            self.clearInflight()
        }
    }

    /// Arm a scheduled recording that auto-starts at `start` and auto-saves at `stop`.
    public func scheduleRecording(start: Date, stop: Date) {
        scheduleTask?.cancel()
        scheduledStart = start
        scheduledStop = stop
        recordingState = .scheduled
        scheduleTask = Task { @MainActor [weak self] in
            guard let self else { return }
            let untilStart = start.timeIntervalSinceNow
            if untilStart > 0 { try? await Task.sleep(for: .seconds(untilStart)) }
            guard !Task.isCancelled, self.recordingState == .scheduled else { return }
            // Don't start a recording that would capture nothing because the cube
            // isn't connected at the scheduled time.
            guard self.isConnected else {
                self.resetRecording()
                AlertManager.shared.notify(title: "Recording not started",
                                           body: "The AirCube wasn't connected at the scheduled start time.")
                return
            }
            self.recordingID = UUID()
            self.recordingStartedAt = Date()
            self.recordingReadings = []
            self.recordingState = .recording
            self.persistInflight()
            let untilStop = stop.timeIntervalSinceNow
            if untilStop > 0 { try? await Task.sleep(for: .seconds(untilStop)) }
            guard !Task.isCancelled,
                  self.recordingState == .recording || self.recordingState == .paused else { return }
            self.stopAndSaveRecording()
        }
    }

    public func deleteSession(_ id: RecordingSession.ID) {
        savedSessions.removeAll { $0.id == id }
        persistSessions()
    }

    public func renameSession(_ id: RecordingSession.ID, to newName: String) {
        let trimmed = newName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, let i = savedSessions.firstIndex(where: { $0.id == id }) else { return }
        savedSessions[i].name = trimmed
        persistSessions()
    }

    private func defaultSessionName() -> String {
        let f = DateFormatter()
        f.dateFormat = "MMM d 'at' HH.mm"
        return "Session " + f.string(from: recordingStartedAt ?? Date())
    }

    private static func makeSessionsURL() -> URL? {
        let fm = FileManager.default
        guard let dir = try? fm.url(for: .applicationSupportDirectory, in: .userDomainMask,
                                    appropriateFor: nil, create: true) else { return nil }
        let appDir = dir.appendingPathComponent("Aura", isDirectory: true)
        try? fm.createDirectory(at: appDir, withIntermediateDirectories: true)
        return appDir.appendingPathComponent("sessions.json")
    }

    /// Decode saved sessions off the main thread - each session embeds its full
    /// readings array, so a synchronous decode at launch could beachball.
    private func loadSessions() {
        guard let url = sessionsURL else { didLoadSessions = true; return }
        Task { [weak self] in
            let saved: [RecordingSession] = await Task.detached(priority: .utility) {
                guard let data = try? Data(contentsOf: url) else { return [] }
                if let decoded = try? JSONDecoder().decode([RecordingSession].self, from: data) { return decoded }
                ReadingStore.quarantine(url)
                return []
            }.value
            guard let self else { return }
            if !saved.isEmpty {
                // Keep any session recorded while the decode ran (unlikely at launch).
                let existing = Set(self.savedSessions.map(\.id))
                self.savedSessions = saved.filter { !existing.contains($0.id) } + self.savedSessions
            }
            // Flip the guard on BOTH the empty and non-empty branches, else first
            // launch would leave it false forever and silently drop every save.
            self.didLoadSessions = true
            self.recoverInflight()
        }
    }

    public func persistSessions(surfaceErrors: Bool = false) {
        // Never write before the load merged, or we'd clobber sessions.json with [].
        guard didLoadSessions, let url = sessionsURL else { return }
        let snapshot = savedSessions
        Self.persistQueue.async {
            do {
                let data = try JSONEncoder().encode(snapshot)
                try data.write(to: url, options: .atomic)
            } catch {
                if surfaceErrors {
                    Task { @MainActor in
                        Exporter.showFailure("recording",
                                             message: "Your recording couldn't be saved to disk. \(error.localizedDescription)")
                    }
                }
            }
        }
    }

    // MARK: - Statistics

    public func summary(_ keyPath: KeyPath<Reading, Double>) -> MetricSummary? {
        let values = history.map { $0[keyPath: keyPath] }
        return summarize(values, current: latest.map { $0[keyPath: keyPath] })
    }

    public func summary(_ keyPath: KeyPath<Reading, Int>) -> MetricSummary? {
        let values = history.map { Double($0[keyPath: keyPath]) }
        return summarize(values, current: latest.map { Double($0[keyPath: keyPath]) })
    }

    private func summarize(_ values: [Double], current: Double?) -> MetricSummary? {
        guard !values.isEmpty, let mn = values.min(), let mx = values.max() else { return nil }
        let avg = values.reduce(0, +) / Double(values.count)
        return MetricSummary(min: mn, max: mx, avg: avg, current: current ?? values.last ?? 0)
    }
}
