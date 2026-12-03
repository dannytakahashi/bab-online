import SwiftUI

/// Whether a List row is on screen, for paging (the game history's next page when its last row
/// shows). iOS runs a List row's `onAppear` as it scrolls in, so iOS keeps `onAppear`. The Mac's
/// List lays rows out well past its visible edge and runs their `onAppear` then (a 400 pt list
/// of 60 pt rows: rows 0 to 16 appeared, the last at 1,102 pt; measured 2026-12-02 in a macOS
/// unit test window), so the game history asked for its second and third pages at once
/// (`GameHistoryUITests.testOfflineSaysSoAndLoadsOnceBack`: three getGameHistory requests in the
/// tart guest). There a row's frame is checked against the List's visible frame instead, both
/// in global coordinates, which follow the scroll (`ListRowShownTests`).
enum ListRowShown {
    /// Whether `row` shows inside `viewport` (the List's frame): at least 1 pt of its height.
    /// A row or list not laid out yet (null or empty) is not shown.
    static func isShown(_ row: CGRect, in viewport: CGRect) -> Bool {
        guard !row.isNull, !row.isInfinite, !viewport.isNull, viewport.height > 0, viewport.width > 0 else { return false }
        let overlap = row.intersection(viewport)
        return !overlap.isNull && overlap.height >= 1
    }
}

extension View {
    /// Runs `action` when this List row comes on screen (each time it comes back too).
    /// iOS: `onAppear(perform:)`, exactly as before. macOS: when the row's frame first overlaps
    /// `viewport`, the List's frame from `listViewport(_:)`.
    @ViewBuilder
    func onListRowShown(in viewport: CGRect, perform action: @escaping () -> Void) -> some View {
        #if os(macOS)
        modifier(MacListRowShown(viewport: viewport, action: action))
        #else
        onAppear(perform: action)
        #endif
    }

    /// Keeps `viewport` at this List's frame in global coordinates, for its rows'
    /// `onListRowShown` (macOS; iOS: nothing to measure, returns `self`).
    @ViewBuilder
    func listViewport(_ viewport: Binding<CGRect>) -> some View {
        #if os(macOS)
        onGeometryChange(for: CGRect.self, of: { $0.frame(in: .global) }) { viewport.wrappedValue = $0 }
        #else
        self
        #endif
    }
}

#if os(macOS)
/// The row's frame as it scrolls, and the action on each change from hidden to shown.
private struct MacListRowShown: ViewModifier {
    let viewport: CGRect
    let action: () -> Void
    @State private var frame: CGRect = .null

    func body(content: Content) -> some View {
        content
            .onGeometryChange(for: CGRect.self, of: { $0.frame(in: .global) }) { frame = $0 }
            .onChange(of: ListRowShown.isShown(frame, in: viewport), initial: true) { _, shown in
                if shown { action() }
            }
    }
}
#endif
