import Foundation

// The games widget's list (docs/claude/ios-widget.md): what POST /api/widget/games answers,
// contract/widget/games-v1.json. Compiled into the app and the widget extension. Read leniently:
// unknown fields are ignored, a bad field falls back, and a row without an id is dropped, never
// the whole list.

/// Open lobbies, games in progress and tournaments, each in the server's order.
struct GamesList: Equatable, Sendable {
    var lobbies: [GamesLobby] = []
    var games: [GamesGame] = []
    var tournaments: [GamesTournament] = []

    var isEmpty: Bool { lobbies.isEmpty && games.isEmpty && tournaments.isEmpty }

    /// The server's answer; nil when it is not a JSON object with at least one of the lists (an
    /// error page or another service's answer must not read as "no games").
    static func from(_ data: Data) -> GamesList? {
        guard let dict = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
              ["lobbies", "games", "tournaments"].contains(where: { dict[$0] is [Any] }) else { return nil }
        func rows<T>(_ key: String, _ read: ([String: Any]) -> T?) -> [T] {
            (dict[key] as? [Any] ?? []).compactMap { ($0 as? [String: Any]).flatMap(read) }
        }
        return GamesList(lobbies: rows("lobbies", GamesLobby.from), games: rows("games", GamesGame.from),
                         tournaments: rows("tournaments", GamesTournament.from))
    }

    /// Everything on, in the order it matters: lobbies with a seat left, full ones, games,
    /// tournaments.
    var items: [GamesItem] {
        (lobbies.filter(\.hasSeat) + lobbies.filter { !$0.hasSeat }).map(GamesItem.lobby)
            + games.map(GamesItem.game) + tournaments.map(GamesItem.tournament)
    }
}

/// An open lobby. `seats` is the table (4; 3 in Get Your Bid); `capacity` how many the lobby may
/// hold (up to 8: the rest watch).
struct GamesLobby: Equatable, Sendable {
    let id: String
    let name: String
    var seats = 4
    var capacity = 4
    var members: [String] = []

    /// A seat at the table is still open.
    var hasSeat: Bool { members.count < seats }
    /// How many of the table's seats are taken.
    var taken: Int { min(members.count, seats) }
    /// "2/4"; once more people are in than the table seats, out of what the lobby holds: "6/8".
    var countText: String { "\(members.count)/\(members.count > seats ? capacity : seats)" }

    static func from(_ dict: [String: Any]) -> GamesLobby? {
        guard let id = GamesRead.id(dict) else { return nil }
        let gyb = dict["mode"] as? String == "gyb"
        let seats = (dict["seats"] as? Int).flatMap { (3...4).contains($0) ? $0 : nil } ?? (gyb ? 3 : 4)
        let members = GamesRead.names(dict["members"])
        let capacity = (dict["capacity"] as? Int).flatMap { (seats...8).contains($0) ? $0 : nil } ?? seats
        return GamesLobby(id: id, name: GamesRead.text(dict["name"]) ?? "Game", seats: seats,
                          capacity: max(capacity, members.count), members: members)
    }
}

/// A game in progress. Two sides (seats 1 and 3, then 2 and 4), or one per seat in Get Your Bid.
struct GamesGame: Equatable, Sendable {
    struct Side: Equatable, Sendable {
        let names: [String]
        let score: Int
    }

    let id: String
    var hand: Int?
    var watching = 0
    let sides: [Side]

    static func from(_ dict: [String: Any]) -> GamesGame? {
        guard let id = GamesRead.id(dict) else { return nil }
        let sides = (dict["sides"] as? [Any] ?? []).compactMap { $0 as? [String: Any] }.compactMap { side -> Side? in
            let names = GamesRead.names(side["names"])
            return names.isEmpty ? nil : Side(names: names, score: side["score"] as? Int ?? 0)
        }
        guard (2...4).contains(sides.count) else { return nil }
        return GamesGame(id: id, hand: (dict["hand"] as? Int).flatMap { $0 > 0 ? $0 : nil },
                         watching: max(0, dict["watching"] as? Int ?? 0), sides: sides)
    }
}

/// A tournament that is waiting to start or running.
struct GamesTournament: Equatable, Sendable {
    let id: String
    let name: String
    var phase = ""
    var round = 0
    var totalRounds = 0
    var players = 0
    var cut = false

    static func from(_ dict: [String: Any]) -> GamesTournament? {
        guard let id = GamesRead.id(dict) else { return nil }
        return GamesTournament(id: id, name: GamesRead.text(dict["name"]) ?? "Tournament",
                               phase: dict["phase"] as? String ?? "", round: max(0, dict["round"] as? Int ?? 0),
                               totalRounds: max(0, dict["totalRounds"] as? Int ?? 0),
                               players: max(0, dict["players"] as? Int ?? 0), cut: dict["cut"] as? Bool ?? false)
    }
}

/// One thing on.
enum GamesItem: Equatable, Identifiable, Sendable {
    case lobby(GamesLobby), game(GamesGame), tournament(GamesTournament)

    var id: String {
        switch self {
        case .lobby(let l): return "lobby-\(l.id)"
        case .game(let g): return "game-\(g.id)"
        case .tournament(let t): return "tournament-\(t.id)"
        }
    }

    /// Where a tap on it goes.
    var link: GamesLink {
        switch self {
        // anyone in the lobby finds its game once it has started (NewGameRefusal), a person first
        case .lobby(let l): return .lobby(id: l.id, host: l.members.first { !GamesWords.isBot($0) })
        case .game(let g): return .game(id: g.id)
        case .tournament(let t): return .tournament(id: t.id)
        }
    }
}

/// The readers' shared rules.
private enum GamesRead {
    static func text(_ value: Any?) -> String? {
        guard let text = (value as? String)?.trimmingCharacters(in: .whitespacesAndNewlines), !text.isEmpty else { return nil }
        return text
    }
    static func id(_ dict: [String: Any]) -> String? {
        (dict["id"] as? String).flatMap { GamesLink.isID($0) ? $0 : nil }
    }
    static func names(_ value: Any?) -> [String] { (value as? [Any] ?? []).compactMap(text) }
}
