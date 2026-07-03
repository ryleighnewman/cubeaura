import SwiftUI

public extension Color {
    /// Colored ink for text and icons: slightly translucent so accent colors
    /// read as tinted rather than solid blocks. Chart fills, gradients, and
    /// the LED scale stay at full strength; this is only for glyphs and labels.
    var soft: Color { opacity(0.85) }
}

public extension Severity {
    /// Semantic color for the band. The AirCube's LED only ramps green → red
    /// (it never shows purple or brown, even in genuinely terrible air), so the
    /// app stays in that same family: the two worst bands are deep reds rather
    /// than off-hue colors, keeping the on-screen scale honest to the hardware.
    var color: Color {
        switch self {
        case .good:          return .green
        case .moderate:      return .yellow
        case .sensitive:     return .orange
        case .unhealthy:     return .red
        case .veryUnhealthy: return Color(red: 0.78, green: 0.10, blue: 0.10)
        case .hazardous:     return Color(red: 0.52, green: 0.03, blue: 0.03)
        }
    }

    /// Diagonal gradient used for gauges and accent fills.
    var gradient: LinearGradient {
        LinearGradient(
            colors: [color.opacity(0.80), color],
            startPoint: .topLeading,
            endPoint: .bottomTrailing
        )
    }
}
