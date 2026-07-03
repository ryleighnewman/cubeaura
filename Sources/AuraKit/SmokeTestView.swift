import SwiftUI

/// Minimal view used only to confirm a native SwiftUI .app renders in this
/// environment. Replaced by the real UI once the GUI launch path is verified.
public struct SmokeTestView: View {
    public init() {}

    public var body: some View {
        VStack(spacing: 14) {
            Image(systemName: "wind")
                .font(.system(size: 52, weight: .semibold))
                .foregroundStyle(.cyan.gradient)
            Text("CubeAura")
                .font(.largeTitle.bold())
            Text("native GUI smoke test")
                .foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(.ultraThinMaterial)
    }
}
