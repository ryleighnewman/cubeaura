import SwiftUI
import Charts

/// The Dashboard: a live, scrollable overview of every statistic the AirCube
/// reports. A static orb in the device's own LED color anchors the screen
/// next to the verdict and a scale bar, an actionable insight follows, and
/// every metric is a tappable tile that drills into a detail sheet.
public struct DashboardView: View {
    @Environment(ReadingStore.self) private var store
    @Environment(\.openWindow) private var openWindow
    @AppStorage("tempUnit") private var tempUnit: TemperatureUnit = .celsius
    @State private var sheetMetric: Metric?
    /// Time window for the recent-history chart card (0 = everything).
    @AppStorage("dashboardChartWindow") private var chartWindow: TimeInterval = 3600
    /// The hero timeline's zoom override. Held here (not inside the chart) so
    /// the window pills can clear it - otherwise a zoomed chart ignores them.
    @State private var heroZoom: ClosedRange<Date>?
    @AppStorage("severityColoredCharts") private var severityColored = true

    public init() {}

    public var body: some View {
        ScrollView {
            if let latest = store.latest {
                content(latest)
            } else {
                waitingView
            }
        }
        .navigationTitle("Dashboard")
        .sheet(item: $sheetMetric) { MetricDetailView(metric: $0) }
    }

    // MARK: - Populated content

    @ViewBuilder
    private func content(_ latest: Reading) -> some View {
        LazyVStack(alignment: .leading, spacing: Card.gap) {
            hero(latest)

            // Under the hero: Today first (now carrying the comfort readout),
            // then History and the rest, with the Session/device card holding
            // the right rail on wide windows. Narrow windows stack everything.
            ViewThatFits(in: .horizontal) {
                HStack(alignment: .top, spacing: Card.gap) {
                    VStack(alignment: .leading, spacing: Card.gap) {
                        mainColumn(latest)
                    }
                    deviceSessionCard(latest, fillHeight: true)
                        .frame(width: 300)
                }
                .frame(minWidth: 880)

                VStack(alignment: .leading, spacing: Card.gap) {
                    mainColumn(latest)
                    deviceSessionCard(latest)
                }
            }
        }
        .padding(Card.paneInset)
    }

    /// Everything below the hero except the Session rail: Today, History, the
    /// alternative AQI scales, and the metric tiles.
    @ViewBuilder
    private func mainColumn(_ latest: Reading) -> some View {
        if let report = DailyReport.today(from: store.history) {
            TodayDigestCard(report: report, latest: latest, tempUnit: tempUnit)
        }
        historyFeed
        indicesStrip(latest)
        metricGrid(Metric.primary, reading: latest)
    }

    // MARK: - Hero

