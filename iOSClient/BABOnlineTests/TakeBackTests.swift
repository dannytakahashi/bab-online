import XCTest
@testable import BAB_Online

/// "Take back control" (State/Table/TakeBack.swift, Views/Game/TakeBackPill.swift): the button
/// under my seat while a bot plays it, which sends /active as typed and waits for my seat.
@MainActor
final class TakeBackTests: XCTestCase {
    private func coordinator(_ store: GameState, _ emitter: FakeEmitter, _ clock: ManualClock) -> ActionCoordinator {
        ActionCoordinator(store: store, emitter: emitter, clock: ManualClock(), sounds: RecordingSounds(),
                          soundClock: ManualClock(), tunePlayer: FakeTunePlayer(SoundClock()), askClock: ManualClock(),
                          takeBackClock: clock)
    }

    /// The lazy-at-seat fixture (seat 1, ora, played by 🤖 Sharon, seq 16) in a store.
    private func lazyStore(_ fixture: String = "lazy-at-seat") throws -> GameState {
        let store = GameState()
        store.apply(.local(.identity(username: "ora", playerId: "sid-ora")))
        store.apply(.snapshot(try T.snapshot(fixture), .rejoin, hints: nil))
        return store
    }

    // MARK: - Who sees it

    func testItShowsOnlyWhileABotPlaysMyOwnSeat() throws {
        // /lazy or AFK at the seat (ownerView seat), and a lazy / resigned owner back watching (watch)
        XCTAssertTrue(TakeBackRules.shows(try T.state(fixture: "lazy-at-seat")))
        XCTAssertTrue(TakeBackRules.shows(try T.state(fixture: "lazy-watcher")))
        // a resigned seat I came back to: the server's lazyWatcher too (snapshotV2), and /active takes it
        let resigned = try T.snapshot("lazy-watcher") { raw in
            var seats = raw["seats"] as! [[String: Any]]
            seats[1]["controller"] = "resignBot"
            seats[1]["lazy"] = false
            raw["seats"] = seats
        }
        XCTAssertTrue(TakeBackRules.shows(TableReducer.state(from: resigned, hints: nil, previous: nil, source: .rejoin)))
        // my own human seat, a pure spectator: no button
        XCTAssertFalse(TakeBackRules.shows(try T.state(fixture: "bidding-mid")))
        XCTAssertFalse(TakeBackRules.shows(try T.state(fixture: "spectator-mid-hand")))
        // a seat I left (/leave: gone) leaves me a spectator, and the server refuses /active there
        let left = try T.snapshot("lazy-at-seat") { raw in
            var seats = raw["seats"] as! [[String: Any]]
            seats[0]["presence"] = "gone"
            raw["seats"] = seats
            raw["viewer"] = ["role": "spectator", "position": NSNull(), "ownerView": NSNull(), "canAct": false]
            raw["hand"] = NSNull()
            raw["hsi"] = NSNull()
        }
        XCTAssertFalse(TakeBackRules.shows(TableReducer.state(from: left, hints: nil, previous: nil, source: .spectate)))
    }

    func testItGoesUnderTheResultsAndWhenMySeatIsMineAgain() throws {
        let store = try lazyStore()
        XCTAssertTrue(store.showsTakeBack)
        store.apply(T.ev("playerActiveMode", ["position": 1, "username": "ora", "pic": 5, "seq": 17]))
        XCTAssertEqual(store.table.viewer.role, .seat)
        XCTAssertFalse(store.showsTakeBack, "back at my seat")

        let ended = try lazyStore()
        ended.apply(T.ev("gameEnd", ["score": ["team1": 100, "team2": 50], "tournamentId": NSNull(), "seq": 17]))
        XCTAssertEqual(ended.table.viewer.role, .lazyWatcher)
        XCTAssertFalse(ended.showsTakeBack, "the game is over: nothing to take back")
    }

