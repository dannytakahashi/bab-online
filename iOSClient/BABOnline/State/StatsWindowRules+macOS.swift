#if os(macOS)
import Foundation

/// The Mac Stats window as a native window (2026-12-04; owner: "it'd also be nice to have standard
/// macOS parts for leaderboard stats/records too"): the pure rules behind its Leaderboard table and
/// its Records table, so they can be unit-tested (`MacStatsWindowTests`). iOS keeps its sheet
/// (StatsView, LeaderboardView, RecordsView) and none of this.

// MARK: - Leaderboard: rows

/// One row of the Leaderboard table: the entry and its rank in the order shown (nil for the
/// population row, which sorts with the players and is never ranked).
struct LeaderboardTableRow: Identifiable, Equatable {
    let entry: LeaderboardEntry
    let rank: Int?
    var id: String { entry.id }
}

enum LeaderboardTableRows {
    /// The rows in `sort`'s order (`LeaderboardSort.sorted`, the iOS sheet's and the web's: the
    /// only sorter), each with its rank (`LeaderboardEntry.rank`).
    static func rows(_ entries: [LeaderboardEntry], sort: LeaderboardSort) -> [LeaderboardTableRow] {
        let sorted = sort.sorted(entries)
        return sorted.indices.map { LeaderboardTableRow(entry: sorted[$0], rank: LeaderboardEntry.rank(at: $0, in: sorted)) }
    }

    /// What VoiceOver (and the UI tests) read for a row's player cell: the iOS row's words
    /// ("Rank 2, kim", "Rank 3, ivy, you", "Population average").
    static func spokenName(_ row: LeaderboardTableRow, me: String) -> String {
        let e = row.entry
        if e.isPopulation { return "Population average" }
        let r = row.rank.map { "Rank \($0), " } ?? ""
        return r + e.username + (isMe(e, me: me) ? ", you" : "")
    }

    /// The signed-in player's own row (never the population row).
    static func isMe(_ e: LeaderboardEntry, me: String) -> Bool {
        !e.isPopulation && !me.isEmpty && e.username == me
    }

    /// The name the player cell shows: " (you)" after mine, as the Admin window's Players table.
    static func shownName(_ e: LeaderboardEntry, me: String) -> String {
        if e.isPopulation { return "Population" }
        return e.username + (isMe(e, me: me) ? " (you)" : "")
    }

    /// The rank cell: the number, "—" for the population row.
    static func rankText(_ rank: Int?) -> String {
        rank.map(String.init) ?? "\u{2014}"
    }
}

// MARK: - Leaderboard: the column headers' sort

/// A stat column header's comparator. The Table's `sortOrder` holds one of these; the rows are
/// still sorted by `LeaderboardSort` (`LeaderboardTableRows.rows`), whose rules stand: stable on
/// ties (the server's order), the population row sorted by its own averages.
struct LeaderboardComparator: SortComparator, Hashable {
    var column: LeaderboardColumn
    var order: SortOrder

    /// The header's comparator before it is clicked: the column's own first direction (the web's
    /// `defaultAscending`), so a first click on a header sorts it as the iOS Sort menu and the
    /// web's header do (`LeaderboardSort.select`).
    init(_ column: LeaderboardColumn) {
        self.column = column
        order = column.defaultAscending ? .forward : .reverse
    }

    init(column: LeaderboardColumn, order: SortOrder) {
        self.column = column
        self.order = order
    }

    var sort: LeaderboardSort { LeaderboardSort(column: column, ascending: order == .forward) }

    /// The order the column's values give the two rows (ties: the same).
    func compare(_ a: LeaderboardTableRow, _ b: LeaderboardTableRow) -> ComparisonResult {
        let x = column.value(a.entry), y = column.value(b.entry)
        if x == y { return .orderedSame }
        return (x < y) == (order == .forward) ? .orderedAscending : .orderedDescending
    }
}

enum LeaderboardTableSort {
    /// The Table's `sortOrder` for the state's sort.
    static func comparators(for sort: LeaderboardSort) -> [LeaderboardComparator] {
        [LeaderboardComparator(column: sort.column, order: sort.ascending ? .forward : .reverse)]
    }

    /// The state's sort after a header click: the Table puts the clicked column first (its order
    /// flipped when it was already the sorted one). Nothing there keeps the sort as it was.
    static func sort(from comparators: [LeaderboardComparator], keeping current: LeaderboardSort) -> LeaderboardSort {
        comparators.first?.sort ?? current
    }
}

// MARK: - Leaderboard: a row's profile

enum LeaderboardRowMenu {
    /// The context menu's one item (and what a double click or Return opens).
    static let viewProfile = "View Profile"

    /// Whose profile a row's View Profile, double click or Return opens: any player's row, mine
    /// included (owner 2026-11-28), never the population row (`LeaderboardEntry.offersProfile`,
    /// the iOS avatar tap's rule).
    static func profile(for row: LeaderboardTableRow?) -> String? {
        guard let e = row?.entry, e.offersProfile else { return nil }
        return e.username
    }

