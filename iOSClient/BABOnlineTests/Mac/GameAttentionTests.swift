#if os(macOS)
import XCTest
@testable import BAB_Online

/// Attention beyond bid turns (Mac, audit item 4, 2026-12-04): while the app is not in front,
/// my draw at a game's start, a tournament table formed for me and my Cut for a buck draw get
/// the turn's bounce / badge / notification (its rules and settings, their own words); a need
/// that closes without me (the draw's auto-draw, the bid clock's 0, a bot's play, the cut's
/// auto-draw) takes them back; a bot taking my seat says "A bot is playing for you."; never for
/// a spectator, never while the app is in front. The real GameState / TournamentState drive the
/// real GameAttentionWatcher into a TurnAttention over a recording output.
@MainActor
final class GameAttentionTests: XCTestCase {
    typealias P = TurnAttentionPolicy

    @MainActor
    final class Recorder {
        var active = false
        var nextId = 0
        var requests: [Int] = []
        var cancels: [Int] = []
        var badges: [Bool] = []
        var turns: [TurnAction] = []
        var posts: [String] = []
        var clears = 0
        var settings = P.Settings(bounces: true, notifies: true)

        var output: TurnAttention.Output {
            TurnAttention.Output(isActive: { self.active },
                                 request: { self.nextId += 1; self.requests.append(self.nextId); return self.nextId },
                                 cancel: { self.cancels.append($0) },
                                 setBadge: { self.badges.append($0) },
                                 notify: { self.turns.append($0) },
                                 clearNotifications: { self.clears += 1 },
                                 post: { self.posts.append($0) })
        }

        /// The badge shows now.
        var badged: Bool { badges.last == true }
    }

    private var recorder: Recorder!
    private var attention: TurnAttention!
    private var store: GameState!
    private var tournament: TournamentState!
    private var auth: AuthState!
    private var watcher: GameAttentionWatcher!
    private var actions: ActionCoordinator!

    override func setUp() async throws {
        recorder = Recorder()
        let r = recorder!
        attention = TurnAttention(output: r.output, settings: { r.settings })
        store = GameState()
        tournament = TournamentState()
        auth = AuthState()
        auth.username = "me"
        watcher = GameAttentionWatcher(game: store, tournament: tournament, auth: auth, attention: attention)
        // turns open from the reducer's live edge, as in the app
        let a = attention!
        actions = ActionCoordinator(store: store, emitter: FakeEmitter(), clock: ManualClock(), sounds: QuietSounds(),
                                    soundClock: ManualClock(), hapticClock: ManualClock(),
                                    haptics: { _ in }, vibratesOnTurn: { false }, isAppActive: { false },
                                    turnAttention: { a.turnOpened($0) })
        store.apply(.local(.identity(username: "me", playerId: "sid-me")))
    }

    override func tearDown() async throws {
        watcher = nil; actions = nil; attention = nil; store = nil; tournament = nil; auth = nil; recorder = nil
    }

    // MARK: - The pure rules

    func testTheWords() {
        XCTAssertEqual(P.drawTitle, "Draw a card: your game is starting")
        XCTAssertEqual(P.tableTitle, "Your tournament table is ready")
        XCTAssertEqual(P.cutTitle, "Cut for a buck: your draw")
        XCTAssertEqual(P.botPlayingTitle, "A bot is playing for you.")
        XCTAssertEqual(TableSettingsCopy.bounce, "Bounce the Dock icon when the game needs me")
        XCTAssertEqual(TableSettingsCopy.notify, "Notify me when the game needs me")
    }

