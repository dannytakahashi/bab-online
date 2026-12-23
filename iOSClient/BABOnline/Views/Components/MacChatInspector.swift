import SwiftUI

/// Which lobby's chat the Mac's window inspector holds (Mac PR4b, plan §3.2): the game lobby's or
/// the tournament lobby's. Its remembered choice, its toolbar toggle's id and words, and the screen
/// it belongs to. Pure; shared so the tests run on both platforms (iOS never reads it: the
/// modifier below is the identity there).
///
/// The main room keeps its own inspector (MainRoomView, `macMainRoomInspectorClosed`): the room-wide
/// chat is the one some players hide as noise, while a lobby's chat is how a table gets together, so
/// hiding the main room's never hides a lobby's. The two lobbies share one choice: both are a
/// waiting room's chat. The table keeps its own (`macInspectorClosed`, the game log).
enum MacChatInspectorPlace: CaseIterable {
    case lobby, tournament

    /// The UserDefaults key of "the player closed this chat" (both lobbies: one).
    static let lobbyDefaultsKey = "macLobbyInspectorClosed"
    /// The main room's own key (MainRoomView's `@AppStorage`), kept here for the fixture reset.
    static let mainRoomDefaultsKey = "macMainRoomInspectorClosed"
    /// Every chat inspector's key, which a fixture launch clears (`UIFixture.resetMacInspectors`).
    /// Never the table's `macInspectorClosed`.
    static let defaultsKeys = [mainRoomDefaultsKey, lobbyDefaultsKey]

    /// The content's column without its chat: the iPad's left column at the default 1180 pt window.
    static let contentColumnMaxWidth: CGFloat = 640

    var defaultsKey: String { Self.lobbyDefaultsKey }

    /// The toolbar toggle's accessibility identifier.
    var identifier: String {
        switch self {
        case .lobby: "lobby.inspector"
        case .tournament: "tournament.inspector"
        }
    }

    /// The screen whose toolbar shows the toggle. ContentView crossfades screens for 0.3 s, so the
    /// leaving and the arriving screen's toolbars coexist for a moment: the toggle shows only while
    /// its own screen is the app's, so the window never has two "Hide Chat" buttons.
    var screen: AppState.Screen {
        switch self {
        case .lobby: .gameLobby
        case .tournament: .tournamentLobby
        }
    }

    /// Whether the toggle is in the window's toolbar while the app shows `screen`.
    func showsToggle(on screen: AppState.Screen) -> Bool { screen == self.screen }

    /// The toggle's words (the main room's too): what a click does.
    static func label(open: Bool) -> String { open ? "Hide Chat" : "Show Chat" }

    /// The toggle's tooltip, with the menu's key (View > Show Chat / Hide Chat, Opt-Cmd-I), and the
    /// hidden chat's unread lines ("Show the lobby chat: 3 unread (⌥⌘I)"; none while open).
    func help(open: Bool, unread: Int = 0) -> String {
        let room = switch self {
        case .lobby: "the lobby chat"
        case .tournament: "the tournament chat"
        }
        let count = open ? "" : MacChatUnread.spoken(unread).map { ": \($0)" } ?? ""
        return "\(open ? "Hide" : "Show") \(room)\(count) (\u{2325}\u{2318}I)"
    }
}

/// A hidden lobby chat's unread signal (the toggle's badge and VoiceOver value): how many lines
/// from other people came after the chat was last seen. Pure; shared so the tests run on both
/// platforms (iOS never reads it: its lobbies lay the chat out in the screen).
///
/// The lobbies only (`MacChatInspectorPlace`). The main room's inspector deliberately has none:
/// that room-wide chat is the one players hide as noise, and a count would nag them back to it.
///
/// "Seen" is the last line on screen while the chat was open (`markSeen`: opening it, every line
/// that arrives while it is open, arriving in the lobby). Arriving counts as seeing: the history a
/// lobby sends on joining never badges, only what is said while you are there. The anchor is that
/// line's id, so trimming older lines changes nothing; a replaced list (a rejoin's or a
/// reconnect's history, fresh ids) has lost it, and then the lines the server stamped after the
/// anchor's time count, so the count is never negative and never the whole history again.
struct MacChatUnread: Equatable {
    /// The last line seen; nil: none yet (an empty chat), so every counted line is unread.
    private(set) var seenID: UUID?
    /// That line's time: the fallback once the list no longer holds it.
    private(set) var seenAt: Date?

    /// The chat as it is now has been seen (the inspector is open, or opened, or the lobby was
    /// just entered).
    mutating func markSeen(_ messages: [ChatMessage]) {
        seenID = messages.last?.id
        seenAt = messages.last?.timestamp
    }

    /// Whether a line counts: someone else's chat, never mine (another device of mine), never a
    /// bot's and never the room's own lines (System, a fault, a /help notice, a tutorial note, a private answer).
    static func counts(_ m: ChatMessage, me: String) -> Bool {
        guard m.type == .player || m.type == .spectator else { return false }
        guard !m.isFromBot, !m.isPrivate, !m.isFault, !m.isHelp, !m.isTutorial else { return false }
        return m.username != "System" && !m.username.isEmpty && m.username != me
    }