    @ViewBuilder
    private func hero(_ latest: Reading) -> some View {
        let v = latest.verdict
        let warming = latest.isWarmingUp
        GlassCard {
            VStack(alignment: .leading, spacing: Space.l) {
                HStack(spacing: Space.s) {
                    Text("Air Quality").font(.title3.weight(.semibold))
                    InfoButton(metric: .aqi)
                    Spacer()
                    LiveBadge(lastReceived: latest.receivedAt,
                              cadenceMs: store.deviceConfig?.readoutPeriodMs)
                }

                ViewThatFits(in: .horizontal) {
                    HStack(alignment: .top, spacing: 24) {
                        heroDetails(latest, color: v.color, label: v.label, warming: warming)
                        Spacer(minLength: 0)
                        heroCube(latest, color: v.color, warming: warming)
                    }
                    VStack(spacing: Space.m) {
                        heroCube(latest, color: v.color, warming: warming)
                        heroDetails(latest, color: v.color, label: v.label, warming: warming)
                    }
                    .frame(maxWidth: .infinity)
                }

                // The AQI timeline lives inside the Air Quality card now.
                heroTimeline
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    /// The cube with the healthy -> bad scale directly beneath it. Top-aligned
    /// (no filler spacers) so the cube sits at the top of its column instead of
    /// floating in the middle with blank space above it.
    @ViewBuilder
    private func heroCube(_ latest: Reading, color: Color, warming: Bool) -> some View {
        VStack(spacing: 12) {
            heroOrb(latest, color: color, warming: warming)
            LEDScaleBar(aqi: latest.aqi, showMarker: !warming)
                .frame(width: 220)
        }
    }

    /// The live AQI timeline woven into the hero, with its window selector and a
    /// jump to the full Data pane.
    @ViewBuilder
    private var heroTimeline: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                Text("Timeline").font(.subheadline.weight(.medium)).foregroundStyle(.secondary)
                Spacer()
                ForEach(Self.windowChoices, id: \.seconds) { choice in
                    let selected = chartWindow == choice.seconds
                    Button(choice.label) {
                        withAnimation(.smooth(duration: 0.4)) {
                            chartWindow = choice.seconds
                            heroZoom = nil   // a pill tap always takes effect, even when zoomed
                        }
                    }
                        .buttonStyle(.plain)
                        .font(.caption.weight(.medium))
                        .padding(.horizontal, 8).padding(.vertical, 3)
                        .background(selected ? Color.primary.opacity(0.10) : .clear, in: Capsule())
                        .foregroundStyle(selected ? .primary : .secondary)
                        .accessibilityAddTraits(selected ? .isSelected : [])
                }
                JumpButton(help: "Open in Data for full analysis") {
                    auraJumpToData(around: store.latest?.receivedAt ?? Date())
                }
            }
            if store.history.count >= 2 {
                // analysis: drag to select a span and read its statistics right
                // here, same as the Data pane.
                AuraChart(readings: store.history, metric: .aqi, tempUnit: tempUnit,
                          height: 170, domain: chartDomain, analysis: true,
                          visibleDomain: $heroZoom)
            } else {
                Text("Collecting data - the timeline appears after a few readings.")
                    .font(.callout).foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, minHeight: 150)
            }
        }
    }

    @ViewBuilder
    private func heroDetails(_ latest: Reading, color: Color, label: String, warming: Bool) -> some View {
        // The actionable insight lives right under the verdict word, so the
        // headline reads "Excellent / here's what that means" in one place.
        let insight = InsightBanner.insight(for: latest)
        VStack(alignment: .leading, spacing: 10) {
            Text(label)
                .font(.system(size: 38, weight: .semibold))
                .foregroundStyle(color.soft)

            Text(insight.message)
                .font(.callout)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)

            // Trend and the day's low/high stack as tidy leading lines under the
            // insight (the old trailing-aligned range floated oddly mid-card).
            VStack(alignment: .leading, spacing: 5) {
                if !warming, let trend = Trend.compute(history: store.history, metric: .aqi) {
                    heroTrend(trend)
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    @ViewBuilder
    private func heroTrend(_ trend: Trend) -> some View {
        let minutes = max(1, Int((trend.window / 60).rounded()))
        let phrase = switch trend.direction {
        case .rising: "Up \(trend.formattedDelta(for: .aqi).dropFirst()) in the last \(minutes) min"
        case .falling: "Down \(trend.formattedDelta(for: .aqi).dropFirst()) in the last \(minutes) min"
        case .steady: "Steady for the last \(minutes) min"
        }
        let symbol = switch trend.direction {
        case .rising: "arrow.up.right"
        case .falling: "arrow.down.right"
        case .steady: "arrow.right"
        }
        let tint: Color = switch trend.direction {
        case .rising: .orange
        case .falling: .green
        case .steady: .secondary
        }
        HStack(spacing: 5) {
            Image(systemName: symbol).font(.caption.weight(.semibold))
            Text(phrase).font(.caption.weight(.medium))
        }
        .foregroundStyle(tint.soft)
    }

    @ViewBuilder
    private func heroOrb(_ latest: Reading, color: Color, warming: Bool) -> some View {
        AuraOrb(color: color,
                display: warming ? "--" : "\(latest.aqi)",
                caption: warming ? AQIVerdict.warmingLabel.lowercased() : "aqi",
                size: 120)
    }

    // MARK: - Metric grids

    @ViewBuilder
    private func metricGrid(_ metrics: [Metric], reading: Reading) -> some View {
        LazyVGrid(
            columns: [GridItem(.adaptive(minimum: 250), spacing: 14)],
            spacing: 14
        ) {
            ForEach(metrics) { metric in
                ZStack(alignment: .topTrailing) {
                    Button {
                        sheetMetric = metric
                    } label: {
                        MetricTile(
                            metric: metric,
                            reading: reading,
                            history: store.history,
                            tempUnit: tempUnit
                        )
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(Text("\(metric.name), \(metric.formatted(reading, tempUnit: tempUnit)) \(metric.unit(tempUnit))"))
                    .accessibilityHint(Text("Show details"))
                    .contextMenu {
                        Button { sheetMetric = metric } label: { Label("Show Details", systemImage: "rectangle.expand.vertical") }
                        Button { openWindow(value: metric) } label: { Label("Pop Out to Window", systemImage: "macwindow.badge.plus") }
                    }

                    // Inline "what is this?" affordance, layered above the tile so
                    // tapping it opens the explanation while the rest of the tile
                    // still drills into the detail sheet.
                    InfoButton(metric: metric, tempUnit: tempUnit)
                        .padding(14)
                }
            }
        }
    }

    // MARK: - Indices strip

    /// The alternative air-quality scales (UBA and AQI-S) as two side-by-side
    /// tiles. The canonical AQI is the hero above, so it isn't repeated here.
    @ViewBuilder
    private func indicesStrip(_ latest: Reading) -> some View {
        let scales = Metric.indices.filter { $0 != .aqi }
        HStack(alignment: .top, spacing: Card.gap) {
            ForEach(scales) { metric in
                indexTile(metric, latest: latest)
            }
        }
    }

    /// One alternative-scale tile. It uses the same `Button { GlassCard }`
    /// structure as the metric tiles so its glass reads identically: a bare
    /// GlassCard renders flatter and lighter than glass wrapped in a control,
    /// which is why the old single-card strip looked washed out next to them.
    @ViewBuilder
    private func indexTile(_ metric: Metric, latest: Reading) -> some View {
        let warming = latest.isWarmingUp
        let severity = metric.severity(latest)
        // The info button is layered ABOVE the tile (not inside its label): a
        // Button nested in another plain Button's label never gets its own tap on
        // macOS, so the explanation popover was unreachable.
        ZStack(alignment: .topTrailing) {
            Button {
                sheetMetric = metric
            } label: {
                GlassCard {
                    VStack(alignment: .leading, spacing: 8) {
                        HStack(spacing: 5) {
                            Image(systemName: metric.symbol)
                                .font(.caption2.weight(.medium))
                                .foregroundStyle(.secondary)
                            Text(metric.name.uppercased())
                                .font(.caption2.weight(.medium))
                                .foregroundStyle(.secondary)
                                .lineLimit(1)
                        }
                        // Verdict word on the left, the gauge across the middle,
                        // and the value on the right, so the number sits beside
                        // the bar instead of stacked above it.
                        HStack(spacing: 8) {
                            Text(warming ? AQIVerdict.warmingLabel : severity.label)
                                .font(.caption2.weight(.medium))
                                .foregroundStyle((warming ? Color.orange : severity.color).soft)
                                .lineLimit(1).fixedSize()
                            indexGauge(metric, latest: latest, severity: severity, warming: warming)
                            Text(warming ? "--" : metric.formatted(latest, tempUnit: tempUnit))
                                .font(.callout.weight(.semibold)).monospacedDigit()
                                .fixedSize()
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .focusEffectDisabled()
            .accessibilityLabel(Text("\(metric.name), \(metric.formatted(latest, tempUnit: tempUnit))"))
            .accessibilityHint(Text("Show details"))

            InfoButton(metric: metric, tempUnit: tempUnit)
                .padding(14)
        }
    }

    @ViewBuilder
    private func indexGauge(_ metric: Metric, latest: Reading, severity: Severity, warming: Bool) -> some View {
        let range = metric.gaugeRange
        let span = range.upperBound - range.lowerBound
        let fraction = span > 0
            ? min(max((metric.value(latest) - range.lowerBound) / span, 0), 1)
            : 0
        GeometryReader { geo in
            ZStack(alignment: .leading) {
                Capsule().fill(.secondary.opacity(0.18))
                Capsule()
                    .fill(warming ? Color.secondary : severity.color)
                    .frame(width: max(6, geo.size.width * fraction))
            }
        }
        .frame(height: 4)
        .opacity(warming ? 0.4 : 1)
    }

    // MARK: - Session & device

    /// The cube's reporting interval, e.g. "1 s".
    private var cadenceLabel: String {
        guard let ms = store.deviceConfig?.readoutPeriodMs else { return "-" }
        return ms < 1000 ? "\(ms) ms" : "\(ms / 1000) s"
    }

    private var sessionDuration: String {
        guard let start = store.sessionStart else { return "-" }
        // Clamp so a backward wall-clock change can't render a garbled negative.
        return Fmt.uptime(Int(max(0, Date().timeIntervalSince(start)) * 1000))
    }

    /// Session stats and the cube's on-device storage merged into one card, so
    /// the rail's top sits aligned next to the four metric tiles. Session is a
    /// compact 2-up grid up top; the device's 7-day history preview sits below a
    /// divider (auto-loaded, so it fills itself in).
    @ViewBuilder
    private func deviceSessionCard(_ latest: Reading, fillHeight: Bool = false) -> some View {
        GlassCard {
            VStack(alignment: .leading, spacing: 12) {
                Label("Session", systemImage: "clock").font(.headline)
                Grid(alignment: .leading, horizontalSpacing: 14, verticalSpacing: 9) {
                    GridRow {
                        sessionStat("Readings", Fmt.int(store.totalReadings))
                        sessionStat("Duration", sessionDuration)
                    }
                    GridRow {
                        sessionStat("Uptime", Fmt.uptime(latest.deviceUptimeMs))
                        sessionStat("Cadence", cadenceLabel)
                            .help("How often the cube reports a reading")
                    }
                }

                Divider().overlay(Color.secondary.opacity(0.18))

                HStack(spacing: Space.s) {
                    Label("On-Device Storage", systemImage: "internaldrive")
                        .font(.subheadline.weight(.semibold))
                    Spacer(minLength: 0)
                    if !store.deviceHistory.isEmpty {
                        JumpButton(help: "Open Device History") {
                            NotificationCenter.default.post(name: .auraSelectPane,
                                                            object: AuraPane.deviceHistory.rawValue)
                        }
                    }
                }
                if !store.deviceHistory.isEmpty {
                    deviceMiniChart
                } else if store.historyLoading {
                    HStack(spacing: 8) {
                        ProgressView().controlSize(.small)
                        Text("Loading the cube's 7-day history…")
                            .font(.caption).foregroundStyle(.secondary)
                    }
                } else {
                    Text("The cube stores 7 days of min/avg/max on its flash.")
                        .font(.caption).foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: fillHeight ? .infinity : nil, alignment: .topLeading)
        }
    }

    private func sessionStat(_ label: String, _ value: String) -> some View {
        VStack(alignment: .leading, spacing: 1) {
            Text(label).font(.caption2).foregroundStyle(.secondary).lineLimit(1)
            Text(value).font(.callout.weight(.medium)).monospacedDigit().lineLimit(1)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    // MARK: - Recent chart card

    private static let windowChoices: [(label: String, seconds: TimeInterval)] =
        [("30 m", 1800), ("1 h", 3600), ("3 h", 10800), ("All", 0)]

    private var chartDomain: ClosedRange<Date>? {
        guard let first = store.history.first?.receivedAt,
              let last = store.history.last?.receivedAt, first < last else { return nil }
        if chartWindow <= 0 { return first...last }
        let start = max(first, last.addingTimeInterval(-chartWindow))
        guard start < last else { return nil }
        return start...last
    }

    // MARK: - History / alerts feed

    /// A moment when overall air quality crossed into a different band.
    private struct AQIEvent: Identifiable {
        let date: Date
        let from: Severity
        let to: Severity
        var id: Date { date }
        var worsened: Bool { to > from }
    }

    /// A new band must hold this long before it counts as a real change, so the
    /// feed doesn't churn every time the AQI grazes a boundary.
    private static let historyMinHold: TimeInterval = 180

    /// Band crossings across the session, newest first. Warm-up readings are
    /// excluded so boot noise can't fabricate events, and a crossing is only
    /// logged once the new band has been sustained for `historyMinHold` - brief
    /// spikes across a boundary are ignored.
    private var aqiEvents: [AQIEvent] {
        let sampled = AuraChart.downsample(store.history.filter { !$0.isWarmingUp }, to: 2000)
        guard let first = sampled.first else { return [] }
        var events: [AQIEvent] = []
        var confirmed = AirQuality.aqi(first.aqi)          // the accepted current band
        var candidate: (band: Severity, since: Date)?      // a different band, not yet held long enough
        for r in sampled {
            let band = AirQuality.aqi(r.aqi)
            if band == confirmed {
                candidate = nil                            // settled back; drop any pending change
            } else if let c = candidate, c.band == band {
                if r.receivedAt.timeIntervalSince(c.since) >= Self.historyMinHold {
                    events.append(AQIEvent(date: c.since, from: confirmed, to: band))
                    confirmed = band
                    candidate = nil
                }
            } else {
                candidate = (band, r.receivedAt)           // start timing a new candidate band
            }
        }
        return events.reversed()
    }

    /// Scrollable log of major air-quality changes with timestamps.
    @ViewBuilder
    private var historyFeed: some View {
        GlassCard {
            VStack(alignment: .leading, spacing: 8) {
                Label("History", systemImage: "clock.arrow.circlepath").font(.headline)
                let events = aqiEvents
                if events.isEmpty {
                    Text("No air-quality changes yet - it's been steady.")
                        .font(.caption).foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                } else {
                    ScrollView {
                        VStack(alignment: .leading, spacing: 8) {
                            ForEach(events) { historyRow($0) }
                        }
                    }
                    // Capped to sit at about the Today card's height beside it.
                    .frame(maxHeight: 150)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private func historyRow(_ e: AQIEvent) -> some View {
        Button { auraJumpToData(around: e.date) } label: {
            HStack(spacing: 8) {
                Image(systemName: e.worsened ? "arrow.up.right.circle.fill" : "arrow.down.right.circle.fill")
                    .foregroundStyle((e.worsened ? e.to.color : Color.green).soft)
                VStack(alignment: .leading, spacing: 1) {
                    Text("Air quality \(e.worsened ? "worsened to" : "improved to") \(e.to.label)")
                        .font(.caption.weight(.medium)).foregroundStyle(.primary).lineLimit(1)
                    Text(e.date.formatted(.dateTime.month().day().hour().minute()))
                        .font(.caption2).foregroundStyle(.secondary).monospacedDigit()
                }
                Spacer(minLength: 0)
                Image(systemName: "chevron.right").font(.caption2).foregroundStyle(.tertiary)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help("Inspect this moment in Data")
    }

    // MARK: - On-device history preview

    @ViewBuilder
    private var deviceMiniChart: some View {
        let cutoff = Date().addingTimeInterval(-86400)
        let slots = store.deviceHistory.filter { $0.date >= cutoff }
        let shown = slots.count >= 2 ? slots : store.deviceHistory
        let bands = shown.compactMap { $0.band(for: .aqi) }
        let lo = bands.map(\.min).min() ?? 0
        let hi = bands.map(\.max).max() ?? 1
        let yDom = SeverityRamp.paddedDomain(lo, hi, floor: 0)
        Chart {
            ForEach(shown) { slot in
                if let b = slot.band(for: .aqi) {
                    AreaMark(x: .value("Time", slot.date),
                             yStart: .value("Min", b.min),
                             yEnd: .value("Max", b.max))
                        .foregroundStyle(severityColored
                            ? AnyShapeStyle(SeverityRamp.areaGradient(for: .aqi, in: yDom, opacity: 0.22))
                            : AnyShapeStyle(Metric.aqi.tint.opacity(0.18)))
                        .interpolationMethod(.catmullRom)
                    LineMark(x: .value("Time", slot.date),
                             y: .value("Avg", b.avg))
                        .foregroundStyle(severityColored
                            ? AnyShapeStyle(SeverityRamp.lineGradient(for: .aqi, in: yDom))
                            : AnyShapeStyle(Metric.aqi.tint))
                        .lineStyle(StrokeStyle(lineWidth: 2, lineCap: .round))
                        .interpolationMethod(.catmullRom)
                }
            }
        }
        .chartYScale(domain: yDom)
        .chartXAxis {
            AxisMarks(values: .automatic(desiredCount: 3)) { _ in
                AxisGridLine().foregroundStyle(Color.gray.opacity(0.3))
                AxisValueLabel(format: .dateTime.hour())
            }
        }
        .frame(height: 80)
    }

    // MARK: - Waiting / empty state

    /// State-aware welcome: says exactly where the connection stands and what
    /// to do next.
    @ViewBuilder
    private var waitingView: some View {
        VStack(spacing: 18) {
            beacon

            switch store.connection {
            case .connecting:
                Text("Connecting…").font(.title3.weight(.semibold))
                Text(store.portPath.map { "Opening \($0)" } ?? "Opening serial port")
                    .font(.callout).foregroundStyle(.secondary).monospacedDigit()
                ProgressView().controlSize(.small)
            case .connected:
                Text("Connected").font(.title3.weight(.semibold))
                Text("Waiting for the first reading from your AirCube…")
                    .font(.callout).foregroundStyle(.secondary)
                ProgressView().controlSize(.small)
            case .failed(let message):
                Text("Connection failed").font(.title3.weight(.semibold))
                Text(message).font(.callout).foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                retryButtons
            case .disconnected:
                if let port = store.suggestedPort {
                    Text("AirCube detected").font(.title3.weight(.semibold))
                    Text(port).font(.callout).foregroundStyle(.secondary).monospacedDigit()
                    Button("Connect") { store.connect(to: port) }
                        .auraGlassButton(prominent: true)
                } else {
                    Text("Plug in your AirCube").font(.title3.weight(.semibold))
                    Text("Connect the cube with a data-capable USB-C cable, then rescan.")
                        .font(.callout).foregroundStyle(.secondary)
                        .multilineTextAlignment(.center)
                    retryButtons
                    onboardingHighlights
                }
            }
        }
        .frame(maxWidth: 420)
        .frame(maxWidth: .infinity, minHeight: 480)
    }

    /// A short "here's what you'll get" list on the first-run empty state, so a
    /// new user understands CubeAura before the cube is even connected.
    private var onboardingHighlights: some View {
        VStack(alignment: .leading, spacing: 10) {
            onboardingHighlight("gauge.with.dots.needle.67percent",
                                "See your air quality the moment it changes")
            onboardingHighlight("sun.max", "A plain-language summary of your whole day")
            onboardingHighlight("internaldrive", "History stays on your Mac - nothing leaves the device")
        }
        .font(.callout).foregroundStyle(.secondary)
        .padding(.top, 10)
    }

    private func onboardingHighlight(_ symbol: String, _ text: String) -> some View {
        HStack(spacing: 10) {
            Image(systemName: symbol).frame(width: 22).foregroundStyle(.secondary)
            Text(text)
            Spacer(minLength: 0)
        }
    }

    private var retryButtons: some View {
        HStack(spacing: 10) {
            Button("Rescan") { store.refreshPorts() }
                .auraGlassButton()
            if let port = store.suggestedPort {
                Button("Connect") { store.connect(to: port) }
                    .auraGlassButton(prominent: true)
            }
        }
    }

    /// A static glyph marking the empty state.
    private var beacon: some View {
        ZStack {
            Circle()
                .fill(Color.secondary.opacity(0.12))
                .frame(width: 60, height: 60)
            CubeGlyph.view(size: 32)
                .foregroundStyle(.secondary)
        }
        .frame(width: 160, height: 160)
    }

}