    func testWhatNeedsMeOnTheTable() throws {
        var s = TableState()
        TableReducer.reduce(&s, .local(.identity(username: "me", playerId: "sid-me")))
        XCTAssertNil(AttentionNeeds.table(s), "no game")
        TableReducer.reduce(&s, .local(.enterGameContext(gameId: "g1", tournamentId: nil)))
        XCTAssertNil(AttentionNeeds.table(s), "a casual game's countdown: the draw asks")
        TableReducer.reduce(&s, T.ev("startDraw", ["start": true, "seq": 1]))
        XCTAssertEqual(AttentionNeeds.table(s), .start(gameId: "g1"))
        XCTAssertEqual(AttentionNeeds.startTitle(s), P.drawTitle)
        TableReducer.reduce(&s, T.ev("youDrew", ["card": T.card("spades", "A"), "drawOrder": 1]))
        XCTAssertNil(AttentionNeeds.table(s), "drawn")

        var t = TableState()
        TableReducer.reduce(&t, .local(.enterGameContext(gameId: "g2", tournamentId: "t1")))
        XCTAssertEqual(AttentionNeeds.table(t), .start(gameId: "g2"), "the tournament table formed")
        XCTAssertEqual(AttentionNeeds.startTitle(t), P.tableTitle)

        let bidding = T.dealtState()
        XCTAssertNil(AttentionNeeds.table(bidding), "not my turn")
        var turn = bidding
        TableReducer.reduce(&turn, T.ev("updateTurn", ["currentTurn": 1, "seq": 3]))
        XCTAssertEqual(AttentionNeeds.table(turn), .turn(TableReducer.turnCue(turn, .bid)))

        let watching = try T.state(fixture: "spectator-mid-hand")
        XCTAssertNil(AttentionNeeds.table(watching), "a spectator")
    }

    func testWhatTheCutNeedsOfMe() {
        let tournament = TournamentState()
        tournament.tournamentId = "t1"
        tournament.applyCut(.start, ["candidates": ["me", "kim"], "startsInMs": 15000])
        let need = { (me: String?, spectator: Bool, away: Bool) in
            AttentionNeeds.cut(tournament.cut, tournamentId: "t1", me: me, spectator: spectator, away: away)
        }
        XCTAssertEqual(need("me", false, false), .cut(tournamentId: "t1", round: 1), "the gather: round 1's draw")
        XCTAssertNil(need("bo", false, false), "not a candidate")
        XCTAssertNil(need("me", true, false), "a spectator")
        XCTAssertNil(need("me", false, true), "away")
        XCTAssertNil(AttentionNeeds.cut(tournament.cut, tournamentId: "", me: "me", spectator: false), "no tournament")
        tournament.applyCut(.round, ["round": 1, "participants": ["me", "kim"], "alive": ["me", "kim"], "closesInMs": 15000])
        XCTAssertEqual(need("me", false, false), .cut(tournamentId: "t1", round: 1), "the same need as the gather's")
        tournament.applyCut(.drew, ["round": 1, "username": "me", "slot": 3, "auto": false])
        XCTAssertNil(need("me", false, false), "drawn")
    }

    func testABotTookMySeatOnlyForMySeat() {
        let before = T.dealtState()
        var mine = before
        TableReducer.reduce(&mine, T.ev("playerLazyMode", ["position": 1, "botUsername": "Bot", "originalUsername": "me", "seq": 3]))
        XCTAssertTrue(AttentionNeeds.botTookMySeat(from: before, to: mine))
        var theirs = before
        TableReducer.reduce(&theirs, T.ev("playerLazyMode", ["position": 3, "botUsername": "Bot", "originalUsername": "P", "seq": 3]))
        XCTAssertFalse(AttentionNeeds.botTookMySeat(from: before, to: theirs))
        XCTAssertFalse(AttentionNeeds.botTookMySeat(from: mine, to: mine), "already watching")
    }

    // MARK: - The game's start

    func testMyDrawAsksOnceAndTheServersDrawTakesItBack() {
        store.apply(serverEvent: "allPlayersReady", payload: [["gameId": "g1"]])
        XCTAssertEqual(recorder.requests, [], "a casual game asks at its draw")
        store.apply(serverEvent: "startDraw", payload: [["start": true, "seq": 1]])
        XCTAssertEqual(recorder.requests, [1], "bounced")
        XCTAssertEqual(recorder.badges, [true])
        XCTAssertEqual(recorder.posts, [P.drawTitle])
        XCTAssertEqual(attention.attending, .start(gameId: "g1"))
        // the same draw again (a resync showing it): nothing more
        store.apply(serverEvent: "playerDrew", payload: [["username": "kim", "drawOrder": 1, "cardIndex": 4, "seq": 2]])
        XCTAssertEqual(recorder.requests, [1])
        XCTAssertEqual(recorder.posts, [P.drawTitle])
        // 30 s later the server draws for me (draw:watchdog): everything taken back
        store.apply(serverEvent: "youDrew", payload: [["card": T.card("hearts", "9"), "drawOrder": 1]])
        XCTAssertEqual(recorder.badges, [true, false])
        XCTAssertEqual(recorder.cancels, [1])
        XCTAssertEqual(recorder.clears, 1)
        XCTAssertNil(attention.attending)
    }

