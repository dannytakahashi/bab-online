#if os(macOS)
import Combine
import Foundation

/// What needs me now, read off the table and the cut (Mac, audit item 4, 2026-12-04: "Get
/// attention when the game starts, not only on your first bid"). Pure.
///
/// - My bid or play turn (`TableState.myTurn`; TurnAttention opens it from the reducer's live
///   edge, this only says when it closed).
/// - My game's start, one need per game: the tournament table the server formed for me
///   (tournamentGameAssignment puts the game's context on the table, phase `.waiting` with its
///   tournament), then my draw for the deal (startDraw: the draw open and mine not drawn; the
///   server draws for me after 30 s, `draw:watchdog`). Only an entrant: allPlayersReady and the
///   assignment go to the table's humans only, a spectator is `.spectator`, a lazy owner
///   `.lazyWatcher`.
/// - My draw in a Cut for a buck round (`CutState.canDraw`: the round open, me still in, mine
///   not drawn; 15 s, and a timeout is a strike), and the gather before round 1 when I am one of
///   its candidates (cutForABuckStart: 15 s more to come back). Never for a spectator; never
///   while I am away (`away`: the server drew for me in the last two rounds, so it draws for
///   me at each open until I draw by hand: nothing waits for me).
enum AttentionNeeds {
    static func table(_ s: TableState) -> AttentionNeed? {
        if case .choosing(let action) = s.myTurn { return .turn(TableReducer.turnCue(s, action)) }
        guard let gameId = s.table.gameId, s.table.viewer.role == .entrant else { return nil }
        switch s.table.phase {
        case .waiting where s.table.tournamentId != nil:
            return .start(gameId: gameId)
        case .draw(let d) where d.stage == .drawing && !d.hasDrawn:
            return .start(gameId: gameId)
        default:
            return nil
        }
    }

    /// The start's words: a tournament's table, else my draw for the deal.
    static func startTitle(_ s: TableState) -> String {
        s.table.tournamentId != nil ? TurnAttentionPolicy.tableTitle : TurnAttentionPolicy.drawTitle
    }

    static func cut(_ c: CutState?, tournamentId: String, me: String?, spectator: Bool, away: Bool = false) -> AttentionNeed? {
        guard let c, !tournamentId.isEmpty, !spectator, !away, let me, !me.isEmpty else { return nil }
        if c.stage == .gather, c.isInCut(me) { return .cut(tournamentId: tournamentId, round: c.round + 1) }
        return c.canDraw(me: me, spectator: spectator) ? .cut(tournamentId: tournamentId, round: c.round) : nil
    }

    /// A bot took my seat at this table: I held it (`.seat`) and now watch its bot
    /// (playerLazyMode for my position: the AFK timeout, or my own /lazy).
    static func botTookMySeat(from old: TableState, to new: TableState) -> Bool {
        old.table.viewer.role == .seat && new.table.viewer.role == .lazyWatcher
            && old.table.gameId != nil && old.table.gameId == new.table.gameId
    }
}

/// Follows the table (GameState) and the cut (TournamentState) and tells TurnAttention what
/// needs me, what closed without me and when a bot took my seat (`AttentionNeeds`). TurnAttention
/// does nothing while the app is in front (the policy), and nothing in a hosted unit-test run
/// (its platform output); the app starts this once, beside the socket (AppGraph.setupSocket).
@MainActor
final class GameAttentionWatcher {
    private static var running: GameAttentionWatcher?
    /// The server's CUT_AWAY_STRIKES.
    static let cutAwayStrikes = 2

    /// The app's one watcher (once).
    static func start(game: GameState, tournament: TournamentState, auth: AuthState) {
        guard running == nil else { return }
        running = GameAttentionWatcher(game: game, tournament: tournament, auth: auth)
    }

