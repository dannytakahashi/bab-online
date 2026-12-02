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
}
#endif
