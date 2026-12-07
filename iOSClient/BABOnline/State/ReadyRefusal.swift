import Foundation

/// The game lobby's Ready / Unready refused by the server (2026-12-06, after a player's iPad
/// report that Ready "didn't work"). The button flips at the tap, before the server answers
/// (`GameLobbyView.toggleReady`); a refusal (`serverError` with handler playerReady or
/// playerUnready: "Not in a lobby", "Lobby not found", the table full) changes no list, so
/// without this the button kept saying "Unready" for a player the server never marked ready.
/// `LobbySocketHandler` counts each refusal on `LobbyState.readyRefusals` (the toast still
/// shows), and the lobby shows the truth again: my flag in the server's list, else not ready.
/// One `clientError` kind `readyRefused` per launch (not for the table full, which is an
/// ordinary answer in a family lobby), so the next report like this one comes with evidence.
enum ReadyRefusal {
    /// The client error kind (docs/claude/server-infra.md, Client error reports).
    static let reportKind = "readyRefused"

    /// The server's word for the table filling first (GameManager TABLE_FULL): no report.
    static let tableFull = "The table is full \u{2014} you'll watch this game"

    /// A refusal of my Ready or Unready.
    static func isRefusal(_ dict: [String: Any]) -> Bool {
        guard let handler = dict["handler"] as? String else { return false }
        return handler == SocketEvents.Client.playerReady || handler == SocketEvents.Client.playerUnready
    }

    /// What the button shows after a refusal: my ready flag in the server's list, else not
    /// ready (no row of mine: the server does not have me in this lobby).
    static func readyAfterRefusal(me: String?, players: [LobbyPlayer]) -> Bool {
        LobbyPlayer.readyFlag(of: me, in: players) ?? false
    }

    /// The report for a refusal, or nil for one not worth reporting (the table full). The
    /// server's message is one of its fixed strings; the rest is state, never a name or chat.
    static func reportMessage(_ dict: [String: Any], screen: String, inLobby: Bool, rejoining: Bool,
                              listed: Bool, connected: Bool, sessionReady: Bool) -> String? {
        let message = dict["message"] as? String ?? "-"
        guard message != tableFull else { return nil }
        let handler = dict["handler"] as? String ?? "-"
        return "\(handler) refused: \(message) (screen \(screen), lobby \(inLobby ? "set" : "none"), "
            + "rejoining \(rejoining), listed \(listed), connected \(connected), session \(sessionReady))"
    }
}
