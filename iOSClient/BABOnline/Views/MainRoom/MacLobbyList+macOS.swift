#if os(macOS)
import AppKit
import SwiftUI

/// The Mac's main-room list (audit item 2, 2026-12-04: "Make the main room's game list a real Mac
/// list"): a system `List(selection:)` of the waiting lobbies, the games in progress and the
/// tournaments, so a click selects a row with the accent colour, the arrow keys move the
/// selection, and Return or a double click runs the row's primary action through the native
/// `contextMenu(forSelectionType:menu:primaryAction:)` (Join / Rejoin / Spectate, a tournament's
/// Join / Spectate; `LobbySelection.primaryAction`: nothing for a Full lobby or while the session
/// gate is closed). A right click offers the row's action and View Players; Game > Join,
/// Spectate and View Players act on the selected row (`macCommands(roomList:)`). No gesture of
/// the app's own reads a click: the list's selection and double click are AppKit's, so nothing
/// waits on a double-click recognizer (the cause of Join's ~0.35 s delay, PR 543). A list, not a
/// sortable table or a sidebar: the rows differ in kind, there are few, and opening one replaces
/// the window (the audit's "Skip" list).
///
/// `row` draws a row's content (LobbyRowView / TournamentRowView in the app); the list tags it,
/// hangs View Players' popover on it and gives it the double-click tooltip.
struct MacLobbyList<RowContent: View>: View {
    let rows: [MainRoomRow]
    /// `SocketService.canSendMainRoomActions`: Join and Spectate (the rows' buttons, Return, a
    /// double click, the menus) wait for the session; selection and View Players never do.
    let canSend: Bool
    @Binding var selection: MainRoomRowID?
    /// Sends a row's action (the row button's own emit).
    let perform: @MainActor (LobbyRowAction) -> Void
    @ViewBuilder let row: (MainRoomRow) -> RowContent

    /// The row whose View Players popover is up.
    @State private var playersRow: MainRoomRowID?

    /// The section headings (the iOS list's captions): the waiting lobbies have none.
    static var inProgressTitle: String { "In Progress" }
    static var tournamentsTitle: String { "Tournaments" }

    var body: some View {
        ScrollViewReader { proxy in
            List(selection: $selection) {
                section(rows.filter { if case .lobby = $0.id { return true } else { return false } }, title: nil)
                section(rows.filter { if case .game = $0.id { return true } else { return false } }, title: Self.inProgressTitle)
                section(rows.filter { if case .tournament = $0.id { return true } else { return false } }, title: Self.tournamentsTitle)
            }
            .listStyle(.inset)
            .scrollContentBackground(.hidden)
            .contextMenu(forSelectionType: MainRoomRowID.self) { ids in
                menu(for: ids)
            } primaryAction: { ids in
                activate(ids)
            }
            // a row that left the list is no longer selected
            .onChange(of: rows) { _, rows in
                selection = LobbySelection.kept(selection, in: rows)
                if LobbySelection.row(playersRow, in: rows) == nil { playersRow = nil }
            }
            .environment(\.mainRoomCanSend, canSend)
            .macCommands(roomList: RoomListCommands(selected: LobbySelection.row(selection, in: rows),
                                                    perform: { send($0) },
                                                    viewPlayers: {
                                                        guard let id = selection else { return }
                                                        proxy.scrollTo(id)
                                                        showPlayers(id)
                                                    }))
        }
    }

    @ViewBuilder
    private func section(_ rows: [MainRoomRow], title: String?) -> some View {
        if !rows.isEmpty {
            if let title {
                Section {
                    sectionRows(rows)
                } header: {
                    Text(title)
                }
            } else {
                // no heading at all (an empty header is still a row of its own)
                Section {
                    sectionRows(rows)
                }
            }
        }
    }

    private func sectionRows(_ rows: [MainRoomRow]) -> some View {
        ForEach(rows) { item in
            row(item)
                .help(item.action.map { "Double-click to \($0.title.lowercased())" } ?? "")
                .popover(isPresented: playersShown(item.id), attachmentAnchor: .rect(.bounds), arrowEdge: .bottom) {
                    // read again on every list update, so the popover follows the row
                    if let list = LobbySelection.row(item.id, in: self.rows)?.members {
                        LobbyPlayersPopover(members: list)
                            .environment(\.isEnabled, true)
                    }
                }
                .tag(item.id)
        }
    }

