import SwiftUI
import AppKit

/// A compact, always-on-top HUD. It borrows the dashboard's own language - the
/// glowing cube in the device color, the healthy->bad scale, a trend line, and a
/// consistent glance grid - so it reads as a shrunken CubeAura rather than a
/// separate widget. Same translucent glass as the main window.
public struct MiniView: View {
    @Environment(ReadingStore.self) private var store
    @Environment(\.openWindow) private var openWindow
    @AppStorage("tempUnit") private var tempUnit: TemperatureUnit = .celsius

    public init() {}

    @Environment(\.dismissWindow) private var dismissWindow

    public var body: some View {
        VStack(spacing: 14) {
            if let r = store.latest {
                content(r)
            } else {
                emptyState
            }
            footer
        }
        .padding(.top, 18).padding(.horizontal, 18).padding(.bottom, 12)
        .frame(width: 250)
        .fixedSize(horizontal: false, vertical: true)
        .symbolRenderingMode(.hierarchical)
        // No control pre-selected when the HUD opens (kills the focus ring the
        // open-app button was born with).
        .focusEffectDisabled()
        // Same thin vibrancy as the main window, and a genuinely non-opaque
        // host window, so the HUD floats as translucent glass.
        .background(VisualEffectBackground(material: .hudWindow).ignoresSafeArea())
        .background(MiniWindowConfigurator(level: .floating))
    }

    /// Quiet icon footer (the menu bar's language): close the HUD on the left,
    /// the staleness note in the middle, open the full app on the right. This
    /// replaces the window's own title bar buttons, which are hidden so no
    /// chrome row sits above the glass.
    private var footer: some View {
        HStack(spacing: 10) {
            Button { dismissWindow(id: "mini") } label: {
                Image(systemName: "xmark").font(.caption).foregroundStyle(.secondary)
            }
            .buttonStyle(.plain)
            .help("Close the mini window")
            .accessibilityLabel("Close the mini window")
            Spacer(minLength: 0)
            if let r = store.latest {
                LiveBadge(lastReceived: r.receivedAt, cadenceMs: store.deviceConfig?.readoutPeriodMs)
            }
            Spacer(minLength: 0)
            Button { openApp() } label: {
                Image(systemName: "macwindow").font(.caption).foregroundStyle(.secondary)
            }
            .buttonStyle(.plain)
            .help("Open CubeAura")
            .accessibilityLabel("Open CubeAura")
        }
    }

    /// Bring the main window forward (reopening it if it was closed).
    private func openApp() {
        openWindow(id: "main")
        NSApp.activate(ignoringOtherApps: true)
        for window in NSApp.windows where window.canBecomeMain {
            window.makeKeyAndOrderFront(nil)
        }
    }

    // MARK: - Populated

    @ViewBuilder
    private func content(_ r: Reading) -> some View {
        let v = r.verdict
        let warming = r.isWarmingUp
        let glance = r.glanceStats(tempUnit: tempUnit)

        AuraOrb(color: v.color,
                display: v.display,
                caption: warming ? AQIVerdict.warmingLabel.lowercased() : "aqi",
                size: 96)

        VStack(spacing: 8) {
            Text(v.label)
                .font(.title3.weight(.semibold))
                .foregroundStyle(v.color.soft)
                .accessibilityLabel(warming ? "Air quality: \(v.label)"
                                            : "Air quality: \(v.label), AQI \(r.aqi)")
            LEDScaleBar(aqi: r.aqi, showMarker: !warming)
        }

        if !warming, let trend = Trend.compute(history: store.history, metric: .aqi) {
            miniTrend(trend)
        }

        VStack(spacing: 8) {
            HStack(spacing: 8) { miniStat(glance[0]); miniStat(glance[1]) }
            HStack(spacing: 8) { miniStat(glance[2]); miniStat(glance[3]) }
        }
    }

    private func miniStat(_ s: (value: String, label: String)) -> some View {
        VStack(spacing: 2) {
            Text(s.value)
                .font(.callout.weight(.semibold)).monospacedDigit()
                .contentTransition(.numericText())
                .animation(.smooth(duration: 0.35), value: s.value)
                .lineLimit(1).minimumScaleFactor(0.6)
            Text(s.label)
                .font(.caption2.weight(.medium))
                .foregroundStyle(.secondary)
                .lineLimit(1)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 9)
        // Real Liquid Glass tiles on macOS 26 (material pre-26).
        .auraGlassSurface(in: RoundedRectangle(cornerRadius: 9, style: .continuous))
    }

    private func miniTrend(_ t: Trend) -> some View {
        let minutes = max(1, Int((t.window / 60).rounded()))
        let delta = t.formattedDelta(for: .aqi).dropFirst()
        let (symbol, tint, phrase): (String, Color, String) = switch t.direction {
        case .rising:  ("arrow.up.right", .orange, "Up \(delta) in \(minutes)m")
        case .falling: ("arrow.down.right", .green, "Down \(delta) in \(minutes)m")
        case .steady:  ("arrow.right", .secondary, "Steady for \(minutes)m")
        }
        return HStack(spacing: 5) {
            Image(systemName: symbol).font(.caption2.weight(.semibold))
            Text(phrase).font(.caption2.weight(.medium))
        }
        .foregroundStyle(tint.soft)
    }

    // MARK: - Empty

    private var emptyState: some View {
        VStack(spacing: 10) {
            Image(systemName: "wind").font(.system(size: 34, weight: .light))
                .foregroundStyle(.secondary)
            Text("Waiting for AirCube")
                .font(.callout.weight(.medium)).foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 40)
    }
}

/// Grabs the hosting NSWindow to make the mini a translucent, always-on-top HUD:
/// floats above other apps, joins every Space, and is non-opaque so the vibrancy
/// material shows through.
struct MiniWindowConfigurator: NSViewRepresentable {
    let level: NSWindow.Level
    func makeNSView(context: Context) -> NSView {
        let view = NSView()
        DispatchQueue.main.async {
            guard let window = view.window else { return }
            window.level = level
            window.collectionBehavior.insert(.canJoinAllSpaces)
            window.isOpaque = false
            window.backgroundColor = .clear
            window.titlebarAppearsTransparent = true
            window.titleVisibility = .hidden
            window.isMovableByWindowBackground = true
            // No chrome row: the traffic lights are hidden (the HUD has its own
            // in-glass close control) and the content owns the full height.
            window.styleMask.insert(.fullSizeContentView)
            window.standardWindowButton(.closeButton)?.isHidden = true
            window.standardWindowButton(.miniaturizeButton)?.isHidden = true
            window.standardWindowButton(.zoomButton)?.isHidden = true
        }
        return view
    }
    func updateNSView(_ nsView: NSView, context: Context) {}
}
