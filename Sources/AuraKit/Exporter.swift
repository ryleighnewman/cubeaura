import Foundation
import AppKit

/// Centralized file writing for exports so a failed write (disk full, read-only
/// volume, permissions) surfaces an alert instead of being silently swallowed by
/// `try?`. macOS NSAlert keeps the call site a one-liner with no per-view state.
public enum Exporter {
    @MainActor
    public static func write(_ data: Data, to url: URL, what: String = "file") {
        do {
            try data.write(to: url, options: .atomic)
        } catch {
            showFailure(what, error)
        }
    }

    @MainActor
    public static func writeString(_ string: String, to url: URL, what: String = "file") {
        do {
            try string.write(to: url, atomically: true, encoding: .utf8)
        } catch {
            showFailure(what, error)
        }
    }

    @MainActor
    private static func showFailure(_ what: String, _ error: Error) {
        showFailure(what, message: error.localizedDescription)
    }

    /// Surface a save/export failure with a custom message. Shared so non-write
    /// failures (a recording that couldn't persist, a chart image that wouldn't
    /// render) reuse the same alert instead of failing silently.
    @MainActor
    public static func showFailure(_ what: String, message: String) {
        let alert = NSAlert()
        alert.messageText = "Couldn't save the \(what)"
        alert.informativeText = message
        alert.alertStyle = .warning
        alert.addButton(withTitle: "OK")
        alert.runModal()
    }
}
