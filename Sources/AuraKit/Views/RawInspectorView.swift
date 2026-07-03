import SwiftUI
import AppKit

/// Power-user screen: the device snapshot plus a live raw-serial console that
/// fills the pane, follows the newest line, and offers display options.
public struct RawInspectorView: View {
    @Environment(ReadingStore.self) private var store
    @State private var search = ""
    @State private var paused = false
    @State private var frozen: [String] = []
    @State private var frozenTotal = 0
    /// The monotonic total-appended count at the moment Clear was tapped; lines
    /// appended after this are shown. Stable across ring-buffer trims.
    @State private var clearedRawTotal = 0
    @State private var follow = true
    @State private var reverse = false
    @State private var jsonOnly = false
    @State private var scrollToken = 0
    @State private var mode: Mode = .console

    /// The Console pane shows either the live serial stream or the session log.
    enum Mode: String, CaseIterable, Identifiable {
        case console = "Console"
        case log = "Log"
        var id: String { rawValue }
    }

    public init() {}

    /// A console line with a content-stable absolute id (its position in the
    /// monotonic raw stream) so selection/scroll don't jump to the wrong line
    /// when the ring buffer trims or the list is reversed/filtered.
    private struct ConsoleLine: Identifiable, Equatable { let id: Int; let text: String }

    private var baseLines: [ConsoleLine] {
        let source = paused ? frozen : store.rawLines
        let total = paused ? frozenTotal : store.totalRawLines
        // Lines appended since Clear, capped at what the ring buffer still holds.
        let keep = min(source.count, max(0, total - clearedRawTotal))
        // Absolute index of the first kept line in the monotonic stream.
        let start = total - keep
        var result = source.suffix(keep).enumerated().map { ConsoleLine(id: start + $0.offset, text: $0.element) }
        if jsonOnly { result = result.filter { $0.text.contains("{") } }
        if !search.isEmpty { result = result.filter { $0.text.localizedCaseInsensitiveContains(search) } }
        return result
    }

    /// The lines in display order (newest last, or newest first when reversed).
    private var visibleLines: [ConsoleLine] { reverse ? baseLines.reversed() : baseLines }

