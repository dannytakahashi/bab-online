import Foundation

/// Game notifications ("Notify me when someone starts a game", a per-device switch, off by
/// default; contract/README.md "Game notifications (push)"): a tapped "<host> is starting a game!"
/// opens the app into that lobby. This file holds the pure parts: what a notification carries
/// (`NewGameTap`), where the app is (`NewGameRoute.Place`), what a tap does there
/// (`NewGameRoute.decide`), and what a refused join says (`NewGameRefusal`). `NewGameTaps` runs
/// them against the app's state; `GamePushSettings` registers the device.
enum NewGamePush {
    /// The clientHello cap (contract $defs.clientCapNewGamePush): this build registers devices
    /// with setPushDevice and opens a tapped newGame notification.
    static let cap = "newGamePush"
    /// The payload's `kind` for a new game.
    static let kind = "newGame"
    /// The payload's `kind` for the Settings button's test notification (shown while in front).
    static let testKind = "test"
    /// The alert's words after the host's name (the server's text).
    static let bodySuffix = " is starting a game!"
}

/// A tapped newGame notification: the lobby to open, and the host when the alert names one (a
/// started game is found by its host: the game's id is not the lobby's).
struct NewGameTap: Equatable {
    let lobbyId: String
    let host: String?

    /// The notification's payload (`kind: "newGame"`, `lobbyId`) and alert body; nil for any
    /// other notification (a Mac turn notification has neither key).
    static func from(userInfo: [AnyHashable: Any], body: String) -> NewGameTap? {
        guard userInfo["kind"] as? String == NewGamePush.kind,
              let lobbyId = userInfo["lobbyId"] as? String, !lobbyId.isEmpty, lobbyId.count <= 200 else { return nil }
        var host: String?
        if body.hasSuffix(NewGamePush.bodySuffix) {
            let name = String(body.dropLast(NewGamePush.bodySuffix.count)).trimmingCharacters(in: .whitespaces)
            host = name.isEmpty ? nil : name
        }
        return NewGameTap(lobbyId: lobbyId, host: host)
    }
}

/// Where a tapped newGame notification lands.
enum NewGameRoute {
    enum Place: Equatable {
        /// The main room on screen with the session up (`SocketService.canSendMainRoomActions`): Join works.
        case mainRoom
        /// Signed out, still connecting or restoring, or the main room before its session is up or
        /// under the boot splash.
        case waiting
        /// In a lobby, a tournament, at a table or watching one: the tap only opens the app.
        case busy
    }

    enum Decision: Equatable {
        case join(NewGameTap)
        /// Kept until the main room is ready (at most `holdFor`).
        case hold(NewGameTap)
        case ignore
    }

    /// How long a tap waits for the main room (signed out, connecting).
    static let holdFor: TimeInterval = 600

    /// `isShown`: the main room is on screen and has sent its own `joinMainRoom`.
    static func place(screen: AppState.Screen, canSend: Bool, isShown: Bool) -> Place {
        switch screen {
        case .mainRoom: return canSend && isShown ? .mainRoom : .waiting
        case .signIn, .register: return .waiting
        case .gameLobby, .tournamentLobby, .game: return .busy
        }
    }

    static func decide(_ tap: NewGameTap, at place: Place) -> Decision {
        switch place {
        case .mainRoom: return .join(tap)
        case .waiting: return .hold(tap)
        case .busy: return .ignore
        }
    }

    /// A held tap still acts at `now`.
    static func isLive(heldAt: Date, now: Date) -> Bool {
        now.timeIntervalSince(heldAt) < holdFor && now >= heldAt
    }
}

/// What a refused join from a notification says (the server refuses a gone, private, full or
/// started lobby with its own words, "Lobby not found" / "Lobby is full"; a started lobby is gone,
/// and its game has an id of its own).
enum NewGameRefusal: Equatable {
    case closed
    /// The host's game is on (`gameId`: the in-progress list's id, for Watch).
    case started(gameId: String)

    static let closedText = "That game isn't open anymore."
    static let startedText = "That game has already started."
    static let watchTitle = "Watch"

    /// How long after the join a joinLobby refusal is this tap's.
    static let answerWindow: TimeInterval = 10

    /// The host's game among the main room's games in progress (`MainRoomState.inProgressGames`),
    /// else closed.
    static func of(host: String?, games: [Lobby]) -> NewGameRefusal {
        guard let host, !host.isEmpty,
              let game = games.first(where: { $0.memberList.contains(host) || $0.progress?.names.contains(host) == true })
        else { return .closed }
        return .started(gameId: game.id)
    }

    var text: String {
        switch self {
        case .closed: return Self.closedText
        case .started: return Self.startedText
        }
    }
}

private extension GameProgress {
    /// Every seat's name in the card's progress (partnerships, or Get Your Bid's seats).
    var names: [String] { team1Names + team2Names + (soloScores?.map(\.name) ?? []) }
}
