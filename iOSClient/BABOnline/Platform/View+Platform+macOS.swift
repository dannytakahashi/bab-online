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
    /// A sheet's Done (macOS: `.confirmationAction`, the sheet's default button at its foot). A
    /// Mac sheet has no toolbar for `.primaryAction`: the Players sheet's and the voice panel's
    /// Done were in no element and could not be clicked (seen 2026-12-02 in the tart guest).
    static var sheetDone: ToolbarItemPlacement { .confirmationAction }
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

    /// An icon-only button beside a field (a composer's send arrow): the default push button
    /// boxed the round arrow in a grey bezel beside the field's own (owner 2026-12-03, "a field
    /// within a field"), so `.borderless`: the image alone, the system's pressed and disabled looks.
    func borderlessOnMac() -> some View {
        buttonStyle(.borderless)
    }

    /// A sheet whose content has no size of its own (a List, a scroll view, a form): a Mac sheet
    /// sizes to its content's ideal size, and a List's is a few points, so the Players sheet and
    /// the admin rename, typed-confirm and reset link sheets (since 2026-12-05 plain Mac sheets of
    /// their own, AdminSheets+macOS / AdminResetLinkSheet+macOS) came up 470 x 80 to 113 pt with
    /// their rows outside the sheet (no frame, no keyboard focus for a click on a field), and the
    /// voice panel's NavigationView a sidebar split 470 x 80 (seen 2026-12-02 in the tart guest,
    /// macOS 27.2). `.form` alone gives 470 x 400; the minimum frame (`MacSheet.minSize`) makes
    /// every such sheet one size, which a 960 x 640 window still holds. Put on the sheet's root
    /// view (or where it is presented), never on a view shown inline.
    func sheetSizedOnMac() -> some View {
        frame(minWidth: MacSheet.minSize.width, minHeight: MacSheet.minSize.height)
            .presentationSizing(.form)
    }

    /// A close button for a sheet that iOS closes with a swipe down (the cut chat, the scorecard):
    /// a Mac sheet has no swipe and no drag indicator, so without it the sheet could not be closed
    /// at all. The sheet goes in a NavigationStack (a Mac sheet draws toolbar items only there,
    /// as the Players sheet's) with `SheetCloseButton` as its cancellation action: Escape closes
    /// it, and Return stays with the sheet's text field (the cut chat's Send). Put on the sheet's
    /// root view, before `sheetSizedOnMac()`.
    func sheetClosableOnMac(identifier: String) -> some View {
        modifier(MacSheetClose(identifier: identifier))
    }
}

/// `sheetClosableOnMac`: the sheet in a NavigationStack with a close button (Escape).
private struct MacSheetClose: ViewModifier {
    let identifier: String
    @Environment(\.dismiss) private var dismiss

    func body(content: Content) -> some View {
        NavigationStack {
            content
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) {
                        SheetCloseButton(identifier: identifier) { dismiss() }
                    }
                }
        }
    }
}

/// The Mac's sheets that do not size to their content (`sheetSizedOnMac`).
enum MacSheet {
    /// At least this size: the Players sheet's seven online rows, four voice panel rows, unscrolled; inside the smallest window (960 x 640).
    static let minSize = CGSize(width: 520, height: 560)
}

/// Another player's profile in a popover (since 2026-12-04 the native Form: a seat at the table,
/// the watching pill and a lobby card's View Players; `PlayerProfileView(presentation: .popover)`,
/// `MacProfileEntry`; the Players, Admin and Stats windows show it as their inspector instead).
/// A popover takes its content's ideal size and a Form has none worth having, so the profile is
/// this size and scrolls inside it: a statistic's label and number on one row, and it fits the
/// smallest window (960 x 640) beside its arrow.
enum MacProfilePopover {
    static let size = CGSize(width: 400, height: 540)
}
#endif
