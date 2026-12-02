#if os(macOS)
import AppKit
import SwiftUI

// The macOS half of View+Platform.swift: the same names, mapped to the Mac's own placements
// and looks, or to nothing where macOS has no such thing.

extension ToolbarItemPlacement {
    /// The bar's leading edge (macOS: `.navigation`).
    static var barLeading: ToolbarItemPlacement { .navigation }
    /// The bar's trailing edge (macOS: `.primaryAction`).
    static var barTrailing: ToolbarItemPlacement { .primaryAction }
}

extension SearchFieldPlacement {
    /// The search field (macOS: in the window's toolbar).
    static var barDrawer: SearchFieldPlacement { .toolbar }
}

/// A text field's content type for AutoFill (macOS: NSTextContentType).
typealias PlatformTextContentType = NSTextContentType

extension View {
    /// A small title (macOS: the window's title already is; nothing to change).
    func inlineNavigationTitle() -> some View {
        self
    }

    /// No automatic capitals (macOS text fields never capitalize; nothing to change).
    func noAutocapitalization() -> some View {
        self
    }

    /// The grouped list look of settings screens (macOS: `.inset`).
    func groupedInsetList() -> some View {
        listStyle(.inset)
    }

    /// Buttons that draw their whole face themselves (the table's bid panel, the mic): macOS's
    /// default push button adds a bezel and padding round the label (the 44 pt mic measured
    /// 68 x 52, the 340 x 140 bid panel 164 pt tall: SceneLayoutTests), so `.plain`, which draws
    /// the label alone, as iOS's default does.
    func bareButtonStyle() -> some View {
        buttonStyle(.plain)
    }
}
#endif