    func testATournamentTableAsksOnceThroughItsDraw() {
        TournamentSocketHandler.routeGameAssignment(["gameId": "g7", "tournamentId": "t1", "roundNumber": 2], to: store)
        XCTAssertEqual(recorder.posts, [P.tableTitle])
        XCTAssertEqual(recorder.requests, [1])
        store.apply(serverEvent: "allPlayersReady", payload: [["gameId": "g7"]])
        store.apply(serverEvent: "startDraw", payload: [["start": true, "seq": 1]])
        XCTAssertEqual(recorder.posts, [P.tableTitle], "the draw is the same game's start: asked once")
        XCTAssertEqual(recorder.requests, [1])
        XCTAssertTrue(recorder.badged, "still waiting for my draw")
        store.apply(serverEvent: "youDrew", payload: [["card": T.card("hearts", "9"), "drawOrder": 1]])
        XCTAssertFalse(recorder.badged)
        XCTAssertEqual(recorder.clears, 1)
    }

    func testASpectatorNeverAsks() throws {
        store.apply(.local(.enterLobby(lobbyId: "l1")))
        var snap = try FixtureLoader.v2Snapshot("created-countdown")
        snap["viewer"] = ["role": "spectator", "position": NSNull(), "ownerView": NSNull(), "canAct": false]
        let gameId = try XCTUnwrap(snap["gameId"] as? String)
        let seq = snap["seq"] as? Int ?? 0
        store.apply(serverEvent: "spectatorJoined", payload: [["gameId": gameId, "snapshot": snap]])
        store.apply(serverEvent: "startDraw", payload: [["start": true, "seq": seq + 1]])
        XCTAssertTrue(store.isSpectator)
        XCTAssertEqual(recorder.requests, [])
        XCTAssertEqual(recorder.badges, [])
        XCTAssertEqual(recorder.posts, [])
        // a spectator of the tournament's cut
        tournament.tournamentId = "t1"
        tournament.isSpectator = true
        tournament.applyCut(.start, ["candidates": ["me", "kim"], "startsInMs": 15000])
        tournament.applyCut(.round, ["round": 1, "participants": ["me", "kim"], "alive": ["me", "kim"], "closesInMs": 15000])
        XCTAssertEqual(recorder.posts, [])
        XCTAssertEqual(recorder.badges, [])
    }

    func testInFrontNothingAndTheNeedIsSpent() {
        recorder.active = true
        store.apply(serverEvent: "allPlayersReady", payload: [["gameId": "g1"]])
        store.apply(serverEvent: "startDraw", payload: [["start": true, "seq": 1]])
        XCTAssertEqual(recorder.requests, [])
        XCTAssertEqual(recorder.badges, [])
        XCTAssertEqual(recorder.posts, [])
        // switched away during the same draw: it was seen open, it asks no more
        recorder.active = false
        store.apply(serverEvent: "playerDrew", payload: [["username": "kim", "drawOrder": 1, "cardIndex": 4, "seq": 2]])
        watcher.tableChanged(store.state)
        XCTAssertEqual(recorder.requests, [])
        XCTAssertEqual(recorder.posts, [])
    }

    func testTheSettingsApply() {
        recorder.settings = P.Settings(bounces: false, notifies: false)
        store.apply(serverEvent: "allPlayersReady", payload: [["gameId": "g1"]])
        store.apply(serverEvent: "startDraw", payload: [["start": true, "seq": 1]])
        XCTAssertEqual(recorder.requests, [], "the bounce off")
        XCTAssertEqual(recorder.posts, [], "notifications off")
        XCTAssertEqual(recorder.badges, [true], "the badge always")
        attention.appActivated()
        XCTAssertEqual(recorder.badges, [true, false])
    }

    // MARK: - A turn that passes without me

