import SwiftUI

/// Which lobby's chat the Mac's window inspector holds (Mac PR4b, plan §3.2): the game lobby's or
/// the tournament lobby's. Its remembered choice, its toolbar toggle's id and words, and the screen
/// it belongs to. Pure; shared so the tests run on both platforms (iOS never reads it: the
/// modifier below is the identity there).
///
/// The main room keeps its own inspector (MainRoomView, `macMainRoomInspectorClosed`): the room-wide
/// chat is the one some players hide as noise, while a lobby's chat is how a table gets together, so
/// hiding the main room's never hides a lobby's. The two lobbies share one choice: both are a
/// waiting room's chat. The table keeps its own (`macInspectorClosed`, Chat | Log).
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

    /// The toggle's tooltip, with the menu's key (View > Show / Hide Inspector, Opt-Cmd-I).
    func help(open: Bool) -> String {
        let room = switch self {
        case .lobby: "the lobby chat"
        case .tournament: "the tournament chat"
        }
        return "\(open ? "Hide" : "Show") \(room) (\u{2325}\u{2318}I)"
    }
}

extension View {
    /// The Mac: `chat` in the window's inspector (260 / 300 / 380 pt, as the main room's), its
    /// toolbar toggle (only while `place`'s screen is the app's), and View > Show / Hide Inspector
    /// (Opt-Cmd-I, BABCommands owns the key). iOS: nothing (`chat` is never built).
    ///
    /// Attach it outside the content's resign-on-tap gesture, so a click in the inspector's field
    /// never resigns it.
    @ViewBuilder
    func macChatInspector<Chat: View>(_ place: MacChatInspectorPlace, @ViewBuilder chat: () -> Chat) -> some View {
        #if os(macOS)
        modifier(MacChatInspectorModifier(place: place, chat: chat()))
        #else
        self
        #endif
    }
}

#if os(macOS)
private struct MacChatInspectorModifier<Chat: View>: ViewModifier {
    let place: MacChatInspectorPlace
    let chat: Chat
    @EnvironmentObject private var appState: AppState
    @AppStorage private var closed: Bool

    init(place: MacChatInspectorPlace, chat: Chat) {
        self.place = place
        self.chat = chat
        _closed = AppStorage(wrappedValue: false, place.defaultsKey)
    }

    func body(content: Content) -> some View {
        content
            .inspector(isPresented: Binding(get: { !closed }, set: { closed = !$0 })) {
                chat.inspectorColumnWidth(min: 260, ideal: 300, max: 380)
            }
            .toolbar {
                if place.showsToggle(on: appState.screen) {
                    ToolbarItem(placement: .primaryAction) {
                        Button {
                            closed.toggle()
                        } label: {
                            Label(MacChatInspectorPlace.label(open: !closed), systemImage: "sidebar.trailing")
                        }
                        .accessibilityIdentifier(place.identifier)
                        .help(place.help(open: !closed))
                    }
                }
            }
            .macCommands(inspector: InspectorCommand(isOpen: !closed, toggle: { closed.toggle() }))
    }
}
#endif
