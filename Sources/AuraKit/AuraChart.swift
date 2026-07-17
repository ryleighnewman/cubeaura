import SwiftUI
import Charts

/// A labeled marker the user drops on the graph at a point in time.
public struct ChartAnnotation: Identifiable, Hashable, Codable, Sendable {
    public let id: UUID
    public var date: Date
    public var label: String
    public init(id: UUID = UUID(), date: Date, label: String) {
        self.id = id; self.date = date; self.label = label
    }
}

/// Display options for the analysis chart.
public struct AnalysisOptions: Sendable {
    public var smoothing = false
    public var fit = false
    public var secondaryMetric: Metric? = nil
    public var yDomain: ClosedRange<Double>? = nil
    public var annotations: [ChartAnnotation] = []
    public init() {}
}

/// The interactive line chart and data-analysis surface.
public struct AuraChart: View {
    private let readings: [Reading]
    private let metric: Metric
    private let tempUnit: TemperatureUnit
    private let height: CGFloat
    private let domain: ClosedRange<Date>?
    private let analysis: Bool
    private let externalSelection: Binding<ClosedRange<Date>?>?
    private let externalVisible: Binding<ClosedRange<Date>?>?
    private let opts: AnalysisOptions
    @State private var hoverDate: Date?
    /// Screen position (chart-space) of the hovered point, so the analysis chart
    /// can float its callout as a top-most overlay clamped inside the frame,
    /// instead of a chart annotation that neighbouring cards/overlays cover.
    @State private var hoverPoint: CGPoint?
    @State private var internalSelection: ClosedRange<Date>?
    @State private var internalVisible: ClosedRange<Date>?
    @State private var plotWidth: CGFloat = 1
    /// Where the user has dragged the stats popup (committed offset + live drag).
    @State private var panelOffset: CGSize = .zero
    @GestureState private var panelDrag: CGSize = .zero
    /// Zoom pill drag offset, so the controls can be pulled out of the way.
    @State private var pillOffset: CGSize = .zero
    @GestureState private var pillDrag: CGSize = .zero
    /// User preference: severity-colored graphs (default) or each metric's own
    /// flat color for people who find the ramps busy.
    @AppStorage("severityColoredCharts") private var severityColored = true

    public init(readings: [Reading], metric: Metric, tempUnit: TemperatureUnit = .celsius,
                height: CGFloat = 240, domain: ClosedRange<Date>? = nil,
                analysis: Bool = false,
                visibleDomain: Binding<ClosedRange<Date>?>? = nil,
                selection: Binding<ClosedRange<Date>?>? = nil, options: AnalysisOptions = .init()) {
        self.readings = readings
        self.metric = metric
        self.tempUnit = tempUnit
        self.height = height
        self.domain = domain
        self.analysis = analysis
        self.externalVisible = visibleDomain
        self.externalSelection = selection
        self.opts = options
    }

    private var selBinding: Binding<ClosedRange<Date>?> { externalSelection ?? $internalSelection }
    private var visBinding: Binding<ClosedRange<Date>?> { externalVisible ?? $internalVisible }

    /// The whole span of the data, the bounds the gesture window scrolls within.
    private var fullSpan: ClosedRange<Date> {
        if let f = readings.first?.receivedAt, let l = readings.last?.receivedAt, f < l { return f...l }
        let now = Date()
        return now.addingTimeInterval(-600)...now
    }

    private var effectiveDomain: ClosedRange<Date> {
        let full = fullSpan
        if analysis {
            if let v = visBinding.wrappedValue, v.lowerBound < v.upperBound {
                let lo = max(v.lowerBound, full.lowerBound)
                let hi = min(v.upperBound, full.upperBound)
                if lo < hi { return lo...hi }
            }
            // No pan/zoom override yet: honor a caller-supplied domain (the
            // dashboard's window pills) as the default frame, else the full span.
            if let domain, domain.lowerBound < domain.upperBound {
                let lo = max(domain.lowerBound, full.lowerBound)
                let hi = min(domain.upperBound, full.upperBound)
                if lo < hi { return lo...hi }
            }
            return full
        }
        if let domain, domain.lowerBound < domain.upperBound { return domain }
        return full
    }

    private var visibleSeconds: TimeInterval {
        effectiveDomain.upperBound.timeIntervalSince(effectiveDomain.lowerBound)
    }

