import SwiftUI
import AppKit

/// The app's cube brand mark. Loaded from the bundled glyph PNG and flagged as a
/// template image so the system tints it correctly in the menu bar and the app
/// tints it to match surrounding text. Falls back to an SF Symbol when the
/// resource isn't in the bundle (e.g. running via `swift run` without assembling
/// the .app), so the UI never shows a blank.
public enum CubeGlyph {
    /// A fresh template NSImage from the bundle. Independent instance per call so
    /// a caller can resize it without mutating a shared, cached copy.
    private static func load() -> NSImage? {
        guard let url = Bundle.main.url(forResource: "CubeGlyph", withExtension: "png"),
              let img = NSImage(contentsOf: url) else { return nil }
        img.isTemplate = true
        return img
    }

    /// Sized for the system menu bar. The glyph asset now has the cube centered
    /// with equal top/bottom margins, so a plain square image, centered by the
    /// menu bar, sits perfectly vertically centered. Template so the menu bar
    /// tints it to match the system appearance.
    public static let menuBar: NSImage? = {
        guard let img = load() else { return nil }
        img.size = NSSize(width: 23, height: 23)   // sized just under the 24pt menu bar height
        return img
    }()

    /// The raw template image for in-app use; size it with `.resizable().frame()`
    /// and tint it with `.foregroundStyle(...)`.
    public static let image: NSImage? = load()

    /// The menu bar glyph filled with the live LED ramp color for an AQI.
    /// Non-template on purpose: template images are always tinted by the
    /// system, so carrying the air-quality color needs a pre-colorized copy.
    ///
    /// CACHED, and the AQI is quantized before rendering: readings arrive every
    /// second, and returning a brand-new NSImage each time made SwiftUI rebuild
    /// the status item continuously, which swallowed clicks (the menu bar menu
    /// stopped opening). Reusing the same instance until the color meaningfully
    /// changes keeps the status item stable and clickable.
    @MainActor private static var tintCache: (key: Int, image: NSImage)?

    @MainActor
    public static func menuBarTinted(forAQI aqi: Int) -> NSImage? {
        let key = min(max(aqi, 0), 200) / 2   // ~1 hue step; imperceptible loss
        if let cached = tintCache, cached.key == key { return cached.image }
        guard let base = load() else { return nil }
        base.size = NSSize(width: 23, height: 23)
        let color = NSColor(DeviceColor.color(forAQI: key * 2))
        // Two passes: first a fully colored glyph, then that image drawn at a
        // reduced fraction so the WHOLE glyph is translucent. Tinting with an
        // alpha color instead lets the dark base art bleed through the tint,
        // which looks identical to the solid version.
        let colored = NSImage(size: base.size, flipped: false) { rect in
            base.draw(in: rect)
            color.set()
            rect.fill(using: .sourceAtop)
            return true
        }
        let img = NSImage(size: base.size, flipped: false) { rect in
            colored.draw(in: rect, from: .zero, operation: .sourceOver, fraction: 0.82)
            return true
        }
        img.isTemplate = false
        tintCache = (key, img)
        return img
    }

    /// The glyph at a given point size, tinted by the surrounding foreground
    /// style, or an SF Symbol fallback if the asset is missing.
    @ViewBuilder
    public static func view(size: CGFloat) -> some View {
        if let img = image {
            Image(nsImage: img).resizable().scaledToFit().frame(width: size, height: size)
        } else {
            Image(systemName: "cube.fill").font(.system(size: size))
        }
    }
}
