import SwiftUI
import AuraKit

@main
struct AuraApp: App {
    @State private var store = ReadingStore()
    /// Menu bar icon visibility, toggled from Settings (key shared with AppPresence).
    @AppStorage("showMenuBarIcon") private var showMenuBarIcon = true

    var body: some Scene {
        WindowGroup(id: "main") {
            ContentView()
                .environment(store)
                .frame(minWidth: 940, minHeight: 620)
        }
        .defaultSize(width: 1080, height: 740)
        .commands {
            // Reopen the main window from a menu after it has been closed. The
            // default File > New Window was suppressed, which left no menu path
            // back to the window (App Review guideline 4).
            MainWindowCommands()
            CommandMenu("View") {
                paneButton("Dashboard", "dashboard", "1")
                paneButton("Data", "trends", "2")
                paneButton("Recorder", "recorder", "3")
                paneButton("Device History", "deviceHistory", "4")
                paneButton("Console", "raw", "5")
                paneButton("Settings", "settings", "6")
                Divider()
                Button("Mini Window") { post(.auraOpenMini) }
                    .keyboardShortcut("0", modifiers: .command)
            }
            CommandMenu("Device") {
                Button("Reconnect") { post(.auraReconnect) }
                    .keyboardShortcut("r", modifiers: .command)
                Button("Disconnect") { post(.auraDisconnect) }
            }
        }

        Window("CubeAura Mini", id: "mini") {
            MiniView().environment(store)
        }
        .windowResizability(.contentSize)
        .defaultSize(width: 250, height: 400)
        .defaultPosition(.topTrailing)

        WindowGroup("Metric", id: "metric", for: Metric.self) { $metric in
            if let metric {
                MetricDetailView(metric: metric).environment(store)
            } else {
                Color.clear.frame(width: 480, height: 440)
            }
        }
        .windowResizability(.contentSize)

        WindowGroup("Screen", id: "pane", for: AuraPane.self) { $pane in
            if let pane {
                PaneDetailView(pane: pane)
                    .environment(store)
                    .frame(minWidth: 720, minHeight: 520)
                    // Match the main window's translucent glass so a popped-out
                    // pane doesn't read as an opaque panel.
                    .background(VisualEffectBackground(material: .hudWindow).ignoresSafeArea())
                    .background(TranslucentWindow())
            } else {
                Color.clear.frame(width: 720, height: 520)
            }
        }

        // isInserted: the Settings toggle adds/removes the menu bar icon live.
        MenuBarExtra(isInserted: $showMenuBarIcon) {
            MenuBarView()
                .environment(store)
                .frame(width: 320)
        } label: {
            MenuBarLabel(store: store)
        }
        .menuBarExtraStyle(.window)
    }

    private func post(_ name: Notification.Name) {
        NotificationCenter.default.post(name: name, object: nil)
    }

    @ViewBuilder
    private func paneButton(_ title: String, _ pane: String, _ key: KeyEquivalent) -> some View {
        Button(title) { NotificationCenter.default.post(name: .auraSelectPane, object: pane) }
            .keyboardShortcut(key, modifiers: .command)
    }
}

/// Puts a "CubeAura Window" item where File > New Window normally sits, so the
/// main window can always be reopened from the menu bar after it is closed. A
/// notification cannot do this because a closed window has no view to receive
/// it, so the command opens the window directly by id.
private struct MainWindowCommands: Commands {
    @Environment(\.openWindow) private var openWindow
    var body: some Commands {
        CommandGroup(replacing: .newItem) {
            Button("CubeAura Window") { openWindow(id: "main") }
                .keyboardShortcut("n", modifiers: .command)
        }
    }
}