    public var body: some View {
        let dom = effectiveDomain
        let windowed = Array(AuraChart.window(readings, in: dom))
        let source = windowed.count >= 2 ? windowed : readings
        // Time-bucketed (not index-based) so streaming keeps drawn points stable.
        let data = AuraChart.stableDownsample(source, to: 450) { metric.value($0, tempUnit: tempUnit) }
        // Scale the Y axis to the TRUE extremes of the visible window, not the
        // decimated `data` the line is drawn from. The downsampler keeps points
        // at evenly-spaced indices, so as readings stream in it keeps DIFFERENT
        // points each second - a peak flickering in and out of the sample would
        // make the sampled min/max (and thus the axis) jump up and down, which
        // read as the graph "shrinking and growing." Measuring the full window
        // keeps the scale steady until an extreme genuinely scrolls off-screen.
        let yDom = valueDomain(for: source)

        if analysis {
            chart(data: data, dom: dom, yDom: yDom)
                .chartOverlay { proxy in
                    GeometryReader { geo in analysisLayer(proxy: proxy, geo: geo, data: data) }
                }
                .chartTrackpad(onPan: handlePan, onZoom: handleZoom)
                .frame(height: height)
                .overlay(alignment: .topLeading) { analysisPanel }
                // Zoom pill top-right so it never covers the bottom-right "now"
                // edge (latest data + most-recent time label); the legend (shown
                // only with analysis tools on) goes bottom-left over oldest data.
                .overlay(alignment: .topTrailing) { zoomControls }
                .overlay(alignment: .bottomLeading) { legend(dataCount: data.count) }
                // Hover callout LAST, so it sits above every other layer, and
                // clamped inside the frame so it never spills behind a neighbour.
                .overlay { hoverCallout(data: data) }
                .axisTitles(x: xAxisTitle, y: yAxisLabel)
        } else {
            chart(data: data, dom: dom, yDom: yDom)
                .chartXSelection(value: $hoverDate)
                .frame(height: height)
                .axisTitles(x: xAxisTitle, y: yAxisLabel)
        }
    }

    /// The Y-axis domain for the visible window. Computed from the full set of
    /// windowed readings (not the drawn/downsampled subset) so streaming can't
    /// jitter the scale, then snapped to a nice grid by `stableDomain`.
    private func valueDomain(for source: [Reading]) -> ClosedRange<Double> {
        if let y = opts.yDomain { return y }
        // One pass for min/max instead of a temporary [Double] plus two scans.
        guard !source.isEmpty else { return SeverityRamp.stableDomain(0, 1, floor: metric.valueFloor) }
        var lo = Double.greatestFiniteMagnitude, hi = -Double.greatestFiniteMagnitude
        for r in source {
            let v = metric.value(r, tempUnit: tempUnit)
            if v < lo { lo = v }
            if v > hi { hi = v }
        }
        return SeverityRamp.stableDomain(lo, hi, floor: metric.valueFloor)
    }

