#if os(macOS)
import SwiftUI

/// Whether the Mac table's inspector (Chat | Log, plan §3.3) is open: a pure rule over the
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
}

/// Game > Show / Hide Game Log (Cmd-L) on the Mac: the game log shows only with the inspector
/// open on its Log segment (keyboard-only play, 2026-12-04: the item opened the inspector on
/// whatever segment was last picked, Chat by default, so "Show Game Log" showed the chat and then
/// read "Hide Game Log"). The toolbar's Log / Chat toggle and Opt-Cmd-I keep the inspector's
/// own toggle (its remembered segment).
enum MacGameLogCommand {
    /// The game log is on screen.
    static func isShown(inspectorOpen: Bool, segment: GameInspector.Segment) -> Bool {
        inspectorOpen && segment == .log
    }

    /// What the item does.
    enum Step: Equatable {
        /// The log shows: hide the inspector.
        case hideInspector
        /// Show the Log segment, opening the inspector first when it is closed.
        case showLog(openInspector: Bool)
    }

    static func step(inspectorOpen: Bool, segment: GameInspector.Segment) -> Step {
        if isShown(inspectorOpen: inspectorOpen, segment: segment) { return .hideInspector }
        return .showLog(openInspector: !inspectorOpen)
    }
}

/// The Mac table's inspector (plan §3.3): segmented Chat | Log over the game log's data (the
/// iOS drawer's and the Duo's docked panel's `GameLogPanel`): Chat is the players' and
/// spectators' lines with the chat field and its slash commands, Log the game's own rows (bids,
/// tricks, faults, /help and the tutorial's lines, my private rows). It replaces the log drawer
/// and the felt's corner buttons on the Mac (their Exit, Log, /help and tutorial switch are
/// window toolbar items).
struct GameInspector: View {
    @EnvironmentObject var gameState: GameState

    enum Segment: String, CaseIterable {
        case chat, log
    }

    /// Where the segment is remembered (a fixture launch clears it: `UIFixture.resetMacInspectors`).
    static let segmentDefaultsKey = "macInspectorSegment"

    /// The segment on screen, remembered across games.
    @AppStorage(GameInspector.segmentDefaultsKey) private var segment: Segment = .chat

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: Theme.Space.s2) {
                Picker("Show", selection: $segment) {
                    Text(chatTitle).tag(Segment.chat)
                    Text("Log").tag(Segment.log)
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .accessibilityIdentifier("inspector.segment")
                .help("Chat with the table, or read the game log")
                Spacer(minLength: 0)
                SoundToggleButton()
            }
            .padding(Theme.Space.s3)

            Divider().background(Theme.inputBorder)

            GameLogPanel(style: .inspector, rows: segment == .chat ? .chat : .log)
        }
        .frame(width: MacInspectorState.width)
        .frame(maxHeight: .infinity)
        // up under the toolbar and down to the window's edge, as a Mac inspector
        .background(Theme.surface.ignoresSafeArea(edges: .vertical))
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("inspector")
    }

    /// "Chat", with the unread count while the Log shows (the Chat segment marks it read).
    private var chatTitle: String {
        let unread = segment == .log ? gameState.unreadChatCount : 0
        return unread > 0 ? "Chat (\(unread))" : "Chat"
    }
}
#endif
