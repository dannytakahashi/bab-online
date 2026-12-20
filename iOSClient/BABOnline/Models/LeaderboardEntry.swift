import Foundation

/// One row of `leaderboardResponse.leaderboard` (profileHandlers fillLeaderboard): a
/// player's derived stats, or the population-average row. Every field but the
/// username is optional on the wire here: a missing or garbled one reads as 0.
struct LeaderboardEntry: Identifiable, Equatable {
    let id: String
    let username: String
    let profilePic: Int
    /// What AvatarImageView loads: the row's `/avatar/...` URL (avatarUrls, the
    /// clientHello avatarUrl cap) else the stock picture number; nil for the population row.
    let pictureKey: String?
    let gamesPlayed: Int
    let winRate: Double
    let pointsPerGame: Double
    let bidsPerGame: Double
    let tricksPerBid: Double
    let setRate: Double
    let drag: Double
    let faultsPerGame: Double
    let avgHSI: Double
    /// The skill rating (server game/rating/ratings.js; Mary is 1500), nil until enough games.
    let rating: Int?
    /// The rating is 95% sure to be within this much of the number shown.
    let ratingError: Int?
    /// Whole games graded so far; nil with none (and on the population row).
    let ratingGames: Int?
    /// The server's population-average row (profileHandlers getLeaderboard): shown, never ranked.
    let isPopulation: Bool

    /// The population row's id (a player's row's id is their username, which can never start
    /// with a NUL).
    static let populationId = "\u{0}population"

    /// Whether a tap on this row's avatar opens the player's profile (owner 2026-11-27): any
    /// player's row, my own included (owner 2026-11-28: the profile others see of me, without
    /// Report or Block), and never the population row.
    var offersProfile: Bool {
        !isPopulation && !username.isEmpty
    }

    /// 1-based rank of the row at `index`, counting only player rows (the
    /// population row is unranked, like the web LeaderboardPage).
    static func rank(at index: Int, in rows: [LeaderboardEntry]) -> Int? {
        guard index < rows.count, !rows[index].isPopulation else { return nil }
        return rows[...index].filter { !$0.isPopulation }.count
    }

    /// A row, or nil without a username. `avatarUrls` is the reply's username -> `/avatar/` map.
    static func from(_ dict: [String: Any], avatarUrls: [String: String] = [:]) -> LeaderboardEntry? {
        guard let username = StatsWire.string(dict["username"]) else { return nil }
        let isPopulation = dict["isPopulation"] as? Bool ?? false
        let pic = StatsWire.int(dict["profilePic"]) ?? 1
        // a legacy (cap-less) reply carries the custom picture inline as a data URL, which the
        // SwiftUI avatar cache does not load: the stock picture then
        let custom = avatarUrls[username] ?? StatsWire.string(dict["customProfilePic"])
        let avatarPath = custom.flatMap { HTTPAvatarLoader.isAvatarPath($0) ? $0 : nil }
        func d(_ key: String) -> Double { StatsWire.number(dict[key]) ?? 0 }
        return LeaderboardEntry(
            // A player may be called "Population": keep the ids distinct
            id: isPopulation ? populationId : username,
            username: username,
            profilePic: pic,
            pictureKey: isPopulation ? nil : avatarPath ?? String(pic),
            gamesPlayed: StatsWire.int(dict["gamesPlayed"]) ?? 0,
            winRate: d("winRate"),
            pointsPerGame: d("pointsPerGame"),
            bidsPerGame: d("bidsPerGame"),
            tricksPerBid: d("tricksPerBid"),
            setRate: d("setRate"),
            drag: d("drag"),
            faultsPerGame: d("faultsPerGame"),
            avgHSI: d("avgHSI"),
            rating: isPopulation ? nil : StatsWire.int(dict["rating"]),
            ratingError: isPopulation ? nil : StatsWire.int(dict["ratingError"]),
            ratingGames: isPopulation ? nil : StatsWire.int(dict["ratingGames"]),
            isPopulation: isPopulation
        )
    }

