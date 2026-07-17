import SwiftUI

/// A horizontal AQI scale painted with the AirCube's exact LED hue ramp
/// (green at 0 to red at 200+), with a marker at the current value. Gives the
/// big AQI number its context: where on the device's own scale the air sits.
public struct LEDScaleBar: View {
    private let aqi: Int
    private let showMarker: Bool

    public init(aqi: Int, showMarker: Bool = true) {
        self.aqi = aqi
        self.showMarker = showMarker
    }

    /// Position of an AQI value along the bar (0...1, saturating at 200).
    nonisolated public static func fraction(forAQI aqi: Int) -> Double {
        min(max(Double(aqi), 0), 200) / 200
    }

    /// The LED ramp sampled at even steps so the gradient matches the firmware
    /// mapping (which is linear in hue, not in RGB).
    private static let rampColors: [Color] = stride(from: 0, through: 200, by: 20)
        .map { DeviceColor.color(forAQI: $0) }

    public var body: some View {
        VStack(spacing: 2) {
            GeometryReader { geo in
                ZStack(alignment: .leading) {
                    Capsule()
                        .fill(LinearGradient(colors: Self.rampColors,
                                             startPoint: .leading, endPoint: .trailing))
                        .opacity(showMarker ? 0.75 : 0.3)
                    if showMarker {
                        Circle()
                            .fill(DeviceColor.color(forAQI: aqi))
                            .overlay(Circle().strokeBorder(.white, lineWidth: 2))
                            .frame(width: 14, height: 14)
                            .shadow(color: .black.opacity(0.35), radius: 2, y: 1)
                            .offset(x: (geo.size.width - 14) * Self.fraction(forAQI: aqi))
                    }
                }
            }
            .frame(height: 14)
            HStack {
                Text("0").font(.caption2).foregroundStyle(.tertiary)
                Spacer()
                Text("100").font(.caption2).foregroundStyle(.tertiary)
                Spacer()
                Text("200+").font(.caption2).foregroundStyle(.tertiary)
            }
            .monospacedDigit()
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Air quality index \(aqi) on a scale from 0 to 200 and above")
        .help("AQI \(aqi) - the bar shows the AirCube's LED color across the scale")
    }
}
