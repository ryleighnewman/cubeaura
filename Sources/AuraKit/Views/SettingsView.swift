import SwiftUI

/// Settings, in the app's own Liquid Glass language: each section is a glass
/// card (matching the Dashboard), controls are modern switches and glass
/// buttons, and nothing uses the legacy grouped-form table chrome.
public struct SettingsView: View {
    @Environment(ReadingStore.self) private var store
    @AppStorage("tempUnit") private var tempUnit: TemperatureUnit = .celsius
    @AppStorage("notificationsEnabled") private var notificationsEnabled = true
    @AppStorage("visualAlarm") private var visualAlarm = true
    @AppStorage("severityColoredCharts") private var severityColoredCharts = true
    @AppStorage(AppPresence.dockKey) private var showDockIcon = true
    @AppStorage(AppPresence.menuBarKey) private var showMenuBarIcon = true
    @AppStorage("menuBarIconColored") private var menuBarIconColored = true
    /// Driven by the real login-item status, not a stored bool, so it reflects
    /// changes the user makes in System Settings > Login Items.
    @State private var launchAtLogin = LoginItem.isEnabled
    @State private var showClearConfirm = false
    @State private var selectedPort: String = ""
    @State private var ledIntensity: Double = 0.6
    @State private var readoutPeriod: Int = 1000
    @State private var showingTipJar = false
    @AppStorage(HistoryArchive.retentionKey) private var retentionDays = HistoryArchive.defaultRetentionDays
    @State private var dataFolderBytes: Int64 = 0

    public init() {}

    private static let retentionChoices: [(days: Int, label: String)] = [
        (30, "1 Month"), (182, "6 Months"), (365, "1 Year"),
        (1826, "5 Years"), (3652, "10 Years"), (0, "Forever"),
    ]

    private let periodOptions: [Int] = [500, 1000, 2000, 5000]

    /// The presets plus the device's actual cadence if it sits outside them, so
    /// the picker never silently shows (or writes back) the wrong value.
    private var cadenceOptions: [Int] {
        var o = periodOptions
        if let ms = store.deviceConfig?.readoutPeriodMs, !o.contains(ms) { o.append(ms); o.sort() }
        return o
    }