    /// This app sent a cut draw (TournamentEmitter.cutForABuckDraw): the server clears my away
    /// strikes on any draw of mine, even one it drops as a repeat (the say-back tap).
    nonisolated static func cutDrawSent() {
        if Thread.isMainThread {
            MainActor.assumeIsolated { running?.drewByHand() }
        } else {
            DispatchQueue.main.async { MainActor.assumeIsolated { running?.drewByHand() } }
        }
    }

    private let attention: TurnAttention
    private var lastTable: TableState?
    private var tableNeed: AttentionNeed?
    private var cutNeed: AttentionNeed?
    /// My draws the server made in a row this cut (CUT_AWAY_STRIKES: from 2 it draws for me at
    /// each open), and the last cut event counted (`CutState.seq`). The server clears its count
    /// (cutForABuck.js) on my draw by hand, on any c2s draw of mine even one it drops (the say-back
    /// tap: `drewByHand`), and on noteBack (returnToTournament, joinTournament's reattach: both
    /// answer tournamentJoined first, which loads the cut afresh, `last == .restore`); so does this.
    private(set) var cutAutoDraws = 0
    private var cutSeq: Int?
    private var cancellables = Set<AnyCancellable>()

    init(game: GameState, tournament: TournamentState, auth: AuthState, attention: TurnAttention? = nil) {
        self.attention = attention ?? .shared
        lastTable = game.state
        tableNeed = AttentionNeeds.table(game.state)
        // `$table` publishes as GameState.apply sets the slice; the whole state is already set
        game.$table
            .sink { [weak self, weak game] _ in
                guard let self, let game else { return }
                self.tableChanged(game.state)
            }
            .store(in: &cancellables)
        tournament.$cut
            .combineLatest(tournament.$tournamentId, tournament.$isSpectator, auth.$username)
            .sink { [weak self] cut, tournamentId, spectator, me in
                self?.cutChanged(cut, tournamentId: tournamentId, me: me, spectator: spectator)
            }
            .store(in: &cancellables)
    }

    /// The table changed (internal for GameAttentionTests).
    func tableChanged(_ s: TableState) {
        let need = AttentionNeeds.table(s)
        let botTook = lastTable.map { AttentionNeeds.botTookMySeat(from: $0, to: s) } ?? false
        lastTable = s
        if need != tableNeed {
            if let old = tableNeed { attention.needClosed(old) }
            tableNeed = need
            // a turn opens from the reducer's live edge (ActionCoordinator), never from here
            if let need, case .start = need { attention.needOpened(need, title: AttentionNeeds.startTitle(s)) }
        }
        if botTook { attention.botPlaysForMe() }
    }

    /// The cut changed (internal for GameAttentionTests).
    func cutChanged(_ c: CutState?, tournamentId: String, me: String?, spectator: Bool) {
        if let c, c.last == .restore {
            // the cut loaded from the server (tournamentJoined): back, no strikes; no event since
            cutSeq = c.seq
            cutAutoDraws = 0
        } else if let c, c.seq != cutSeq {
            cutSeq = c.seq
            if c.stage == .gather { cutAutoDraws = 0 }
            if case .drew(let who, _, let auto) = c.last, who == me { cutAutoDraws = auto ? cutAutoDraws + 1 : 0 }
        } else if c == nil {
            cutSeq = nil
            cutAutoDraws = 0
        }
        let need = AttentionNeeds.cut(c, tournamentId: tournamentId, me: me, spectator: spectator,
                                      away: cutAutoDraws >= Self.cutAwayStrikes)
        guard need != cutNeed else { return }
        if let old = cutNeed { attention.needClosed(old) }
        cutNeed = need
        if let need { attention.needOpened(need, title: TurnAttentionPolicy.cutTitle) }
    }

    /// I sent a cut draw (internal for GameAttentionTests): no longer away, the next round waits
    /// for me (the server's strikes cleared). The need follows at the next cut event.
    func drewByHand() {
        cutAutoDraws = 0
    }
}
#endif
