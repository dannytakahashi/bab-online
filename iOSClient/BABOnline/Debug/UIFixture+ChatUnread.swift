#if DEBUG && os(macOS)
import Foundation

/// `-uiChatWhileClosed YES` (the Mac's `game-lobby` / `tournament-lobby`, and a table fixture: see
/// `seedTableChatWhileClosed`; no server): each time the
/// lobbies' chat inspector closes (`macLobbyInspectorClosed` turns true), 1 s later the chat on
/// screen gets three lines as the server would send them: a System line, one from me (ivy, as if
/// from another device of mine) and one from hal. Only hal's is unread (`MacChatUnread`), so the
/// toggle reads "1 unread" (`LobbyControlsTests.testAHiddenLobbyChatCountsUnreadLines`).
///
/// Launched with the chat already hidden (`-macLobbyInspectorClosed YES`, as a player who hid it
/// once arrives in every later lobby), the same three lines come once, 5 s after launch: the
/// lobby's history (four lines from kim, hal and jon) must not count, only hal's new line
/// (`testALobbyChatHiddenOnArrivalCountsNoHistory`).
extension UIFixture {
    static let chatWhileClosed: Bool = isActive && UserDefaults.standard.bool(forKey: "uiChatWhileClosed")

    @MainActor private static var chatClosedObserver: NSObjectProtocol?
    @MainActor private static var chatWasClosed = false
    @MainActor private static var chatLinesSent = 0

    @MainActor
    static func seedChatWhileClosed(_ appState: AppState, lobby: LobbyState, tournament: TournamentState) {
        guard chatWhileClosed, chatClosedObserver == nil else { return }
        let key = MacChatInspectorPlace.lobbyDefaultsKey
        chatWasClosed = UserDefaults.standard.bool(forKey: key)
        // hidden from the start: the lines come once, after the lobby is on screen (its history seen)
        if chatWasClosed { sendChatLines(after: 5, appState, lobby: lobby, tournament: tournament) }
        chatClosedObserver = NotificationCenter.default.addObserver(
            forName: UserDefaults.didChangeNotification, object: nil, queue: .main
        ) { [weak appState, weak lobby, weak tournament] _ in
            MainActor.assumeIsolated {
                let closed = UserDefaults.standard.bool(forKey: key)
                defer { chatWasClosed = closed }
                guard closed, !chatWasClosed else { return }
                sendChatLines(after: 1, appState, lobby: lobby, tournament: tournament)
            }
        }
    }

    @MainActor private static var tableClosedObserver: NSObjectProtocol?
    @MainActor private static var tableWasClosed = false
    @MainActor private static var tableLinesSent = 0

    /// The table's game log inspector (one stream, `GameInspector`; its own `macInspectorClosed`),
    /// at a table fixture: each time it closes, 1 s later hal's line comes as the server's
    /// chatMessage, so the toolbar's log toggle reads "1 unread" until the inspector shows again
    /// (`MacGameInspectorUITests`).
    @MainActor
    static func seedTableChatWhileClosed(_ store: GameState) {
        guard chatWhileClosed, tableClosedObserver == nil else { return }
        let key = "macInspectorClosed"  // GameContainerView's @AppStorage
        tableWasClosed = UserDefaults.standard.bool(forKey: key)
        tableClosedObserver = NotificationCenter.default.addObserver(
            forName: UserDefaults.didChangeNotification, object: nil, queue: .main
        ) { [weak store] _ in
            MainActor.assumeIsolated {
                let closed = UserDefaults.standard.bool(forKey: key)
                defer { tableWasClosed = closed }
                guard closed, !tableWasClosed else { return }
                DispatchQueue.main.asyncAfter(deadline: .now() + 1) { [weak store] in
                    MainActor.assumeIsolated {
                        tableLinesSent += 1
                        _ = store?.apply(serverEvent: "chatMessage", payload: [[
                            "username": "hal", "message": "you there? (\(tableLinesSent))", "position": NSNull(),
                            "isSpectator": true, "type": "player",
                        ] as [String: Any]])
                    }
                }
            }
        }
    }

    /// System, my own and hal's line, `seconds` from now, to the lobby on screen.
    @MainActor
    private static func sendChatLines(after seconds: Double, _ appState: AppState?, lobby: LobbyState?,
                                      tournament: TournamentState?) {
        DispatchQueue.main.asyncAfter(deadline: .now() + seconds) { [weak appState, weak lobby, weak tournament] in
            MainActor.assumeIsolated {
                chatLinesSent += 1
                let lines = [
                    ChatMessage(username: "System", message: "kim is ready", type: .system),
                    ChatMessage(username: "ivy", message: "brb", type: .player),
                    ChatMessage(username: "hal", message: "you there? (\(chatLinesSent))", type: .player),
                ]
                switch appState?.screen {
                case .gameLobby?: lobby?.messages.append(contentsOf: lines)
                case .tournamentLobby?: tournament?.messages.append(contentsOf: lines)
                default: break
                }
            }
        }
    }
}
#endif