    /// The rows of a successful `leaderboardResponse` (rows without a username dropped), or nil
    /// when the reply is not a success with a `leaderboard` array.
    static func rows(fromResponse dict: [String: Any]) -> [LeaderboardEntry]? {
        guard dict["success"] as? Bool == true, let rows = dict["leaderboard"] as? [Any] else { return nil }
        var urls: [String: String] = [:]
        for (name, url) in dict["avatarUrls"] as? [String: Any] ?? [:] {
            if let url = url as? String { urls[name] = url }
        }
        return rows.compactMap { ($0 as? [String: Any]).flatMap { from($0, avatarUrls: urls) } }
    }
}

/// A sortable leaderboard column: the web LeaderboardPage's COLUMNS (same order, labels,
/// formats and preferred directions). The web shows no Faults/Game column, so neither does iOS.
enum LeaderboardColumn: String, CaseIterable, Identifiable {
    case gamesPlayed, winRate, rating, pointsPerGame, bidsPerGame, tricksPerBid, setRate, drag, avgHSI

    var id: String { rawValue }

    /// Whole games the rating needs (server game/rating/ratings.js RATED_GAMES).
    static let ratedGames = 30
    /// The games left to a first rating; nil once rated, or with no game graded.
    static func ratingGamesToGo(_ e: LeaderboardEntry) -> Int? {
        guard e.rating == nil, let n = e.ratingGames, n > 0 else { return nil }
        return max(1, ratedGames - n)
    }
    /// What a rating means in words (the web's explainRating, RatingTip.js; the same words in
    /// every client): the games in 100 won with Mary bots in the other three seats. nil with no
    /// graded game and for the population row.
    static func explain(_ e: LeaderboardEntry, isMe: Bool) -> String? {
        guard !e.isPopulation else { return nil }
        guard let rating = e.rating else {
            return ratingGamesToGo(e).map { "\($0) more \($0 == 1 ? "game" : "games") until a first rating." }
        }
        let whose = isMe ? "Your" : "\(e.username)'s", team = isMe ? "your team" : "\(e.username)'s team"
        let wins = Int((100 / (1 + pow(10, Double(1500 - rating) / 400))).rounded())
        let off = abs(wins - 50), games = off == 1 ? "win" : "wins"
        let seats = "With Mary bots in the other three seats, \(team) would win about \(wins) games in 100"
        let text = wins < 50 ? "\(whose) choices cost about \(off) \(games) in 100. \(seats) instead of 50."
            : wins > 50 ? "\(whose) choices add about \(off) \(games) in 100. \(seats) instead of 50."
            : "\(whose) choices are about as good as the Mary bot's. \(seats)."
        return text + (e.ratingError.map { " The true rating is very likely between \(rating - $0) and \(rating + $0)." } ?? "")
    }
    /// The line under the rows (the web's RATING_NOTE).
    static let ratingNote = "Rating compares your bids and plays with Mary's, our strongest bot (1500). A first rating takes \(ratedGames) games."

    /// The web's header label.
    var title: String {
        switch self {
        case .gamesPlayed: return "Games"
        case .winRate: return "Win %"
        case .rating: return "Rating"
        case .pointsPerGame: return "Pts/Game"
        case .bidsPerGame: return "Bids/Game"
        case .tricksPerBid: return "Tricks/Bid"
        case .setRate: return "Set %"
        case .drag: return "Drag"
        case .avgHSI: return "HSI"
        }
    }

    /// What VoiceOver says for the column.
    var spokenTitle: String {
        switch self {
        case .gamesPlayed: return "Games played"
        case .winRate: return "Win rate"
        case .rating: return "Rating"
        case .pointsPerGame: return "Points per game"
        case .bidsPerGame: return "Bids per game"
        case .tricksPerBid: return "Tricks per bid"
        case .setRate: return "Set rate"
        case .drag: return "Drag"
        case .avgHSI: return "Hand strength index"
        }
    }

    /// The direction a first tap sorts by (the web's defaultAscending: lower is better
    /// for tricks per bid, set rate and drag).
    var defaultAscending: Bool {
        switch self {
        case .tricksPerBid, .setRate, .drag: return true
        default: return false
        }
    }

    func value(_ e: LeaderboardEntry) -> Double {
        switch self {
        case .gamesPlayed: return Double(e.gamesPlayed)
        case .winRate: return e.winRate
        case .rating: return Double(e.rating ?? 0)
        case .pointsPerGame: return e.pointsPerGame
        case .bidsPerGame: return e.bidsPerGame
        case .tricksPerBid: return e.tricksPerBid
        case .setRate: return e.setRate
        case .drag: return e.drag
        case .avgHSI: return e.avgHSI
        }
    }

