#if os(macOS)
import SwiftUI

/// Whether the Mac table's inspector (the game log, plan §3.3) is open: a pure rule over the
/// window's content size (below the toolbar) and what the player chose.
///
/// - The inspector is `width` wide, beside the table pane with a 1 pt separator; the table pane
///   shrinks with it and TableLayout solves for the narrower pane.
/// - It collapses by itself when it would leave the table pane under `minTablePane`
///   (900 x 600), and comes back when the room returns, unless the player closed it.
/// - The player's toggle (the toolbar's log button, Cmd-L) always does what it says: closing
///   keeps it closed in any window size (`closedByPlayer`); opening where there is no room
///   docks it anyway (`openedWithoutRoom`), until the room returns, where the automatic rule
///   takes over again (so a later shrink collapses it as usual).
///
/// Both choices are remembered (UserDefaults, `GameScreen`), so a new game opens the way the
/// player left the last one.
struct MacInspectorState: Equatable {
    /// The player closed it (the toggle, or Cmd-L).
    var closedByPlayer = false
    /// The player opened it while the window had no room for it beside a full table pane.
    var openedWithoutRoom = false

    /// The inspector's width (plan §3.6: MacWindowLayoutTests sweeps it open at 300 pt).
    static let width: CGFloat = 300
    /// The separator between the table pane and the inspector.
    static let separator: CGFloat = 1
    /// The least table pane the inspector leaves by itself (plan §3.3).
    static let minTablePane = CGSize(width: 900, height: 600)

    /// The table pane for the window's content (below the toolbar) with the inspector open or not.
    static func tablePane(content: CGSize, open: Bool) -> CGSize {
        guard open else { return content }
        return CGSize(width: max(0, content.width - width - separator), height: content.height)
    }

    /// The inspector fits beside a table pane of at least `minTablePane`.
    static func hasRoom(_ content: CGSize) -> Bool {
        let pane = tablePane(content: content, open: true)
        return pane.width >= minTablePane.width && pane.height >= minTablePane.height
    }

    /// Open in a window whose content (below the toolbar) is `content`.
    func isOpen(in content: CGSize) -> Bool {
        !closedByPlayer && (openedWithoutRoom || Self.hasRoom(content))
    }

    /// The table pane this state leaves in `content`.
    func tablePane(in content: CGSize) -> CGSize {
        Self.tablePane(content: content, open: isOpen(in: content))
    }

    /// The player's toggle: closes an open inspector for good (until the next toggle), opens a
    /// closed or collapsed one, with or without room.
    mutating func toggle(in content: CGSize) {
        if isOpen(in: content) {
            closedByPlayer = true
            openedWithoutRoom = false
        } else {
            closedByPlayer = false
            openedWithoutRoom = !Self.hasRoom(content)
        }
    }

    /// The window's content changed size: once there is room, the automatic rule covers an
    /// inspector the player opened without it.
    mutating func sized(_ content: CGSize) {
        if openedWithoutRoom && Self.hasRoom(content) { openedWithoutRoom = false }
    }

    /// The toolbar log toggle's unread count: the inspector reads chat while it shows, so only a
    /// hidden one counts.
    static func badge(unread: Int, open: Bool) -> Int { open ? 0 : max(0, unread) }
}

/// Game > Show / Hide Game Log (Cmd-L) on the Mac (keyboard-only play, 2026-12-04). With the
/// inspector one stream (owner 2026-12-04) the game log shows exactly while the inspector is
/// open, so the item opens or closes it.
enum MacGameLogCommand {
    /// The game log is on screen.
    static func isShown(inspectorOpen: Bool) -> Bool { inspectorOpen }

    /// What the item does.
    enum Step: Equatable {
        /// The log shows: hide the inspector.
        case hideInspector
        /// Open the inspector (the log).
        case showLog
    }

    static func step(inspectorOpen: Bool) -> Step { inspectorOpen ? .hideInspector : .showLog }
}

/// The Mac table's inspector (plan §3.3): the game log as one stream, as the iOS drawer and the
/// Duo's docked panel show it (owner 2026-12-04: "we can have them together in one stream like we
/// do in ios and on the web? then we can remove the toggle at the top?"): `GameLogPanel(style:
/// .docked)`, so the same "Game Log" header with the sound toggle, the same rows in the same order
/// and colours (the players' and spectators' lines with bids, tricks, faults, /help, the tutorial's
/// lines and my private rows), and the chat field with its slash commands at the bottom. It replaces
/// the log drawer and the felt's corner buttons on the Mac (their Exit, Log, /help and tutorial
/// switch are window toolbar items).
///
/// Unread chat: the panel marks it read while it is on screen (`.docked`: on appear and as lines
/// come), and it is in the window only while open, so the count builds only while the inspector is
/// hidden and shows on the toolbar's log toggle (`MacInspectorState.badge`).
///
/// Under the results (GameEndPlacement `.tablePane`) it stays as it was, the log readable, with the
/// chat read-only: no field, a note saying why (`chatClosed`: `GameEndKeys.chatClosedNote`) and a "Game over" line.
struct GameInspector: View {
    /// The note in place of the chat field (the results), nil while it takes lines.
    var chatClosed: String? = nil

    var body: some View {
        GameLogPanel(style: .docked, chatClosed: chatClosed)
            .frame(width: MacInspectorState.width)
            .frame(maxHeight: .infinity)
            // up under the toolbar and down to the window's edge, as a Mac inspector
            .background(Theme.surface.ignoresSafeArea(edges: .vertical))
            .accessibilityElement(children: .contain)
            .accessibilityIdentifier("inspector")
    }
}
#endif