    /// The unread lines in `messages`: the counted lines after the last one seen.
    func count(_ messages: [ChatMessage], me: String) -> Int {
        let after: [ChatMessage]
        if let seenID, let i = messages.lastIndex(where: { $0.id == seenID }) {
            after = Array(messages[(i + 1)...])
        } else if let seenAt {
            // the anchor is gone (a replaced or trimmed list): the server's times decide
            after = messages.filter { $0.timestamp > seenAt }
        } else {
            after = messages
        }
        return after.filter { Self.counts($0, me: me) }.count
    }

    /// The badge's words: nil at 0, "1" to "9", then "9+".
    static func badge(_ count: Int) -> String? {
        count <= 0 ? nil : count > 9 ? "9+" : "\(count)"
    }

    /// VoiceOver's value for the toggle ("3 unread"); nil at 0.
    static func spoken(_ count: Int) -> String? {
        count <= 0 ? nil : "\(count) unread"
    }
}

extension View {
    /// The Mac: `chat` in the window's inspector (260 / 300 / 380 pt, as the main room's), its
    /// toolbar toggle (only while `place`'s screen is the app's), and View > Show Chat / Hide Chat
    /// (Opt-Cmd-I, BABCommands owns the key; the toggle's own words). Opening it either way puts the
    /// cursor in the chat's field (`macChatField`, MacChatFocus). iOS: nothing (`chat` is never built).
    ///
    /// While the chat is hidden the toggle carries a badge with its unread lines (`MacChatUnread`:
    /// `messages` from people other than `me` since the chat was last seen; "9+" past nine) and
    /// says the count to VoiceOver ("3 unread") and in its tooltip. `room` is the lobby's or the
    /// tournament's id: another room starts over, as leaving the screen does.
    ///
    /// Attach it outside the content's resign-on-tap gesture, so a click in the inspector's field
    /// never resigns it.
    @ViewBuilder
    func macChatInspector<Chat: View>(_ place: MacChatInspectorPlace, room: String, messages: [ChatMessage], me: String,
                                      @ViewBuilder chat: () -> Chat) -> some View {
        #if os(macOS)
        modifier(MacChatInspectorModifier(place: place, room: room, messages: messages, me: me, chat: chat()))
        #else
        self
        #endif
    }
}

#if os(macOS)
private struct MacChatInspectorModifier<Chat: View>: ViewModifier {
    let place: MacChatInspectorPlace
    let room: String
    let messages: [ChatMessage]
    let me: String
    let chat: Chat
    @EnvironmentObject private var appState: AppState
    @AppStorage private var closed: Bool
    /// What this screen has seen of its chat (a new screen, a new room: from now on).
    @State private var unread = MacChatUnread()

    init(place: MacChatInspectorPlace, room: String, messages: [ChatMessage], me: String, chat: Chat) {
        self.place = place
        self.room = room
        self.messages = messages
        self.me = me
        self.chat = chat
        _closed = AppStorage(wrappedValue: false, place.defaultsKey)
    }

    /// The toolbar's and the menu's toggle: opening asks for the field's cursor (MacChatFocus).
    private func toggle() {
        closed.toggle()
        MacChatFocus.shared.toggled(open: !closed)
    }

    /// The hidden chat's unread lines; 0 while it shows.
    private var unreadCount: Int { closed ? unread.count(messages, me: me) : 0 }

    func body(content: Content) -> some View {
        content
            // a MacTray, as every Mac tray (owner 2026-12-06; MacTray+macOS.swift)
            .macTray(isPresented: Binding(get: { !closed }, set: { closed = !$0 }), width: MacTrayRules.chatWidth) {
                chat
            }
            .toolbar {
                if place.showsToggle(on: appState.screen) {
                    ToolbarItem(placement: .primaryAction) {
                        Button(action: toggle) {
                            Label(MacChatInspectorPlace.label(open: !closed), systemImage: "sidebar.trailing")
                        }
                        .badge(MacChatUnread.badge(unreadCount))
                        .accessibilityIdentifier(place.identifier)
                        .accessibilityValue(MacChatUnread.spoken(unreadCount) ?? "")
                        .help(place.help(open: !closed, unread: unreadCount))
                    }
                }
            }
            .macCommands(inspector: InspectorCommand(isOpen: !closed, toggle: toggle))
            // seen: the chat on arriving (its history never badges), in another room, on opening
            // or closing it (it was on screen until then), and each line while it is open
            .onAppear { unread.markSeen(messages) }
            .onChange(of: room) { unread.markSeen(messages) }
            .onChange(of: closed) { unread.markSeen(messages) }
            .onChange(of: messages) { if !closed { unread.markSeen(messages) } }
    }
}
#endif
