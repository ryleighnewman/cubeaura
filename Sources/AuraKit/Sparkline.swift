import SwiftUI

/// Lightweight path-based mini trend line for embedding in cards.
/// Given a metric, it colors itself with the value-anchored severity ramp so
/// even the tiny graphs read "green where good, red where bad".
public struct Sparkline: View {
    private let values: [Double]
    private let color: Color
    private let filled: Bool
    private let stops: [Gradient.Stop]?
    @AppStorage("severityColoredCharts") private var severityColored = true

    public init(values: [Double], color: Color, filled: Bool = true) {
        self.values = Sparkline.downsample(values, to: 120)
        self.color = color
        self.filled = filled
        self.stops = nil
    }

    /// Severity-ramp coloring: the gradient is anchored to this sparkline's own
    /// value range, computed after downsampling so colors match what's drawn.
    /// Falls back to the metric's identity tint when ramps are turned off.
    public init(values: [Double], metric: Metric, tempUnit: TemperatureUnit = .celsius, filled: Bool = true) {
        let sampled = Sparkline.downsample(values, to: 120)
        self.values = sampled
        self.color = metric.tint
        self.filled = filled
        let lo = sampled.min() ?? 0
        let hi = sampled.max() ?? 1
        self.stops = SeverityRamp.stops(for: metric,
                                        in: SeverityRamp.paddedDomain(lo, hi, fraction: 0, floor: metric.valueFloor),
                                        tempUnit: tempUnit)
    }

    private var strokeStyle: AnyShapeStyle {
        if severityColored, let stops {
            return AnyShapeStyle(LinearGradient(stops: stops, startPoint: .bottom, endPoint: .top))
        }
        return AnyShapeStyle(color)
    }

    private var fillStyle: AnyShapeStyle {
        if severityColored, let stops {
            let dimmed = stops.map { Gradient.Stop(color: $0.color.opacity(0.22), location: $0.location) }
            return AnyShapeStyle(LinearGradient(stops: dimmed, startPoint: .bottom, endPoint: .top))
        }
        return AnyShapeStyle(LinearGradient(colors: [color.opacity(0.35), color.opacity(0.02)],
                                            startPoint: .top, endPoint: .bottom))
    }

    public var body: some View {
        GeometryReader { geo in
            let pts = points(in: geo.size)
            if pts.count >= 2 {
                ZStack {
                    if filled {
                        Path { p in
                            p.move(to: CGPoint(x: pts[0].x, y: geo.size.height))
                            for pt in pts { p.addLine(to: pt) }
                            p.addLine(to: CGPoint(x: pts[pts.count - 1].x, y: geo.size.height))
                            p.closeSubpath()
                        }
                        .fill(fillStyle)
                    }
                    Path { p in
                        p.move(to: pts[0])
                        for pt in pts.dropFirst() { p.addLine(to: pt) }
                    }
                    .stroke(strokeStyle, style: StrokeStyle(lineWidth: 2, lineCap: .round, lineJoin: .round))
                }
            }
        }
    }

    private func points(in size: CGSize) -> [CGPoint] {
        guard values.count >= 2 else { return [] }
        let lo = values.min() ?? 0
        let hi = values.max() ?? 1
        let span = max(hi - lo, 0.0001)
        let stepX = size.width / CGFloat(values.count - 1)
        return values.enumerated().map { i, v in
            CGPoint(x: CGFloat(i) * stepX,
                    y: size.height - CGFloat((v - lo) / span) * size.height)
        }
    }

    nonisolated static func downsample(_ v: [Double], to n: Int) -> [Double] {
        guard v.count > n, n > 1 else { return v }
        // Keep both endpoints so the last value (a final spike/drop) isn't hidden.
        let last = v.count - 1
        let denom = Double(n - 1)
        return (0..<n).map { i in v[min(Int((Double(i) / denom * Double(last)).rounded()), last)] }
    }
}
