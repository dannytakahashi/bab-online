import Foundation

/// The tournament lobby's items in the Mac's Game menu (BABCommands, `LobbyCommands`): the same
/// actions as the screen's own buttons, in their words (Mac native-design audit item 6,
/// 2026-12-04: one name per action, by mouse, keyboard and the menu bar). Pure; built only where
/// the Mac's menus read it (`macCommands(lobby:)` builds nothing on iOS).
extension TournamentLobbyMenu {
    /// The results' way back: the screen's "Return to Main Room" button (its header's back control
    /// says "Main Room"); it asks nothing, as the button.
    static let returnToMainRoomTitle = "Return to Main Room"

    /// Game > the leave item (Cmd-Delete) for the tournament lobby: Leave Tournament… / Stop
    /// Watching… (the leading side's button, through its alert: `ask`), or on the results (no
    /// Leave, the `complete` phase) Return to Main Room, enabled as its button always is. A screen
    /// with neither (none today) keeps "Leave Tournament…" greyed, never hidden.
    @MainActor
    static func leaveCommand(_ entry: Entry, phase: String, canSend: Bool,
                             ask: @escaping @MainActor (Item) -> Void,
                             returnToMainRoom: @escaping @MainActor () -> Void) -> ScreenCommand {
        if let item = items(entry, on: .leading).first {
            return ScreenCommand(title: menuTitle(item), enabled: isEnabled(item, canSend: canSend),
                                 perform: { ask(item) })
        }
        if phase == "complete" {
            return ScreenCommand(title: returnToMainRoomTitle, enabled: true, perform: returnToMainRoom)
        }
        return ScreenCommand(title: menuTitle(.leave), enabled: false, perform: {})
    }

    /// Game > End Tournament… for the host (the trailing side's button, through its alert); nil
    /// where the screen offers no End (not the host, the cut, the results).
    @MainActor
    static func endCommand(_ entry: Entry, canSend: Bool,
                           ask: @escaping @MainActor (Item) -> Void) -> ScreenCommand? {
        guard let item = items(entry, on: .trailing).first else { return nil }
        return ScreenCommand(title: menuTitle(item), enabled: isEnabled(item, canSend: canSend),
                             perform: { ask(item) })
    }
}
