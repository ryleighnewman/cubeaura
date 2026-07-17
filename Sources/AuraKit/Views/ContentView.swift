import SwiftUI
import Combine
import AppKit

/// Root window: a standard (system-rounded) translucent window with the screen
/// tabs living in the unified toolbar (top navigation, no sidebar template).
public struct ContentView: View {
    @Environment(ReadingStore.self) private var store
    @Environment(\.openWindow) private var openWindow
    @AppStorage("visualAlarm") private var visualAlarm = true
    @State private var selection: AuraPane = .dashboard
    @State private var showGlossary = false
    /// Pops when a previously connected cube drops, offering the same connect
    /// controls as first launch. Dismissible - the last data stays readable.
    @State private var showDisconnected = false

    public init() {}

    private var warningActive: Bool {
        // Only warn about live, real air: not while disconnected (the last reading
        // lingers on screen) and not during sensor warm-up.
        guard visualAlarm, store.isConnected, let r = store.latest, !r.isWarmingUp else { return false }
        return AirQuality.overall(r) >= .unhealthy
    }

    public var body: some View {
        PaneDetailView(pane: selection)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            // Rest scroll content below the toolbar (macOS 26's transparent
            // titlebar otherwise lets the first card sit under the traffic
            // lights); scrolling still carries content up into the fade.
            .contentMargins(.top, 10, for: .scrollContent)
            // Frosted fade under the toolbar so content scrolling up dissolves
            // instead of colliding with the title/tabs. Needed on every macOS
            // version: this window's transparent custom titlebar opts out of the
            // system's own scroll-edge effect, so without this the top elements
            // sit naked over moving content.
            .overlay(alignment: .top) { topScrollFade }
            // The thinnest standard vibrancy material, so the desktop shows
            // through and the whole app reads as translucent glass.
            .background(VisualEffectBackground(material: .hudWindow).ignoresSafeArea())
            .background(TranslucentWindow())
            .toolbar {
                // The tab strip draws its OWN capsule (system glass hidden): the
                // system container pads more horizontally than vertically, so the
                // selected pill's curve could never sit concentric with the
                // container's. A uniform 3pt inset makes inner radius = outer
                // radius - inset, i.e. the edges finally match.
                if #available(macOS 26.0, *) {
                    ToolbarItem(placement: .principal) { tabStrip }
                        .sharedBackgroundVisibility(.hidden)
                } else {
                    ToolbarItem(placement: .principal) { tabStrip }
                }
                // Connection status doubles as the connect control: tapping the
                // pill while disconnected or failed retries, so no separate
                // connect button is needed.
                ToolbarItem(placement: .primaryAction) {
                    ConnectionDot(store.connection)
                        // Equal leading/trailing so the dot + label reads centered
                        // in its toolbar slot (was 9/12, which sat a touch left).
                        .padding(.leading, 12)
                        .padding(.trailing, 12)
                        .padding(.vertical, 4)
                        .contentShape(Rectangle())
                        .onTapGesture {
                            switch store.connection {
                            case .disconnected, .failed: reconnect()
                            case .connected, .connecting: break
                            }
                        }
                        .help(store.isConnected ? "Connection status" : "Connect")
                }
                // Break the glass grouping so the pop-out is a separate pill.
                if #available(macOS 26.0, *) {
                    ToolbarSpacer(.fixed, placement: .primaryAction)
                }
                ToolbarItem(placement: .primaryAction) {
                    Button { openWindow(id: "mini") } label: {
                        Image(systemName: "macwindow.on.rectangle")
                    }
                    .help("Mini window")
                    .accessibilityLabel("Mini window")
                }
                ToolbarItem(placement: .primaryAction) {
                    Button { showGlossary.toggle() } label: {
                        Image(systemName: "questionmark.circle")
                    }
                    .help("What the numbers mean")
                    .accessibilityLabel("What the numbers mean")
                    .popover(isPresented: $showGlossary, arrowEdge: .bottom) {
                        GlossaryView()
                    }
                }
            }
            .onAppear {
                // Connecting is handled continuously by the store's device watch.
                AlertManager.shared.requestAuthorization()
                AppPresence.applyPersistedDockIcon()
                autoLoadDeviceHistory()
            }
            .onChange(of: store.latest) { _, newValue in
                if let newValue { AlertManager.shared.evaluate(newValue) }
            }
            // A previously connected cube dropping pops the connect panel; a
            // successful reconnect (from any path) dismisses it.
            .onChange(of: store.isConnected) { was, isNow in
                if was, !isNow { showDisconnected = true }
                if isNow { showDisconnected = false; autoLoadDeviceHistory() }
            }
            .sheet(isPresented: $showDisconnected) { disconnectedSheet }
            .warningBorder(active: warningActive,
                           color: store.latest.map { AirQuality.overall($0).color } ?? .red)
            .onReceive(NotificationCenter.default.publisher(for: .auraSelectPane)) { note in
                if let raw = note.object as? String, let pane = AuraPane(rawValue: raw) { selection = pane }
            }
            .onReceive(NotificationCenter.default.publisher(for: .auraOpenMini)) { _ in openWindow(id: "mini") }
            .onReceive(NotificationCenter.default.publisher(for: .auraReconnect)) { _ in reconnect() }
            .onReceive(NotificationCenter.default.publisher(for: .auraDisconnect)) { _ in store.disconnect() }
            // Flush history and sessions on quit so the last unsaved readings
            // (fewer than the periodic-save threshold) aren't lost.
            .onReceive(NotificationCenter.default.publisher(for: NSApplication.willTerminateNotification)) { _ in
                // Synchronous flush: the async persist would race process exit.
                store.flushOnQuit()
            }
    }

    /// The "device is not connected" pop-up: the same connect controls as first
    /// launch, in a closable sheet so the last readings stay browsable behind it.
    private var disconnectedSheet: some View {
        VStack(spacing: 14) {
            ZStack {
                Circle().fill(Color.secondary.opacity(0.12)).frame(width: 60, height: 60)
                CubeGlyph.view(size: 32).foregroundStyle(.secondary)
            }
            Text("AirCube Disconnected").font(.title3.weight(.semibold))
            Text("The cube stopped responding or was unplugged. Plug it back in, or pick it up again below.")
                .font(.callout).foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
            switch store.connection {
            case .connecting:
                ProgressView().controlSize(.small)
                Text("Connecting…").font(.caption).foregroundStyle(.secondary)
            default:
                HStack(spacing: 10) {
                    Button("Rescan") { store.refreshPorts() }
                        .auraGlassButton()
                    if let port = store.suggestedPort ?? store.portPath {
                        Button("Connect") { store.connect(to: port) }
                            .auraGlassButton(prominent: true)
                    }
                }
            }
            Button("Close") { showDisconnected = false }
                .buttonStyle(.plain).foregroundStyle(.secondary)
                .keyboardShortcut(.cancelAction)
                .padding(.top, 2)
        }
        .padding(26)
        .frame(width: 340)
        .auraSheetGlass()
    }

    /// A soft frosted gradient pinned under the toolbar. It fully frosts the very
    /// top and fades to clear, so content scrolling up melts into the title area
    /// rather than showing hard edges behind the translucent tabs.
    private var topScrollFade: some View {
        // Use ultraThinMaterial, NOT regularMaterial: the window's own vibrancy is
        // light (.hudWindow), so a heavier material sat on top of it as a darker
        // slab whose fade-out read as a seam line right under the toolbar. The
        // thin material is the same weight as the glass, so it just softens the
        // top and dissolves to nothing with no visible edge. A gentle ease with
        // no opaque plateau keeps it seamless from the very top down to clear.
        Rectangle()
            .fill(.ultraThinMaterial)
            .mask(
                LinearGradient(stops: [
                    .init(color: .black, location: 0.0),
                    .init(color: .black.opacity(0.85), location: 0.32),
                    .init(color: .black.opacity(0.4), location: 0.66),
                    .init(color: .clear, location: 1.0),
                ], startPoint: .top, endPoint: .bottom)
            )
            .frame(height: 94)
            .frame(maxWidth: .infinity)
            .ignoresSafeArea(edges: .top)
            .allowsHitTesting(false)
    }

    /// The pane switcher in its own tight capsule. A uniform 3pt inset around
    /// 28pt-tall pills gives container radius 17 and pill radius 14: exactly
    /// concentric, so the selected pill's edge follows the container's edge.
    @ViewBuilder private var tabStrip: some View {
        let strip = HStack(spacing: 2) {
            ForEach(AuraPane.allCases) { tab($0) }
        }
        .padding(3)
        .fixedSize()
        if #available(macOS 26.0, *) {
            strip.glassEffect(.regular, in: Capsule(style: .continuous))
        } else {
            strip
                .background(.regularMaterial, in: Capsule(style: .continuous))
                .overlay(Capsule(style: .continuous).strokeBorder(.white.opacity(0.08), lineWidth: 0.5))
        }
    }

    private func tab(_ pane: AuraPane) -> some View {
        let selected = pane == selection
        return Button {
            withAnimation(.snappy(duration: 0.25)) { selection = pane }
        } label: {
            // The selected tab expands to show its name; the pill stays a
            // 28pt-tall capsule (radius 14) at ANY width, so it remains exactly
            // concentric with the strip's capsule regardless of the label. Snug
            // padding keeps the expanded pill from reading as too wide.
            HStack(spacing: 5) {
                Image(systemName: pane.symbol)
                    .font(.subheadline.weight(.medium))
                    .frame(width: 16)
                if selected {
                    Text(pane.title)
                        .font(.subheadline.weight(.semibold))
                        .fixedSize()
                        .transition(.opacity)
                }
            }
            .frame(height: 28)
            .padding(.horizontal, 9)
            .foregroundStyle(selected ? Color.accentColor : Color.secondary)
            .background {
                Capsule(style: .continuous)
                    .fill(Color.accentColor.opacity(selected ? 0.16 : 0.0))
            }
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .focusEffectDisabled()
        .help(pane.title)
        .contextMenu {
            Button { openWindow(value: pane) } label: {
                Label("Open in New Window", systemImage: "macwindow.badge.plus")
            }
        }
    }

    private func reconnect() {
        if let port = store.suggestedPort ?? store.portPath { store.connect(to: port) }
    }

    /// Pull the cube's stored history automatically once it connects, so the
    /// On-Device Storage graphs fill in without the user tapping "Load". Runs
    /// once per session (guarded on empty + not-already-loading), a beat after
    /// connecting so the live stream settles first.
    private func autoLoadDeviceHistory() {
        guard store.isConnected, store.deviceHistory.isEmpty, !store.historyLoading else { return }
        Task {
            try? await Task.sleep(for: .seconds(3))
            if store.isConnected, store.deviceHistory.isEmpty, !store.historyLoading {
                store.loadDeviceHistory()
            }
        }
    }
}