    /// The profile inspector's subject for the selected row (its id: a player's row is their
    /// username, `LeaderboardEntry.populationId` the population's): the player's profile, "No
    /// Profile" for the population row, "No Selection" for none. Read from the selection alone,
    /// never from the rows: a scope change empties the rows while the next scope loads, and the
    /// selected player may not be on that scope's board at all, yet their profile still shows
    /// (review, 2026-12-04: the rows' lookup closed the profile on every scope change).
    static func inspected(selection id: LeaderboardEntry.ID?) -> MacProfileSubject {
        guard let id, !id.isEmpty else { return .noSelection }
        if id == LeaderboardEntry.populationId { return .noProfile(populationNoProfile) }
        return .player(id)
    }

    static let populationNoProfile = "The population row is everyone's average, not a player."

    /// The row a selection names (one row only).
    static func row(_ ids: Set<String>, in rows: [LeaderboardTableRow]) -> LeaderboardTableRow? {
        guard ids.count == 1, let id = ids.first else { return nil }
        return rows.first { $0.id == id }
    }
}

// MARK: - Leaderboard: widths

/// The Leaderboard table's column widths and the window's default size. The default window is
/// wide enough for every column at its ideal width with the Table's own spacing between them, so
/// Avg HSI (the last) needs no horizontal scrolling and a 20-character name (a new account's
/// longest, e.g. "Christopher Johnson1") with " (you)" is never cut off at the default size
/// (`MacStatsWindowTests` measures the name in the system font and lays the real Table out at
/// that width); a longer one has its name as a tooltip.
enum LeaderboardTableMetrics {
    static let avatar: CGFloat = 20
    /// What the Mac's SwiftUI Table adds to each column's width: its NSTableView's intercell
    /// spacing (17 pt, measured: the VM's screenshots and `testEveryColumnFitsTheDefaultWindow`).
    static let columnSpacing: CGFloat = 17
    /// The inset style's margin either side of the rows (about 7 pt in the VM's screenshots).
    static let tableInset: CGFloat = 8
    /// A vertical scroller, when the system shows scroll bars always and the rows overflow.
    static let scroller: CGFloat = 16
    static let rank = (min: CGFloat(28), ideal: CGFloat(34))
    static let player = (min: CGFloat(150), ideal: CGFloat(240))

    /// A stat column's widths: room at the ideal width for its header ("Bids/Game") with the sort
    /// indicator, and its widest value.
    static func stat(_ c: LeaderboardColumn) -> (min: CGFloat, ideal: CGFloat) {
        switch c {
        case .gamesPlayed: return (44, 62)
        case .winRate, .setRate: return (48, 60)
        case .pointsPerGame: return (56, 78)
        case .bidsPerGame: return (60, 84)
        case .tricksPerBid: return (60, 78)
        case .drag: return (40, 52)
        case .avgHSI: return (36, 48)
        }
    }

    /// Every column at its ideal width, with the Table's spacing after each, its insets either
    /// side and a vertical scroller (998 pt; was 916, which left Avg HSI off the window's edge).
    static var idealTableWidth: CGFloat {
        let columns = [rank.ideal, player.ideal] + LeaderboardColumn.allCases.map { stat($0).ideal }
        return columns.reduce(0, +) + CGFloat(columns.count) * columnSpacing + 2 * tableInset + scroller
    }

    /// The Stats window's default size (MacAuxWindows): every column at its ideal beside the
    /// leaderboard's profile inspector at its ideal width (review of the native profile,
    /// 2026-12-04: at the table's width alone the inspector pushed the last columns off).
    static var defaultWindow: CGSize {
        CGSize(width: max(900, idealTableWidth.rounded(.up)) + MacProfileLayout.inspectorIdeal, height: 680)
    }
}

// MARK: - Records

/// One row of the Records table: a record (the web's five, `RecordRow`), a superlative (Lucky Buck
/// among them: rendered from the reply alone), or a period with no games.
struct RecordsTableRow: Identifiable, Equatable {
    enum Kind: Equatable {
        case record(RecordRow.Tone)
        case superlative
        /// A period with no recorded game: "No games yet" alone.
        case noGames
    }

    let id: String
    let kind: Kind
    /// The Record column: the record's label, the superlative's title, or "No games yet".
    let title: String
    /// The Holders column: the players, a win's winners and losers as their own lines.
    let holders: [RecordRow.Line]
    /// The Value column; nil: "No games yet" there.
    let value: String?
    /// Under the value (a win's score, "610 - -95"), or nil.
    let detail: String?
    /// One VoiceOver label for the row: the iOS card's words (`RecordRow.spoken`,
    /// `GameRecords.Superlative.spoken`).
    let spoken: String
    /// `records.<period>.<label>`, `records.<period>.superlative.<id>`, `records.<period>.none`.
    let identifier: String
}