    /// The web's formatStatValue: integer, percent (1 decimal + "%"), ratio (2), decimal (1).
    func format(_ e: LeaderboardEntry) -> String {
        switch self {
        case .gamesPlayed: return "\(e.gamesPlayed)"
        case .winRate, .setRate: return String(format: "%.1f%%", value(e))
        case .tricksPerBid: return String(format: "%.2f", value(e))
        case .rating:
            // the web's ratingCell: "1464 ±41", "8 to go" before that, a dash with none
            if let r = e.rating { return "\(r)" + (e.ratingError.map { " \u{00B1}\($0)" } ?? "") }
            if let n = Self.ratingGamesToGo(e) { return "\(n) to go" }
            return "\u{2014}"
        default: return String(format: "%.1f", value(e))
        }
    }

    /// The column and its value as VoiceOver says them.
    func spoken(_ e: LeaderboardEntry) -> String {
        guard self == .rating else { return "\(spokenTitle) \(format(e))" }
        if let r = e.rating { return "Rating \(r)" + (e.ratingError.map { ", plus or minus \($0)" } ?? "") }
        if let n = Self.ratingGamesToGo(e) { return "\(n) more \(n == 1 ? "game" : "games") until a first rating" }
        return "No rating"
    }

    /// How the column's values order two rows; `.orderedSame` keeps the server's order.
    /// Rating (the web's compareRatings): rated players first whichever way it sorts, then the
    /// others, the nearest to a rating first.
    func order(_ a: LeaderboardEntry, _ b: LeaderboardEntry, ascending: Bool) -> ComparisonResult {
        var x = value(a), y = value(b), up = ascending
        if self == .rating, a.rating == nil || b.rating == nil {
            if (a.rating == nil) != (b.rating == nil) { return a.rating != nil ? .orderedAscending : .orderedDescending }
            (x, y, up) = (Double(a.ratingGames ?? -1), Double(b.ratingGames ?? -1), false)
        }
        if x == y { return .orderedSame }
        return (x < y) == up ? .orderedAscending : .orderedDescending
    }
}

/// The leaderboard's sort, as the web's: Win % descending at first; tapping the sorted
/// column flips its direction, another column sorts in that column's preferred direction.
/// The population row sorts with the players (by its own averages) and is never ranked.
struct LeaderboardSort: Equatable {
    var column: LeaderboardColumn = .winRate
    var ascending = false

    mutating func select(_ c: LeaderboardColumn) {
        if c == column {
            ascending.toggle()
        } else {
            column = c
            ascending = c.defaultAscending
        }
    }

    /// Stable: ties keep the server's order (win rate descending), like the web's Array.sort.
    func sorted(_ rows: [LeaderboardEntry]) -> [LeaderboardEntry] {
        rows.enumerated().sorted { a, b in
            switch column.order(a.element, b.element, ascending: ascending) {
            case .orderedAscending: return true
            case .orderedDescending: return false
            case .orderedSame: return a.offset < b.offset
            }
        }.map(\.element)
    }
}

/// Lenient reads of the stats replies' JSON values (JSONSerialization: NSNumber, NSString, NSNull).
enum StatsWire {
    /// A finite number (never a JSON boolean), or a numeric string.
    static func number(_ any: Any?) -> Double? {
        if let n = any as? NSNumber {
            guard CFGetTypeID(n) != CFBooleanGetTypeID(), n.doubleValue.isFinite else { return nil }
            return n.doubleValue
        }
        if let s = any as? String, let d = Double(s), d.isFinite { return d }
        return nil
    }

    static func int(_ any: Any?) -> Int? {
        number(any).flatMap { abs($0) < 1e15 ? Int($0.rounded()) : nil }
    }

    static func string(_ any: Any?) -> String? {
        guard let s = any as? String, !s.isEmpty else { return nil }
        return s
    }

    /// An array of names (non-strings dropped), or nil when it is not an array.
    static func strings(_ any: Any?) -> [String]? {
        (any as? [Any]).map { $0.compactMap { $0 as? String } }
    }

    /// A number as the web prints it with `${n}`: no decimals when whole.
    static func display(_ n: Double) -> String {
        if n == n.rounded(), abs(n) < 1e15 { return String(Int(n)) }
        return String(n)
    }
}
