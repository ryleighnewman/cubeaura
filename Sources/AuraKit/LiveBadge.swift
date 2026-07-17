import SwiftUI

/// A quiet, static indication that the stream has stalled. No pulsing "Live"
/// badge - when readings are flowing it shows nothing at all; only when data
/// stops arriving does it surface a plain "no data · Ns" note.
public struct LiveBadge: View {
    private let lastReceived: Date
    private let cadenceMs: Int

    public init(lastReceived: Date, cadenceMs: Int?) {
        self.lastReceived = lastReceived
        self.cadenceMs = cadenceMs ?? 1000
    }

    /// Stale once three cadences (and at least 4s) pass without a reading.
    nonisolated public static func isStale(age: TimeInterval, cadenceMs: Int) -> Bool {
        age > max(4.0, Double(cadenceMs) / 1000 * 3)
    }

    nonisolated public static func ageLabel(_ age: TimeInterval) -> String {
        switch age {
        case ..<60: return "\(Int(age))s ago"
        case ..<3600: return "\(Int(age / 60))m ago"
        default: return "\(Int(age / 3600))h ago"
        }
    }

    public var body: some View {
        // Frozen for screenshots: never surface the staleness note.
        if ScreenshotMode.isOn {
            EmptyView()
        } else {
            // A periodic clock (not an animation) so the warning appears when the
            // stream stalls. Nothing is shown while data is live.
            TimelineView(.periodic(from: .now, by: 2)) { context in
                let age = context.date.timeIntervalSince(lastReceived)
                if Self.isStale(age: age, cadenceMs: cadenceMs) {
                    Text("no data · \(Self.ageLabel(age))")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                        .monospacedDigit()
                }
            }
        }
    }
}