    func testTheWordsAndTheCommand() {
        XCTAssertEqual(TakeBackRules.command, "/active", "exactly what typing /active sends")
        XCTAssertEqual(TakeBackRules.buttonTitle, "Take back control")
        XCTAssertEqual(TakeBackRules.menuTitle, "Take Back Control")
        XCTAssertEqual(TakeBackRules.caption, "A bot is playing for you.")
        XCTAssertFalse(TakeBackRules.caption.contains("/active"), "nobody is told to type it")
        XCTAssertLessThanOrEqual(TakeBackRules.wait, 6, "a few seconds")
        // the chat's command list keeps /active
        XCTAssertTrue(GameLogPanel.commands(pureSpectator: false, leave: .endsGame).map(\.command).contains("/active"))
    }

    // MARK: - The tap

    func testATapSendsActiveAndWaitsThenLapses() throws {
        let emitter = FakeEmitter(), clock = ManualClock()
        let empty = GameState()
        XCTAssertFalse(coordinator(empty, emitter, clock).takeBack(connected: true), "no table: nothing to take back")

        let store = try lazyStore()
        let actions = coordinator(store, emitter, clock)
        XCTAssertFalse(actions.takeBack(connected: false))
        XCTAssertEqual(store.notice?.text, AssistRules.reconnecting, "offline: the reconnecting notice")
        XCTAssertEqual(emitter.sent, [])
        XCTAssertFalse(store.takeBackSent)

        XCTAssertTrue(actions.takeBack(connected: true))
        XCTAssertEqual(emitter.sent, [.chat("/active")], "the chat's /active, nothing else on the wire")
        XCTAssertTrue(store.takeBackSent, "disabled while it waits")
        XCTAssertTrue(store.showsTakeBack, "still shown (with its spinner)")
        XCTAssertFalse(actions.takeBack(connected: true), "one tap, one /active")
        XCTAssertEqual(emitter.sent.count, 1)

        clock.advance(TakeBackRules.wait - 0.1)
        XCTAssertTrue(store.takeBackSent)
        clock.advance(0.2)
        XCTAssertFalse(store.takeBackSent, "nothing changed in time: it may be tapped again")
        XCTAssertTrue(actions.takeBack(connected: true))
        XCTAssertEqual(emitter.sent, [.chat("/active"), .chat("/active")])
    }

    func testMySeatComingBackEndsTheWait() throws {
        let emitter = FakeEmitter(), clock = ManualClock()
        let store = try lazyStore()
        let actions = coordinator(store, emitter, clock)
        XCTAssertTrue(actions.takeBack(connected: true))
        // another owner's /active is not mine
        store.apply(T.ev("playerActiveMode", ["position": 2, "username": "max", "pic": 10, "seq": 17]))
        XCTAssertTrue(store.takeBackSent, "another seat's return changes nothing for me")
        store.apply(T.ev("playerActiveMode", ["position": 1, "username": "ora", "pic": 5, "seq": 18]))
        XCTAssertFalse(store.takeBackSent)
        XCTAssertFalse(store.showsTakeBack)
        clock.advance(TakeBackRules.wait)
        XCTAssertFalse(store.takeBackSent, "the lapse finds nothing to undo")
        XCTAssertFalse(actions.takeBack(connected: true), "at my seat: nothing to send")
    }

    func testTheWatchViewsRestoreEndsTheWait() throws {
        // from the watch view the server answers /active with restorePlayerState (a snapshot carrier)
        let emitter = FakeEmitter(), clock = ManualClock()
        let store = try lazyStore("lazy-watcher")
        let actions = coordinator(store, emitter, clock)
        XCTAssertTrue(actions.takeBack(connected: true))
        // a resync that still has a bot at my seat keeps the wait
        store.apply(.snapshot(try T.snapshot("lazy-watcher"), .requested("gap-1"), hints: nil))
        XCTAssertTrue(store.takeBackSent)
        let back = try T.snapshot("lazy-watcher") { raw in
            var seats = raw["seats"] as! [[String: Any]]
            seats[1]["controller"] = "human"
            seats[1]["lazy"] = false
            seats[1]["isBot"] = false
            seats[1]["username"] = "max"
            raw["seats"] = seats
            raw["viewer"] = ["role": "seat", "position": 2, "ownerView": "seat", "canAct": false]
            raw["seq"] = 19
        }
        store.apply(.snapshot(back, .rejoin, hints: nil))
        XCTAssertEqual(store.table.viewer.role, .seat)
        XCTAssertFalse(store.takeBackSent)
        XCTAssertFalse(store.showsTakeBack)
    }

