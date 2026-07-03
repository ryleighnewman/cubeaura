import SwiftUI

/// A plain-language glossary of every reading - shown from the top-bar "?" button.
public struct GlossaryView: View {
    public init() {}

    public var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                Text("What the numbers mean")
                    .font(.headline)
                ForEach(Metric.allCases) { metric in
                    VStack(alignment: .leading, spacing: 3) {
                        HStack(spacing: 6) {
                            Image(systemName: metric.symbol)
                                .foregroundStyle(.secondary)
                            Text(metric.name)
                        }
                        .font(.subheadline.weight(.medium))
                        Text(metric.explanation)
                            .font(.callout)
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
            }
            .padding(18)
        }
        .frame(width: 380, height: 460)
    }
}