    /// The row menu (a right click, or Control-click): the row's own action (greyed while the
    /// session gate is closed; a Full lobby has none), then View Players (never greyed: it only
    /// informs). Nothing on the list's empty space.
    @ViewBuilder
    private func menu(for ids: Set<MainRoomRowID>) -> some View {
        if let id = ids.first, ids.count == 1, let item = LobbySelection.row(id, in: rows) {
            if let action = item.action {
                Button(action.title) { send(action) }
                    .disabled(LobbySelection.primaryAction(item, canSend: canSend) == nil)
            }
            if let second = item.second {
                Button(second.title) { send(second) }
                    .disabled(!canSend)
            }
            if LobbySelection.viewPlayers(item) {
                Button(LobbyPlayersPopover.menuTitle) {
                    // as a Mac list selects the row it acts on
                    selection = id
                    showPlayers(id)
                }
                .accessibilityIdentifier("lobby.menu.viewPlayers")
            }
        }
    }

    /// Return or a double click on the selected row.
    private func activate(_ ids: Set<MainRoomRowID>) {
        guard ids.count == 1, let id = ids.first,
              let action = LobbySelection.primaryAction(LobbySelection.row(id, in: rows), canSend: canSend) else { return }
        perform(action)
    }

    /// A menu's send, under the session gate (checked again at the time it runs).
    private func send(_ action: LobbyRowAction) {
        guard canSend else { return }
        perform(action)
    }

    private func showPlayers(_ id: MainRoomRowID) {
        guard LobbySelection.viewPlayers(LobbySelection.row(id, in: rows)) else { return }
        playersRow = id
    }

    private func playersShown(_ id: MainRoomRowID) -> Binding<Bool> {
        Binding(get: { playersRow == id }, set: { if !$0, playersRow == id { playersRow = nil } })
    }
}

/// A main-room row's own Join / Rejoin / Spectate on the Mac: a system bordered push button
/// (audit 12: "Give the lobby cards' Join / Spectate buttons system button styles"), `.bordered`
/// and never `.borderedProminent` (the accent face is for a view's one default action, and in
/// the selected row it would sit on the selection's own accent colour). It acts on its click, at
/// once: the row has no gesture of its own any more, so nothing waits for a double click. A
/// double click on it would fire it twice (a push button acts on each click), so a click that is
/// a run's second or later (`MacClickCount` 2+) is dropped: one join per click run. Disabled
/// while the session gate is closed (`mainRoomCanSend`), as the iOS list's `.disabled`.
struct MacLobbyRowButton: View {
    let title: String
    var identifier: String? = nil
    let action: @MainActor () -> Void
    @Environment(\.mainRoomCanSend) private var canSend

    var body: some View {
        let button = Button(title) {
            // the second click of a double click on the button: its first already sent
            guard MacClickCount.of(NSApp.currentEvent) <= 1 else { return }
            action()
        }
        .buttonStyle(.bordered)
        .disabled(!canSend)
        if let identifier {
            button.accessibilityIdentifier(identifier)
        } else {
            button
        }
    }
}

/// The click count of the click being handled: a mouse event's `clickCount` (1, 2 on a double
/// click's second click, ...), else 1 (no event, or a key press: `clickCount` raises on a
/// non-mouse event), so a press that cannot be counted sends and never double-sends.
///
/// Only a mouse event being handled now counts. A press with no event of its own (VoiceOver's
/// VO-Space, Voice Control's "click Join": the accessibility press action) still sees
/// `NSApp.currentEvent` as the last mouse-up AppKit dequeued, which may be an earlier double
/// click's second click (count 2); read as 2, that press would be dropped (review of PR 543,
/// 2026-12-04). A click being dispatched is milliseconds old, so a mouse event older than
/// `maxAge` is such a stale one and counts as 1. NSEvent's timestamp is seconds since startup on
/// the same clock as `ProcessInfo.systemUptime` (mach_absolute_time, as Carbon's
/// GetCurrentEventTime); an event stamped after `now` counts as handled now.
enum MacClickCount {
    /// Older than this, a mouse event is not the one being handled (a main thread busy this long
    /// would also make a real second click count 1, so it is well above a dispatch's lag).
    static let maxAge: TimeInterval = 0.5

    static func of(_ event: NSEvent?, now: TimeInterval = ProcessInfo.processInfo.systemUptime) -> Int {
        guard let event else { return 1 }
        switch event.type {
        case .leftMouseDown, .leftMouseUp, .rightMouseDown, .rightMouseUp, .otherMouseDown, .otherMouseUp:
            guard now - event.timestamp <= maxAge else { return 1 }
            return max(1, event.clickCount)
        default:
            return 1
        }
    }
}

extension EnvironmentValues {
    /// Inside the Mac's main-room list: whether Join / Spectate may send now
    /// (`SocketService.canSendMainRoomActions`); true outside it.
    @Entry var mainRoomCanSend: Bool = true
}
#endif
