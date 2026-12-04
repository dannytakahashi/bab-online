#if DEBUG && os(macOS)
import Foundation

/// `-uiChatWhileClosed YES` (the Mac's `game-lobby` / `tournament-lobby`; no server): each time the
/// lobbies' chat inspector closes (`macLobbyInspectorClosed` turns true), 1 s later the chat on
/// screen gets three lines as the server would send them: a System line, one from me (ivy, as if
/// from another device of mine) and one from hal. Only hal's is unread (`MacChatUnread`), so the
/// toggle reads "1 unread" (`LobbyControlsTests.testAHiddenLobbyChatCountsUnreadLines`).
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
        chatClosedObserver = NotificationCenter.default.addObserver(
            forName: UserDefaults.didChangeNotification, object: nil, queue: .main
        ) { [weak appState, weak lobby, weak tournament] _ in
            MainActor.assumeIsolated {
                let closed = UserDefaults.standard.bool(forKey: key)
                defer { chatWasClosed = closed }
                guard closed, !chatWasClosed else { return }
                DispatchQueue.main.asyncAfter(deadline: .now() + 1) {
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
    }
}
#endif
