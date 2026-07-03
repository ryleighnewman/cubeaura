import SwiftUI

/// The horizontal metric picker used above every analysis chart, so switching
/// metrics looks and behaves identically in the Data and Device History panes.
/// Monochrome by design - the selected chip simply reads bolder, so the color
/// on screen stays reserved for the data itself.
public struct MetricChipRow: View {
    private let metrics: [Metric]
    @Binding private var selection: Metric

    public init(metrics: [Metric], selection: Binding<Metric>) {
        self.metrics = metrics
        self._selection = selection
    }

    public var body: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                ForEach(metrics) { m in
                    chip(m)
                }
            }
            .padding(.horizontal, 2)
        }
    }

    private func chip(_ m: Metric) -> some View {
        let isSelected = m == selection
        return Button {
            withAnimation(.snappy) { selection = m }
        } label: {
            HStack(spacing: 6) {
                Image(systemName: m.symbol)
                Text(m.name)
            }
            .font(.subheadline.weight(isSelected ? .semibold : .medium))
            .padding(.horizontal, 12)
            .padding(.vertical, 5)
            .background(Color.secondary.opacity(isSelected ? 0.28 : 0.10), in: Capsule())
            .foregroundStyle(isSelected ? .primary : .secondary)
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .focusEffectDisabled()
        .help(m.name)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }
}
