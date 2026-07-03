import SwiftUI

/// A saved recording opened up: a graph per metric over the session's window.
public struct SessionDetailView: View {
    private let session: RecordingSession
    @AppStorage("tempUnit") private var tempUnit: TemperatureUnit = .celsius
    @Environment(\.dismiss) private var dismiss
    /// One selection and zoom shared by every graph: select a span on any
    /// chart and all five show statistics for the same moment in time.
    @State private var selection: ClosedRange<Date>?
    @State private var zoomDomain: ClosedRange<Date>?

    private let metrics: [Metric] = [.aqi, .temperature, .humidity, .eco2, .tvoc]

    public init(session: RecordingSession) { self.session = session }

    public var body: some View {
        VStack(spacing: 0) {
            header
            Divider()
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    summary
                    ForEach(metrics) { metric in
                        graphCard(metric)
                    }
                }
                .frame(maxWidth: 760)
                .frame(maxWidth: .infinity)
                .padding(18)
            }
        }
        .frame(minWidth: 640, minHeight: 580)
        // auraSheetGlass alone: pre-26 it applies the hud vibrancy, and on 26
        // the system sheet is already glass (a second background would fight it).
        .auraSheetGlass()
    }

    private var header: some View {
        HStack(spacing: 10) {
            VStack(alignment: .leading, spacing: 2) {
                Text(session.name).font(.title2.weight(.semibold))
                    .lineLimit(1).truncationMode(.tail)
                Text(session.subtitle)
                    .font(.caption).foregroundStyle(.secondary)
            }
            Spacer()
            if zoomDomain != nil {
                Button {
                    withAnimation(.smooth) { zoomDomain = nil }
                } label: {
                    Label("Reset Zoom", systemImage: "arrow.counterclockwise")
                }
                .auraGlassButton().controlSize(.small)
                .tint(.secondary).focusEffectDisabled()
            }
            if selection != nil {
                Button {
                    withAnimation(.smooth) { selection = nil }
                } label: {
                    Label("Clear Selection", systemImage: "xmark")
                }
                .auraGlassButton().controlSize(.small)
                .tint(.secondary).focusEffectDisabled()
            }
            Button { dismiss() } label: {
                Image(systemName: "xmark.circle.fill").font(.title2).foregroundStyle(.secondary)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .focusEffectDisabled()
            .accessibilityLabel("Close")
            .keyboardShortcut(.cancelAction)
        }
        .padding(18)
    }

    private var summary: some View {
        VStack(alignment: .leading, spacing: 8) {
            GlassCard {
                HStack(spacing: 0) {
                    StatPill("x̄ AQI", "\(session.averageAQI)")
                    StatPill("max AQI", "\(session.peakAQI)")
                    StatPill("worst", session.worstSeverity.shortLabel)
                    StatPill("n", "\(session.count)")
                }
            }
            Text("Hover any graph for exact values. Drag to measure a span; the selection applies to every graph at once.")
                .font(.caption2).foregroundStyle(.tertiary)
        }
    }

    private func graphCard(_ metric: Metric) -> some View {
        GlassCard {
            VStack(alignment: .leading, spacing: 8) {
                HStack(spacing: 6) {
                    Label(metric.name, systemImage: metric.symbol).font(.headline)
                    InfoButton(metric: metric, tempUnit: tempUnit)
                    Spacer()
                    Text(metric.unit(tempUnit)).font(.caption).foregroundStyle(.secondary)
                }
                if session.readings.count >= 2 {
                    AuraChart(readings: session.readings, metric: metric, tempUnit: tempUnit,
                              height: 180, analysis: true,
                              visibleDomain: $zoomDomain,
                              selection: $selection)
                    if let narrative = GraphSummary.narrative(for: metric, readings: session.readings,
                                                              tempUnit: tempUnit) {
                        GraphSummaryView(narrative)
                    }
                } else {
                    ContentUnavailableView("Not enough data", systemImage: "chart.xyaxis.line")
                        .frame(height: 180)
                }
            }
        }
    }
}