    @ViewBuilder
    private func chart(data: [Reading], dom: ClosedRange<Date>, yDom: ClosedRange<Double>) -> some View {
        // Point-independent styles: build the severity gradients once instead of
        // rebuilding them for every point inside the ForEach below.
        let area = areaStyle(in: yDom)
        let line = lineStyle(in: yDom)

        Chart {
            ForEach(Array(data.enumerated()), id: \.offset) { _, r in
                AreaMark(x: .value("Time", r.receivedAt),
                         y: .value(metric.name, metric.value(r, tempUnit: tempUnit)))
                    .interpolationMethod(.monotone)
                    .foregroundStyle(area)
                LineMark(x: .value("Time", r.receivedAt),
                         y: .value(metric.name, metric.value(r, tempUnit: tempUnit)),
                         series: .value("Series", "Main"))
                    .interpolationMethod(.monotone)
                    .lineStyle(StrokeStyle(lineWidth: 3, lineCap: .round))
                    .foregroundStyle(line)
            }

            ForEach(metric.thresholds(tempUnit: tempUnit)) { th in
                RuleMark(y: .value("Threshold", th.value))
                    .lineStyle(StrokeStyle(lineWidth: 1, dash: [4, 4]))
                    .foregroundStyle(th.severity.color.opacity(0.4))
            }

            // Moving-average (smoothing) line.
            if opts.smoothing {
                ForEach(Array(movingAverage(data).enumerated()), id: \.offset) { _, p in
                    LineMark(x: .value("Time", p.0), y: .value("Smoothed", p.1),
                             series: .value("Series", "Smoothed"))
                        .interpolationMethod(.monotone)
                        .lineStyle(StrokeStyle(lineWidth: 2))
                        .foregroundStyle(.white.opacity(0.85))
                }
            }

            // Secondary metric, scaled onto the primary axis for shape comparison.
            if let sec = opts.secondaryMetric {
                let sVals = data.map { sec.value($0, tempUnit: tempUnit) }
                let sLo = sVals.min() ?? 0, sHi = sVals.max() ?? 1
                // The primary range is only needed here (to map the secondary
                // onto the primary axis), so it isn't computed in the common case.
                let pVals = data.map { metric.value($0, tempUnit: tempUnit) }
                let pLo = pVals.min() ?? 0, pHi = pVals.max() ?? 1
                ForEach(Array(data.enumerated()), id: \.offset) { _, r in
                    LineMark(x: .value("Time", r.receivedAt),
                             y: .value("Scaled", scale(sec.value(r, tempUnit: tempUnit), sLo, sHi, pLo, pHi)),
                             series: .value("Series", "Secondary"))
                        .interpolationMethod(.monotone)
                        .lineStyle(StrokeStyle(lineWidth: 2, dash: [5, 3]))
                        .foregroundStyle(.purple)
                }
            }

            // Linear fit over the selection.
            if opts.fit, let sel = selBinding.wrappedValue, let f = linearFit(in: sel) {
                LineMark(x: .value("Time", sel.lowerBound),
                         y: .value("Fit", f.slope * sel.lowerBound.timeIntervalSince(f.t0) + f.intercept),
                         series: .value("Series", "Fit"))
                LineMark(x: .value("Time", sel.upperBound),
                         y: .value("Fit", f.slope * sel.upperBound.timeIntervalSince(f.t0) + f.intercept),
                         series: .value("Series", "Fit"))
                    .lineStyle(StrokeStyle(lineWidth: 2, dash: [2, 3]))
                    .foregroundStyle(.orange)
            }

            // User annotations.
            ForEach(opts.annotations) { a in
                if let v = valueAt(a.date) {
                    PointMark(x: .value("Time", a.date), y: .value(metric.name, v))
                        .symbolSize(70).foregroundStyle(.pink)
                        .annotation(position: annotationSide(for: v, in: yDom), spacing: 4,
                                    overflowResolution: .init(x: .fit(to: .plot), y: .fit(to: .plot))) {
                            Text(a.label).font(.caption2.weight(.medium))
                                .padding(.horizontal, 5).padding(.vertical, 2)
                                .background(.pink.opacity(0.85), in: Capsule())
                                .foregroundStyle(.white)
                        }
                }
            }

            if let sel = selBinding.wrappedValue {
                RectangleMark(xStart: .value("From", sel.lowerBound), xEnd: .value("To", sel.upperBound))
                    .foregroundStyle(.green.opacity(0.18))
            } else if let hoverDate, let pt = AuraChart.nearest(hoverDate, in: data) {
                let hv = metric.value(pt, tempUnit: tempUnit)
                RuleMark(x: .value("Time", pt.receivedAt)).foregroundStyle(.secondary.opacity(0.5))
                PointMark(x: .value("Time", pt.receivedAt),
                          y: .value(metric.name, hv))
                    .foregroundStyle(metric.severity(pt).color).symbolSize(90)
                    // The analysis chart draws its callout as a top-most overlay
                    // (see hoverCallout) so nothing covers it; only the plain chart
                    // keeps the inline annotation.
                    .annotation(position: annotationSide(for: hv, in: yDom), spacing: 6,
                                overflowResolution: .init(x: .fit(to: .plot), y: .fit(to: .plot))) {
                        if !analysis { callout(pt) }
                    }
            }
        }
        .chartXScale(domain: dom)
        .chartYScale(domain: yDom)
        .chartPlotStyle { $0.clipped() }
        .chartXAxis {
            AxisMarks(values: .stride(by: xStride.component, count: xStride.count)) { _ in
                AxisGridLine(stroke: StrokeStyle(lineWidth: 1)).foregroundStyle(Color.gray.opacity(0.4))
                AxisTick()
                AxisValueLabel(format: xLabelStyle)
            }
        }
        .chartYAxis {
            AxisMarks { value in
                AxisGridLine(stroke: StrokeStyle(lineWidth: 1)).foregroundStyle(Color.gray.opacity(0.4))
                AxisTick()
                // Tick labels wear their band's color, so the axis itself shows
                // where the comfortable range sits.
                if severityColored, let v = value.as(Double.self) {
                    AxisValueLabel {
                        Text(metric.format(v))
                            .foregroundStyle(AirQuality.classify(metric, SeverityRamp.canonical(v, metric, tempUnit)).color)
                    }
                } else {
                    AxisValueLabel()
                }
            }
        }
    }

    // MARK: - Mark styles (severity ramp, or flat metric tint when disabled)

    private func lineStyle(in yDom: ClosedRange<Double>) -> AnyShapeStyle {
        severityColored
            ? AnyShapeStyle(SeverityRamp.lineGradient(for: metric, in: yDom, tempUnit: tempUnit))
            : AnyShapeStyle(metric.tint)
    }

    private func areaStyle(in yDom: ClosedRange<Double>) -> AnyShapeStyle {
        severityColored
            ? AnyShapeStyle(SeverityRamp.areaGradient(for: metric, in: yDom, tempUnit: tempUnit))
            : AnyShapeStyle(LinearGradient(colors: [metric.tint.opacity(0.22), .clear],
                                           startPoint: .top, endPoint: .bottom))
    }

    // MARK: - Legend

