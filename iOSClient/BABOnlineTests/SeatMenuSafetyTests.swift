import XCTest
import Combine
import SpriteKit
@testable import BAB_Online

/// The seat menu's Report and Block / Unblock (Mac PR4; GameSKScene+Input `seatMenuEntries`,
/// `SeatMenuEntry.safety`, Views/Game/SeatSafetyHost.swift) and the seat's hover ring
/// (OpponentHandNode+Hover). The decisions are shared code, so they run on both platforms; the
/// Mac's NSMenu and mouse events are MacSeatMenuTests'.
@MainActor
final class SeatMenuSafetyTests: XCTestCase {
    private var subs: [AnyCancellable] = []

    override func tearDown() {
        subs = []
        SeatSafety.blocked = []
        super.tearDown()
    }

    private func seat(_ name: String = "kim", controller: SeatController = .human, isBot: Bool = false) -> SeatState {
        var s = SeatState(position: 2, username: name)
        s.controller = controller
        s.isBot = isBot
        return s
    }

    // MARK: - The rule

    func testAnotherPersonsSeatOffersReportAndBlock() {
        let entries = SeatMenuEntry.safety(name: "kim", seat: seat(), me: "ivy", blocked: false)
        XCTAssertEqual(entries.map(\.action), [.report, .block])
        XCTAssertTrue(entries.allSatisfy(\.enabled))
        // an old server's seat (no controller said) and a seat not known yet are still a person's
        XCTAssertEqual(SeatMenuEntry.safety(name: "kim", seat: seat(controller: .unknown), me: "ivy", blocked: false).map(\.action),
                       [.report, .block])
        XCTAssertEqual(SeatMenuEntry.safety(name: "kim", seat: nil, me: nil, blocked: false).map(\.action), [.report, .block])
    }

    func testABlockedNameOffersUnblock() {
        XCTAssertEqual(SeatMenuEntry.safety(name: "kim", seat: seat(), me: "ivy", blocked: true).map(\.action), [.report, .unblock])
    }

    func testNeverMyOwnSeatABotsOrANamelessOne() {
        XCTAssertEqual(SeatMenuEntry.safety(name: "ivy", seat: seat("ivy"), me: "ivy", blocked: false), [], "my own name")
        XCTAssertEqual(SeatMenuEntry.safety(name: "", seat: nil, me: "ivy", blocked: false), [], "no name")
        XCTAssertEqual(SeatMenuEntry.safety(name: "Bot", seat: seat("Bot", controller: .bot, isBot: true), me: "ivy", blocked: false), [])
        XCTAssertEqual(SeatMenuEntry.safety(name: "Bot", seat: seat("Bot", isBot: true), me: "ivy", blocked: false), [], "isBot alone")
        XCTAssertEqual(SeatMenuEntry.safety(name: "Ace", seat: seat("Ace", controller: .lazyBot), me: "ivy", blocked: false), [],
                       "a lazy bot plays the seat: the seat shows the bot")
        XCTAssertEqual(SeatMenuEntry.safety(name: "Ace", seat: seat("Ace", controller: .resignBot), me: "ivy", blocked: false), [])
        XCTAssertEqual(SeatMenuEntry.safety(name: "\u{1F916} Ace", seat: nil, me: "ivy", blocked: false), [], "a bot's name")
    }

    func testTheActionsWordsAndIdentifiers() {
        XCTAssertEqual(SeatMenuEntry.Action.report.title, "Report\u{2026}")
        XCTAssertEqual(SeatMenuEntry.Action.block.title, "Block\u{2026}")
        XCTAssertEqual(SeatMenuEntry.Action.unblock.title, "Unblock")
        XCTAssertEqual([SeatMenuEntry.Action.report, .block, .unblock].map(\.id),
                       ["seat.menu.report", "seat.menu.block", "seat.menu.unblock"])
        XCTAssertEqual([SeatMenuEntry.Action.viewProfile, .watchHand, .report, .block, .unblock].map(\.isSafety),
                       [false, false, true, true, true])
    }

    // MARK: - The host's steps

    func testEachRequestsStep() {
        XCTAssertEqual(SeatSafety.step(for: .report("kim")), .askReason("kim"), "Report asks for the reason")
        XCTAssertEqual(SeatSafety.step(for: .block("kim")), .confirmBlock("kim"), "Block confirms first")
        XCTAssertEqual(SeatSafety.step(for: .unblock("kim")), .unblock("kim"), "Unblock at once, as the profile's button")
        XCTAssertEqual(SeatSafety.step(for: .report("")), .none)
    }

    // MARK: - At the table