    public var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: Card.gap) {
                connectionCard
                deviceCard
                firmwareCard
                displayCard
                storageCard
                alertsCard
                scaleCard
                aboutCard
                airCubeCard
            }
            .padding(Card.paneInset)
            .frame(maxWidth: 700)
            .frame(maxWidth: .infinity)
        }
        .navigationTitle("Settings")
        .sheet(isPresented: $showingTipJar) { TipJarView() }
        .onAppear {
            refreshDataFolderSize()
            store.refreshPorts()
            selectedPort = store.portPath ?? store.suggestedPort ?? ""
            if let config = store.deviceConfig {
                ledIntensity = config.intensity
                readoutPeriod = config.readoutPeriodMs
            }
            if store.isConnected { store.requestConfig() }
            // Re-sync in case the user changed it in System Settings > Login Items.
            launchAtLogin = LoginItem.isEnabled
        }
        .onChange(of: store.deviceConfig?.intensity) { _, new in
            if let new { ledIntensity = new }
        }
        .onChange(of: store.deviceConfig?.readoutPeriodMs) { _, new in
            if let new { readoutPeriod = new }
        }
        // Icon visibility: apply the Dock change live, and keep at least one of
        // the two icons on so the app can't become unreachable.
        .onChange(of: showDockIcon) { _, show in
            AppPresence.applyDockIcon(show)
            if !show, !showMenuBarIcon { showMenuBarIcon = true }
        }
        .onChange(of: showMenuBarIcon) { _, show in
            if !show, !showDockIcon { showDockIcon = true }
        }
        .onChange(of: launchAtLogin) { _, want in
            // Apply the change; if it fails, snap the switch back to reality.
            if !LoginItem.setEnabled(want) {
                launchAtLogin = LoginItem.isEnabled
            }
        }
    }

    // MARK: - Section cards

    private var connectionCard: some View {
        settingsCard("Connection", "cable.connector") {
            HStack {
                Text("Port")
                Spacer()
                Picker("Port", selection: $selectedPort) {
                    if store.availablePorts.isEmpty {
                        Text("No ports found").tag("")
                    }
                    ForEach(store.availablePorts, id: \.self) { port in
                        Text(port).tag(port)
                    }
                }
                .labelsHidden()
                .frame(maxWidth: 340)
            }
            HStack(spacing: 10) {
                Button("Rescan") {
                    store.refreshPorts()
                    if !store.availablePorts.contains(selectedPort) {
                        selectedPort = store.portPath ?? store.suggestedPort ?? ""
                    }
                }
                .auraGlassButton()
                if store.isConnected {
                    Button("Disconnect") { store.disconnect() }
                        .auraGlassButton().tint(.red)
                } else {
                    Button("Connect") { store.connect(to: selectedPort) }
                        .auraGlassButton(prominent: true).disabled(selectedPort.isEmpty)
                }
                Spacer()
                ConnectionDot(store.connection)
                if let path = store.portPath {
                    Text(path).font(.caption.monospacedDigit())
                        .foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle)
                }
            }
        }
    }

    private var deviceCard: some View {
        settingsCard("Device", "cube") {
            VStack(alignment: .leading, spacing: 4) {
                HStack {
                    Label("LED Brightness", systemImage: "sun.max.fill")
                    Spacer()
                    Text("\(Int((ledIntensity * 100).rounded()))%")
                        .foregroundStyle(.secondary).monospacedDigit()
                }
                Slider(value: $ledIntensity, in: 0...1) { editing in
                    if !editing { store.setLEDIntensity(ledIntensity) }
                }
            }
            HStack {
                Text("Sensor Cadence")
                Spacer()
                Picker("Sensor Cadence", selection: $readoutPeriod) {
                    ForEach(cadenceOptions, id: \.self) { ms in
                        Text(ms < 1000 ? "\(ms) ms" : "\(ms / 1000) s").tag(ms)
                    }
                }
                .labelsHidden().fixedSize()
                .onChange(of: readoutPeriod) { _, new in
                    // Skip echoing a device-driven update straight back to the device.
                    guard new != store.deviceConfig?.readoutPeriodMs else { return }
                    store.setReadoutPeriod(new)
                }
            }
            HStack {
                Text("Stored History")
                Spacer()
                Text(store.deviceHistoryInfo.map { "\($0.entries) slots" } ?? "-")
                    .foregroundStyle(.secondary)
            }
            HStack(spacing: 10) {
                Button("Reload History") { store.loadDeviceHistory() }
                    .auraGlassButton()
                Button("Clear History", role: .destructive) { showClearConfirm = true }
                    .auraGlassButton()
                if store.canUndoDeviceClear {
                    Button("Undo Clear") { store.restoreClearedDeviceHistory() }
                        .auraGlassButton()
                        .help("Bring the cleared history back into the app (the cube's flash stays erased)")
                }
            }
        }
        .disabled(!store.isConnected)
        .confirmationDialog("Clear the device's stored history?",
                            isPresented: $showClearConfirm, titleVisibility: .visible) {
            Button("Clear History", role: .destructive) { store.clearDeviceHistory() }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("This erases the 7-day history on the cube's flash. The app keeps a copy you can restore with Undo, and everything recorded on this Mac is unaffected.")
        }
    }

    private var firmwareCard: some View {
        settingsCard("Firmware", "shippingbox") {
            HStack {
                Text("Latest known version")
                Spacer()
                Text(Firmware.latestKnown)
                    .foregroundStyle(.secondary).monospacedDigit()
            }
            HStack(spacing: 6) {
                Text("On your device")
                InfoButton(title: "Reading the installed version",
                           message: Firmware.installedExplanation)
                Spacer()
                Text(Firmware.installed(from: store.latest)).foregroundStyle(.secondary)
            }
            Link(destination: Firmware.releasesURL) {
                aboutLink("Firmware Releases", systemImage: "shippingbox")
            }
            Link(destination: Firmware.updateGuideURL) {
                aboutLink("How to Update", systemImage: "arrow.down.circle")
            }
            Text("Tap Firmware Releases for the live list. CubeAura shows firmware info only; it can't read or change what's on your device.")
                .font(.caption).foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private var displayCard: some View {
        settingsCard("Display", "paintbrush") {
            HStack {
                Text("Temperature Unit")
                Spacer()
                Picker("Temperature Unit", selection: $tempUnit) {
                    ForEach(TemperatureUnit.allCases) { unit in
                        Text(unit.label).tag(unit)
                    }
                }
                .pickerStyle(.segmented).labelsHidden().fixedSize()
            }
            toggleRow("Color graphs by air quality", isOn: $severityColoredCharts)
            Text("Graph lines shade green to red where values cross the quality bands. Turn off to draw each metric in its own single color.")
                .font(.caption).foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            toggleRow("Show icon in Dock", isOn: $showDockIcon)
            toggleRow("Show icon in menu bar", isOn: $showMenuBarIcon)
            Text("Hide the Dock icon to run CubeAura as a menu-bar app. One of the two stays on so the app is always reachable.")
                .font(.caption).foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            toggleRow("Color menu bar icon by air quality", isOn: $menuBarIconColored)
            Text("The menu bar cube takes the same green-to-red color the AirCube's LED shows for the live AQI.")
                .font(.caption).foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            toggleRow("Open at login", isOn: $launchAtLogin)
            Text("Start CubeAura automatically when you log in, so it's already watching the air.")
                .font(.caption).foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private var storageCard: some View {
        settingsCard("Storage", "internaldrive") {
            HStack {
                Text("Keep local history")
                Spacer()
                Picker("Keep local history", selection: $retentionDays) {
                    ForEach(Self.retentionChoices, id: \.days) { choice in
                        Text(choice.label).tag(choice.days)
                    }
                }
                .labelsHidden().fixedSize()
                .onChange(of: retentionDays) { _, days in
                    HistoryArchive.prune(retentionDays: days)
                    refreshDataFolderSize()
                }
            }
            HStack {
                Text("On disk")
                Spacer()
                Text(ByteCountFormatter.string(fromByteCount: dataFolderBytes, countStyle: .file))
                    .foregroundStyle(.secondary).monospacedDigit()
            }
            HStack {
                Button {
                    if let folder = HistoryArchive.folderURL {
                        NSWorkspace.shared.activateFileViewerSelecting([folder])
                    }
                } label: {
                    Label("Show in Finder", systemImage: "folder")
                }
                .auraGlassButton()
                Spacer()
            }
            Text("The cube's own flash keeps 7 days. CubeAura keeps recent readings at full detail plus a minute-by-minute archive (archive.csv) for the long haul: about 40 MB per year. The archive is a plain CSV that opens in Numbers or Excel.")
                .font(.caption).foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private func refreshDataFolderSize() {
        Task.detached(priority: .utility) {
            let bytes = HistoryArchive.folderSizeBytes()
            await MainActor.run { dataFolderBytes = bytes }
        }
    }

    private var alertsCard: some View {
        settingsCard("Alerts", "bell") {
            toggleRow("Notify on unhealthy air", isOn: $notificationsEnabled)
            toggleRow("Flash a visual alarm when dangerous", isOn: $visualAlarm)
            Text("The window pulses red when overall air quality reaches Unhealthy or worse.")
                .font(.caption).foregroundStyle(.secondary)
        }
    }

    private var scaleCard: some View {
        settingsCard("Air Quality Scale", "aqi.medium") {
            AirQualityLegend(.list)
            Text("Matches the AirCube's LED, which ramps green to red.")
                .font(.caption).foregroundStyle(.secondary)
        }
    }

    private var aboutCard: some View {
        settingsCard("About", "info.circle") {
            HStack(spacing: 12) {
                CubeGlyph.view(size: 30)
                    .foregroundStyle(.secondary)
                    .frame(width: 40, height: 40)
                VStack(alignment: .leading, spacing: 2) {
                    Text("CubeAura").font(.system(size: 17, weight: .semibold))
                    Text("Air quality for your AirCube")
                        .font(.subheadline).foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer()
                Text("Version 1.0").font(.caption).foregroundStyle(.tertiary)
            }
            .padding(.vertical, 4)

            Text(Copy.independenceNote)
                .font(.caption).foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)

            Button { showingTipJar = true } label: {
                HStack(spacing: 10) {
                    Image(systemName: "heart.fill").foregroundStyle(.pink.opacity(0.85)).frame(width: 20)
                    VStack(alignment: .leading, spacing: 1) {
                        Text("Donate")
                        Text(Copy.tipFundingNote)
                            .font(.caption).foregroundStyle(.secondary)
                    }
                    Spacer()
                    Image(systemName: "chevron.right").font(.caption).foregroundStyle(.tertiary)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)

            Link(destination: URL(string: "https://github.com/ryleighnewman/CubeAura")!) {
                aboutLink("Source Code on GitHub", systemImage: "chevron.left.forwardslash.chevron.right")
            }
            Link(destination: Copy.privacyPolicyURL) {
                aboutLink("Privacy Policy", systemImage: "hand.raised")
            }

            Text(Copy.copyright)
                .font(.caption2).foregroundStyle(.tertiary)
                .frame(maxWidth: .infinity, alignment: .center)
                .padding(.top, 2)
        }
    }

    /// The AirCube (the hardware this app reads - kept separate from CubeAura's
    /// own identity/source above).
    private var airCubeCard: some View {
        settingsCard("The AirCube", "globe") {
            Text("CubeAura is an independent app for the AirCube sensor by StuckAtPrototype.")
                .font(.caption).foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            Link(destination: URL(string: "https://stuckatprototype.com/products/aircube")!) {
                aboutLink("AirCube Website", systemImage: "globe")
            }
            Link(destination: URL(string: "https://github.com/StuckAtPrototype/AirCube")!) {
                aboutLink("AirCube on GitHub", systemImage: "chevron.left.forwardslash.chevron.right")
            }
            Link(destination: URL(string: "https://stuckatprototype.com/pages/air-cube-manual")!) {
                aboutLink("AirCube Manual", systemImage: "book.closed")
            }
        }
    }

    // MARK: - Building blocks

    /// One glass section card: headline label, then the section's rows.
    private func settingsCard<Content: View>(_ title: String, _ symbol: String,
                                             @ViewBuilder content: () -> Content) -> some View {
        GlassCard {
            VStack(alignment: .leading, spacing: 14) {
                Label(title, systemImage: symbol).font(.headline)
                content()
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    /// A modern settings row: label on the left, a switch on the right (the
    /// macOS 26 idiom), instead of the legacy form checkbox.
    private func toggleRow(_ title: String, isOn: Binding<Bool>) -> some View {
        HStack {
            Text(title)
            Spacer()
            Toggle(title, isOn: isOn)
                .labelsHidden().toggleStyle(.switch).controlSize(.small)
        }
    }

    /// A tappable external-link row.
    private func aboutLink(_ title: String, systemImage: String) -> some View {
        HStack(spacing: 10) {
            Image(systemName: systemImage).frame(width: 20)
            Text(title)
            Spacer()
            Image(systemName: "arrow.up.forward").font(.caption).foregroundStyle(.tertiary)
        }
        .contentShape(Rectangle())
    }
}