    public var body: some View {
        VStack(spacing: 12) {
            devicePanel
            Group {
                switch mode {
                case .console:
                    consolePanel
                case .log:
                    // The Console/Log switcher rides inside the log's summary
                    // card, mirroring its spot in the console card's header.
                    SessionLogView(leadingAccessory: AnyView(modeSwitcher))
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .padding(16)
        .navigationTitle("Console")
    }

    // MARK: - Device panel

    private var devicePanel: some View {
        GlassCard {
            VStack(alignment: .leading, spacing: 10) {
                HStack {
                    Label("Device", systemImage: "cpu").font(.headline)
                    Spacer()
                    ConnectionDot(store.connection)
                }
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 175), alignment: .leading)],
                          alignment: .leading, spacing: 6) {
                    kv("Port", store.portPath ?? "-")
                    kv("Total readings", "\(store.totalReadings)")
                    if let c = store.deviceConfig {
                        kv("LED brightness", "\(Int((c.intensity * 100).rounded()))%")
                        kv("Cadence", "\(c.readoutPeriodMs) ms")
                    }
                    if let info = store.deviceHistoryInfo {
                        kv("Stored slots", "\(info.entries)/\(info.capacity)")
                    }
                    if let r = store.latest {
                        kv("Uptime", Fmt.uptime(r.deviceUptimeMs))
                        kv("ENS210 status", String(format: "0x%02X", r.ens210Status))
                        kv("ENS16x status", r.ens16xStatus)
                        kv("Temp °C", Fmt.two(r.temperatureC))
                        kv("Temp °F", Fmt.two(r.temperatureF))
                        kv("Humidity", "\(Fmt.two(r.humidity))%")
                        kv("eCO₂", r.display(.eco2))
                        kv("TVOC", r.display(.tvoc))
                        kv("AQI", "\(r.aqi)")
                        kv("AQI-S", "\(r.aqiS)")
                        kv("UBA", "\(r.aqiUBA)")
                    }
                }
            }
        }
    }

    private func kv(_ key: String, _ value: String) -> some View {
        HStack(spacing: 6) {
            Text(key).font(.caption).foregroundStyle(.secondary)
            Spacer(minLength: 4)
            Text(value).font(.caption.monospacedDigit())
        }
    }

    // MARK: - Console

    private var consolePanel: some View {
        GlassCard {
            VStack(alignment: .leading, spacing: 10) {
                consoleHeader
                console
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        }
    }

    /// One control size and one glass style across every control in this row,
    /// so the icon buttons, the options menu, and the field all sit at the same
    /// height with the same neutral icon color.
    private var consoleHeader: some View {
        HStack(spacing: 8) {
            // The Console/Log switcher IS the card's title: it names what's
            // shown and switches it, right where it applies.
            modeSwitcher
            Text("\(visibleLines.count)")
                .font(.caption.monospacedDigit()).foregroundStyle(.secondary)
                .padding(.horizontal, 7).padding(.vertical, 1)
                .background(.secondary.opacity(0.15), in: Capsule())
            Spacer()
            TextField("Filter…", text: $search)
                .textFieldStyle(.roundedBorder).controlSize(.small).frame(width: 150)
            Button { follow = true; scrollToken += 1 } label: {
                Image(systemName: "arrow.down.to.line")
            }
            .auraGlassButton().controlSize(.small)
            .help("Jump to latest")
            Button { togglePause() } label: {
                Image(systemName: paused ? "play.fill" : "pause.fill")
            }
            .auraGlassButton().controlSize(.small)
            .help(paused ? "Resume" : "Pause")
            Button { clearConsole() } label: { Image(systemName: "trash") }
                .auraGlassButton().controlSize(.small)
                .help("Clear")
            Button { copyLines() } label: { Image(systemName: "doc.on.doc") }
                .auraGlassButton().controlSize(.small)
                .help("Copy visible lines")
            Menu {
                Toggle("Follow latest", isOn: $follow)
                Toggle("Newest first", isOn: $reverse)
                Toggle("JSON lines only", isOn: $jsonOnly)
            } label: {
                Image(systemName: "slider.horizontal.3")
            }
            .menuStyle(.button)
            .auraGlassButton().controlSize(.small)
            .fixedSize()
            .menuIndicator(.hidden)
            .help("Display options")
        }
    }

    /// Console/Log switcher in the same glass-pill language as the toolbar tabs
    /// (replaces the legacy segmented control).
    private var modeSwitcher: some View {
        HStack(spacing: 2) {
            ForEach(Mode.allCases) { m in
                let selected = mode == m
                Button(m.rawValue) {
                    withAnimation(.smooth(duration: 0.2)) { mode = m }
                }
                .buttonStyle(.plain)
                .font(.callout.weight(selected ? .semibold : .regular))
                .foregroundStyle(selected ? .primary : .secondary)
                .padding(.horizontal, 14).padding(.vertical, 5)
                .background(selected ? AnyShapeStyle(.primary.opacity(0.12)) : AnyShapeStyle(.clear),
                            in: Capsule(style: .continuous))
                .accessibilityAddTraits(selected ? .isSelected : [])
            }
        }
        .padding(3)
        .auraGlassSurface(in: Capsule(style: .continuous))
    }

    private var console: some View {
        ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 1) {
                    ForEach(visibleLines) { line in
                        Text(line.text)
                            .font(.system(.caption, design: .monospaced))
                            .foregroundStyle(line.text.contains("{") ? Color.primary : Color.secondary)
                            .textSelection(.enabled)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .id(line.id)
                    }
                }
                .padding(8)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(Color.black.opacity(0.22), in: RoundedRectangle(cornerRadius: 10))
            .overlay {
                if visibleLines.isEmpty {
                    // "No matches" only when a filter is actually hiding lines;
                    // otherwise (fresh, paused, or just-cleared) it's "No serial data".
                    let filtering = jsonOnly || !search.isEmpty
                    ContentUnavailableView(filtering ? "No matches" : "No serial data",
                                           systemImage: "terminal")
                }
            }
            .onChange(of: store.rawLines.count) { _, _ in if follow, !paused { scrollToEdge(proxy) } }
            .onChange(of: follow) { _, on in if on { scrollToEdge(proxy) } }
            .onChange(of: reverse) { _, _ in scrollToEdge(proxy) }
            .onChange(of: scrollToken) { _, _ in scrollToEdge(proxy) }
            .onAppear { scrollToEdge(proxy) }
        }
    }

    // MARK: - Actions

    private func scrollToEdge(_ proxy: ScrollViewProxy) {
        // Newest line is first when reversed, last otherwise.
        guard let target = (reverse ? visibleLines.first : visibleLines.last)?.id else { return }
        let anchor: UnitPoint = reverse ? .top : .bottom
        DispatchQueue.main.async {
            withAnimation(.linear(duration: 0.08)) { proxy.scrollTo(target, anchor: anchor) }
        }
    }

    private func togglePause() {
        if !paused {
            frozen = store.rawLines
            frozenTotal = store.totalRawLines
        }
        paused.toggle()
    }

    private func clearConsole() {
        clearedRawTotal = paused ? frozenTotal : store.totalRawLines
    }

    private func copyLines() {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(visibleLines.map(\.text).joined(separator: "\n"), forType: .string)
    }
}