    private func seat() {
        store.apply(.local(.enterGameContext(gameId: "g1", tournamentId: nil)))
        store.apply(T.ev("positionUpdate", [
            "positions": [1, 2, 3, 4], "sockets": ["sid-me", "bot:l", "sid-p", "bot:r"],
            "usernames": [["username": "me"], ["username": "L"], ["username": "P"], ["username": "R"]], "pics": [1, 2, 3, 4], "seq": 1,
        ]))
        store.apply(T.ev("gameStart", ["gameId": "g1", "hand": [T.card("spades", "A")], "trump": T.card("diamonds", "5"),
                                       "score1": 0, "score2": 0, "dealer": 4, "position": 1, "currentHand": 1, "seq": 2]))
    }

    func testTheBidClocksZeroTakesTheTurnBackAndABotTakingMySeatSaysSo() {
        seat()
        store.apply(T.ev("updateTurn", ["currentTurn": 1, "seq": 3]))
        XCTAssertEqual(recorder.turns, [.bid])
        XCTAssertTrue(recorder.badged)
        // the bid clock ran out: the server bid 0 for me
        store.apply(T.ev("bidReceived", ["position": 1, "bid": "0", "seq": 4]))
        XCTAssertFalse(recorder.badged, "my turn passed: the badge goes")
        XCTAssertEqual(recorder.clears, 1, "the turn's notification taken back")
        XCTAssertEqual(recorder.cancels, [1], "and the bounce")
        XCTAssertEqual(recorder.posts, [], "the clock's 0 is not a bot: no notice")
        store.apply(T.ev("doneBidding", ["bids": ["0", "1", "1", "1"], "lead": 1, "seq": 5]))
        store.apply(T.ev("updateTurn", ["currentTurn": 1, "seq": 6]))
        XCTAssertEqual(recorder.turns, [.bid, .play])
        XCTAssertTrue(recorder.badged, "my play turn")
        // 90 s idle: a bot takes my seat (playerLazyMode, the AFK timeout)
        store.apply(T.ev("playerLazyMode", ["position": 1, "botUsername": "Bot", "originalUsername": "me", "seq": 7]))
        XCTAssertEqual(store.table.viewer.role, .lazyWatcher)
        XCTAssertFalse(recorder.badged)
        XCTAssertEqual(recorder.posts, [P.botPlayingTitle], "one notice")
        XCTAssertNil(attention.attending)
        // the bot's play and the next turns: nothing more
        store.apply(T.ev("cardPlayed", ["card": T.card("spades", "A"), "position": 1, "seq": 8]))
        XCTAssertEqual(recorder.posts, [P.botPlayingTitle])
        // the app comes to the front: the notice goes too
        attention.appActivated()
        XCTAssertEqual(recorder.clears, 3)
    }

    func testTheBotNoticeIsOptInAndNeverInFront() {
        seat()
        recorder.settings.notifies = false
        store.apply(T.ev("updateTurn", ["currentTurn": 1, "seq": 3]))
        store.apply(T.ev("playerLazyMode", ["position": 1, "botUsername": "Bot", "originalUsername": "me", "seq": 4]))
        XCTAssertFalse(recorder.badged, "taken back")
        XCTAssertEqual(recorder.posts, [], "notifications off: no notice")

        // my own /lazy, typed in front
        setUpFresh()
        seat()
        recorder.active = true
        store.apply(T.ev("updateTurn", ["currentTurn": 1, "seq": 3]))
        store.apply(T.ev("playerLazyMode", ["position": 1, "botUsername": "Bot", "originalUsername": "me", "seq": 4]))
        XCTAssertEqual(recorder.posts, [])
        XCTAssertEqual(recorder.badges, [])
    }

    func testAnotherSeatsBotIsNotMine() {
        seat()
        store.apply(T.ev("updateTurn", ["currentTurn": 1, "seq": 3]))
        store.apply(T.ev("playerLazyMode", ["position": 3, "botUsername": "Bot", "originalUsername": "P", "seq": 4]))
        XCTAssertTrue(recorder.badged, "my turn still waits")
        XCTAssertEqual(recorder.posts, [])
    }

    func testAnotherNeedsCloseLeavesTheBadge() {
        seat()
        store.apply(T.ev("updateTurn", ["currentTurn": 1, "seq": 3]))
        attention.needClosed(.start(gameId: "g1"))
        XCTAssertTrue(recorder.badged, "the badge stands for my turn, not the game's start")
        attention.needClosed(.turn(TableReducer.turnCue(store.state, .bid)))
        XCTAssertFalse(recorder.badged)
    }

