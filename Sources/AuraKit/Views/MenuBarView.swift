import SwiftUI
import AppKit

/// Compact glanceable panel shown from the menu-bar extra, in the same design
/// language as YapToText's menu bar: brand header with a translucent action
/// pill, inner-well tiles, and a quiet icon-only footer.
public struct MenuBarView: View {
    @Environment(ReadingStore.self) private var store
    @Environment(\.openWindow) private var openWindow
    @AppStorage("tempUnit") private var tempUnit: TemperatureUnit = .celsius

    public init() {}

    public var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            header
            readingSection
            metricWells
            quickActions
            Divider()
            footer
        }
        .padding(12)
        .frame(width: 320)
        .symbolRenderingMode(.hierarchical)
        .focusEffectDisabled()   // nothing pre-selected when the popover opens
    }

    // MARK: Header (brand + the one action that matters)

    private var header: some View {
        HStack(spacing: 8) {
            CubeGlyph.filledView(size: 26)
                .foregroundStyle(Color.accentColor.opacity(0.85))
                .accessibilityHidden(true)
            Text("CubeAura").font(.headline)
            Spacer()
            switch store.connection {
            case .connected:
                circleControl("cable.connector.slash", "Disconnect", tint: .secondary) {
                    store.disconnect()
                }
            case .connecting:
                ProgressView().controlSize(.small)
            case .disconnected, .failed:
                connectPill
            }
        }
    }

    /// A circular icon control, matching YapToText's transport controls.
    private func circleControl(_ symbol: String, _ help: String, tint: Color,
                               action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(tint)
                .frame(width: 28, height: 28)
                .background(Circle().fill(Color.secondary.opacity(0.14)))
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .help(help)
        .accessibilityLabel(help)
    }

    /// Compact, translucent connect control beside the title: accent at reduced
    /// opacity so the frosted popover shows through.
    private var connectPill: some View {
        let port = store.suggestedPort
        return Button {
            if let port { store.connect(to: port) }
        } label: {
            HStack(spacing: 5) {
                Image(systemName: "cable.connector")
                    .font(.system(size: 10, weight: .semibold))
                Text("Connect")
                    .font(.caption.weight(.semibold))
            }
            .foregroundStyle(.white)
            .padding(.horizontal, 11).padding(.vertical, 6)
            .background(Color.accentColor.opacity(0.72), in: Capsule())
            .overlay(Capsule().stroke(.white.opacity(0.25), lineWidth: 0.5))
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .disabled(port == nil)
        .opacity(port == nil ? 0.45 : 1)
        .help(port == nil ? "Plug in the AirCube first" : "Connect to the AirCube")
    }

    // MARK: Reading (verdict, scale, insight)

    @ViewBuilder
    private var readingSection: some View {
        if let reading = store.latest {
            let v = reading.verdict
            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    Image(systemName: reading.isWarmingUp ? "hourglass" : AirQuality.overall(reading).sfSymbol)
                        .foregroundStyle(v.color.opacity(0.85))
                    Text(v.label)
                        .font(.title3.weight(.semibold))
                        .foregroundStyle(v.color.soft)
                    Spacer()
                    if !reading.isWarmingUp {
                        Text("AQI \(reading.aqi)")
                            .font(.title3.weight(.semibold).monospacedDigit())
                    }
                }
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(reading.isWarmingUp ? "Air quality: \(v.label)"
                                                        : "Air quality: \(v.label), AQI \(reading.aqi)")

                LEDScaleBar(aqi: reading.aqi, showMarker: !reading.isWarmingUp)

                Text(InsightBanner.insight(for: reading).message)
                    .font(.caption).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        } else {
            Text("No data yet. Plug in the AirCube to start reading.")
                .font(.caption).foregroundStyle(.tertiary)
        }
    }

    // MARK: Metric wells (the four live numbers, as inner-well tiles)

    @ViewBuilder
    private var metricWells: some View {
        if let reading = store.latest {
            LazyVGrid(columns: [GridItem(.flexible(), spacing: 8), GridItem(.flexible())],
                      spacing: 8) {
                metricWell("thermometer.medium", "Temp",
                           "\(Fmt.one(reading.temperature(in: tempUnit)))\(tempUnit.symbol)")
                metricWell("humidity", "Humidity", "\(Fmt.one(reading.humidity))%")
                metricWell("carbon.dioxide.cloud.fill", "eCO₂", reading.display(.eco2))
                metricWell("aqi.medium", "TVOC", reading.display(.tvoc))
            }
        }
    }

    private func metricWell(_ icon: String, _ label: String, _ value: String) -> some View {
        HStack(spacing: 7) {
            Image(systemName: icon)
                .font(.caption)
                .foregroundStyle(Color.accentColor.opacity(0.85))
                .frame(width: 16)
            VStack(alignment: .leading, spacing: 1) {
                Text(label.uppercased()).font(.system(size: 9, weight: .medium))
                    .foregroundStyle(.secondary).lineLimit(1)
                Text(value).font(.callout.weight(.semibold)).monospacedDigit().lineLimit(1)
            }
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 10).padding(.vertical, 7)
        .background(Color.secondary.opacity(0.06),
                    in: RoundedRectangle(cornerRadius: 11, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 11, style: .continuous)
            .stroke(Color.secondary.opacity(0.12), lineWidth: 0.5))
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(label): \(value)")
    }

    // MARK: Quick actions (square buttons, YapToText style)

    private var quickActions: some View {
        HStack(spacing: 8) {
            squareButton("Mini window", "macwindow.on.rectangle") {
                openWindow(id: "mini")
            }
            squareButton("Data", "chart.xyaxis.line") {
                openMain(pane: "trends")
            }
            squareButton("Recorder", "record.circle") {
                openMain(pane: "recorder")
            }
        }
    }

    private func squareButton(_ title: String, _ icon: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            VStack(spacing: 6) {
                Image(systemName: icon).font(.system(size: 18))
                    .foregroundStyle(Color.accentColor.opacity(0.85))
                Text(title).font(.system(size: 10)).foregroundStyle(.secondary)
                    .lineLimit(1).minimumScaleFactor(0.8)
            }
            .frame(maxWidth: .infinity).frame(height: 62)
            .background(Color.secondary.opacity(0.06),
                        in: RoundedRectangle(cornerRadius: 11, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 11, style: .continuous)
                .stroke(Color.secondary.opacity(0.12), lineWidth: 0.5))
            .contentShape(RoundedRectangle(cornerRadius: 11))
        }
        .buttonStyle(.plain)
        .help(title)
    }

    // MARK: Footer (quiet icon actions)

    private var footer: some View {
        HStack(spacing: 16) {
            Button {
                NSApplication.shared.terminate(nil)
            } label: {
                Image(systemName: "power").foregroundStyle(.secondary)
            }
            .buttonStyle(.plain).help("Quit CubeAura")
            Button {
                openMain(pane: "settings")
            } label: {
                Image(systemName: "heart.fill").foregroundStyle(.pink.opacity(0.85))
            }
            .buttonStyle(.plain).help("Support CubeAura")
            Spacer()
            iconButton("macwindow", "Open CubeAura") { openMain(pane: nil) }
            iconButton("gearshape", "Settings") { openMain(pane: "settings") }
        }
        .font(.body)
    }

    // MARK: Helpers

    private func iconButton(_ symbol: String, _ help: String, action: @escaping () -> Void) -> some View {
        Button(action: action) { Image(systemName: symbol).foregroundStyle(.secondary) }
            .buttonStyle(.plain).help(help).accessibilityLabel(help)
    }

    /// Bring the main window forward (reopening it if closed) and optionally
    /// switch it to a pane.
    private func openMain(pane: String?) {
        openWindow(id: "main")
        NSApp.activate(ignoringOtherApps: true)
        for window in NSApp.windows where window.canBecomeMain {
            window.makeKeyAndOrderFront(nil)
        }
        if let pane {
            NotificationCenter.default.post(name: .auraSelectPane, object: pane)
        }
    }
}

/// Live menu-bar label: the cube glyph plus the current AQI. When "Color menu
/// bar icon by air quality" is on (the default), the glyph and number take the
/// device's exact LED ramp color for the live AQI, so the menu bar shows the
/// same green-to-red the cube itself does. Warming up or disconnected falls
/// back to the neutral template glyph.
public struct MenuBarLabel: View {
    private let store: ReadingStore
    @AppStorage("menuBarIconColored") private var colored = true
    public init(store: ReadingStore) { self.store = store }

    public var body: some View {
        if let r = store.latest, !r.isWarmingUp {
            if colored, let tinted = CubeGlyph.menuBarTinted(forAQI: r.aqi) {
                Label {
                    Text("\(r.aqi)").foregroundStyle(DeviceColor.menuBarColor(forAQI: r.aqi))
                } icon: {
                    Image(nsImage: tinted)
                }
            } else if let g = CubeGlyph.menuBar {
                Label { Text("\(r.aqi)") } icon: { Image(nsImage: g) }
            } else {
                Label("\(r.aqi)", systemImage: "cube.fill")
            }
        } else if let g = CubeGlyph.menuBar {
            Image(nsImage: g)
        } else {
            Image(systemName: "cube.fill")
        }
    }
}
