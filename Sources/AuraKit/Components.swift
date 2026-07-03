import SwiftUI

// MARK: - Layout tokens

/// One spacing scale for the whole app so cards, panes, and inner stacks stop
/// inventing their own numbers. Tightened for a dense, multi-tile dashboard.
public enum Space {
    public static let xs: CGFloat = 4
    public static let s: CGFloat = 6
    public static let m: CGFloat = 10
    public static let l: CGFloat = 14
}

/// Card and pane geometry. `pad`/`corner` are the GlassCard defaults; `paneInset`
/// is the outer inset for every main-window pane; `gap` is inter-card spacing.
public enum Card {
    public static let pad: CGFloat = 14
    public static let corner: CGFloat = 18
    public static let paneInset: CGFloat = 16
    public static let gap: CGFloat = 14
}

// MARK: - GlassCard (Liquid Glass)

/// A translucent "liquid glass" container: material base, a soft specular
/// highlight, a bright top rim, and depth shadow so cards feel like floating glass.
public struct GlassCard<Content: View>: View {
    private let content: Content
    private let padding: CGFloat
    private let cornerRadius: CGFloat

    public init(padding: CGFloat = Card.pad, cornerRadius: CGFloat = Card.corner, @ViewBuilder content: () -> Content) {
        self.padding = padding
        self.cornerRadius = cornerRadius
        self.content = content()
    }

    public var body: some View {
        let shape = RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
        if #available(macOS 26.0, *) {
            content
                .padding(padding)
                .glassEffect(.regular, in: shape)
        } else {
            content
                .padding(padding)
                .background(.regularMaterial, in: shape)
                .overlay(shape.strokeBorder(.white.opacity(0.06), lineWidth: 0.5))
                .shadow(color: .black.opacity(0.18), radius: 10, y: 5)
        }
    }
}

// MARK: - Liquid Glass helpers
//
// The app is a full Liquid Glass citizen on macOS 26: glass cards, glass
// buttons, glass floating surfaces, the system scroll-edge effect, and system
// glass sheets. Every helper here carries a pre-26 fallback (bordered buttons /
// material fills) because the App Store build supports macOS 14+.

public extension View {
    /// Apple's Liquid Glass button on macOS 26 (`.glass` / `.glassProminent`),
    /// falling back to the classic bordered styles on macOS 14-25.
    @ViewBuilder
    func auraGlassButton(prominent: Bool = false) -> some View {
        if #available(macOS 26.0, *) {
            if prominent { self.buttonStyle(.glassProminent) }
            else { self.buttonStyle(.glass) }
        } else {
            if prominent { self.buttonStyle(.borderedProminent) }
            else { self.buttonStyle(.bordered) }
        }
    }

    /// A Liquid Glass surface for floating pills and callouts layered over
    /// chart content (macOS 26), falling back to a material fill pre-26.
    @ViewBuilder
    func auraGlassSurface<S: Shape>(in shape: S) -> some View {
        if #available(macOS 26.0, *) {
            self.glassEffect(.regular, in: shape)
        } else {
            self.background(.regularMaterial, in: shape)
        }
    }
}

// MARK: - SeverityBadge (icon-less)

/// A clean, uppercase status pill - no check marks, just color + word.
public struct SeverityBadge: View {
    private let severity: Severity
    public init(_ severity: Severity) { self.severity = severity }

    public var body: some View {
        Text(severity.shortLabel)
            .font(.caption2.weight(.semibold))
            .textCase(.uppercase)
            .tracking(0.6)
            .padding(.horizontal, 9)
            .padding(.vertical, 4)
            .background(severity.color.opacity(0.20), in: Capsule())
            .foregroundStyle(severity.color.soft)
    }
}

// MARK: - AirQualityLegend

/// The air-quality band key (green to red), drawn from a single source so
/// Settings and the Data pane never drift apart. `.row` is a compact horizontal
/// strip of short labels; `.list` yields one Form-styled row per band.
public struct AirQualityLegend: View {
    public enum Style { case row, list }
    private let style: Style
    public init(_ style: Style = .row) { self.style = style }

    public var body: some View {
        switch style {
        case .row:
            HStack(spacing: Space.l) {
                ForEach(AirQuality.displayBands, id: \.self) { s in
                    HStack(spacing: 5) {
                        Circle().fill(s.color).frame(width: 8, height: 8)
                        Text(s.shortLabel).font(.caption2).foregroundStyle(.secondary)
                    }
                }
            }
        case .list:
            ForEach(AirQuality.displayBands, id: \.self) { s in
                HStack(spacing: Space.m) {
                    Circle().fill(s.color).frame(width: 12, height: 12)
                    Text(s.label)
                }
            }
        }
    }
}

