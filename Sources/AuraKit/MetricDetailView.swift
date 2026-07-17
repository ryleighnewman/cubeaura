import SwiftUI

/// A full single-metric dashboard - shown as a tap sheet or a popped-out window.
/// Big value, an interactive gradient chart, session + device stats, and the scale.
public struct MetricDetailView: View {
    private let metric: Metric
    @Environment(ReadingStore.self) private var store
    @Environment(\.dismiss) private var dismiss
    @AppStorage("tempUnit") private var tempUnit: TemperatureUnit = .celsius
    @State private var selection: ClosedRange<Date>?
    @State private var zoomDomain: ClosedRange<Date>?

    public init(metric: Metric) { self.metric = metric }

    public var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                header
                bigValue
                summaryCard
                chartCard
                statsCard
                if !bands.isEmpty { bandsCard }
            }
            .padding(18)
        }
        .frame(minWidth: 540, minHeight: 600)
        .background(backdrop)
        .auraSheetGlass()
    }

    /// A gas metric whose sensor is still warming up: its near-zero boot values
    /// are not real air quality, so this view must not color-code them.
    private func warming(_ r: Reading) -> Bool { r.isWarmingUp && metric.fromGasSensor }

    private var accent: Color {
        guard let r = store.latest, !warming(r) else { return .accentColor }
        return metric.severity(r).color
    }

    private var header: some View {
        HStack(spacing: 10) {
            Label(metric.name, systemImage: metric.symbol).font(.title2.weight(.semibold))
            Spacer()
            if zoomDomain != nil {
                Button {
                    withAnimation(.smooth) { zoomDomain = nil }
                } label: {
                    Label("Reset Zoom", systemImage: "arrow.counterclockwise")
                }
                .auraGlassButton().controlSize(.small)
                .tint(.secondary)
                .focusEffectDisabled()
            }
            Button {
                dismiss()
                auraJumpToData(around: zoomDomain?.lowerBound ?? store.latest?.receivedAt ?? Date())
            } label: {
                Label("Open in Data", systemImage: "chart.xyaxis.line")
            }
            .auraGlassButton().controlSize(.small)
            .tint(.secondary)
            .focusEffectDisabled()
            .help("Full analysis tools: smoothing, comparison, markers, export")
            Button { dismiss() } label: {
                Image(systemName: "xmark.circle.fill").font(.title2).foregroundStyle(.secondary)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .focusEffectDisabled()
            .accessibilityLabel("Close")
            .keyboardShortcut(.cancelAction)
        }
    }

    @ViewBuilder private var bigValue: some View {
        if let r = store.latest {
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                if warming(r) {
                    Text("--")
                        .font(.system(size: 56, weight: .regular)).monospacedDigit()
                        .foregroundStyle(.primary)
                    Spacer()
                    Text(AQIVerdict.warmingLabel)
                        .font(.caption2.weight(.semibold)).textCase(.uppercase).tracking(0.6)
                        .padding(.horizontal, 9).padding(.vertical, 4)
                        .background(Color.orange.opacity(0.20), in: Capsule())
                        .foregroundStyle(.orange)
                } else {
                    Text(metric.formatted(r, tempUnit: tempUnit))
                        .font(.system(size: 56, weight: .regular)).monospacedDigit()
                        .foregroundStyle(metric.severity(r).color)
                    Text(metric.unit(tempUnit)).font(.title3).foregroundStyle(.secondary)
                    Spacer()
                    SeverityBadge(metric.severity(r))
                }
            }
            VStack(alignment: .leading, spacing: 6) {
                Text(metric.explanation)
                    .font(.callout).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                if let url = metric.wikipediaURL {
                    WikipediaLink(url)
                }
            }
        } else {
            Text("Waiting for data…").font(.title3).foregroundStyle(.secondary)
        }
    }

    @ViewBuilder private var summaryCard: some View {
        if let narrative = GraphSummary.narrative(for: metric, readings: store.history,
                                                  tempUnit: tempUnit, range: zoomDomain) {
            GlassCard { GraphSummaryView(narrative) }
        }
    }

    private var chartCard: some View {
        GlassCard {
            VStack(alignment: .leading, spacing: 8) {
                if store.history.count >= 2 {
                    AuraChart(readings: store.history, metric: metric, tempUnit: tempUnit,
                              height: 240, analysis: true,
                              visibleDomain: $zoomDomain,
                              selection: $selection)
                    ChartGestureHint()
                } else {
                    CollectingDataPlaceholder(height: 240)
                }
            }
        }
    }

    private var statsCard: some View {
        let base = metric.fromGasSensor ? store.history.filter { !$0.isWarmingUp } : store.history
        let s = Metric.summaryStats(metric.series(base, tempUnit: tempUnit))
        return GlassCard {
            VStack(spacing: 10) {
                HStack(spacing: 0) {
                    StatPill("now", store.latest.map { warming($0) ? "--" : metric.format(metric.value($0, tempUnit: tempUnit)) } ?? "-")
                    StatPill("min", metric.format(s.min))
                    StatPill("x̄", metric.format(s.mean))
                    StatPill("σ", metric.format(s.std))
                    StatPill("max", metric.format(s.max))
                    StatPill("n", "\(s.n)")
                }
                if let extent = deviceExtent {
                    Divider()
                    HStack {
                        Image(systemName: "internaldrive").foregroundStyle(.secondary)
                        Text("Device 7-day range").font(.caption).foregroundStyle(.secondary)
                        Spacer()
                        Text("\(metric.format(extent.min)) - \(metric.format(extent.max)) \(metric.unit(tempUnit))")
                            .font(.caption.monospacedDigit())
                    }
                }
            }
        }
    }

    private var bands: [MetricThreshold] { metric.thresholds(tempUnit: tempUnit) }

    private var bandsCard: some View {
        GlassCard {
            VStack(alignment: .leading, spacing: 8) {
                Text("Scale").font(.headline)
                ForEach(bands) { th in
                    HStack(spacing: 10) {
                        Circle().fill(th.severity.color).frame(width: 10, height: 10)
                        Text("≥ \(metric.format(th.value)) \(metric.unit(tempUnit))").font(.callout.monospacedDigit())
                        Spacer()
                        Text(th.severity.label).font(.caption).foregroundStyle(.secondary)
                    }
                }
            }
        }
    }

    @ViewBuilder
    private var backdrop: some View {
        // On macOS 26 the system sheet is already Liquid Glass, so only the
        // faint metric tint is layered over it. Pre-26 adds the hud vibrancy
        // so the sheet reads as glass rather than an opaque panel.
        if #available(macOS 26.0, *) {
            accent.opacity(0.10).ignoresSafeArea()
        } else {
            ZStack {
                VisualEffectBackground(material: .hudWindow)
                accent.opacity(0.10)
            }
            .ignoresSafeArea()
        }
    }

    private var deviceExtent: (min: Double, max: Double)? {
        // One pass: no intermediate band array and no separate min/max scans.
        var mn = Double.greatestFiniteMagnitude, mx = -Double.greatestFiniteMagnitude
        var found = false
        for slot in store.deviceHistory {
            guard let b = slot.band(for: metric) else { continue }
            found = true
            let lo = convDevice(b.min), hi = convDevice(b.max)
            if lo < mn { mn = lo }
            if hi > mx { mx = hi }
        }
        return found ? (mn, mx) : nil
    }

    private func convDevice(_ celsius: Double) -> Double {
        metric == .temperature ? tempUnit.convert(celsius) : celsius
    }
}
