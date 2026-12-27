import Foundation

/// The games widget's words, shown and spoken. Compiled into the app and the widget extension.
enum GamesWords {
    static let displayName = "Games"
    static let description = "Open games and live scores."
    static let nothing = "No games right now"
    static let expired = "Open BAB to check"
    static let signedOut = "Sign in to see games"

    /// The server's names for bots start with a robot.
    static func isBot(_ name: String) -> Bool { name.hasPrefix("🤖") }
    /// A bot's name without the robot.
    static func plain(_ name: String) -> String {
        isBot(name) ? String(name.dropFirst()).trimmingCharacters(in: .whitespaces) : name
    }

    /// "142", "−40" (a true minus, as wide as a digit).
    static func score(_ n: Int) -> String { n < 0 ? "\u{2212}\(n.magnitude)" : "\(n)" }

    /// The main room card's words for a tournament (LobbyListView's phaseDescription).
    static func phase(_ t: GamesTournament) -> String {
        if t.cut { return "Cut for a buck!" }
        switch t.phase {
        case "lobby": return "Waiting to start"
        case "starting": return "Starting"
        case "round_active": return t.round > 0 && t.totalRounds > 0 ? "Round \(t.round) of \(t.totalRounds)" : "In progress"
        case "between_rounds": return "Between rounds"
        case "cut": return "Cut for a buck!"
        case "complete": return "Complete"
        default: return "In progress"
        }
    }

    /// What is on besides what is shown: "+1 game", "+2 lobbies", "+4 more"; `full` spells a
    /// mixture out ("+1 game  +1 tournament").
    static func rest(_ items: some Collection<GamesItem>, full: Bool = false) -> String? {
        guard !items.isEmpty else { return nil }
        var lobbies = 0, games = 0, tournaments = 0
        for item in items {
            switch item {
            case .lobby: lobbies += 1
            case .game: games += 1
            case .tournament: tournaments += 1
            }
        }
        let parts = [(lobbies, "lobby", "lobbies"), (games, "game", "games"), (tournaments, "tournament", "tournaments")]
            .filter { $0.0 > 0 }.map { "+\($0.0) \($0.0 == 1 ? $0.1 : $0.2)" }
        return parts.count == 1 || full ? parts.joined(separator: "  ") : "+\(items.count) more"
    }

    /// The longer line of a name broken into two where they come out most alike.
    static func half(_ name: String) -> String {
        let words = name.split(separator: " ")
        return (0..<max(1, words.count)).map { n in
            let lines = [words[..<n], words[n...]].map { $0.joined(separator: " ") }
            return lines[0].count > lines[1].count ? lines[0] : lines[1]
        }.min { $0.count < $1.count } ?? name
    }

    /// "3:42 PM", in the person's own clock.
    static func time(_ date: Date, locale: Locale = .autoupdatingCurrent, timeZone: TimeZone = .autoupdatingCurrent) -> String {
        var style = Date.FormatStyle(date: .omitted, time: .shortened)
        style.locale = locale
        style.timeZone = timeZone
        return date.formatted(style)
    }

    // MARK: Lock Screen, the line above the clock

    static func inline(_ item: GamesItem) -> [String] {
        switch item {
        case .lobby(let l): return ["\(l.name) \(l.countText)", "\(l.countText) in a lobby"]
        case .game(let g):
            let full = g.sides.map { "\($0.names.map(plain).joined(separator: "/")) \(score($0.score))" }.joined(separator: " · ")
            let scores = g.sides.map { score($0.score) }.joined(separator: " · ")
            if g.sides.count == 2 {
                // the first side's names say whose score comes first
                let first = "\(g.sides[0].names.map(plain).joined(separator: "/")) \(scores)"
                return [full, first, g.hand.map { "Hand \($0): \(scores)" } ?? scores]
            }
            return [full, g.hand.map { "Hand \($0): \(scores)" } ?? scores]
        case .tournament(let t): return ["\(t.name): \(phase(t))", phase(t)]
        }
    }

    // MARK: VoiceOver

    /// One item in words: "Zach's Game, 2 of 4 seats taken: Zach, Sharon".
    static func spoken(_ item: GamesItem) -> String {
        switch item {
        case .lobby(let l):
            let count = l.members.count > l.seats ? "\(l.members.count) people in, \(l.seats) seats" : "\(l.taken) of \(l.seats) seats taken"
            let names = l.members.map(plain).joined(separator: ", ")
            return "\(l.name), \(count)" + (names.isEmpty ? "" : ": \(names)")
        case .game(let g):
            var parts = g.sides.map { "\($0.names.map(plain).joined(separator: " and ")) \($0.score < 0 ? "minus " : "")\($0.score.magnitude)" }
            if let hand = g.hand { parts.append("hand \(hand)") }
            if g.watching > 0 { parts.append("\(g.watching) watching") }
            return "Game in progress: " + parts.joined(separator: ", ")
        case .tournament(let t):
            return "\(t.name), tournament, \(phase(t))"
        }
    }

    /// After an item's words: what else is on and when the list was read, if it shows it.
    static func spokenEnd(rest: String?, readAt: Date?) -> String {
        [rest.map { $0.replacingOccurrences(of: "+", with: "").replacingOccurrences(of: "  ", with: " and ") }
            .map { $0.hasSuffix("more") ? $0 : "\($0) more" },
         readAt.map { "as of \(time($0))" }].compactMap { $0 }.map { ", \($0)" }.joined()
    }
}