    @ViewBuilder private func legend(dataCount: Int) -> some View {
        // The smoothing line is only drawn with >2 visible points, so gate its
        // chip the same way (otherwise the swatch appears with no line).
        let showSmoothed = opts.smoothing && dataCount > 2
        if showSmoothed || opts.secondaryMetric != nil || opts.fit {
            VStack(alignment: .leading, spacing: 3) {
                legendChip(metric.name, metric.tint)
                if showSmoothed { legendChip("Smoothed", .white) }
                if let sec = opts.secondaryMetric { legendChip("\(sec.name) (scaled)", .purple) }
                if opts.fit { legendChip("Linear fit", .orange) }
            }
            .padding(Space.s)
            .auraGlassSurface(in: RoundedRectangle(cornerRadius: 8))
            .padding(Space.s)
        }
    }

    private func legendChip(_ text: String, _ color: Color) -> some View {
        HStack(spacing: 5) {
            Capsule().fill(color).frame(width: 14, height: 3)
            Text(text).font(.caption2).foregroundStyle(.secondary)
        }
    }

    // MARK: - Analysis overlay (selection + handles + hover)

    @ViewBuilder
    private func analysisLayer(proxy: ChartProxy, geo: GeometryProxy, data: [Reading]) -> some View {
        if let plotAnchor = proxy.plotFrame {
            let plot = geo[plotAnchor]
            ZStack(alignment: .topLeading) {
                Color.clear
                    .frame(width: plot.width, height: plot.height)
                    .contentShape(Rectangle())
                    .position(x: plot.midX, y: plot.midY)
                    .onContinuousHover { phase in
                        switch phase {
                        case .active(let p):
                            hoverDate = proxy.value(atX: p.x, as: Date.self)
                            if let hd = hoverDate, let pt = AuraChart.nearest(hd, in: data),
                               let px = proxy.position(forX: pt.receivedAt),
                               let py = proxy.position(forY: metric.value(pt, tempUnit: tempUnit)) {
                                hoverPoint = CGPoint(x: plot.minX + px, y: plot.minY + py)
                            }
                        case .ended:
                            hoverDate = nil; hoverPoint = nil
                        }
                    }
                    .gesture(
                        DragGesture(minimumDistance: 4)
                            .onChanged { v in
                                guard let a = proxy.value(atX: v.startLocation.x, as: Date.self),
                                      let b = proxy.value(atX: v.location.x, as: Date.self) else { return }
                                selBinding.wrappedValue = min(a, b)...max(a, b)
                            }
                            .onEnded { _ in
                                // Discard a stray drag that enclosed no readings so it
                                // can't leave a stuck band that blocks hover.
                                if let sel = selBinding.wrappedValue,
                                   AuraChart.window(readings, in: sel).isEmpty {
                                    selBinding.wrappedValue = nil
                                }
                            }
                    )

                if let sel = selBinding.wrappedValue {
                    let x0 = plot.minX + (proxy.position(forX: sel.lowerBound) ?? 0)
                    let x1 = plot.minX + (proxy.position(forX: sel.upperBound) ?? 0)
                    handle(geoX: x0, plot: plot, proxy: proxy, isLower: true)
                    handle(geoX: x1, plot: plot, proxy: proxy, isLower: false)
                }
            }
            .onAppear { plotWidth = plot.width }
            .onChange(of: plot.width) { _, w in plotWidth = w }
        }
    }

    // MARK: - Trackpad pan / zoom + compact controls

    /// Two-finger horizontal scroll shifts the visible time window.
    private func handlePan(_ dx: CGFloat) {
        guard plotWidth > 0 else { return }
        // Fully zoomed out (nil window = follow live): there's nothing to pan, and
        // writing a concrete range here would freeze the chart off "now".
        guard visBinding.wrappedValue != nil else { return }
        let dom = effectiveDomain
        let secPerPoint = dom.upperBound.timeIntervalSince(dom.lowerBound) / Double(plotWidth)
        let panned = ChartWindow.panned(dom, by: -Double(dx) * secPerPoint, within: fullSpan)
        visBinding.wrappedValue = isApproximatelyFull(panned) ? nil : panned
    }

    /// Pinch zooms the window, anchored where the fingers are.
    private func handleZoom(_ magnification: CGFloat, _ anchor: CGFloat) {
        let z = ChartWindow.zoomed(effectiveDomain, factor: 1.0 / (1.0 + Double(magnification)),
                                   anchorFraction: Double(anchor), within: fullSpan)
        visBinding.wrappedValue = collapsesToNil(z) ? nil : z
    }

    /// Whether a zoom result should clear the override entirely. Only when the
    /// chart has no caller-supplied default window: with one (the dashboard's
    /// 30m/1h/3h pills), nil means "back to the pill window", so collapsing on
    /// a full-span zoom-out would snap the view back IN - the opposite of what
    /// the user asked for. There, keep the explicit full range instead.
    private func collapsesToNil(_ z: ClosedRange<Date>) -> Bool {
        domain == nil && isApproximatelyFull(z)
    }

