import SwiftUI
import Foundation
import AppKit

/// The hero indicator: a static, softly glowing rounded cube in the air's color
/// with the AQI at its heart. No motion - lit from the upper-left with a top
/// sheen and a grounded shadow so it reads as a solid object.
public struct AuraOrb: View {
    private let color: Color
    private let display: String
    private let caption: String
    private let size: CGFloat

    public init(color: Color, value: Int, caption: String, size: CGFloat = 200) {
        self.init(color: color, display: "\(value)", caption: caption, size: size)
    }

    public init(color: Color, display: String, caption: String, size: CGFloat = 200) {
        self.color = color
        self.display = display
        self.caption = caption
        self.size = size
    }

    private var corner: CGFloat { size * 0.155 }

    /// Legible text + shadow for the fill: dark text on bright (green/yellow)
    /// bands, white on dark (orange/red).
    private var contrast: (text: Color, shadow: Color) {
        let ns = NSColor(color).usingColorSpace(.sRGB)
        let lum = ns.map { 0.2126 * $0.redComponent + 0.7152 * $0.greenComponent + 0.0722 * $0.blueComponent } ?? 0
        return lum > 0.78 ? (Color(white: 0.12), .white.opacity(0.45)) : (.white, .black.opacity(0.35))
    }

    public var body: some View {
        let s = size / 200
        let shape = RoundedRectangle(cornerRadius: corner, style: .continuous)
        let ink = contrast
        ZStack {
            // Soft ambient glow behind the glass.
            shape
                .fill(color)
                .frame(width: size, height: size)
                .blur(radius: 34 * s)
                .opacity(0.38)
                .scaleEffect(1.12)

            // A translucent glass tile in the air's color: material base with a
            // see-through tint gradient, so the window shows through the cube
            // instead of it reading as an opaque painted block.
            shape
                .fill(.ultraThinMaterial)
                .overlay(shape.fill(LinearGradient(
                    colors: [color.opacity(0.58), color.opacity(0.30)],
                    startPoint: .topLeading, endPoint: .bottomTrailing)))
                .overlay(shape.fill(LinearGradient(
                    colors: [.white.opacity(0.22), .white.opacity(0.03), .clear],
                    startPoint: .top, endPoint: .center)))
                .overlay(shape.strokeBorder(.white.opacity(0.28), lineWidth: 1))
                .frame(width: size, height: size)
                // Symmetric glow (no downward y offset) so the cube sits perfectly
                // centered in its box rather than floating toward the top.
                .shadow(color: color.opacity(0.45), radius: 16 * s)

            VStack(spacing: 2) {
                Text(display)
                    .font(.system(size: 76 * s, weight: .medium))
                    .monospacedDigit()
                    .contentTransition(.numericText())
                    .animation(.smooth(duration: 0.35), value: display)
                    .foregroundStyle(ink.text)
                    .shadow(color: ink.shadow, radius: 4)
                    .lineLimit(1)
                    .minimumScaleFactor(0.5)
                Text(caption.uppercased())
                    .font(.system(size: max(9, 10 * s), weight: .semibold))
                    .tracking(2.5)
                    .foregroundStyle(ink.text.opacity(0.9))
                    .shadow(color: ink.shadow, radius: 2)
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)
            }
            .frame(width: size * 0.82)
        }
        // Box large enough to contain the 1.12x glow so the padding around the
        // cube is equal on all four sides.
        .frame(width: size * 1.14, height: size * 1.14)
        // Decorative: the AQI it shows is already exposed by the LED scale bar,
        // so hide the orb to avoid VoiceOver announcing "dash dash" / a spelled-out
        // caption twice.
        .accessibilityHidden(true)
    }
}
