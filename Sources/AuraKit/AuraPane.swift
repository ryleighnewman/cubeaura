import SwiftUI

/// The app's screens, usable as a sidebar selection AND as a window value so any
/// screen can be popped out into its own window.
public enum AuraPane: String, CaseIterable, Identifiable, Hashable, Codable, Sendable {
    case dashboard, trends, recorder, deviceHistory, raw, settings

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .dashboard: "Dashboard"
        case .trends: "Data"
        case .recorder: "Recorder"
        case .deviceHistory: "Device History"
        case .raw: "Console"
        case .settings: "Settings"
        }
    }

    public var symbol: String {
        switch self {
        case .dashboard: "gauge.open.with.lines.needle.33percent"
        case .trends: "chart.xyaxis.line"
        case .recorder: "record.circle"
        case .deviceHistory: "internaldrive.fill"
        case .raw: "terminal"
        case .settings: "gearshape"
        }
    }
}

/// Renders the screen for a pane - used both inline in the split view and in
/// popped-out windows.
public struct PaneDetailView: View {
    private let pane: AuraPane
    public init(pane: AuraPane) { self.pane = pane }

    public var body: some View {
        switch pane {
        case .dashboard: DashboardView()
        case .trends: TrendsView()
        case .recorder: RecorderView()
        case .deviceHistory: DeviceHistoryView()
        case .raw: RawInspectorView()
        case .settings: SettingsView()
        }
    }
}
