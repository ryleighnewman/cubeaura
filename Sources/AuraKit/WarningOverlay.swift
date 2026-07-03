import SwiftUI
import Foundation

/// A solid border alarm drawn over the whole window when air quality reaches a
/// dangerous level. Static (no pulse) so it reads as a deliberate warning state
/// rather than decoration.
public struct WarningBorder: ViewModifier {
    private let active: Bool
    private let color: Color

    public init(active: Bool, color: Color) {
        self.active = active
        self.color = color
    }

    public func body(content: Content) -> some View {
        content.overlay {
            if active {
                Rectangle()
                    .strokeBorder(color, lineWidth: 8)
                    .opacity(0.8)
                    .ignoresSafeArea()
                    .allowsHitTesting(false)
            }
        }
    }
}

public extension View {
    /// Draw a solid colored border around the window while `active`.
    func warningBorder(active: Bool, color: Color) -> some View {
        modifier(WarningBorder(active: active, color: color))
    }
}
