import SwiftUI

extension View {
    /// The Mac's row clicks on a main-room card (`LobbySelection`): a click selects it (tinted,
    /// and VoiceOver hears it selected), a double click runs `action` (the row's button, also
    /// offered in the row's context menu). The card's own button acts on its first click, at
    /// once, and asks the card first (`lobbyCardButtonClick`), so one click run sends once.
    /// `members` (a casual card's; never a tournament's) adds View Players after the action: a
    /// popover listing the card's players by name, each opening its profile in the same popover
    /// (`LobbyPlayersPopover`). Nothing on iOS, where a
    /// card is not selectable and `members` is never called.
    @ViewBuilder
    func lobbyRowClicks(id: String, action: LobbyRowAction?, members: (() -> LobbyMembers?)? = nil,
                        selection: Binding<LobbySelection>, perform: @escaping (LobbyRowAction) -> Bool) -> some View {
        #if os(macOS)
        modifier(LobbyRowClicks(id: id, action: action, members: members, selection: selection, perform: perform))
        #else
        self
        #endif
    }
}

/// Runs a main-room card's button action (`LobbyRowView`, `TournamentRowView`). The Mac asks
/// the card's clicks first (`gate`, the environment's `lobbyCardButtonClick`); iOS has no gate
/// and runs it as before.
@MainActor
func lobbyCardAction(_ gate: (() -> Bool)?, _ action: () -> Void) {
    if let gate, !gate() { return }
    action()
}
