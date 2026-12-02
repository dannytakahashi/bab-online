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

    /// macOS: a menu item's words for accessibility, its subtitle included. A Button whose label
    /// is two Texts is an item with a title and a subtitle (iOS 17+ / macOS 14+); iOS reads both
    /// in the item's label ("Get Your Bid, Score only by taking ..."), but on the Mac the item's
    /// accessibility element carries only its title (its AXTitle; no attribute holds the
    /// subtitle, seen 2026-12-02 in the tart guest, macOS 27.2), so the choice's description was
    /// in no element. iOS: unchanged (returns `self`).
    @ViewBuilder
    func menuItemWordsOnMac(_ words: String) -> some View {
        #if os(macOS)
        self.accessibilityLabel(words)
        #else
        self
        #endif
    }

    /// `accessibilityHidden(true)` on iOS only: for a caption that repeats a control's
    /// `accessibilityHint`. On the Mac a SwiftUI hint is AXHelp, which no accessibility client
    /// sees as the control's words (XCUITest's snapshot has no hint at all, seen 2026-12-02 in the
    /// tart guest, macOS 27.2) and VoiceOver speaks only after a pause, so there the caption stays
    /// in the tree as the text it is. iOS: hidden, as before.
    @ViewBuilder
    func accessibilityHiddenExceptOnMac() -> some View {
        #if os(macOS)
        self
        #else
        self.accessibilityHidden(true)
        #endif
    }
}

#if DEBUG
extension View {
    /// macOS, DEBUG: a container's probe value (the `accessibilityValue` the fixture UI tests read
    /// on an element that keeps its children, e.g. the scorecard's row buttons, the bid panel's
    /// bid buttons) as a 1x1 static text identified `<identifier>.value` at its top-leading
    /// corner. On the Mac such a container is an AXGroup, whose value is not exposed, and the
    /// static-text trait (`exposesValueOnMac`) does not turn a container into a text, so its value
    /// was in no element (seen 2026-12-02 in the tart guest, macOS 27.2). The tests read it
    /// through `XCUIElement.probeValue`. iOS: unchanged (returns `self`).
    @ViewBuilder
    func macContainerValueProbe(_ identifier: String, _ value: String) -> some View {
        #if os(macOS)
        overlay(alignment: .topLeading) {
            Rectangle()
                .fill(Color.black)
                .frame(width: 1, height: 1)
                .opacity(0.01)
                .allowsHitTesting(false)
                .accessibilityElement()
                .exposesValueOnMac()
                .accessibilityLabel(identifier + ".value")
                .accessibilityIdentifier(identifier + ".value")
                .accessibilityValue(value)
        }
        #else
        self
        #endif
    }
}
#endif