    // MARK: - Cut for a buck

    private func cut(_ type: CutState.Event, _ d: [String: Any]) { tournament.applyCut(type, d) }

    func testTheCutAsksAtTheGatherAndEachRoundUntilImAway() {
        tournament.tournamentId = "t1"
        cut(.start, ["candidates": ["me", "kim"], "startsInMs": 15000])
        XCTAssertEqual(recorder.posts, [P.cutTitle], "the gather: 15 s more to come back")
        XCTAssertEqual(recorder.requests, [1])
        cut(.round, ["round": 1, "participants": ["me", "kim"], "alive": ["me", "kim"], "closesInMs": 15000])
        XCTAssertEqual(recorder.posts, [P.cutTitle], "round 1 is the gather's need")
        // the round closed: the server drew for me (a strike)
        cut(.drew, ["round": 1, "username": "me", "slot": 2, "auto": true])
        XCTAssertFalse(recorder.badged)
        XCTAssertEqual(recorder.clears, 1)
        XCTAssertEqual(watcher.cutAutoDraws, 1)
        cut(.round, ["round": 2, "participants": ["me", "kim"], "alive": ["me", "kim"], "closesInMs": 15000])
        XCTAssertEqual(recorder.posts, [P.cutTitle, P.cutTitle], "round 2 needs my draw")
        XCTAssertTrue(recorder.badged)
        cut(.drew, ["round": 2, "username": "me", "slot": 4, "auto": true])
        XCTAssertFalse(recorder.badged)
        // away now: the server draws for me at the open, nothing waits for me
        cut(.round, ["round": 3, "participants": ["me", "kim"], "alive": ["me", "kim"], "closesInMs": 15000])
        XCTAssertEqual(recorder.posts.count, 2, "away: no ask")
        XCTAssertFalse(recorder.badged)
        cut(.drew, ["round": 3, "username": "me", "slot": 5, "auto": true])
        // a draw by hand ends it
        cut(.round, ["round": 4, "participants": ["me", "kim"], "alive": ["me", "kim"], "closesInMs": 15000])
        cut(.drew, ["round": 4, "username": "me", "slot": 1, "auto": false])
        XCTAssertEqual(watcher.cutAutoDraws, 0)
        cut(.round, ["round": 5, "participants": ["me", "kim"], "alive": ["me", "kim"], "closesInMs": 15000])
        XCTAssertEqual(recorder.posts.count, 3, "back: round 5 asks")
        // someone else's draw changes nothing
        cut(.drew, ["round": 5, "username": "kim", "slot": 0, "auto": false])
        XCTAssertTrue(recorder.badged)
    }

    /// Away after two timeouts, then a say-back tap in round 3: the server drops that draw as a
    /// repeat (no cutForABuckDrew comes back) but clears my strikes, so round 4 waits 15 s for me
    /// and a timeout is a strike: it asks (review of audit item 4).
    func testASayBackTapEndsAwayAndTheNextRoundAsks() {
        tournament.tournamentId = "t1"
        awayAfterTwoTimeouts()
        cut(.round, ["round": 3, "participants": ["me", "kim"], "alive": ["me", "kim"], "closesInMs": 15000])
        cut(.drew, ["round": 3, "username": "me", "slot": 5, "auto": true])
        XCTAssertEqual(recorder.posts.count, 2, "away: round 3 does not ask")
        // the tap (CutScreenModel.draw's canSayBack, TournamentEmitter.cutForABuckDraw)
        watcher.drewByHand()
        XCTAssertEqual(watcher.cutAutoDraws, 0)
        cut(.round, ["round": 4, "participants": ["me", "kim"], "alive": ["me", "kim"], "closesInMs": 15000])
        XCTAssertEqual(recorder.posts.count, 3, "back: round 4 asks")
        XCTAssertTrue(recorder.badged)
    }

