import SwiftUI

extension View {
    /// The Mac's row clicks on a main-room card (`LobbySelection`): a click selects it (tinted,
    /// and VoiceOver hears it selected), a double click runs `action` (the row's button, also
    /// offered in the row's context menu). `members` (a casual card's; never a tournament's)
    /// adds View Players after the action: a popover listing the card's players by name, each
    /// opening its profile in the same popover (`LobbyPlayersPopover`). Nothing on iOS, where a
    /// card is not selectable and `members` is never called.
    @ViewBuilder
    func lobbyRowClicks(id: String, action: LobbyRowAction?, members: (() -> LobbyMembers?)? = nil,
                        selection: Binding<LobbySelection>, perform: @escaping (LobbyRowAction) -> Void) -> some View {
        #if os(macOS)
        modifier(LobbyRowClicks(id: id, action: action, members: members, selection: selection, perform: perform))
        #else
        self
        #endif
    }
}

#if os(macOS)
private struct LobbyRowClicks: ViewModifier {
    let id: String
    let action: LobbyRowAction?
    let members: (() -> LobbyMembers?)?
    @Binding var selection: LobbySelection
    let perform: (LobbyRowAction) -> Void
    /// View Players' popover is up.
    @State private var showsPlayers = false

    private var selected: Bool { selection.isSelected(id) }

    func body(content: Content) -> some View {
        content
            .overlay {
                if selected {
                    Rectangle()
                        .fill(Theme.primary.opacity(0.16))
                        .overlay(alignment: .leading) { Rectangle().fill(Theme.primary).frame(width: 3) }
                        .allowsHitTesting(false)
                        .accessibilityHidden(true)
                }
            }
            .contentShape(Rectangle())
            // the double click first: its second click activates; every click selects at once
            // (simultaneous, so a single click never waits for a possible second)
            .gesture(TapGesture(count: 2).onEnded { click(2) })
            .simultaneousGesture(TapGesture(count: 1).onEnded { click(1) })
            // the card's own action, then View Players (one item each; a Full card has only
            // View Players). View Players only informs, so it stays on while the list waits for
            // the session (LobbyListView's `.disabled`), and so do the popover's rows.
            .contextMenu {
                if let action {
                    Button(action.title) { perform(action) }
                }
                if members?() != nil {
                    Button(LobbyPlayersPopover.menuTitle) {
                        selection.select(id)
                        showsPlayers = true
                    }
                    .accessibilityIdentifier("lobby.menu.viewPlayers")
                    .environment(\.isEnabled, true)
                }
            }
            .popover(isPresented: $showsPlayers, attachmentAnchor: .rect(.bounds), arrowEdge: .bottom) {
                // read again on every list update, so the popover follows the card
                if let list = members?() {
                    LobbyPlayersPopover(members: list)
                        .environment(\.isEnabled, true)
                }
            }
            .accessibilityAddTraits(selected ? .isSelected : [])
            .help(action.map { "Double-click to \($0.title.lowercased())" } ?? "")
    }

    private func click(_ count: Int) {
        if case .activate = selection.click(id, count: count), let action { perform(action) }
    }
}
#endif