    func testARefusalEndsTheWaitButThePausedTablesHoldDoesNot() throws {
        let emitter = FakeEmitter(), clock = ManualClock()
        let store = try lazyStore()
        let actions = coordinator(store, emitter, clock)
        XCTAssertTrue(actions.takeBack(connected: true))
        // a paused table holds the command to its resume: still waiting
        SocketService.routeTableError(chatError(TakeBackRules.heldLine), to: store)
        XCTAssertTrue(store.takeBackSent)
        XCTAssertTrue(store.takeBackHeld)
        // another handler's failure is not my chat's
        SocketService.routeTableError(["code": "rejected", "handler": "requestSnapshot", "message": "Too many requests"], to: store)
        XCTAssertTrue(store.takeBackSent)
        // the server refused the chat line: tap again at once (its toast says why)
        SocketService.routeTableError(chatError("Not in lazy mode."), to: store)
        XCTAssertFalse(store.takeBackSent)
        XCTAssertFalse(store.takeBackHeld)
        XCTAssertTrue(actions.takeBack(connected: true))
        XCTAssertTrue(TakeBackRules.endsWait(handler: "chatMessage", message: "Reconnect to take your seat back."))
        XCTAssertFalse(TakeBackRules.endsWait(handler: "chatMessage", message: TakeBackRules.heldLine))
        XCTAssertFalse(TakeBackRules.endsWait(handler: nil, message: "Not in lazy mode."))
    }

    private func chatError(_ message: String) -> [String: Any] {
        ["code": "rejected", "handler": "chatMessage", "message": message]
    }

    func testAPausedTablesHoldWaitsPastTheLapseForTheResume() throws {
        let emitter = FakeEmitter(), clock = ManualClock()
        let store = try lazyStore()
        let actions = coordinator(store, emitter, clock)
        XCTAssertTrue(actions.takeBack(connected: true))
        SocketService.routeTableError(chatError(TakeBackRules.heldLine), to: store)
        XCTAssertTrue(store.takeBackHeld)
        // a pause outlasts the wait: no second /active (it would be held too, then refused
        // "Not in lazy mode." once the first one took the seat back)
        clock.advance(TakeBackRules.wait * 4)
        XCTAssertTrue(store.takeBackSent, "held to the resume: still waiting")
        XCTAssertFalse(actions.takeBack(connected: true))
        XCTAssertEqual(emitter.sent, [.chat("/active")])
        // a resync while paused (a bot still at my seat) keeps the hold
        store.apply(.snapshot(try T.snapshot("lazy-at-seat"), .requested("gap-1"), hints: nil))
        XCTAssertTrue(store.takeBackSent)
        XCTAssertTrue(store.takeBackHeld)
        // the resume runs it: my seat comes back
        store.apply(T.ev("playerActiveMode", ["position": 1, "username": "ora", "pic": 5, "seq": 17]))
        XCTAssertFalse(store.takeBackSent)
        XCTAssertFalse(store.takeBackHeld)
        XCTAssertFalse(store.showsTakeBack)
    }