    /// Away, then back on the lobby screen (returnToTournament, joinTournament's reattach): the
    /// server's noteBack clears my strikes right after its tournamentJoined, which loads the cut
    /// afresh; the next round asks.
    func testBackOnTheLobbyEndsAwayAndTheNextRoundAsks() {
        tournament.tournamentId = "t1"
        awayAfterTwoTimeouts()
        cut(.round, ["round": 3, "participants": ["me", "kim"], "alive": ["me", "kim"], "closesInMs": 15000])
        cut(.drew, ["round": 3, "username": "me", "slot": 5, "auto": true])
        tournament.loadFromServerState([
            "tournamentId": "t1", "phase": CutForABuck.phase,
            "cut": ["stage": "drawing", "round": 3, "inMs": 9000,
                    "participants": ["me", "kim"], "alive": ["me", "kim"],
                    "drawn": [["username": "me", "slot": 5]]] as [String: Any],
        ])
        XCTAssertEqual(watcher.cutAutoDraws, 0)
        XCTAssertEqual(recorder.posts.count, 2, "my round-3 draw is made: nothing to ask yet")
        cut(.round, ["round": 4, "participants": ["me", "kim"], "alive": ["me", "kim"], "closesInMs": 15000])
        XCTAssertEqual(recorder.posts.count, 3, "back: round 4 asks")
        XCTAssertTrue(recorder.badged)
    }

    /// Gather, rounds 1 and 2 timed out (the server drew for me twice): away. Posts: the gather's
    /// and round 2's.
    private func awayAfterTwoTimeouts() {
        cut(.start, ["candidates": ["me", "kim"], "startsInMs": 15000])
        cut(.round, ["round": 1, "participants": ["me", "kim"], "alive": ["me", "kim"], "closesInMs": 15000])
        cut(.drew, ["round": 1, "username": "me", "slot": 2, "auto": true])
        cut(.round, ["round": 2, "participants": ["me", "kim"], "alive": ["me", "kim"], "closesInMs": 15000])
        cut(.drew, ["round": 2, "username": "me", "slot": 4, "auto": true])
        XCTAssertEqual(watcher.cutAutoDraws, GameAttentionWatcher.cutAwayStrikes)
        XCTAssertEqual(recorder.posts.count, 2)
    }

    func testOutOfTheCutNothingAsks() {
        tournament.tournamentId = "t1"
        cut(.start, ["candidates": ["kim", "bo"], "startsInMs": 15000])
        cut(.round, ["round": 1, "participants": ["kim", "bo"], "alive": ["kim", "bo"], "closesInMs": 15000])
        XCTAssertEqual(recorder.posts, [])
        XCTAssertEqual(recorder.badges, [])
    }

    // MARK: - The notification's click

    func testAClickBringsTheMainWindowForward() {
        var reveals = 0
        let clicks = MacNotificationClicks(reveal: { reveals += 1 })
        let done = expectation(description: "handled")
        clicks.clicked { done.fulfill() }
        wait(for: [done], timeout: 2)
        XCTAssertEqual(reveals, 1)
    }

    func testTheMainWindowIsFoundAmongTheApps() {
        let other = NSWindow(contentRect: .init(x: 0, y: 0, width: 100, height: 100), styleMask: [.titled, .closable], backing: .buffered, defer: true)
        other.identifier = NSUserInterfaceItemIdentifier("stats")
        let main = NSWindow(contentRect: .init(x: 0, y: 0, width: 100, height: 100), styleMask: [.titled, .closable], backing: .buffered, defer: true)
        main.identifier = NSUserInterfaceItemIdentifier("main-AppWindow-1")
        XCTAssertIdentical(MacNotificationClicks.mainWindow(in: [other, main]), main)
        XCTAssertNil(MacNotificationClicks.mainWindow(in: [other]))
    }

    // MARK: -

    /// A second fresh setup within one test.
    private func setUpFresh() {
        recorder = Recorder()
        let r = recorder!
        attention = TurnAttention(output: r.output, settings: { r.settings })
        store = GameState()
        watcher = GameAttentionWatcher(game: store, tournament: tournament, auth: auth, attention: attention)
        let a = attention!
        actions = ActionCoordinator(store: store, emitter: FakeEmitter(), clock: ManualClock(), sounds: QuietSounds(),
                                    soundClock: ManualClock(), hapticClock: ManualClock(),
                                    haptics: { _ in }, vibratesOnTurn: { false }, isAppActive: { false },
                                    turnAttention: { a.turnOpened($0) })
        store.apply(.local(.identity(username: "me", playerId: "sid-me")))
    }
}

/// A sound player that plays nothing.
@MainActor
private final class QuietSounds: SoundPlaying {
    func play(_ kind: SoundKind) {}
}
#endif
