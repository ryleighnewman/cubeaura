import SwiftUI

/// A small, tappable "ⓘ" affordance that reveals a plain-language explanation in
/// a popover, with links out to Wikipedia for the concept and the unit, so anyone
/// who doesn't know what ppm, eCO₂, TVOC, or the UBA index mean can read a quick
/// definition and then dig deeper.
public struct InfoButton: View {
    private let title: String
    private let unit: String?
    private let unitURL: URL?
    private let message: String
    private let learnMoreURL: URL?
    @State private var showing = false

    /// Free-form explanation.
    public init(title: String, unit: String? = nil, unitURL: URL? = nil,
                message: String, learnMoreURL: URL? = nil) {
        self.title = title
        self.unit = unit
        self.unitURL = unitURL
        self.message = message
        self.learnMoreURL = learnMoreURL
    }

    /// Explain a known metric using its built-in unit, explanation, and links.
    public init(metric: Metric, tempUnit: TemperatureUnit = .celsius) {
        self.title = metric.name
        self.unit = metric.unitFull.isEmpty ? nil : metric.unitFull
        self.unitURL = metric.unitWikipediaURL
        self.message = metric.explanation
        self.learnMoreURL = metric.wikipediaURL
    }

    public var body: some View {
        Button {
            showing.toggle()
        } label: {
            Image(systemName: "info.circle")
                .font(.footnote)
                .foregroundStyle(.secondary)
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .focusEffectDisabled()
        .help("What is \(title)?")
        .accessibilityLabel("About \(title)")
        .popover(isPresented: $showing, arrowEdge: .bottom) {
            VStack(alignment: .leading, spacing: 8) {
                Text(title).font(.headline)

                if let unit {
                    if let unitURL {
                        Link(destination: unitURL) {
                            HStack(spacing: 3) {
                                Text(unit)
                                Image(systemName: "arrow.up.forward").imageScale(.small)
                            }
                        }
                        .font(.caption.weight(.medium))
                    } else {
                        Text(unit)
                            .font(.caption.weight(.medium))
                            .foregroundStyle(.secondary)
                    }
                }

                Text(message)
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)

                if let learnMoreURL {
                    Divider()
                    WikipediaLink(learnMoreURL)
                }
            }
            .padding(16)
            .frame(width: 272)
        }
    }
}
