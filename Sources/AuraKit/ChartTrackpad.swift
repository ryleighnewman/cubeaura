import SwiftUI
import AppKit

/// Adds trackpad two-finger horizontal scroll (pan) and pinch (zoom) to a chart
/// without disturbing its mouse-based hover and drag-to-select. A transparent
/// marker view supplies the plot's window-space rect; a local event monitor
/// routes scroll/magnify events that land inside that rect to the callbacks and
/// leaves everything else (vertical page scrolling, clicks) untouched.
public extension View {
    func chartTrackpad(onPan: @escaping (CGFloat) -> Void,
                       onZoom: @escaping (CGFloat, CGFloat) -> Void,
                       onEnded: @escaping () -> Void = {}) -> some View {
        background(TrackpadCatcher(onPan: onPan, onZoom: onZoom, onEnded: onEnded))
    }
}

private struct TrackpadCatcher: NSViewRepresentable {
    let onPan: (CGFloat) -> Void
    let onZoom: (CGFloat, CGFloat) -> Void
    let onEnded: () -> Void

    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeNSView(context: Context) -> MarkerView {
        let v = MarkerView()
        context.coordinator.view = v
        context.coordinator.sync(onPan, onZoom, onEnded)
        context.coordinator.install()
        return v
    }

    func updateNSView(_ nsView: MarkerView, context: Context) {
        context.coordinator.sync(onPan, onZoom, onEnded)
    }

    static func dismantleNSView(_ nsView: MarkerView, coordinator: Coordinator) {
        coordinator.remove()
    }

    /// Mouse-transparent: clicks, hover and drag pass straight through to the
    /// SwiftUI selection overlay beneath. Only used as a coordinate reference.
    final class MarkerView: NSView {
        override func hitTest(_ point: NSPoint) -> NSView? { nil }
    }

    /// All access happens on the main thread (SwiftUI representable callbacks and
    /// AppKit event dispatch), so @unchecked Sendable is the honest escape hatch.
    final class Coordinator: @unchecked Sendable {
        weak var view: MarkerView?
        var onPan: (CGFloat) -> Void = { _ in }
        var onZoom: (CGFloat, CGFloat) -> Void = { _, _ in }
        var onEnded: () -> Void = {}
        private var monitor: Any?

        func sync(_ pan: @escaping (CGFloat) -> Void,
                  _ zoom: @escaping (CGFloat, CGFloat) -> Void,
                  _ ended: @escaping () -> Void) {
            onPan = pan; onZoom = zoom; onEnded = ended
        }

        func install() {
            remove()
            monitor = NSEvent.addLocalMonitorForEvents(matching: [.scrollWheel, .magnify]) { [weak self] event in
                guard let self else { return event }
                let loc = event.locationInWindow
                // The plot rect (window coords) is read on the main actor, which
                // is where local monitors fire; only Sendable values cross out.
                let info: (rect: CGRect, win: Int)? = MainActor.assumeIsolated {
                    guard let view = self.view, let window = view.window else { return nil }
                    return (view.convert(view.bounds, to: nil), window.windowNumber)
                }
                guard let info, event.windowNumber == info.win, info.rect.contains(loc) else { return event }

                switch event.type {
                case .scrollWheel:
                    // Only claim clearly-horizontal scrolls; vertical scrolls keep
                    // scrolling the page behind the chart.
                    guard abs(event.scrollingDeltaX) > abs(event.scrollingDeltaY),
                          event.scrollingDeltaX != 0 else { return event }
                    let dx = event.scrollingDeltaX
                    let ended = event.phase == .ended || event.momentumPhase == .ended
                    MainActor.assumeIsolated { self.onPan(dx); if ended { self.onEnded() } }
                    return nil
                case .magnify:
                    let frac = info.rect.width > 0 ? max(0, min(1, (loc.x - info.rect.minX) / info.rect.width)) : 0.5
                    let mag = event.magnification
                    let ended = event.phase == .ended
                    MainActor.assumeIsolated { self.onZoom(mag, frac); if ended { self.onEnded() } }
                    return nil
                default:
                    return event
                }
            }
        }

        func remove() {
            if let monitor { NSEvent.removeMonitor(monitor) }
            monitor = nil
        }
    }
}

/// Pan/zoom math for a time window over a fixed data span. Pure and testable.
public enum ChartWindow {
    /// Shift `domain` by `seconds`, clamped so it stays within `bounds`.
    public static func panned(_ domain: ClosedRange<Date>, by seconds: TimeInterval,
                              within bounds: ClosedRange<Date>) -> ClosedRange<Date> {
        let width = domain.upperBound.timeIntervalSince(domain.lowerBound)
        var start = domain.lowerBound.addingTimeInterval(seconds)
        let minStart = bounds.lowerBound
        let maxStart = max(bounds.lowerBound, bounds.upperBound.addingTimeInterval(-width))
        start = min(max(start, minStart), maxStart)
        return start...start.addingTimeInterval(width)
    }

    /// Scale `domain`'s width by `factor` (0.5 = zoom in 2x) anchored at
    /// `anchorFraction` (0 = left edge, 1 = right edge), clamped to a sane range
    /// and to `bounds`.
    public static func zoomed(_ domain: ClosedRange<Date>, factor: Double,
                              anchorFraction: Double, within bounds: ClosedRange<Date>,
                              minWidth: TimeInterval = 10) -> ClosedRange<Date> {
        let total = max(bounds.upperBound.timeIntervalSince(bounds.lowerBound), minWidth)
        let width = domain.upperBound.timeIntervalSince(domain.lowerBound)
        let newWidth = min(max(width * factor, minWidth), total)
        let anchorTime = domain.lowerBound.addingTimeInterval(width * anchorFraction)
        var start = anchorTime.addingTimeInterval(-newWidth * anchorFraction)
        let maxStart = max(bounds.lowerBound, bounds.upperBound.addingTimeInterval(-newWidth))
        start = min(max(start, bounds.lowerBound), maxStart)
        return start...start.addingTimeInterval(newWidth)
    }
}
