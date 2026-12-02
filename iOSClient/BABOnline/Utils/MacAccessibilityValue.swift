import SwiftUI

extension View {
    /// macOS: this element's `accessibilityValue` reaches the accessibility tree.
    ///
    /// On the Mac, SwiftUI makes a plain `.accessibilityElement()` (a shape, a stack whose
    /// children are combined or ignored) an AXGroup, and an AXGroup's value is not exposed:
    /// XCUITest reads its label and an empty value (seen 2026-12-02 in the tart guest, macOS 27.2),
    /// so the DEBUG layout probes the UI tests read ("ui.pose", "fixture.sent", ...) and a stat
    /// tile's number were blank. With the static-text trait the element is an AXStaticText that
    /// keeps both its label and its value. iOS: unchanged (returns `self`).
    @ViewBuilder
    func exposesValueOnMac() -> some View {
        #if os(macOS)
        self.accessibilityAddTraits(.isStaticText)
        #else
        self
        #endif
    }
}
