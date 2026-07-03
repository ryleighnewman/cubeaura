import SwiftUI
import AppKit
import UniformTypeIdentifiers

/// The live session log: every reading received this session, with a summary,
/// a sortable/selectable table, a per-row detail, and CSV export. Embedded as
/// the "Log" tab of the Console pane.
public struct SessionLogView: View {
    @Environment(ReadingStore.self) private var store
    @AppStorage("tempUnit") private var tempUnit: TemperatureUnit = .celsius
    @State private var selectedID: Reading.ID?
    @State private var sortOrder = [KeyPathComparator(\Reading.receivedAt, order: .reverse)]
    /// Optional leading control in the summary card (the Console pane docks its
    /// Console/Log switcher here so the toggle sits where it applies).
    private let leadingAccessory: AnyView?

    public init(leadingAccessory: AnyView? = nil) {
        self.leadingAccessory = leadingAccessory
    }

    public var body: some View {
        VStack(spacing: 14) {
            summary
            table
            if let selected = selectedReading { detail(selected) }
        }
    }

    private var selectedReading: Reading? {
        guard let id = selectedID else { return nil }
        return store.history.first { $0.id == id }
    }

    private var summary: some View {
        GlassCard {
            HStack(spacing: 20) {
                if let leadingAccessory {
                    leadingAccessory
                    Divider().frame(height: 38)
                }
                metric("\(store.totalReadings)", "readings")
                Divider().frame(height: 38)
                metric(sessionDuration, "session")
                Divider().frame(height: 38)
                Button {
                    auraJumpToData(around: store.latest?.receivedAt ?? Date())
                } label: {
                    VStack(alignment: .leading, spacing: 4) {
                        Text("Air quality trend").font(.caption).foregroundStyle(.secondary)
                        Sparkline(values: Metric.aqi.series(AuraChart.downsample(store.history, to: 160)),
                                  metric: .aqi)
                            .frame(width: 180, height: 30)
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help("Open in Data for the full analysis tools")
                Spacer()
                Button { exportCSV() } label: {
                    Label("Export CSV", systemImage: "square.and.arrow.up")
                }
                .auraGlassButton().controlSize(.small)
                .tint(.secondary)
                .disabled(store.history.isEmpty)
            }
        }
    }

    private func metric(_ value: String, _ label: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(value).font(.system(size: 24, weight: .bold)).monospacedDigit()
            Text(label).font(.caption).foregroundStyle(.secondary)
        }
    }

    /// Rows for the table. history is already in ascending receivedAt order, so
    /// the default (time) sort is a reverse/pass-through - not an O(n log n) sort
    /// re-run over up to 100k rows on every incoming reading.
    private var tableRows: [Reading] {
        if sortOrder.count == 1, let c = sortOrder.first,
           c.keyPath == (\Reading.receivedAt as PartialKeyPath<Reading>) {
            return c.order == .reverse ? store.history.reversed() : store.history
        }
        return store.history.sorted(using: sortOrder)
    }

    private var table: some View {
        GlassCard(padding: 0) {
        Table(tableRows, selection: $selectedID, sortOrder: $sortOrder) {
            TableColumn("") { r in
                Circle().fill(AirQuality.overall(r).color).frame(width: 10, height: 10)
            }
            .width(22)
            TableColumn("Time", value: \.receivedAt) { r in
                Text(r.receivedAt, format: .dateTime.hour().minute().second()).monospacedDigit()
            }
            TableColumn("Temp") { r in
                Text("\(Fmt.one(r.temperature(in: tempUnit)))\(tempUnit.symbol)").monospacedDigit()
            }
            TableColumn("Humidity") { r in
                Text("\(Fmt.one(r.humidity))%").monospacedDigit()
            }
            TableColumn("AQI", value: \.aqi) { r in
                Text("\(r.aqi)").monospacedDigit().foregroundStyle(AirQuality.aqi(r.aqi).color)
            }
            TableColumn("eCO₂", value: \.eco2) { r in
                Text("\(r.eco2)").monospacedDigit().foregroundStyle(AirQuality.eco2(r.eco2).color)
            }
            TableColumn("TVOC", value: \.etvoc) { r in
                Text("\(r.etvoc)").monospacedDigit().foregroundStyle(AirQuality.tvoc(r.etvoc).color)
            }
            TableColumn("UBA", value: \.aqiUBA) { r in
                Text("\(r.aqiUBA)").monospacedDigit()
            }
        }
        .contextMenu(forSelectionType: Reading.ID.self) { ids in
            if let id = ids.first, let r = store.history.first(where: { $0.id == id }) {
                Button { auraJumpToData(around: r.receivedAt) } label: {
                    Label("Show in Data", systemImage: "chart.xyaxis.line")
                }
                Button { copyRow(r) } label: {
                    Label("Copy Row", systemImage: "doc.on.doc")
                }
            }
        } primaryAction: { ids in
            // Double-click a row to open that moment in the Data pane.
            if let id = ids.first, let r = store.history.first(where: { $0.id == id }) {
                auraJumpToData(around: r.receivedAt)
            }
        }
        .scrollContentBackground(.hidden)
        .clipShape(RoundedRectangle(cornerRadius: 20, style: .continuous))
        .overlay {
            if store.history.isEmpty {
                ContentUnavailableView("No readings yet", systemImage: "list.bullet.rectangle",
                                       description: Text("Readings appear here as they stream in."))
            }
        }
        }
    }

    private func detail(_ r: Reading) -> some View {
        GlassCard {
            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    Label("Reading detail", systemImage: "doc.text.magnifyingglass").font(.headline)
                    Spacer()
                    Button {
                        auraJumpToData(around: r.receivedAt)
                    } label: {
                        Label("Show in Data", systemImage: "chart.xyaxis.line")
                    }
                    .auraGlassButton().controlSize(.small)
                    Text(r.receivedAt, format: .dateTime.hour().minute().second())
                        .foregroundStyle(.secondary).monospacedDigit()
                }
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 165), alignment: .leading)],
                          alignment: .leading, spacing: 6) {
                    item("AQI", "\(r.aqi)")
                    item("AQI-S", "\(r.aqiS)")
                    item("UBA", "\(r.aqiUBA)")
                    item("eCO₂", r.display(.eco2))
                    item("TVOC", r.display(.tvoc))
                    item("Temp", "\(Fmt.two(r.temperatureC)) °C / \(Fmt.one(r.temperatureF)) °F")
                    item("Humidity", "\(Fmt.two(r.humidity)) %")
                    item("ENS210", String(format: "0x%02X", r.ens210Status))
                    item("ENS16x", r.ens16xStatus)
                    item("Uptime", Fmt.uptime(r.deviceUptimeMs))
                }
            }
        }
        .frame(maxHeight: 170)
    }

    private func item(_ label: String, _ value: String) -> some View {
        HStack(spacing: 6) {
            Text(label).font(.caption).foregroundStyle(.secondary)
            Text(value).font(.caption.monospacedDigit())
        }
    }

    private var sessionDuration: String {
        guard let start = store.sessionStart else { return "-" }
        return Fmt.uptime(Int(Date().timeIntervalSince(start) * 1000))
    }

    /// Copy one reading to the clipboard as a CSV-style line.
    private func copyRow(_ r: Reading) {
        let iso = ISO8601DateFormatter()
        let line = "\(iso.string(from: r.receivedAt)), temp \(Fmt.two(r.temperatureC))C, humidity \(Fmt.two(r.humidity))%, AQI \(r.aqi), eCO2 \(r.display(.eco2)), TVOC \(r.display(.tvoc)), UBA \(r.aqiUBA)"
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(line, forType: .string)
    }

    private func exportCSV() {
        let panel = NSSavePanel()
        panel.nameFieldStringValue = "cubeaura-readings.csv"
        panel.allowedContentTypes = [.commaSeparatedText]
        guard panel.runModal() == .OK, let url = panel.url else { return }
        Exporter.writeString(store.history.csvDocument(includeDiagnostics: true), to: url, what: "CSV")
    }
}