    func testMySocketDroppingEndsAHeldWait() throws {
        // the server drops a held command whose socket is gone: after the rejoin it may be tapped again
        let emitter = FakeEmitter(), clock = ManualClock()
        let store = try lazyStore()
        let actions = coordinator(store, emitter, clock)
        XCTAssertTrue(actions.takeBack(connected: true))
        SocketService.routeTableError(chatError(TakeBackRules.heldLine), to: store)
        store.apply(.local(.connectionLost))
        XCTAssertFalse(store.takeBackSent)
        XCTAssertFalse(store.takeBackHeld)
        store.apply(.snapshot(try T.snapshot("lazy-at-seat"), .rejoin, hints: nil))
        XCTAssertTrue(store.showsTakeBack)
        XCTAssertTrue(actions.takeBack(connected: true))
        XCTAssertEqual(emitter.sent, [.chat("/active"), .chat("/active")])
        // a fresh tap is not held: it lapses as usual
        XCTAssertFalse(store.takeBackHeld)
        clock.advance(TakeBackRules.wait + 0.1)
        XCTAssertFalse(store.takeBackSent)
    }

    func testARefusalOfAnotherTypedLineKeepsTheWait() throws {
        let emitter = FakeEmitter(), clock = ManualClock()
        let store = try lazyStore()
        let actions = coordinator(store, emitter, clock)
        XCTAssertTrue(actions.takeBack(connected: true))
        // lines the server answers for a command other than /active (chatHandlers.ownerCommand)
        SocketService.routeTableError(chatError("Unknown command: /foo"), to: store)
        XCTAssertTrue(store.takeBackSent, "a typo is not the /active's answer")
        SocketService.routeTableError(chatError("Already in lazy mode. Use /active to take back control."), to: store)
        XCTAssertTrue(store.takeBackSent, "a typed /lazy is not the /active's answer")
        XCTAssertFalse(actions.takeBack(connected: true))
        // the hold line arriving late (after the lapse) changes nothing
        clock.advance(TakeBackRules.wait + 0.1)
        XCTAssertFalse(store.takeBackSent)
        SocketService.routeTableError(chatError(TakeBackRules.heldLine), to: store)
        XCTAssertFalse(store.takeBackHeld)
        XCTAssertTrue(TakeBackRules.holds(handler: "chatMessage", message: TakeBackRules.heldLine))
        XCTAssertFalse(TakeBackRules.holds(handler: "playCard", message: TakeBackRules.heldLine))
    }

    // MARK: - The Mac's Game menu

    func testGameTakeBackControlFollowsTheButton() throws {
        func table(_ store: GameState, drawing: Bool = false) -> TableCommands {
            var t = TableCommands(gameState: store, inGame: true, zoom: 1, ask: {}, toggleTutorial: {}, leave: {}, voicePanel: nil)
            t.drawing = drawing
            return t
        }
        func enabled(_ t: TableCommands, screen: AppState.Screen = .game) -> Bool {
            CommandsEnablement.of(.init(app: AppCommandState(screen: screen, signedIn: true), canSendMainRoomActions: true,
                                        lobby: nil, table: t, inspector: nil, voiceActive: false, muted: false,
                                        editingText: false, zoomCeiling: .automatic)).takeBack
        }
        let store = try lazyStore()
        XCTAssertTrue(enabled(table(store)))
        XCTAssertFalse(enabled(table(store), screen: .mainRoom))
        XCTAssertFalse(enabled(table(store, drawing: true)))
        store.apply(.local(.takeBackSent))
        XCTAssertFalse(enabled(table(store)), "greyed while a tap waits")
        store.apply(.local(.takeBackLapsed))
        XCTAssertTrue(enabled(table(store)))
        store.apply(.local(.takeBackSent))
        store.apply(.local(.takeBackHeld))
        store.apply(.local(.takeBackLapsed))
        XCTAssertFalse(enabled(table(store)), "a paused table's hold: greyed to the resume")
        let seated = GameState()
        seated.apply(.snapshot(try T.snapshot("bidding-mid"), .rejoin, hints: nil))
        XCTAssertFalse(enabled(table(seated)), "at my own seat: greyed, never hidden")
    }
}