    /// A window covering essentially all the data reads as "no window" so the
    /// axis title and zoom label revert cleanly to the full span.
    private func isApproximatelyFull(_ r: ClosedRange<Date>) -> Bool {
        let full = fullSpan
        return r.lowerBound <= full.lowerBound.addingTimeInterval(1)
            && r.upperBound >= full.upperBound.addingTimeInterval(-1)
    }

    private func stepZoom(_ factor: Double) {
        var z = ChartWindow.zoomed(effectiveDomain, factor: factor, anchorFraction: 0.5, within: fullSpan)
        // Zooming out: once the next step covers most of the data, jump straight
        // to the full span. Without this the last several clicks each grow the
        // window by slivers, which reads as the button not working.
        if factor > 1 {
            let total = fullSpan.upperBound.timeIntervalSince(fullSpan.lowerBound)
            if z.upperBound.timeIntervalSince(z.lowerBound) > total * 0.7 { z = fullSpan }
        }
        withAnimation(.smooth(duration: 0.25)) {
            visBinding.wrappedValue = collapsesToNil(z) ? nil : z
        }
    }

    /// Compact in-graph zoom control: scroll or pinch the graph directly, or use
    /// these. Replaces the old full-width zoom and pan sliders.
    @ViewBuilder private var zoomControls: some View {
        let atFull = isApproximatelyFull(effectiveDomain)
        HStack(spacing: 7) {
            Button { stepZoom(2.0) } label: {
                Image(systemName: "minus").frame(width: 18, height: 16).contentShape(Rectangle())
            }
                .help(atFull ? "Showing all data" : "Zoom out")
                .accessibilityLabel("Zoom out")
                // At the full span there is nothing left to zoom out to; dim the
                // button so it can't read as broken.
                .disabled(atFull)
                .opacity(atFull ? 0.35 : 1)
            Text(windowLabel)
                .font(.caption2.monospacedDigit()).foregroundStyle(.secondary)
                .frame(minWidth: 34)
            Button { stepZoom(0.625) } label: {
                Image(systemName: "plus").frame(width: 18, height: 16).contentShape(Rectangle())
            }
                .help("Zoom in")
                .accessibilityLabel("Zoom in")
            Divider().frame(height: 11)
            Button { withAnimation(.smooth(duration: 0.25)) { visBinding.wrappedValue = nil } } label: {
                Image(systemName: "arrow.left.and.right")
            }
            .help(domain == nil ? "Fit all" : "Reset zoom")
            .accessibilityLabel(domain == nil ? "Fit all" : "Reset zoom")
        }
        .font(.caption2.weight(.medium))
        .buttonStyle(.plain)
        .foregroundStyle(.secondary)
        .padding(.horizontal, 9).padding(.vertical, 5)
        .auraGlassSurface(in: Capsule())
        .overlay(Capsule().strokeBorder(.white.opacity(0.08), lineWidth: 0.5))
        .contentShape(Capsule())
        // Draggable, like the stats popup: grab the pill and move it.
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
        // Extra inset so the pill isn't jammed into the chart's top-right corner.
        .padding(.top, 12).padding(.trailing, 12)
    }

    private var windowLabel: String {
        Fmt.span(effectiveDomain.upperBound.timeIntervalSince(effectiveDomain.lowerBound))
    }

    private func handle(geoX: CGFloat, plot: CGRect, proxy: ChartProxy, isLower: Bool) -> some View {
        ZStack {
            Rectangle().fill(.green).frame(width: 2, height: plot.height)
            Circle().fill(.green)
                .overlay(Circle().stroke(.white.opacity(0.9), lineWidth: 1.5))
                .frame(width: 14, height: 14)
                .offset(y: -plot.height / 2 + 1)
        }
        .frame(width: 28, height: plot.height + 16)
        .contentShape(Rectangle())
        .position(x: geoX, y: plot.minY + plot.height / 2)
        .gesture(
            DragGesture(minimumDistance: 0)
                .onChanged { v in
                    guard let sel = selBinding.wrappedValue,
                          let d = proxy.value(atX: geoX - plot.minX + v.translation.width, as: Date.self)
                    else { return }
                    if isLower {
                        selBinding.wrappedValue = min(d, sel.upperBound)...max(d, sel.upperBound)
                    } else {
                        selBinding.wrappedValue = min(sel.lowerBound, d)...max(sel.lowerBound, d)
                    }
                }
        )
    }

    // MARK: - Statistics panel

