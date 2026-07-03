import SwiftUI
import AppKit

/// Window vibrancy so the desktop shows through the window (the translucent look).
public struct VisualEffectBackground: NSViewRepresentable {
    public var material: NSVisualEffectView.Material
    public var blending: NSVisualEffectView.BlendingMode

    public init(material: NSVisualEffectView.Material = .underWindowBackground,
                blending: NSVisualEffectView.BlendingMode = .behindWindow) {
        self.material = material
        self.blending = blending
    }

    public func makeNSView(context: Context) -> NSVisualEffectView {
        let view = NSVisualEffectView()
        view.material = material
        view.blendingMode = blending
        view.state = .active
        return view
    }

    public func updateNSView(_ view: NSVisualEffectView, context: Context) {
        view.material = material
        view.blendingMode = blending
        view.state = .active
    }
}

/// Makes the hosting window translucent (non-opaque, clear background) and
/// draggable by its background - so the vibrancy behind it reveals the desktop.
public struct TranslucentWindow: NSViewRepresentable {
    public init() {}

    public func makeNSView(context: Context) -> NSView {
        let view = NSView()
        DispatchQueue.main.async {
            guard let window = view.window else { return }
            window.isOpaque = false
            window.backgroundColor = .clear
            window.titlebarAppearsTransparent = true
            window.titleVisibility = .hidden
            // Drag the window by its toolbar/title area only. Dragging by the
            // background would steal drag gestures from scrollable content (e.g.
            // the charts), so scrolling a graph moved the whole window.
            window.isMovableByWindowBackground = false
        }
        return view
    }

    public func updateNSView(_ nsView: NSView, context: Context) {}
}

public extension View {
    /// Sheet/popover background treatment. On macOS 26 the system already
    /// presents sheets in Liquid Glass, so this passes through untouched
    /// (overriding it with a custom vibrancy view would fight the system look).
    /// Pre-26 it applies the thin hud vibrancy so sheets match the glass app.
    @ViewBuilder
    func auraSheetGlass() -> some View {
        if #available(macOS 26.0, *) {
            self
        } else {
            presentationBackground {
                VisualEffectBackground(material: .hudWindow).ignoresSafeArea()
            }
        }
    }
}
