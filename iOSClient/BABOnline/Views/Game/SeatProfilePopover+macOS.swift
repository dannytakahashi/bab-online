#if os(macOS)
import SwiftUI

/// Where a seat's profile popover points at the table (Mac PR4b). A click on a seat's avatar,
/// its right-click View Profile and the watching pill's name send only the name (`SeatTaps`),
/// so GameScreen keeps the name and works the spot out at each render from the table on screen
/// and the current layout: the popover follows a window resize, the inspector, the table's
/// size and a capped pane, and a seat that moves takes it along.
enum SeatProfileSpot: Equatable {
    /// An avatar drawn on the felt.
    case seat(Positions.RelativePosition)
    /// The watched seat over the shoulder: no avatar on the felt, its name on the watching pill.
    case watchingPill
    /// No seat shows the name (it left, or the table changed): the pane's centre.
    case pane

    /// The watched seat's owner is on the pill (the owner rule: a lazy seat's owner, never its
    /// bot); otherwise the seat whose avatar shows the name (a bot's name included, as a click
    /// sends it) or whose label is the name (a lazy seat's owner); else the pane.
    static func spot(for name: String, opponents: [TableRenderModel.Opponent], watchedOwner: String?) -> SeatProfileSpot {
        if let watchedOwner, watchedOwner == name { return .watchingPill }
        if let o = opponents.first(where: { $0.name == name }) ?? opponents.first(where: { $0.label == name }) {
            return .seat(o.rel)
        }
        return .pane
    }

    /// The place it opens from (`MacProfileEntry`: both a popover).
    var entry: MacProfileEntry { self == .watchingPill ? .watchingPill : .seat }

    /// The side of the anchor the popover opens on: toward the table's middle (the top seat's
    /// below it, a side seat's beside it), above the bottom seat, the pill and the pane's centre.
    var arrowEdge: Edge {
        switch self {
        case .seat(.top): return .bottom
        case .seat(.left): return .trailing
        case .seat(.right): return .leading
        case .seat(.bottom), .watchingPill, .pane: return .top
        }
    }

    /// The popover's anchor in the full pane's points (`layoutOverlays`' space, the scene's
    /// `TableLayout.window`): the seat's avatar (its glow circle), or a point at the pane's
    /// centre. Nil for the pill, which anchors at its own bounds.
    func rect(in layout: TableLayout, full: CGSize) -> CGRect? {
        switch self {
        case .seat(let rel): return layout.window(TableLayout.glowRect(layout.seatAnchor(rel)))
        case .pane: return CGRect(x: full.width / 2, y: full.height / 2, width: 1, height: 1)
        case .watchingPill: return nil
        }
    }

    /// Whether the felt's popover (not the pill's) shows it.
    var onFelt: Bool { self != .watchingPill }
}

/// The felt's profile popover (GameScreen's `layoutOverlays`, whose points are the full pane's):
/// anchored at `spot`'s rect through the attachment anchor, never an offset view (an offset only
/// moves the drawing, and the popover could point at where the view was laid out).
struct SeatProfileAnchor: ViewModifier {
    let item: Binding<ProfileTarget?>
    let spot: SeatProfileSpot
    let layout: TableLayout
    let full: CGSize

    func body(content: Content) -> some View {
        let rect = spot.rect(in: layout, full: full) ?? SeatProfileSpot.pane.rect(in: layout, full: full)!
        content.profilePopover(item: item, entry: spot.entry, attachmentAnchor: .rect(.rect(rect)), arrowEdge: spot.arrowEdge)
    }
}
#endif
