import Foundation

/// Freezes the app on its loaded data for taking screenshots: no serial
/// connection is opened, no new readings are ingested, no pruning runs, and the
/// staleness badges are hidden, so the dashboard holds a stable, connected
/// looking snapshot. Toggled by a `.freeze` sentinel file in the app's data
/// folder (create it to freeze, delete it to return to live mode). Evaluated
/// once at launch.
public enum ScreenshotMode {
    public static let isOn: Bool = {
        guard let folder = HistoryArchive.folderURL else { return false }
        return FileManager.default.fileExists(atPath: folder.appendingPathComponent(".freeze").path)
    }()
}