// MARK: - MetricStat

/// A compact vertical glance readout: a monospaced value over a small gray
/// label. Shared by the menu-bar extra and the mini window so the same
/// "value over label" pattern lives in exactly one place.
public struct MetricStat: View {
    private let value: String
    private let label: String
    public init(value: String, label: String) {
        self.value = value
        self.label = label
    }

    public var body: some View {
        VStack(spacing: 1) {
            Text(value).font(.callout.weight(.semibold).monospacedDigit())
            Text(label).font(.caption2).foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity)
    }
}

// MARK: - JumpButton

/// The "open this in another pane" affordance: a borderless up-and-out arrow.
/// Shared so the dashboard's chart and device cards use one identical control.
public struct JumpButton: View {
    private let help: String
    private let action: () -> Void
    public init(help: String, action: @escaping () -> Void) {
        self.help = help
        self.action = action
    }
    public var body: some View {
        Button(action: action) {
            Image(systemName: "arrow.up.forward.square")
        }
        .buttonStyle(.borderless)
        .tint(.secondary)
        .help(help)
    }
}

// MARK: - Shared chart-card pieces

/// "Learn more on Wikipedia" external-link row, shared by the metric detail
/// sheet and the InfoButton popover so the label and icons live in one place.
public struct WikipediaLink: View {
    private let url: URL
    public init(_ url: URL) { self.url = url }
    public var body: some View {
        Link(destination: url) {
            HStack(spacing: 5) {
                Image(systemName: "globe")
                Text("Learn more on Wikipedia")
                Spacer(minLength: 0)
                Image(systemName: "arrow.up.forward").imageScale(.small)
            }
            .font(.caption.weight(.medium))
        }
    }
}

/// The standard pan/zoom/measure hint shown under every analysis chart.
public struct ChartGestureHint: View {
    public init() {}
    public var body: some View {
        Text("Scroll with two fingers to pan, pinch to zoom. Drag across the graph to measure a span.")
            .font(.caption2).foregroundStyle(.tertiary)
    }
}

/// Standard "collecting data" placeholder shown until a chart has enough points.
public struct CollectingDataPlaceholder: View {
    private let height: CGFloat
    private let description: String?
    public init(height: CGFloat, description: String? = nil) {
        self.height = height
        self.description = description
    }
    public var body: some View {
        Group {
            if let description {
                ContentUnavailableView("Collecting data…", systemImage: "chart.xyaxis.line",
                                       description: Text(description))
            } else {
                ContentUnavailableView("Collecting data…", systemImage: "chart.xyaxis.line")
            }
        }
        .frame(height: height)
    }
}

// MARK: - StatChip

/// An inline "label value" pair for chart analysis panels (gray label, semibold
/// value). Font-agnostic so it inherits the panel's monospaced style. Shared so
/// the live chart and Device History selection stats read identically.
public struct StatChip: View {
    private let label: String
    private let value: String
    public init(label: String, value: String) {
        self.label = label
        self.value = value
    }

    public var body: some View {
        HStack(spacing: 4) {
            Text(label).foregroundStyle(.secondary)
            Text(value).fontWeight(.semibold)
        }
    }
}

// MARK: - StatPill

public struct StatPill: View {
    private let label: String
    private let value: String
    public init(_ label: String, _ value: String) {
        self.label = label
        self.value = value
    }

    public var body: some View {
        VStack(spacing: 2) {
            // Rendered literally so math notation (x̄, σ, n, Δ) is not corrupted
            // by case folding.
            Text(label).font(.caption2).foregroundStyle(.tertiary)
            Text(value).font(.callout.weight(.semibold).monospacedDigit())
        }
        .frame(maxWidth: .infinity)
    }
}

// MARK: - ConnectionDot

public struct ConnectionDot: View {
    private let state: ReadingStore.ConnectionState
    public init(_ state: ReadingStore.ConnectionState) { self.state = state }

    private var color: Color {
        switch state {
        case .connected: .green
        case .connecting: .yellow
        case .failed: .red
        case .disconnected: .gray
        }
    }

    private var text: String {
        switch state {
        case .connected: "Connected"
        case .connecting: "Connecting…"
        case .failed(let message): message
        case .disconnected: "Disconnected"
        }
    }

    public var body: some View {
        HStack(spacing: 6) {
            Circle().fill(color).frame(width: 8, height: 8)
            Text(text).font(.caption).foregroundStyle(.secondary).lineLimit(1)
        }
        // The status text can truncate (a long failure message); expose the full
        // string to VoiceOver and to a hover tooltip so it's always readable.
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Connection: \(text)")
        .help(text)
    }
}
