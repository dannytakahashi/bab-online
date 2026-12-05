import SwiftUI

// Game > Join / Spectate / View Players for the main room's selected row (the Mac, audit item 2,
// 2026-12-04). The Mac's list (`MacLobbyList`) publishes its selection here through
// `.focusedSceneValue`, and `CommandsEnablement` (App/MacCommands.swift) enables the items from
// the same rules as the row's Return, double click and button (`LobbySelection`). Nothing on
// iOS, where the value is never built.

/// The main room's list as the menus see it.
struct RoomListCommands {
    /// The selected row; nil: none (every item is greyed).
    var selected: MainRoomRow?
    /// Sends a row's action, as its button does (the session gate is checked again there).
    var perform: @MainActor (LobbyRowAction) -> Void
    /// Opens View Players' popover on the selected row.
    var viewPlayers: @MainActor () -> Void
}

extension FocusedValues {
    @Entry var babRoomList: RoomListCommands?
}

extension View {
    /// Publishes the main room's list to the Mac's Game menu (nothing on iOS: `make` never runs).
    @ViewBuilder
    func macCommands(roomList make: @autoclosure () -> RoomListCommands) -> some View {
        #if os(macOS)
        focusedSceneValue(\.babRoomList, MacCommandsProbe.seen(make()))
        #else
        self
        #endif
    }
}

#if os(macOS)
extension MacCommandsProbe {
    #if DEBUG
    /// What the main room's list last published (`-uiMenuDump`).
    static var roomList: RoomListCommands?
    #endif

    static func seen(_ v: RoomListCommands) -> RoomListCommands {
        #if DEBUG
        roomList = v
        #endif
        return v
    }
}
#endif
