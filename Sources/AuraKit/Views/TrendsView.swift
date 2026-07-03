import SwiftUI
import AppKit
import UniformTypeIdentifiers

/// The Data view: tap a metric chip to switch, read the graph with axis labels
/// and a color key, choose a time window below the graph, and export the data as
/// a spreadsheet or the graph as an image.
public struct TrendsView: View {
    @Environment(ReadingStore.self) private var store
    @AppStorage("tempUnit") private var tempUnit: TemperatureUnit = .celsius
    @State private var selected: Metric = .aqi
    /// The visible window, driven by trackpad pan/zoom and the chart's own zoom
    /// control; nil means the full data span.
    @State private var visibleDomain: ClosedRange<Date>?
    @State private var goFrom = Date().addingTimeInterval(-3600)
    @State private var goTo = Date()
    @State private var selection: ClosedRange<Date>?
    @State private var smoothing = false
    @State private var fit = false
    @State private var secondary: Metric?
    @State private var yMode: YMode = .auto
    @State private var annotations: [ChartAnnotation] = []

    private enum YMode: Hashable { case auto, view, selection }

    public init() {}

    private var fullSpan: ClosedRange<Date> {
        guard let first = store.history.first?.receivedAt,
              let last = store.history.last?.receivedAt, first < last else {
            let now = Date()
            return now.addingTimeInterval(-3600)...now
        }
        return first...last
    }

    /// The visible window: the trackpad/zoom selection clamped to the data, or
    /// the whole span when nothing is zoomed.
    private var domain: ClosedRange<Date> {
        if let v = visibleDomain, v.lowerBound < v.upperBound {
            let lo = max(v.lowerBound, fullSpan.lowerBound)
            let hi = min(v.upperBound, fullSpan.upperBound)
            if lo < hi { return lo...hi }
        }
        return fullSpan
    }

    /// Frame a specific range (from "go to interval" or a deep link).
    private func zoomTo(_ range: ClosedRange<Date>) { visibleDomain = range }

    // MARK: - Analysis options

    private var yDomain: ClosedRange<Double>? {
        switch yMode {
        case .auto: return nil
        case .view: return valueRange(in: domain)
        case .selection: return selection.flatMap { valueRange(in: $0) }
        }
    }

    private func valueRange(in range: ClosedRange<Date>) -> ClosedRange<Double>? {
        let vals = AuraChart.window(store.history, in: range).map { selected.value($0, tempUnit: tempUnit) }
        guard let lo = vals.min(), let hi = vals.max(), hi > lo else { return nil }
        let pad = (hi - lo) * 0.1
        return (lo - pad)...(hi + pad)
    }

    private var analysisOptions: AnalysisOptions {
        var o = AnalysisOptions()
        o.smoothing = smoothing
        o.fit = fit
        o.secondaryMetric = (secondary == selected) ? nil : secondary
        o.yDomain = yDomain
        o.annotations = annotations
        return o
    }

    private func addMarker() {
        let range = selection ?? domain
        let mid = range.lowerBound.addingTimeInterval(range.upperBound.timeIntervalSince(range.lowerBound) / 2)
        let label = store.history.min(by: { abs($0.receivedAt.timeIntervalSince(mid)) < abs($1.receivedAt.timeIntervalSince(mid)) })
            .map { "\(selected.formatted($0, tempUnit: tempUnit))\(selected.unit(tempUnit))" } ?? "Marker"
        annotations.append(ChartAnnotation(date: mid, label: label))
    }

    private func readings(in range: ClosedRange<Date>) -> [Reading] {
        Array(AuraChart.window(store.history, in: range))
    }

