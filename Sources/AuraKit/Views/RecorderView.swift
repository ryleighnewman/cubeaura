import SwiftUI
import AppKit
import UniformTypeIdentifiers

/// Record a named, time-bounded air-quality session (e.g. a 3D print): start now
/// or on a schedule, pause and resume, then save it. Saved sessions persist, show
/// mini graphs, open into per-metric graphs on tap, and export to CSV.
public struct RecorderView: View {
    @Environment(ReadingStore.self) private var store
    @AppStorage("tempUnit") private var tempUnit: TemperatureUnit = .celsius
    @State private var useSchedule = false
    @State private var startDate = Date().addingTimeInterval(60)
    @State private var stopDate = Date().addingTimeInterval(3660)
    @State private var detailSession: RecordingSession?

    public init() {}

    private let miniMetrics: [Metric] = [.aqi, .temperature, .humidity, .eco2]

    public var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                recorderCard
                savedSection
            }
            .frame(maxWidth: 760)
            .frame(maxWidth: .infinity)
            .padding(16)
        }
        .navigationTitle("Recorder")
        .sheet(item: $detailSession) { SessionDetailView(session: $0) }
    }

    // MARK: - Recorder card

    @ViewBuilder
    private var recorderCard: some View {
        GlassCard {
            VStack(alignment: .leading, spacing: 14) {
                switch store.recordingState {
                case .idle:               idleControls
                case .scheduled:          scheduledControls
                case .recording, .paused: activeControls
                }
            }
        }
    }

    @ViewBuilder
    private var idleControls: some View {
        @Bindable var store = store
        Label("New Recording", systemImage: "record.circle").font(.headline)

        TextField("Session name (e.g. 3D print)", text: $store.recordingName)
            .textFieldStyle(.roundedBorder)

        Toggle("Schedule a start and stop time", isOn: $useSchedule)

        if useSchedule {
            DatePicker("Start", selection: $startDate)
            DatePicker("Stop", selection: $stopDate)
            if stopDate <= startDate {
                Label("The stop time needs to be after the start time.", systemImage: "exclamationmark.triangle")
                    .font(.caption).foregroundStyle(.orange)
            }
        }

        HStack {
            if !store.isConnected {
                Label("Connect your AirCube to record.", systemImage: "cable.connector.slash")
                    .font(.caption).foregroundStyle(.secondary)
            }
            Spacer()
            if useSchedule {
                Button { store.scheduleRecording(start: startDate, stop: stopDate) } label: {
                    Label("Schedule", systemImage: "clock")
                }
                .auraGlassButton(prominent: true)
                .disabled(stopDate <= startDate || !store.isConnected)
            } else {
                Button { store.startRecording() } label: {
                    Label("Record", systemImage: "record.circle.fill")
                }
                .auraGlassButton(prominent: true).tint(.red)
                .disabled(!store.isConnected)
            }
        }
    }

    @ViewBuilder
    private var scheduledControls: some View {
        Label("Scheduled", systemImage: "clock.badge.checkmark").font(.headline)
        Text(store.recordingName.isEmpty ? "Untitled session" : store.recordingName)
            .font(.title3.weight(.semibold))
        if let s = store.scheduledStart, let e = store.scheduledStop {
            VStack(alignment: .leading, spacing: 4) {
                LabeledContent("Starts", value: s.formatted(date: .abbreviated, time: .shortened))
                LabeledContent("Stops", value: e.formatted(date: .abbreviated, time: .shortened))
            }
            .font(.callout)
        }
        HStack {
            Spacer()
            Button(role: .destructive) { store.discardRecording() } label: {
                Label("Cancel Schedule", systemImage: "xmark")
            }
            .auraGlassButton()
        }
    }

    @ViewBuilder
    private var activeControls: some View {
        let paused = store.recordingState == .paused
        HStack(spacing: 8) {
            Image(systemName: paused ? "pause.circle.fill" : "record.circle.fill")
                .foregroundStyle(paused ? .yellow : .red)
            Text(paused ? "Paused" : "Recording").font(.headline)
            Spacer()
            Text(store.recordingName.isEmpty ? "Untitled" : store.recordingName)
                .foregroundStyle(.secondary).lineLimit(1)
        }

        // A disconnect mid-recording keeps the timer climbing but captures nothing;
        // say so plainly instead of looking like a healthy live capture.
        if store.recordingState == .recording, !store.isConnected {
            Label("AirCube disconnected. No data is captured until it reconnects.",
                  systemImage: "cable.connector.slash")
                .font(.caption).foregroundStyle(.orange)
                .fixedSize(horizontal: false, vertical: true)
        }

        if let started = store.recordingStartedAt {
            TimelineView(.periodic(from: .now, by: 1)) { _ in
                HStack(spacing: 0) {
                    StatPill("Δt", elapsed(started))
                    StatPill("n", "\(store.recordingReadings.count)")
                    StatPill("AQI", store.latest.map { "\($0.aqi)" } ?? "-")
                }
            }
        }

        // Live view of what's being captured, so a recording is never blind.
        if store.recordingReadings.count >= 2 {
            AuraChart(readings: store.recordingReadings, metric: .aqi, tempUnit: tempUnit,
                      height: 140)
        }

        HStack(spacing: 10) {
            if paused {
                Button { store.resumeRecording() } label: { Label("Resume", systemImage: "play.fill") }
                    .auraGlassButton()
            } else {
                Button { store.pauseRecording() } label: { Label("Pause", systemImage: "pause.fill") }
                    .auraGlassButton()
            }
            Button { store.stopAndSaveRecording() } label: { Label("Save", systemImage: "stop.fill") }
                .auraGlassButton(prominent: true)
                .disabled(store.recordingReadings.isEmpty)
            Spacer()
            Button(role: .destructive) { store.discardRecording() } label: { Label("Clear", systemImage: "trash") }
                .auraGlassButton()
        }
    }

    // MARK: - Saved sessions

    @ViewBuilder
    private var savedSection: some View {
        if store.savedSessions.isEmpty {
            ContentUnavailableView("No saved recordings", systemImage: "waveform",
                                   description: Text("Record a session and it shows up here."))
                .frame(maxWidth: .infinity, minHeight: 200)
        } else {
            Text("Saved Recordings")
                .font(.title3.weight(.medium))
                .frame(maxWidth: .infinity, alignment: .center)
            ForEach(store.savedSessions) { session in
                sessionRow(session)
            }
        }
    }

    private func sessionRow(_ s: RecordingSession) -> some View {
        let sampled = AuraChart.downsample(s.readings, to: 120)
        return GlassCard {
            HStack(alignment: .top, spacing: 12) {
                Button { detailSession = s } label: {
                    VStack(alignment: .leading, spacing: 10) {
                        HStack(spacing: 12) {
                            Circle().fill(s.count == 0 ? Color.secondary : s.worstSeverity.color).frame(width: 12, height: 12)
                            VStack(alignment: .leading, spacing: 3) {
                                Text(s.name).font(.headline)
                                Text(s.subtitle)
                                    .font(.caption).foregroundStyle(.secondary)
                            }
                            Spacer()
                            VStack(alignment: .trailing, spacing: 2) {
                                Text("avg AQI \(s.averageAQI)").font(.callout.monospacedDigit())
                                Text("peak \(s.peakAQI)").font(.caption).foregroundStyle(.secondary).monospacedDigit()
                            }
                        }
                        miniGraphs(s, sampled: sampled)
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help("Open the session's full graphs")

                Menu {
                    Button { exportSession(s) } label: { Label("Export CSV…", systemImage: "tablecells") }
                    Button { exportSessionXLSX(s) } label: { Label("Export Spreadsheet + Chart…", systemImage: "chart.bar.doc.horizontal") }
                    Button(role: .destructive) { store.deleteSession(s.id) } label: { Label("Delete", systemImage: "trash") }
                } label: {
                    Image(systemName: "ellipsis.circle").font(.title3).foregroundStyle(.secondary)
                }
                .menuStyle(.borderlessButton)
                .menuIndicator(.hidden)
                .fixedSize()
            }
        }
    }

    /// A row of tiny per-metric trend graphs for a saved session.
    private func miniGraphs(_ s: RecordingSession, sampled: [Reading]) -> some View {
        HStack(spacing: 14) {
            ForEach(miniMetrics) { m in
                VStack(alignment: .leading, spacing: 3) {
                    Text(m.name).font(.caption2).foregroundStyle(.secondary)
                    if sampled.count >= 2 {
                        Sparkline(values: m.series(sampled, tempUnit: tempUnit),
                                  metric: m, tempUnit: tempUnit)
                            .frame(height: 24)
                    } else {
                        Rectangle().fill(.secondary.opacity(0.12)).frame(height: 24)
                            .clipShape(RoundedRectangle(cornerRadius: 4))
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
    }

    // MARK: - Helpers

    private func elapsed(_ start: Date) -> String {
        let s = max(0, Int(Date().timeIntervalSince(start)))
        return String(format: "%02d:%02d:%02d", s / 3600, (s % 3600) / 60, s % 60)
    }

    /// Strip characters that are illegal in macOS filenames (notably "/" and ":").
    private func safeFileName(_ name: String) -> String {
        let illegal = CharacterSet(charactersIn: "/\\:?%*|\"<>")
        let cleaned = name.components(separatedBy: illegal).joined(separator: "-")
        let trimmed = cleaned.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? "session" : trimmed
    }

    private func exportSession(_ s: RecordingSession) {
        let panel = NSSavePanel()
        panel.nameFieldStringValue = "\(safeFileName(s.name)).csv"
        panel.allowedContentTypes = [.commaSeparatedText]
        guard panel.runModal() == .OK, let url = panel.url else { return }
        Exporter.writeString(s.readings.csvDocument(includeDiagnostics: false), to: url, what: "CSV")
    }

    /// Export the session as a spreadsheet (.xlsx) with every metric as a column
    /// and an embedded AQI chart.
    private func exportSessionXLSX(_ s: RecordingSession) {
        let panel = NSSavePanel()
        panel.nameFieldStringValue = "\(safeFileName(s.name)).xlsx"
        panel.allowedContentTypes = [UTType(filenameExtension: "xlsx") ?? .data]
        guard panel.runModal() == .OK, let url = panel.url else { return }
        let sampled = AuraChart.downsample(s.readings, to: 500)
        let f = DateFormatter(); f.dateFormat = "MM-dd HH:mm:ss"
        let cats = sampled.map { f.string(from: $0.receivedAt) }
        let columns = [
            XLSXExport.Column(header: "AQI", values: sampled.map { Double($0.aqi) }),
            XLSXExport.Column(header: "Temp (\(tempUnit.symbol))", values: sampled.map { $0.temperature(in: tempUnit) }),
            XLSXExport.Column(header: "Humidity (%)", values: sampled.map { $0.humidity }),
            XLSXExport.Column(header: "eCO2 (ppm)", values: sampled.map { Double($0.eco2) }),
            XLSXExport.Column(header: "TVOC (ppb)", values: sampled.map { Double($0.etvoc) })
        ]
        let data = XLSXExport.build(
            chartTitle: s.name,
            categoryAxis: "Time",
            valueAxis: "AQI",
            categories: cats,
            columns: columns,
            chartColumnIndex: 0)
        Exporter.write(data, to: url, what: "spreadsheet")
    }
}