    @ViewBuilder
    private var analysisPanel: some View {
        // Render whenever there IS a selection - even one that encloses no
        // readings - so a highlight always has a matching, dismissible popup
        // (previously an empty range showed a green band with no panel and no way
        // to clear it, and it silently blocked the hover callout).
        if let sel = selBinding.wrappedValue {
            let s = stats(in: sel)
            VStack(alignment: .leading, spacing: 4) {
                if let s {
                    HStack(spacing: 9) {
                        StatChip(label: "n", value: "\(s.count)")
                        StatChip(label: "min", value: metric.format(s.min)); StatChip(label: "max", value: metric.format(s.max))
                        StatChip(label: "x̄", value: metric.format(s.mean)); StatChip(label: "σ", value: metric.format(s.std))
                    }
                    HStack(spacing: 9) {
                        StatChip(label: "range", value: metric.format(s.max - s.min))
                        StatChip(label: "Δt", value: Fmt.span(s.duration))
                        StatChip(label: "rate", value: "\(metric.format(s.ratePerMin))/min")
                        if opts.fit, let f = linearFit(in: sel) {
                            StatChip(label: "slope", value: "\(metric.format(f.slope * 60))/min")
                            StatChip(label: "R²", value: String(format: "%.3f", f.r2))
                        }
                    }
                } else {
                    Text("No readings in range").foregroundStyle(.secondary)
                }
                HStack(spacing: 8) {
                    Spacer(minLength: 0)
                    if s != nil {
                        Button {
                            withAnimation(.smooth(duration: 0.25)) {
                                visBinding.wrappedValue = sel
                                selBinding.wrappedValue = nil
                                panelOffset = .zero
                            }
                        } label: { Label("Zoom", systemImage: "arrow.up.left.and.arrow.down.right") }
                    }
                    Button { selBinding.wrappedValue = nil; panelOffset = .zero } label: { Label("Clear", systemImage: "xmark") }
                }
                .auraGlassButton().controlSize(.small)
                .tint(.secondary).focusEffectDisabled()
            }
            .font(.caption.monospacedDigit())
            .fixedSize()
            .padding(.horizontal, 9).padding(.vertical, 7)
            .auraGlassSurface(in: RoundedRectangle(cornerRadius: 10))
            .padding(Space.s)
            // Draggable: grab anywhere on the popup and pull it out of the way.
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

    // MARK: - Math

    private struct Stats { let count: Int; let min, max, mean, std, ratePerMin, duration: Double }

    private func stats(in range: ClosedRange<Date>) -> Stats? {
        let pts = AuraChart.window(readings, in: range)
        guard pts.count >= 1 else { return nil }
        let vals = pts.map { metric.value($0, tempUnit: tempUnit) }
        let n = Double(vals.count)
        let mean = vals.reduce(0, +) / n
        let variance = vals.reduce(0) { $0 + ($1 - mean) * ($1 - mean) } / n
        let duration = range.upperBound.timeIntervalSince(range.lowerBound)
        // Rate over the DATA span (first..last reading), not the selection span,
        // so dragging past the edges of the data doesn't understate the rate.
        let dataSpan = pts.count >= 2
            ? pts.last!.receivedAt.timeIntervalSince(pts.first!.receivedAt) : 0
        let rate = dataSpan > 0 ? (vals.last! - vals.first!) / (dataSpan / 60) : 0
        return Stats(count: vals.count, min: vals.min() ?? 0, max: vals.max() ?? 0,
                     mean: mean, std: variance.squareRoot(), ratePerMin: rate, duration: duration)
    }

    private func linearFit(in range: ClosedRange<Date>) -> (slope: Double, intercept: Double, r2: Double, t0: Date)? {
        let pts = AuraChart.window(readings, in: range)
        guard pts.count >= 2, let t0 = pts.first?.receivedAt else { return nil }
        let xs = pts.map { $0.receivedAt.timeIntervalSince(t0) }
        let ys = pts.map { metric.value($0, tempUnit: tempUnit) }
        let n = Double(xs.count)
        let sx = xs.reduce(0, +), sy = ys.reduce(0, +)
        let sxx = zip(xs, xs).reduce(0) { $0 + $1.0 * $1.1 }
        let sxy = zip(xs, ys).reduce(0) { $0 + $1.0 * $1.1 }
        let denom = n * sxx - sx * sx
        guard abs(denom) > 1e-9 else { return nil }
        let slope = (n * sxy - sx * sy) / denom
        let intercept = (sy - slope * sx) / n
        let meanY = sy / n
        let ssTot = ys.reduce(0) { $0 + ($1 - meanY) * ($1 - meanY) }
        let ssRes = zip(xs, ys).reduce(0) { let pred = slope * $1.0 + intercept; return $0 + ($1.1 - pred) * ($1.1 - pred) }
        let r2 = ssTot > 1e-9 ? 1 - ssRes / ssTot : 1
        return (slope, intercept, r2, t0)
    }

    private func movingAverage(_ data: [Reading]) -> [(Date, Double)] {
        let vals = data.map { metric.value($0, tempUnit: tempUnit) }
        guard vals.count > 2 else { return [] }
        let win = max(2, vals.count / 25)
        return data.indices.map { i in
            let lo = Swift.max(0, i - win), hi = Swift.min(vals.count - 1, i + win)
            let avg = vals[lo...hi].reduce(0, +) / Double(hi - lo + 1)
            return (data[i].receivedAt, avg)
        }
    }

    private func scale(_ v: Double, _ lo: Double, _ hi: Double, _ toLo: Double, _ toHi: Double) -> Double {
        let r = Swift.max(hi - lo, 0.0001)
        return toLo + (v - lo) / r * (toHi - toLo)
    }

    private func valueAt(_ date: Date) -> Double? {
        AuraChart.nearest(date, in: readings).map { metric.value($0, tempUnit: tempUnit) }
    }

    // MARK: - Formatting & axis

    /// The hover callout for the analysis chart, drawn as a top-most overlay at
    /// the hovered point and clamped inside the chart frame -- so it always sits
    /// above every other layer and never spills out to be covered by a neighbour,
    /// whether it lands above or below the point.
    @ViewBuilder
    private func hoverCallout(data: [Reading]) -> some View {
        if selBinding.wrappedValue == nil, let hp = hoverPoint,
           let hd = hoverDate, let pt = AuraChart.nearest(hd, in: data) {
            GeometryReader { geo in
                let half = CGSize(width: 82, height: 42)   // generous estimate for clamping
                let gap: CGFloat = 16
                let above = hp.y - gap - half.height
                let below = hp.y + gap + half.height
                let y0 = (above - half.height < 4) ? below : above
                let cy = min(max(y0, half.height + 2), geo.size.height - half.height - 2)
                let cx = min(max(hp.x, half.width + 2), geo.size.width - half.width - 2)
                callout(pt).fixedSize().position(x: cx, y: cy)
            }
            .allowsHitTesting(false)
        }
    }

    private func callout(_ pt: Reading) -> some View {
        let severity = metric.severity(pt)
        return VStack(spacing: 1) {
            Text("\(metric.formatted(pt, tempUnit: tempUnit))\(metric.unit(tempUnit))")
                .font(.caption.weight(.semibold).monospacedDigit())
            Text(severity.label)
                .font(.caption2.weight(.semibold))
                .foregroundStyle(severity.color.soft)
            Text(pt.receivedAt, format: .dateTime.hour().minute().second())
                .font(.caption2).foregroundStyle(.secondary)
        }
        .padding(.horizontal, 8).padding(.vertical, 5)
        .auraGlassSurface(in: RoundedRectangle(cornerRadius: 8))
    }

    private var yAxisLabel: String { metric.axisLabel(tempUnit) }

    private var xAxisTitle: String {
        let dom = effectiveDomain
        if Calendar.current.isDate(dom.lowerBound, inSameDayAs: dom.upperBound) {
            return dom.lowerBound.formatted(.dateTime.weekday(.abbreviated).month(.abbreviated).day())
        }
        let a = dom.lowerBound.formatted(.dateTime.month(.abbreviated).day())
        let b = dom.upperBound.formatted(.dateTime.month(.abbreviated).day())
        return "\(a) to \(b)"
    }

    private var xStride: (component: Calendar.Component, count: Int) {
        AuraChart.niceStride(visibleSeconds / 6)
    }

    /// Axis labels carry as much date context as the visible span needs: pure
    /// time within a single day, date+time once the window crosses days, and
    /// just dates across several days. Zooming out therefore switches the axis
    /// from clock time to calendar dates automatically.
    private var xLabelStyle: Date.FormatStyle {
        let s = visibleSeconds
        let dom = effectiveDomain
        let crossesDay = !Calendar.current.isDate(dom.lowerBound, inSameDayAs: dom.upperBound)
        if s >= 4 * 86400 { return .dateTime.month().day() }
        if s >= 86400 { return .dateTime.month().day().hour() }
        if crossesDay && s >= 4 * 3600 { return .dateTime.month().day().hour().minute() }
        switch xStride.component {
        case .second: return .dateTime.hour().minute().second()
        default:      return .dateTime.hour().minute()
        }
    }

    nonisolated static func niceStride(_ target: TimeInterval) -> (component: Calendar.Component, count: Int) {
        switch target {
        case ..<1.5:   return (.second, 1)
        case ..<3:     return (.second, 2)
        case ..<7:     return (.second, 5)
        case ..<20:    return (.second, 10)
        case ..<45:    return (.second, 30)
        case ..<90:    return (.minute, 1)
        case ..<210:   return (.minute, 2)
        case ..<450:   return (.minute, 5)
        case ..<900:   return (.minute, 10)
        case ..<1800:  return (.minute, 30)
        case ..<2700:  return (.hour, 1)
        case ..<9000:  return (.hour, 2)
        case ..<27000: return (.hour, 6)
        case ..<54000: return (.hour, 12)
        default:       return (.day, 1)
        }
    }

    /// Put a point's callout below it when the point sits in the top third of
    /// the plot, so the label never runs off the top of the chart (or screen).
    private func annotationSide(for value: Double, in yDom: ClosedRange<Double>) -> AnnotationPosition {
        let span = max(yDom.upperBound - yDom.lowerBound, 0.0001)
        let frac = (value - yDom.lowerBound) / span
        return frac > 0.62 ? .bottom : .top
    }

    nonisolated static func nearest(_ date: Date, in data: [Reading]) -> Reading? {
        data.min(by: { abs($0.receivedAt.timeIntervalSince(date)) < abs($1.receivedAt.timeIntervalSince(date)) })
    }

    nonisolated static func downsample(_ data: [Reading], to maxPoints: Int) -> [Reading] {
        guard data.count > maxPoints, maxPoints > 1 else { return data }
        // Map evenly across [0, last] so both the first AND last sample are kept;
        // the old `i*step` form never reached the final index, so the line stopped
        // short of "now" and exports dropped the last rows.
        let last = data.count - 1
        let denom = Double(maxPoints - 1)
        return (0..<maxPoints).map { i in
            data[min(Int((Double(i) / denom * Double(last)).rounded()), last)]
        }
    }

    /// Downsample for LIVE charts. `downsample` above picks evenly-spaced array
    /// indices, so each incoming reading shifts which points survive - every
    /// vertex of the drawn line moved a little each second and the whole trace
    /// visibly rewrote itself ("squiggled") instead of sliding left. Here the
    /// buckets are aligned to the wall-clock epoch with a quantized width, so a
    /// reading's bucket never changes as the window slides: previously drawn
    /// points stay identical, new data only appends on the right, and old points
    /// fall off the left. Each bucket keeps its min AND max reading (in time
    /// order) so spikes stay visible in the drawn line, not just in the y-axis.
    nonisolated static func stableDownsample(_ data: [Reading], to maxPoints: Int,
                                             value: (Reading) -> Double) -> [Reading] {
        guard data.count > maxPoints, maxPoints > 8,
              let first = data.first, let last = data.last else { return data }
        let span = last.receivedAt.timeIntervalSince(first.receivedAt)
        guard span > 0 else { return data }
        // 1/2/5-quantized bucket width: constant while the window slides, so
        // bucket boundaries (epoch-anchored) are stable frame to frame. Rounded
        // UP to the next nice step (rounding down would yield more buckets than
        // maxPoints/2 and overshoot the point budget).
        let rough = span / Double(maxPoints / 2)
        let mag = pow(10, (log10(max(rough, 0.001))).rounded(.down))
        let norm = rough / mag
        let w = max(1, (norm <= 1 ? 1 : (norm <= 2 ? 2 : (norm <= 5 ? 5 : 10))) * mag)

        var out: [Reading] = []
        out.reserveCapacity(maxPoints + 4)
        func bucket(_ r: Reading) -> Double {
            (r.receivedAt.timeIntervalSinceReferenceDate / w).rounded(.down)
        }
        var key = bucket(first)
        var lo = first, hi = first
        func flush() {
            if lo.id == hi.id { out.append(lo) }
            else if lo.receivedAt <= hi.receivedAt { out.append(lo); out.append(hi) }
            else { out.append(hi); out.append(lo) }
        }
        for r in data.dropFirst() {
            let k = bucket(r)
            if k != key { flush(); key = k; lo = r; hi = r; continue }
            if value(r) < value(lo) { lo = r }
            if value(r) > value(hi) { hi = r }
        }
        flush()
        return out
    }

    /// First index whose time is >= date (binary search; readings must be ascending).
    nonisolated static func lowerIndex(_ readings: [Reading], _ date: Date) -> Int {
        var lo = 0, hi = readings.count
        while lo < hi { let m = (lo + hi) / 2; if readings[m].receivedAt < date { lo = m + 1 } else { hi = m } }
        return lo
    }

    /// First index whose time is > date.
    nonisolated static func upperIndex(_ readings: [Reading], _ date: Date) -> Int {
        var lo = 0, hi = readings.count
        while lo < hi { let m = (lo + hi) / 2; if readings[m].receivedAt <= date { lo = m + 1 } else { hi = m } }
        return lo
    }

    /// Contiguous slice of readings within `range`, by binary search, so the
    /// hover/drag render path stays O(log n) instead of filtering all of history.
    nonisolated static func window(_ readings: [Reading], in range: ClosedRange<Date>) -> ArraySlice<Reading> {
        let lo = lowerIndex(readings, range.lowerBound)
        let hi = max(lo, upperIndex(readings, range.upperBound))
        return readings[lo..<hi]
    }
}

/// Draws a slim rotated Y-axis unit label beside a chart. The X title is
/// omitted: the X tick labels (dates/times) already carry that context, so a
/// separate title row only wasted vertical space.
struct AxisTitles: ViewModifier {
    let x: String
    let y: String
    func body(content: Content) -> some View {
        HStack(alignment: .center, spacing: 2) {
            Text(y)
                .font(.caption2.weight(.semibold)).foregroundStyle(.secondary)
                .fixedSize().rotationEffect(.degrees(-90)).frame(width: 12)
            content
        }
    }
}

extension View {
    func axisTitles(x: String, y: String) -> some View { modifier(AxisTitles(x: x, y: y)) }
}