    public var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                MetricChipRow(metrics: Metric.allCases, selection: $selected)
                chartCard
                heatmapCard
                Text("Everything this Mac has recorded, live and saved. The Device History tab shows what's stored on the connected cube's own flash.")
                    .font(.caption).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .padding(16)
        }
        .navigationTitle("Data")
        .onChange(of: selected) { _, new in
            // The compare picker filters out the primary metric, so if the new
            // primary was the compare metric, clear it to avoid a blank selection.
            if secondary == new { secondary = nil }
            // A drag-selection and any value markers belong to the old metric;
            // carrying them onto the new one shows stale labels/stats.
            selection = nil
            annotations.removeAll()
        }
        .onReceive(NotificationCenter.default.publisher(for: .auraShowInData)) { note in
            guard let date = note.object as? Date else { return }
            // Frame ten minutes around the requested moment and mark it.
            zoomTo(date.addingTimeInterval(-300)...date.addingTimeInterval(300))
            selection = date.addingTimeInterval(-30)...date.addingTimeInterval(30)
        }
    }

    /// Hourly averages of the selected metric over this Mac's recorded history,
    /// the same week-at-a-glance grid Device History has. Clicking a cell zooms
    /// the chart above to that hour.
    @ViewBuilder private var heatmapCard: some View {
        if store.history.count >= 2 {
            GlassCard {
                VStack(alignment: .leading, spacing: 10) {
                    HStack {
                        Label("Past Week - hourly averages", systemImage: "calendar").font(.headline)
                        Spacer()
                        Text(selected.unit(tempUnit)).font(.caption).foregroundStyle(.secondary)
                    }
                    WeekHeatmap(readings: store.history, metric: selected, tempUnit: tempUnit) { hour in
                        zoomTo(hour)
                    }
                    Text("Click an hour to zoom the graph to it.")
                        .font(.caption2).foregroundStyle(.tertiary)
                }
            }
        }
    }

    private var chartCard: some View {
        GlassCard {
            VStack(alignment: .leading, spacing: 14) {
                HStack(spacing: 6) {
                    Label(selected.name, systemImage: selected.symbol).font(.headline)
                    InfoButton(metric: selected, tempUnit: tempUnit)
                    Spacer()
                    if let r = store.latest {
                        Text("\(selected.formatted(r, tempUnit: tempUnit))\(selected.unit(tempUnit))")
                            .font(.title3.weight(.semibold).monospacedDigit())
                            .foregroundStyle(selected.severity(r).color)
                    }
                }

                if store.history.count >= 2 {
                    AuraChart(readings: store.history, metric: selected, tempUnit: tempUnit,
                              height: 280, analysis: true,
                              visibleDomain: $visibleDomain,
                              selection: $selection, options: analysisOptions)
                        .id(selected)

                    if let narrative = GraphSummary.narrative(for: selected, readings: store.history,
                                                              tempUnit: tempUnit, range: visibleDomain) {
                        GraphSummaryView(narrative)
                    }

                    ChartGestureHint()

                    // Jump to a specific date/time interval.
                    DisclosureGroup {
                        HStack(spacing: 8) {
                            DatePicker("", selection: $goFrom).labelsHidden()
                            Text("to").foregroundStyle(.secondary)
                            DatePicker("", selection: $goTo).labelsHidden()
                            Spacer()
                            Button("Show") { if goTo > goFrom { zoomTo(goFrom...goTo) } }
                                .auraGlassButton()
                                .disabled(goTo <= goFrom)
                        }
                        .padding(.top, 6)
                    } label: {
                        Label("Go to interval", systemImage: "calendar.badge.clock")
                            .font(.caption.weight(.medium))
                    }

                    analysisTools

                    colorKey
                    statRow

                    // Two separate export buttons, bottom-right of the graph.
                    let visible = rangeReadings
                    HStack(spacing: 8) {
                        Spacer()
                        Button { exportCSV(visible) } label: { Label("CSV", systemImage: "tablecells") }
                            .help("Export the visible data as a CSV spreadsheet")
                            .disabled(visible.isEmpty)
                        Button { exportXLSX(visible) } label: { Label("XLSX", systemImage: "chart.bar.doc.horizontal") }
                            .help("Export a spreadsheet with an embedded chart")
                            .disabled(visible.count < 2)
                        Button { exportPNG() } label: { Label("PNG", systemImage: "photo") }
                            .help("Export the graph as an image")
                    }
                    .controlSize(.small)
                    .auraGlassButton()
                } else {
                    CollectingDataPlaceholder(height: 280, description: "Trends appear as readings arrive.")
                }
            }
        }
    }

    private var analysisTools: some View {
        DisclosureGroup {
            VStack(alignment: .leading, spacing: 8) {
                Toggle("Smoothing (moving average)", isOn: $smoothing)
                Toggle("Linear fit on selection", isOn: $fit)
                HStack {
                    Text("Compare with").foregroundStyle(.secondary)
                    Picker("", selection: $secondary) {
                        Text("None").tag(Metric?.none)
                        ForEach(Metric.allCases.filter { $0 != selected }) { m in
                            Text(m.name).tag(Metric?.some(m))
                        }
                    }
                    .labelsHidden()
                    Spacer()
                }
                HStack {
                    Text("Y axis").foregroundStyle(.secondary)
                    Picker("", selection: $yMode) {
                        Text("Auto").tag(YMode.auto)
                        Text("Fit view").tag(YMode.view)
                        Text("Fit selection").tag(YMode.selection)
                    }
                    .pickerStyle(.segmented).labelsHidden().fixedSize()
                    Spacer()
                }
                HStack(spacing: 8) {
                    Button { addMarker() } label: { Label("Add marker", systemImage: "mappin.and.ellipse") }
                    if !annotations.isEmpty {
                        Button(role: .destructive) { annotations.removeAll() } label: { Label("Clear markers", systemImage: "trash") }
                    }
                    Spacer()
                    if let sel = selection {
                        Text("Selection:").foregroundStyle(.secondary)
                        Button { exportCSV(readings(in: sel)) } label: { Label("CSV", systemImage: "tablecells") }
                        Button { exportXLSX(readings(in: sel)) } label: { Label("XLSX", systemImage: "chart.bar.doc.horizontal") }
                    }
                }
                .auraGlassButton().controlSize(.small)
            }
            .font(.caption)
            .padding(.top, 6)
        } label: {
            Label("Analysis tools", systemImage: "slider.horizontal.3").font(.caption.weight(.medium))
        }
    }

    /// A key explaining what the line's color means (it tracks air-quality severity).
    private var colorKey: some View {
        AirQualityLegend(.row)
            .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var statRow: some View {
        // Exclude warm-up boot readings for gas metrics so the stats match the
        // narrative shown beside them (which already suppresses warm-up).
        let base = selected.fromGasSensor ? store.history.filter { !$0.isWarmingUp } : store.history
        let s = Metric.summaryStats(selected.series(base, tempUnit: tempUnit))
        return HStack(spacing: 0) {
            StatPill("min", selected.format(s.min))
            StatPill("x̄", selected.format(s.mean))
            StatPill("σ", selected.format(s.std))
            StatPill("max", selected.format(s.max))
            StatPill("n", "\(s.n)")
        }
    }

    // MARK: - Export

    /// Readings within the visible window - export exactly what's on screen, not
    /// the whole history (the old fallback silently dumped everything on a narrow
    /// zoom). Buttons are gated on this count at the call site.
    private var rangeReadings: [Reading] { readings(in: domain) }

    /// Export a metric's time series as a basic CSV spreadsheet.
    private func exportCSV(_ pts: [Reading]) {
        let panel = NSSavePanel()
        panel.nameFieldStringValue = "cubeaura-\(selected.rawValue).csv"
        panel.allowedContentTypes = [.commaSeparatedText]
        guard panel.runModal() == .OK, let url = panel.url else { return }
        let iso = ISO8601DateFormatter()
        var csv = "timestamp,\(selected.axisLabel(tempUnit))\n"
        for r in pts {
            csv += "\(iso.string(from: r.receivedAt)),\(selected.value(r, tempUnit: tempUnit))\n"
        }
        Exporter.writeString(csv, to: url, what: "CSV")
    }

    /// Export a spreadsheet (.xlsx) with the data and an embedded line chart.
    private func exportXLSX(_ pts: [Reading]) {
        let panel = NSSavePanel()
        panel.nameFieldStringValue = "cubeaura-\(selected.rawValue).xlsx"
        panel.allowedContentTypes = [UTType(filenameExtension: "xlsx") ?? .data]
        guard panel.runModal() == .OK, let url = panel.url else { return }
        let sampled = AuraChart.downsample(pts, to: 500)
        let f = DateFormatter(); f.dateFormat = "MM-dd HH:mm:ss"
        let cats = sampled.map { f.string(from: $0.receivedAt) }
        let vals = sampled.map { selected.value($0, tempUnit: tempUnit) }
        let unit = selected.unit(tempUnit)
        let data = XLSXExport.build(
            chartTitle: selected.name,
            categoryAxis: "Time",
            valueAxis: unit.isEmpty ? selected.name : "\(selected.name) (\(unit))",
            categories: cats,
            columns: [XLSXExport.Column(header: selected.name, values: vals)],
            chartColumnIndex: 0)
        Exporter.write(data, to: url, what: "spreadsheet")
    }

    /// Render the graph (with title, axes, and color key) to a PNG image.
    @MainActor private func exportPNG() {
        let snapshot = VStack(alignment: .leading, spacing: 12) {
            HStack {
                Label("CubeAura", systemImage: "wind").font(.headline)
                Spacer()
                Text("\(selected.name) trend").font(.headline).foregroundStyle(.secondary)
            }
            AuraChart(readings: store.history, metric: selected, tempUnit: tempUnit,
                      height: 460, domain: domain)
                .frame(width: 900)
            colorKey
        }
        .padding(24)
        .frame(width: 960)
        .background(Color(nsColor: .windowBackgroundColor))
        .environment(store)

        let renderer = ImageRenderer(content: snapshot)
        renderer.scale = 2
        guard let image = renderer.nsImage,
              let tiff = image.tiffRepresentation,
              let rep = NSBitmapImageRep(data: tiff),
              let png = rep.representation(using: .png, properties: [:]) else {
            Exporter.showFailure("image", message: "The chart image could not be rendered.")
            return
        }

        let panel = NSSavePanel()
        panel.nameFieldStringValue = "cubeaura-\(selected.rawValue).png"
        panel.allowedContentTypes = [.png]
        guard panel.runModal() == .OK, let url = panel.url else { return }
        Exporter.write(png, to: url, what: "image")
    }
}
