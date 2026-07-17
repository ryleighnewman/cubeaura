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

    /// The glyph canvas fits just under the ~24pt menu bar height. The asset has
    /// the cube centered with transparent top/bottom margins, so `menuBarFill`
    /// scales the cube up within that fixed canvas to trim the margin and let the
    /// cube read a bit larger, without overflowing the bar.
    private static let menuBarSize: CGFloat = 23
    private static let menuBarFill: CGFloat = 1.18

    /// The art rect the cube is drawn into: the canvas enlarged by `menuBarFill`
    /// (a negative inset), which crops only the transparent margin.
    private static func menuBarArtRect(_ rect: NSRect) -> NSRect {
        let inset = rect.width * (1 - menuBarFill) / 2
        return rect.insetBy(dx: inset, dy: inset)
    }

    /// Sized for the system menu bar, centered vertically by the bar. Template so
    /// the menu bar tints it to match the system appearance.
    public static let menuBar: NSImage? = {
        guard let base = load() else { return nil }
        let img = NSImage(size: NSSize(width: menuBarSize, height: menuBarSize), flipped: false) { rect in
            base.draw(in: menuBarArtRect(rect))
            return true
        }
        img.isTemplate = true
        return img
    }()

    /// The raw template image for in-app use; size it with `.resizable().frame()`
    /// and tint it with `.foregroundStyle(...)`.
    public static let image: NSImage? = load()

    /// The glyph with its transparent margin trimmed by the same `menuBarFill`
    /// factor as the menu bar icon, drawn onto a high-res canvas so it stays crisp
    /// when scaled. Lets an in-app cube read a bit larger within the same frame.
    public static let tight: NSImage? = {
        guard let base = load() else { return nil }
        let px: CGFloat = 128
        let img = NSImage(size: NSSize(width: px, height: px), flipped: false) { rect in
            base.draw(in: menuBarArtRect(rect))
            return true
        }
        img.isTemplate = true
        return img
    }()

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

    /// The menu bar glyph filled with a menu-bar-legible variant of the LED color.
    /// Rendered fully opaque with a mid-deep tone (see `DeviceColor.menuBarColor`)
    /// so it stays visible on any menu bar. A non-template colored image can't
    /// auto-invert like a template one, and the bar's true luminance follows the
    /// wallpaper (not the app appearance), so a bright translucent tint could
    /// disappear on a light bar even in Dark Mode.
    @MainActor
    public static func menuBarTinted(forAQI aqi: Int) -> NSImage? {
        let key = min(max(aqi, 0), 200) / 2               // ~1 hue step; imperceptible loss
        if let cached = tintCache, cached.key == key { return cached.image }
        guard let base = load() else { return nil }
        let color = NSColor(DeviceColor.menuBarColor(forAQI: key * 2))
        let img = NSImage(size: NSSize(width: menuBarSize, height: menuBarSize), flipped: false) { rect in
            base.draw(in: menuBarArtRect(rect))
            color.set()
            rect.fill(using: .sourceAtop)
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

    /// Like `view(size:)` but with the art's transparent margin trimmed, so the
    /// cube fills more of its frame. Used where the glyph would otherwise read too
    /// small, e.g. the menu bar dropdown header.
    @ViewBuilder
    public static func filledView(size: CGFloat) -> some View {
        if let img = tight {
            Image(nsImage: img).resizable().scaledToFit().frame(width: size, height: size)
        } else {
            Image(systemName: "cube.fill").font(.system(size: size))
        }
    }
}
