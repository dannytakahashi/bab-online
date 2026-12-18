import SwiftUI

// SwiftUI modifiers and placements that only one platform has, under one name. On iOS each
// helper is exactly the modifier or value the views used before (a rename); the macOS halves
// land with the macOS platform.

#if os(iOS)
extension ToolbarItemPlacement {
    /// The bar's leading edge (iOS: `.topBarLeading`).
    static var barLeading: ToolbarItemPlacement { .topBarLeading }
    /// The bar's trailing edge (iOS: `.topBarTrailing`).
    static var barTrailing: ToolbarItemPlacement { .topBarTrailing }
    /// The Mac's sheet Done (`.confirmationAction` there). iOS sheets close by `SheetCloseButton`
    /// (an icon) in `.cancellationAction` instead; here the bar's trailing edge, as `barTrailing`.
    static var sheetDone: ToolbarItemPlacement { .topBarTrailing }
}

extension SearchFieldPlacement {
    /// A search field that always shows under the bar's title (iOS:
    /// `.navigationBarDrawer(displayMode: .always)`).
    static var barDrawer: SearchFieldPlacement { .navigationBarDrawer(displayMode: .always) }
}

/// A text field's content type for AutoFill (iOS: UITextContentType).
typealias PlatformTextContentType = UITextContentType

extension View {
    /// A small title in the navigation bar (iOS: `navigationBarTitleDisplayMode(.inline)`).
    func inlineNavigationTitle() -> some View {
        navigationBarTitleDisplayMode(.inline)
    }

    /// No automatic capitals (iOS: `textInputAutocapitalization(.never)`).
    func noAutocapitalization() -> some View {
        textInputAutocapitalization(.never)
    }

    /// The grouped list look of settings screens (iOS: `.insetGrouped`).
    func groupedInsetList() -> some View {
        listStyle(.insetGrouped)
    }

    /// Buttons that draw their whole face themselves (the table's bid panel, the mic): iOS's
    /// default style adds nothing round the label (nothing to change).
    func bareButtonStyle() -> some View {
        self
    }

    /// An icon-only button beside a field (a composer's send arrow): iOS's default style adds
    /// nothing round the image (nothing to change).
    func borderlessOnMac() -> some View {
        self
    }

    /// A sheet whose content has no size of its own (a List, a scroll view, a form; the macOS
    /// half gives it the Mac's form size): iOS's sheet takes the presentation's size and
    /// detents (nothing to change).
    func sheetSizedOnMac() -> some View {
        self
    }

    /// A close button for a sheet that iOS closes with a swipe down (the cut chat, the scorecard;
    /// the macOS half adds one, since a Mac sheet has no swipe): iOS's sheet keeps its swipe and
    /// drag indicator (nothing to change).
    func sheetClosableOnMac(identifier: String) -> some View {
        self
    }
}
#endif
