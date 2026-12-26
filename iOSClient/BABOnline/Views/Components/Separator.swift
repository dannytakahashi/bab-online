import SwiftUI

/// A rule in the input-border color, vertical or horizontal (inside an AnyLayout, where a
/// Divider's orientation would follow the old stack), as thin as a `Divider`.
struct Separator: View {
    var vertical: Bool

    @Environment(\.displayScale) private var displayScale

    /// One pixel on iOS (a Divider's weight), one point on the Mac.
    static func thickness(_ displayScale: CGFloat) -> CGFloat {
        #if os(macOS)
        return 1
        #else
        return 1 / max(1, displayScale)
        #endif
    }

    var body: some View {
        let t = Self.thickness(displayScale)
        Rectangle()
            .fill(Theme.inputBorder)
            .frame(width: vertical ? t : nil, height: vertical ? nil : t)
            .frame(maxWidth: vertical ? nil : .infinity, maxHeight: vertical ? .infinity : nil)
    }
}

/// The rule between two columns (the main room and the lobbies on the iPad and the open Duo): from
/// the window's top edge to its bottom one, under the status bar and the home indicator, so the
/// headers' rules on both sides meet it in one line and it never starts or ends in mid air.
struct ColumnSeparator: View {
    /// The edges it runs past the safe area to.
    var edges: Edge.Set = .vertical
    var body: some View {
        Separator(vertical: true)
            .ignoresSafeArea(.container, edges: edges)
            .allowsHitTesting(false)
            .accessibilityHidden(true)
    }
}