/// One section of the Records table: a period's records (its title and game count in the
/// header), or its superlatives.
struct RecordsTableSection: Identifiable, Equatable {
    enum Kind: Equatable { case records, superlatives }
    let period: GameRecords.Period
    let kind: Kind
    let title: String
    /// "1,234 games played" in the records section's header; nil: not known (not shown).
    let games: String?
    let rows: [RecordsTableRow]
    var id: String { "\(period.rawValue).\(kind == .records ? "records" : "superlatives")" }
    /// `records.period.<period>` (the records header), `records.<period>.superlatives`.
    var identifier: String {
        kind == .records ? "records.period.\(period.rawValue)" : "records.\(period.rawValue).superlatives"
    }
}

enum RecordsTableRows {
    static let noGames = "No games yet"

    /// Every period in the web's order (All Time, This Year, This Month): its records section,
    /// then its superlatives section when it has any.
    static func sections(_ records: GameRecords) -> [RecordsTableSection] {
        GameRecords.Period.allCases.flatMap { p -> [RecordsTableSection] in
            let games = records.games(in: p).map(StatsWindowCopy.gamesPlayed)
            guard let period = records.periods[p] else {
                let none = RecordsTableRow(id: "\(p.rawValue).none", kind: .noGames, title: noGames, holders: [], value: nil,
                                           detail: nil, spoken: noGames, identifier: "records.\(p.rawValue).none")
                return [RecordsTableSection(period: p, kind: .records, title: p.title, games: games, rows: [none])]
            }
            var out = [RecordsTableSection(period: p, kind: .records, title: p.title, games: games,
                                           rows: RecordRow.rows(period).map { row(p, $0) })]
            if !period.superlatives.isEmpty {
                out.append(RecordsTableSection(period: p, kind: .superlatives, title: "\(p.title) Superlatives", games: nil,
                                               rows: period.superlatives.map { row(p, $0) }))
            }
            return out
        }
    }

    /// A record: its label and tone, the players (a win: winners and losers) and the value, with
    /// a win's score under it.
    static func row(_ p: GameRecords.Period, _ r: RecordRow) -> RecordsTableRow {
        let sides = r.lines.contains { if case .plain = $0 { return false } else { return true } }
        let plain = r.lines.compactMap { line -> String? in if case .plain(let s) = line { return s } else { return nil } }
        return RecordsTableRow(
            id: "\(p.rawValue).\(r.label)", kind: .record(r.tone), title: r.label,
            holders: sides ? r.lines.filter { if case .plain = $0 { return false } else { return true } } : r.lines,
            value: r.value, detail: sides && !plain.isEmpty ? plain.joined(separator: " ") : nil,
            spoken: r.spoken, identifier: "records.\(p.rawValue).\(r.label)")
    }

    /// A superlative: its title, the names joined ", " and the server's detail as the value.
    static func row(_ p: GameRecords.Period, _ s: GameRecords.Superlative) -> RecordsTableRow {
        RecordsTableRow(id: "\(p.rawValue).superlative.\(s.id)", kind: .superlative, title: s.title,
                        holders: [.plain(s.namesLine)], value: s.detail, detail: nil, spoken: s.spoken,
                        identifier: "records.\(p.rawValue).superlative.\(s.id)")
    }

    /// A line of the Holders column as plain text (a tooltip, a cut-off cell).
    static func text(_ line: RecordRow.Line) -> String {
        switch line {
        case .plain(let s), .winner(let s), .loser(let s): return s
        }
    }
}

// MARK: - Words

enum StatsWindowCopy {
    /// "1,234 games played" / "1 game played" (the iOS line's words).
    static func gamesPlayed(_ n: Int) -> String {
        n.formatted() + (n == 1 ? " game played" : " games played")
    }

    /// A refresh that failed with data still shown (the iOS banner's words).
    static func refreshFailed(_ f: StatsFailure) -> String {
        f.isRateLimited ? "Too many requests. Showing the last update." : "Couldn't refresh: \(f.message)"
    }

    /// The first request failed: the title, the line under it.
    static func failure(_ f: StatsFailure, what: String) -> (title: String, message: String, symbol: String, identifier: String) {
        f.isRateLimited
            ? ("Too Many Requests", "Please wait a moment, then try again.", "hourglass", "stats.rateLimited")
            : ("Couldn't Load \(what)", f.message, "exclamationmark.triangle", "stats.error")
    }

    /// No row in the scope (the iOS sheet's words).
    static func empty(_ scope: StatsScope) -> (title: String, message: String) {
        switch scope {
        case .human: return ("No Players Yet", "No players have completed games yet.")
        case .bots: return ("No Bot Games Yet", StatsScope.botsFromNowNote)
        case .all: return ("No Players Yet", "No players have completed games yet. " + StatsScope.botsFromNowNote)
        }
    }
}
#endif