    /// A seated table (trick-mid-lead3: I am ivy at seat 1; kim, hal and jon are people).
    private func table(_ edit: (inout [String: Any]) -> Void = { _ in }) throws -> (ReplayHarness, GameSKScene) {
        let h = ReplayHarness()
        h.store.apply(.local(.identity(username: "ivy", playerId: "sid-ivy")))
        h.store.apply(.snapshot(try T.snapshot("trick-mid-lead3", edit: edit), .rejoin, hints: nil))
        let scene = GameSKScene(size: CGSize(width: 466, height: 678))
        scene.animator = InstantAnimator()
        scene.configure(gameState: h.store, actions: h.actions)
        scene.didMove(to: SKView(frame: CGRect(x: 0, y: 0, width: 466, height: 678)))
        return (h, scene)
    }

    private func center(of position: Int, in scene: GameSKScene) throws -> CGPoint {
        let node = try XCTUnwrap(scene.opponentManager.nodes[position], "seat \(position)")
        return node.convert(CGPoint.zero, to: scene)
    }

    func testTheSeatMenuAddsTheProfilesSafetyActions() throws {
        let (_, scene) = try table()
        let found = try XCTUnwrap(scene.seatMenuEntries(at: try center(of: 2, in: scene)))
        XCTAssertEqual(found.seat.position, 2)
        XCTAssertEqual(found.seat.name, "kim")
        XCTAssertEqual(found.entries.map(\.action), [.viewProfile, .report, .block], "a player: no Watch Hand")
        SeatSafety.blocked = ["kim"]
        XCTAssertEqual(scene.seatMenuEntries(at: try center(of: 2, in: scene))?.entries.map(\.action),
                       [.viewProfile, .report, .unblock])
        XCTAssertEqual(scene.seatMenuEntries(at: try center(of: 3, in: scene))?.entries.map(\.action),
                       [.viewProfile, .report, .block], "only the blocked name")
    }

    func testABotSeatsMenuOnlyViewsTheProfile() throws {
        // seat 3 (hal's) is a native bot
        let (_, scene) = try table { raw in
            var seats = raw["seats"] as! [[String: Any]]
            seats[2]["controller"] = "bot"
            seats[2]["isBot"] = true
            seats[2]["username"] = "Ace"
            seats[2]["ownerUsername"] = NSNull()
            raw["seats"] = seats
        }
        XCTAssertEqual(scene.seatMenuEntries(at: try center(of: 3, in: scene))?.entries.map(\.action), [.viewProfile])
        XCTAssertEqual(scene.seatMenuEntries(at: try center(of: 2, in: scene))?.entries.map(\.action),
                       [.viewProfile, .report, .block], "the people's seats keep theirs")
    }

    func testPerformSendsTheRequestToTheHost() throws {
        let (h, scene) = try table()
        var got: [SeatSafety.Request] = []
        var profiles: [String] = []
        subs.append(SeatSafety.subject.sink { got.append($0) })
        subs.append(SeatTaps.subject.sink { profiles.append($0) })
        scene.perform(.report, position: 2, name: "kim")
        scene.perform(.block, position: 2, name: "kim")
        scene.perform(.unblock, position: 2, name: "kim")
        XCTAssertEqual(got, [.report("kim"), .block("kim"), .unblock("kim")])
        XCTAssertEqual(profiles, [], "no profile opens")
        XCTAssertEqual(h.emitter.sent, [], "nothing goes to the table")
    }

    // MARK: - The hover ring

    func testHoverRingsTheSeatUnderThePointerOnly() throws {
        let (_, scene) = try table()
        XCTAssertNil(scene.hoveredSeat)
        scene.handle(.hover(try center(of: 3, in: scene)))
        XCTAssertEqual(scene.hoveredSeat, 3)
        let ring = try XCTUnwrap(scene.opponentManager.nodes[3]?.hoverRing)
        XCTAssertEqual(ring.role, OpponentHandNode.hoverRingRole)
        XCTAssertEqual(scene.opponentManager.nodes.values.filter { $0.hoverRing != nil }.count, 1)
        // the same seat again: still one ring
        scene.handle(.hover(try center(of: 3, in: scene)))
        XCTAssertEqual(scene.opponentManager.nodes[3]?.children.filter { $0.role == OpponentHandNode.hoverRingRole }.count, 1)
        // to another seat: the ring moves
        scene.handle(.hover(try center(of: 2, in: scene)))
        XCTAssertEqual(scene.hoveredSeat, 2)
        XCTAssertNil(scene.opponentManager.nodes[3]?.hoverRing)
        // over the felt, then off the scene: none
        scene.handle(.hover(CGPoint(x: 233, y: 339)))
        XCTAssertNil(scene.hoveredSeat)
        scene.handle(.hover(try center(of: 2, in: scene)))
        scene.handle(.hover(nil))
        XCTAssertNil(scene.hoveredSeat)
    }

    func testAHandCardUnderThePointerRingsNoSeat() throws {
        let (_, scene) = try table()
        let id = try XCTUnwrap(scene.handNode.sprites.keys.sorted().first)
        let s = try XCTUnwrap(scene.handNode.sprite(for: id))
        let p = scene.handNode.convert(CGPoint(x: s.frame.minX + 4, y: s.position.y), to: scene)
        scene.handle(.hover(p))
        XCTAssertNil(scene.hoveredSeat)
    }
}
