import SwiftUI
import Charts
import AppKit
import UniformTypeIdentifiers

/// Visualizes the AirCube's on-flash aggregated history (5-minute slots with
/// min/avg/max for each metric) pulled over the serial protocol. Interacts like
/// every other graph in the app: hover for values, drag to measure a span,
/// two-finger scroll to pan, and pinch to zoom.
public struct DeviceHistoryView: View {
    @Environment(ReadingStore.self) private var store
    @AppStorage("tempUnit") private var tempUnit: TemperatureUnit = .celsius
    @AppStorage("severityColoredCharts") private var severityColored = true
    @State private var metric: Metric = .aqi
    @State private var showClear = false
    @State private var scrub: Date?
    @State private var selection: ClosedRange<Date>?
    @State private var visibleDomain: ClosedRange<Date>?
    @State private var plotWidth: CGFloat = 1
    /// Selection popup drag offset, same interaction as the Data pane's panel.
    @State private var panelOffset: CGSize = .zero
    @GestureState private var panelDrag: CGSize = .zero
    @State private var pillOffset: CGSize = .zero
    @GestureState private var pillDrag: CGSize = .zero

    public init() {}

    private static let metrics: [Metric] = [.temperature, .humidity, .aqi, .eco2, .tvoc]

    public var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: Card.gap) {
                header
                if store.deviceHistory.isEmpty {
                    placeholder
                } else {
                    MetricChipRow(metrics: Self.metrics, selection: $metric)
                    chartCard
                    heatmapCard
                }
            }
            .padding(Card.paneInset)
        }
        .navigationTitle("Device History")
        .toolbar {
            ToolbarItem {
                Button { exportCSV() } label: { Label("Export…", systemImage: "square.and.arrow.up") }
                    .disabled(store.deviceHistory.isEmpty)
            }
        }
        // Keep the on-device history current while this pane is visible. The cube
        // records a new aggregated slot every window (default 5 min), so re-read
        // on that cadence instead of freezing on the first snapshot. The task is
        // cancelled when the pane isn't shown, so no paging runs in the background,
        // and it restarts on connect so plugging in loads promptly.
        .task(id: store.isConnected) {
            while !Task.isCancelled {
                let window = store.deviceHistoryInfo?.windowSeconds ?? 300
                let stale = store.deviceHistoryLoadedAt.map { Date().timeIntervalSince($0) >= window } ?? true
                if store.isConnected, !store.historyLoading, store.deviceHistory.isEmpty || stale {
                    store.loadDeviceHistory()
                }
                try? await Task.sleep(for: .seconds(max(60, window)))
            }
        }
        .confirmationDialog("Clear the device's stored history?",
                            isPresented: $showClear, titleVisibility: .visible) {
            Button("Clear History", role: .destructive) { store.clearDeviceHistory() }
            Button("Cancel", role: .cancel) {}
        }
    }

    private var header: some View {
        GlassCard {
            HStack(spacing: 14) {
                Image(systemName: "internaldrive.fill").font(.title).foregroundStyle(.secondary)
                VStack(alignment: .leading, spacing: 2) {
                    Text("On-Device History").font(.headline)
                    if let info = store.deviceHistoryInfo {
                        Text("\(info.entries) of \(info.capacity) slots · \(spanText(info)) · \(Int(info.windowSeconds / 60))-min windows")
                            .font(.caption).foregroundStyle(.secondary)
                    } else {
                        Text(Copy.deviceAggregateCaption)
                            .font(.caption).foregroundStyle(.secondary)
                    }
                    Text("Read from the flash of the cube plugged in right now. Everything this Mac has recorded lives in the Data tab.")
                        .font(.caption2).foregroundStyle(.tertiary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer()
                if store.canUndoDeviceClear {
                    Button { store.restoreClearedDeviceHistory() } label: {
                        Label("Undo Clear", systemImage: "arrow.uturn.backward")
                    }
                    .auraGlassButton()
                    .help("Bring the cleared history back into the app (the cube's flash stays erased)")
                }
                if store.historyLoading {
                    ProgressView().controlSize(.small)
                } else {
                    Button { store.loadDeviceHistory() } label: {
                        Label("Reload", systemImage: "arrow.clockwise")
                    }
                    .auraGlassButton()
                    .help("Reload from device")
                }
                Button(role: .destructive) { showClear = true } label: {
                    Label("Clear", systemImage: "trash")
                }
                .auraGlassButton()
                .help("Clear device history")
            }
        }
    }

    @ViewBuilder private var placeholder: some View {
        if store.historyLoading {
            VStack(spacing: 12) {
                ProgressView()
                Text("Loading history from device…").foregroundStyle(.secondary)
                Text("A full week of readings can take a few minutes.")
                    .font(.caption).foregroundStyle(.tertiary)
            }
            .frame(maxWidth: .infinity, minHeight: 360)
        } else if !store.isConnected {
            ContentUnavailableView("Not connected", systemImage: "cable.connector.slash",
                                   description: Text("Connect your AirCube to read its stored history."))
                .frame(minHeight: 360)
        } else {
            ContentUnavailableView("No history loaded", systemImage: "internaldrive",
                                   description: Text("Tap reload to fetch the device's stored history."))
                .frame(minHeight: 360)
        }
    }

    // MARK: - Time window (trackpad pan/zoom, same model as the Data pane)

    private var slotSpan: ClosedRange<Date> {
        guard let first = store.deviceHistory.first?.date,
              let last = store.deviceHistory.last?.date, first < last else {
            let now = Date()
            return now.addingTimeInterval(-3600)...now
        }
        return first...last
    }

    private var domain: ClosedRange<Date> {
        if let v = visibleDomain, v.lowerBound < v.upperBound {
            let lo = max(v.lowerBound, slotSpan.lowerBound)
            let hi = min(v.upperBound, slotSpan.upperBound)
            if lo < hi { return lo...hi }
        }
        return slotSpan
    }

    private func zoomTo(_ range: ClosedRange<Date>) {
        withAnimation(.smooth(duration: 0.25)) { visibleDomain = range }
    }

    private func handlePan(_ dx: CGFloat) {
        guard plotWidth > 0 else { return }
        // Fully zoomed out (nil = fit all): nothing to pan, and writing a concrete
        // range would freeze the window off "now" (matches AuraChart.handlePan).
        guard visibleDomain != nil else { return }
        let dom = domain
        let secPerPoint = dom.upperBound.timeIntervalSince(dom.lowerBound) / Double(plotWidth)
        let panned = ChartWindow.panned(dom, by: -Double(dx) * secPerPoint, within: slotSpan)
        visibleDomain = isFull(panned) ? nil : panned
    }

    private func handleZoom(_ mag: CGFloat, _ anchor: CGFloat) {
        let z = ChartWindow.zoomed(domain, factor: 1.0 / (1.0 + Double(mag)),
                                   anchorFraction: Double(anchor), within: slotSpan, minWidth: 600)
        visibleDomain = isFull(z) ? nil : z
    }

    private func stepZoom(_ factor: Double) {
        var z = ChartWindow.zoomed(domain, factor: factor, anchorFraction: 0.5,
                                   within: slotSpan, minWidth: 600)
        // Jump to the full span once mostly out (see AuraChart.stepZoom).
        if factor > 1 {
            let total = slotSpan.upperBound.timeIntervalSince(slotSpan.lowerBound)
            if z.upperBound.timeIntervalSince(z.lowerBound) > total * 0.7 { z = slotSpan }
        }
        withAnimation(.smooth(duration: 0.25)) { visibleDomain = isFull(z) ? nil : z }
    }

    private func isFull(_ r: ClosedRange<Date>) -> Bool {
        r.lowerBound <= slotSpan.lowerBound.addingTimeInterval(1)
            && r.upperBound >= slotSpan.upperBound.addingTimeInterval(-1)
    }

    private var windowLabel: String {
        Fmt.span(domain.upperBound.timeIntervalSince(domain.lowerBound))
    }

    private var visibleSlots: [HistorySlot] {
        let d = domain
        return store.deviceHistory.filter { d.contains($0.date) }
    }

    @ViewBuilder private var zoomControls: some View {
        let atFull = isFull(domain)
        HStack(spacing: 7) {
            Button { stepZoom(2.0) } label: { Image(systemName: "minus") }
                .help(atFull ? "Showing all data" : "Zoom out")
                .accessibilityLabel("Zoom out")
                .disabled(atFull)
                .opacity(atFull ? 0.35 : 1)
            Text(windowLabel).font(.caption2.monospacedDigit()).foregroundStyle(.secondary).frame(minWidth: 34)
            Button { stepZoom(0.625) } label: { Image(systemName: "plus") }.help("Zoom in")
                .accessibilityLabel("Zoom in")
            Divider().frame(height: 11)
            Button { withAnimation(.smooth(duration: 0.25)) { visibleDomain = nil } } label: {
                Image(systemName: "arrow.left.and.right")
            }.help("Fit all")
                .accessibilityLabel("Fit all")
        }
        .font(.caption2.weight(.medium))
        .buttonStyle(.plain)
        .foregroundStyle(.secondary)
        .padding(.horizontal, 9).padding(.vertical, 5)
        .auraGlassSurface(in: Capsule())
        .overlay(Capsule().strokeBorder(.white.opacity(0.08), lineWidth: 0.5))
        .contentShape(Capsule())
        .offset(x: pillOffset.width + pillDrag.width,
                y: pillOffset.height + pillDrag.height)
        .gesture(
            DragGesture(minimumDistance: 3)
                .updating($pillDrag) { v, state, _ in state = v.translation }
                .onEnded {
                    pillOffset.width += $0.translation.width
                    pillOffset.height += $0.translation.height
                }
        )
        .zIndex(10)
        .help("Drag to move")
        .padding(8)
    }

    // MARK: - Chart

    private var chartCard: some View {
        // Compute the visible slots ONCE and thread them through the chart, the
        // y-domain, the header stats, and the narrative, instead of each
        // re-filtering the full device history independently every render.
        let slots = visibleSlots
        let yDom = yDomain(for: slots)
        let bands = slots.compactMap { $0.band(for: metric) }
        let mn = bands.map { conv($0.min) }.min() ?? 0
        let mx = bands.map { conv($0.max) }.max() ?? 0
        let avg = bands.isEmpty ? 0 : bands.map { conv($0.avg) }.reduce(0, +) / Double(bands.count)
        return GlassCard {
            VStack(alignment: .leading, spacing: 10) {
                HStack(alignment: .firstTextBaseline) {
                    Label(metric.name, systemImage: metric.symbol).font(.headline)
                    Spacer()
                    Text("x̄ \(metric.format(avg))   min \(metric.format(mn))   max \(metric.format(mx))   n \(bands.count) \(metric.unit(tempUnit))")
                        .font(.caption.monospacedDigit()).foregroundStyle(.secondary)
                        .lineLimit(1)
                }

                chart(slots: slots, yDom: yDom)
                    .frame(height: 280)
                    .chartTrackpad(onPan: handlePan, onZoom: handleZoom)
                    .overlay(alignment: .bottomTrailing) { zoomControls }
                    .axisTitles(x: "Time", y: yLabel)

                if let narrative = GraphSummary.narrative(forSlots: slots, metric: metric, tempUnit: tempUnit) {
                    GraphSummaryView(narrative)
                }
            }
        }
    }

    /// Y span of the visible min/max bands, padded; anchors the color ramp.
    private func yDomain(for slots: [HistorySlot]) -> ClosedRange<Double> {
        let bands = slots.compactMap { $0.band(for: metric) }
        let lo = bands.map { conv($0.min) }.min() ?? 0
        let hi = bands.map { conv($0.max) }.max() ?? 1
        return SeverityRamp.paddedDomain(lo, hi, floor: metric.valueFloor)
    }

    private func chart(slots: [HistorySlot], yDom: ClosedRange<Double>) -> some View {
        // The band gradients depend only on yDom (not on the individual slot), so
        // build them once here rather than reallocating per-slot in the ForEach.
        let areaStyle: AnyShapeStyle = severityColored
            ? AnyShapeStyle(SeverityRamp.areaGradient(for: metric, in: yDom, tempUnit: tempUnit, opacity: 0.20))
            : AnyShapeStyle(metric.tint.opacity(0.16))
        let lineStyle: AnyShapeStyle = severityColored
            ? AnyShapeStyle(SeverityRamp.lineGradient(for: metric, in: yDom, tempUnit: tempUnit))
            : AnyShapeStyle(metric.tint)
        return Chart {
            ForEach(slots) { slot in
                if let b = slot.band(for: metric) {
                    AreaMark(x: .value("Time", slot.date),
                             yStart: .value("Min", conv(b.min)),
                             yEnd: .value("Max", conv(b.max)))
                        .foregroundStyle(areaStyle)
                        .interpolationMethod(.catmullRom)
                    LineMark(x: .value("Time", slot.date),
                             y: .value("Avg", conv(b.avg)))
                        .foregroundStyle(lineStyle)
                        .lineStyle(StrokeStyle(lineWidth: 2.5, lineCap: .round))
                        .interpolationMethod(.catmullRom)
                }
            }

            if let selection {
                RectangleMark(xStart: .value("From", selection.lowerBound),
                              xEnd: .value("To", selection.upperBound))
                    .foregroundStyle(.green.opacity(0.18))
            } else if let scrub, let slot = nearestSlot(scrub), let b = slot.band(for: metric) {
                let frac = (conv(b.avg) - yDom.lowerBound) / max(yDom.upperBound - yDom.lowerBound, 0.0001)
                RuleMark(x: .value("Time", slot.date)).foregroundStyle(.secondary.opacity(0.5))
                PointMark(x: .value("Time", slot.date), y: .value("Avg", conv(b.avg)))
                    .foregroundStyle(AirQuality.classify(metric, b.avg).color)
                    .annotation(position: frac > 0.62 ? .bottom : .top, spacing: 6,
                                overflowResolution: .init(x: .fit(to: .plot), y: .fit(to: .plot))) {
                        VStack(spacing: 1) {
                            Text("\(metric.format(conv(b.avg)))\(metric.unit(tempUnit))").font(.caption.weight(.semibold).monospacedDigit())
                            Text(AirQuality.classify(metric, b.avg).label)
                                .font(.caption2.weight(.semibold))
                                .foregroundStyle(AirQuality.classify(metric, b.avg).color)
                            Text("\(metric.format(conv(b.min)))-\(metric.format(conv(b.max)))").font(.caption2).foregroundStyle(.secondary)
                            Text(slot.date, format: .dateTime.month().day().hour().minute()).font(.caption2).foregroundStyle(.secondary)
                        }
                        .padding(.horizontal, 8).padding(.vertical, 5)
                        .auraGlassSurface(in: RoundedRectangle(cornerRadius: 8))
                    }
            }
        }
        .chartXScale(domain: domain)
        .chartYScale(domain: yDom)
        .chartPlotStyle { $0.clipped() }
        .chartOverlay { proxy in
            GeometryReader { geo in
                if let plotAnchor = proxy.plotFrame {
                    let plot = geo[plotAnchor]
                    Color.clear
                        .frame(width: plot.width, height: plot.height)
                        .contentShape(Rectangle())
                        .position(x: plot.midX, y: plot.midY)
                        .onContinuousHover { phase in
                            switch phase {
                            case .active(let p): scrub = proxy.value(atX: p.x, as: Date.self)
                            case .ended: scrub = nil
                            }
                        }
                        .gesture(
                            DragGesture(minimumDistance: 4)
                                .onChanged { v in
                                    guard let a = proxy.value(atX: v.startLocation.x, as: Date.self),
                                          let b = proxy.value(atX: v.location.x, as: Date.self) else { return }
                                    selection = min(a, b)...max(a, b)
                                }
                                .onEnded { _ in
                                    // Discard a stray drag that covered no slots.
                                    if let sel = selection,
                                       !store.deviceHistory.contains(where: { sel.contains($0.date) }) {
                                        selection = nil
                                    }
                                }
                        )
                        .onAppear { plotWidth = plot.width }
                        .onChange(of: plot.width) { _, w in plotWidth = w }
                }
            }
        }
        .overlay(alignment: .topLeading) { selectionPanel }
    }

    // MARK: - Weekly heatmap

    /// One row per day, one cell per hour, colored by that hour's band -
    /// recurring patterns (cooking, sleep, ventilation habits) pop instantly.
    private var heatmapCard: some View {
        GlassCard {
            VStack(alignment: .leading, spacing: 10) {
                HStack {
                    Label("Past Week - hourly averages", systemImage: "calendar").font(.headline)
                    Spacer()
                    Text(metric.unit(tempUnit)).font(.caption).foregroundStyle(.secondary)
                }
                WeekHeatmap(slots: store.deviceHistory, metric: metric, tempUnit: tempUnit) { hour in
                    withAnimation(.smooth) {
                        zoomTo(hour)
                        selection = nil
                    }
                }
            }
        }
    }

    // MARK: - Selection statistics

    @ViewBuilder
    private var selectionPanel: some View {
        // Render whenever there IS a selection so a highlight always has a
        // dismissible popup (an empty range used to show a band with no panel and
        // no way to clear it).
        if let sel = selection {
            let slots = store.deviceHistory.filter { sel.contains($0.date) }
            let bands = slots.compactMap { $0.band(for: metric) }
            let avgs = bands.map { conv($0.avg) }
            let mean = avgs.isEmpty ? 0 : avgs.reduce(0, +) / Double(avgs.count)
            let lo = bands.map { conv($0.min) }.min() ?? 0
            let hi = bands.map { conv($0.max) }.max() ?? 0
            // σ and rate over the slot AVERAGES: the flash stores aggregates,
            // not raw readings, so these describe the average trace.
            let std = avgs.count > 1
                ? (avgs.map { ($0 - mean) * ($0 - mean) }.reduce(0, +) / Double(avgs.count - 1)).squareRoot()
                : 0
            let spanMin = slots.count > 1
                ? slots.last!.date.timeIntervalSince(slots.first!.date) / 60 : 0
            let rate = spanMin > 0 ? ((avgs.last ?? 0) - (avgs.first ?? 0)) / spanMin : 0
            VStack(alignment: .leading, spacing: 4) {
                if !bands.isEmpty {
                    HStack(spacing: 9) {
                        StatChip(label: "n", value: "\(bands.count)")
                        StatChip(label: "min", value: metric.format(lo))
                        StatChip(label: "max", value: metric.format(hi))
                        StatChip(label: "x̄", value: metric.format(mean))
                        StatChip(label: "σ", value: metric.format(std))
                    }
                    HStack(spacing: 9) {
                        StatChip(label: "range", value: metric.format(hi - lo))
                        StatChip(label: "Δt", value: Fmt.span(sel.upperBound.timeIntervalSince(sel.lowerBound)))
                        StatChip(label: "rate", value: "\(metric.format(rate))/min")
                    }
                } else {
                    Text("No slots in range").foregroundStyle(.secondary)
                }
                HStack(spacing: 8) {
                    Spacer(minLength: 0)
                    if !bands.isEmpty {
                        Button {
                            withAnimation(.smooth) { zoomTo(sel); selection = nil; panelOffset = .zero }
                        } label: {
                            Label("Zoom", systemImage: "arrow.up.left.and.arrow.down.right")
                        }
                    }
                    Button { selection = nil; panelOffset = .zero } label: { Label("Clear", systemImage: "xmark") }
                }
                .auraGlassButton().controlSize(.small)
                .tint(.secondary).focusEffectDisabled()
            }
            .font(.caption.monospacedDigit())
            .fixedSize()
            .padding(.horizontal, 9).padding(.vertical, 7)
            .auraGlassSurface(in: RoundedRectangle(cornerRadius: 10))
            .padding(8)
            // Draggable, exactly like the Data pane's panel.
            .offset(x: panelOffset.width + panelDrag.width,
                    y: panelOffset.height + panelDrag.height)
            .gesture(
                DragGesture()
                    .updating($panelDrag) { v, state, _ in state = v.translation }
                    .onEnded {
                        panelOffset.width += $0.translation.width
                        panelOffset.height += $0.translation.height
                    }
            )
            .help("Drag to move")
        }
    }

    private var color: Color {
        store.latest.map { metric.severity($0).color } ?? .accentColor
    }

    private var yLabel: String { metric.axisLabel(tempUnit) }

    private func conv(_ celsius: Double) -> Double {
        metric == .temperature ? tempUnit.convert(celsius) : celsius
    }

    private func nearestSlot(_ date: Date) -> HistorySlot? {
        store.deviceHistory.min(by: { abs($0.date.timeIntervalSince(date)) < abs($1.date.timeIntervalSince(date)) })
    }

    private func spanText(_ info: DeviceHistoryInfo) -> String {
        let hours = Double(info.entries) * info.windowSeconds / 3600
        return hours >= 48 ? String(format: "%.1f days", hours / 24) : String(format: "%.0f h", hours)
    }

    private func exportCSV() {
        let panel = NSSavePanel()
        panel.nameFieldStringValue = "cubeaura-device-history.csv"
        panel.allowedContentTypes = [.commaSeparatedText]
        guard panel.runModal() == .OK, let url = panel.url else { return }
        let iso = ISO8601DateFormatter()
        // Temperatures honor the display unit so a Fahrenheit user doesn't get a
        // surprise Celsius dump; the header names the unit explicitly.
        let u = tempUnit.symbol
        func t(_ celsius: Double) -> String {
            String(format: "%.2f", tempUnit.convert(celsius))
        }
        var csv = "time,seq,temp_avg_\(u),temp_min_\(u),temp_max_\(u),hum_avg_pct,hum_min_pct,hum_max_pct,aqi_avg,aqi_min,aqi_max,eco2_avg_ppm,eco2_min_ppm,eco2_max_ppm,tvoc_avg_ppb,tvoc_min_ppb,tvoc_max_ppb\n"
        for s in store.deviceHistory {
            csv += "\(iso.string(from: s.date)),\(s.seq),\(t(s.tempAvg)),\(t(s.tempMin)),\(t(s.tempMax)),\(s.humAvg),\(s.humMin),\(s.humMax),\(s.aqiAvg),\(s.aqiMin),\(s.aqiMax),\(s.eco2Avg),\(s.eco2Min),\(s.eco2Max),\(s.etvocAvg),\(s.etvocMin),\(s.etvocMax)\n"
        }
        Exporter.writeString(csv, to: url, what: "CSV")
    }
}
