#if os(macOS)
import XCTest
import AppKit
import Combine
import SpriteKit
import SwiftUI
@testable import BAB_Online

/// The Mac table's mouse and keys (plan §2.14, §2.15 / §3.5; SpriteKit/GameSKScene+Mouse.swift,
/// CardSpriteNode+macOS.swift, HandNode's hover / keyboard / activation policy). Events are
/// synthesized (`NSEvent.mouseEvent` / `keyEvent`) in the window coordinates of an offscreen
/// TestWindow and handed to the scene, its SKView or a card directly: no real cursor, no key
/// window, nothing on screen.
@MainActor
final class MacInputTests: XCTestCase {
    private var window: TestWindow!
    private var skView: SKView!
    private var subs: [AnyCancellable] = []
    private static let size = CGSize(width: 466, height: 678)

    override func setUp() {
        super.setUp()
        OpponentHandNode.avatarLoader = StubAvatarLoader()
    }

    override func tearDown() {
        subs = []
        skView?.presentScene(nil)
        skView?.removeFromSuperview()
        window?.hide()
        skView = nil
        window = nil
        super.tearDown()
    }

    // MARK: - Builders

    /// A table in an SKView in the offscreen window (presented: `didMove(to:)` installs the hover).
    /// trick-mid-lead3: my (seat 1) play turn, legal and dimmed cards.
    private func table(_ fixture: String = "trick-mid-lead3", spectator: Bool = false,
                       policy: HandNode.ActivationPolicy? = .liftThenConfirm) throws -> (ReplayHarness, GameSKScene) {
        window = TestWindow(size: Self.size)
        skView = SKView(frame: window.bounds)
        window.add(skView)
        window.show()
        let h = ReplayHarness()
        let scene = GameSKScene(size: Self.size)
        scene.animator = InstantAnimator()
        scene.configure(gameState: h.store, actions: h.actions)
        skView.presentScene(scene)
        scene.handNode.activationPolicyOverride = policy
        if spectator {
            h.store.apply(.local(.identity(username: "viewer", playerId: "sid-viewer")))
            var raw = try FixtureLoader.v2Snapshot("spectator-mid-hand")
            var v = raw["viewer"] as? [String: Any] ?? [:]
            v["role"] = "spectator"; v["position"] = NSNull(); v["canAct"] = false; v["ownerView"] = NSNull()
            v.removeValue(forKey: "assist")
            raw["viewer"] = v
            raw["hand"] = NSNull()
            raw["hsi"] = NSNull()
            h.store.apply(.snapshot(try TableSnapshot.decode(raw, strict: true), .spectate, hints: nil))
        } else {
            h.store.apply(.snapshot(try T.snapshot(fixture), .rejoin, hints: nil))
        }
        return (h, scene)
    }

    /// A scene point on card `id`'s visible strip (its left edge: the next card covers its right).
    private func point(onCard id: String, in scene: GameSKScene) throws -> CGPoint {
        let s = try XCTUnwrap(scene.handNode.sprite(for: id))
        let p = scene.handNode.convert(CGPoint(x: s.frame.minX + 4, y: s.position.y), to: scene)
        XCTAssertEqual(scene.handNode.cardId(at: scene.handNode.convert(p, from: scene)), id, "the point is on \(id)")
        return p
    }

    private func legalAndDimmed(_ h: ReplayHarness) throws -> (legal: Card, dimmed: Card) {
        let hand = try XCTUnwrap(TableRenderModel(h.store.state).hand)
        let legal = try XCTUnwrap(hand.cards.first { hand.legalIds.contains($0.id) })
        let dimmed = try XCTUnwrap(hand.cards.first { !hand.legalIds.contains($0.id) })
        return (legal, dimmed)
    }

    /// A mouse event at a scene point, in the window's coordinates.
    private func mouse(_ type: NSEvent.EventType, at p: CGPoint, in scene: GameSKScene, clicks: Int = 1,
                       modifiers: NSEvent.ModifierFlags = []) throws -> NSEvent {
        let inView = scene.convertPoint(toView: p)
        let inWindow = skView.convert(inView, to: nil)
        let e = try XCTUnwrap(NSEvent.mouseEvent(with: type, location: inWindow, modifierFlags: modifiers, timestamp: 0,
                                                 windowNumber: window.window.windowNumber, context: nil, eventNumber: 0,
                                                 clickCount: clicks, pressure: 1))
        // the event's location comes back as the same scene point
        let back = e.location(in: scene)
        XCTAssertEqual(back.x, p.x, accuracy: 0.5)
        XCTAssertEqual(back.y, p.y, accuracy: 0.5)
        return e
    }

    private func key(_ code: UInt16, modifiers: NSEvent.ModifierFlags = []) throws -> NSEvent {
        try XCTUnwrap(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: modifiers, timestamp: 0,
                                       windowNumber: window.window.windowNumber, context: nil, characters: "",
                                       charactersIgnoringModifiers: "", isARepeat: false, keyCode: code))
    }

    /// A click on a scene point as SpriteKit delivers it: to the card under it (its mouseDown and
    /// mouseUp), else to the scene.
    private func click(_ p: CGPoint, in scene: GameSKScene, clicks: Int = 1) throws {
        let down = try mouse(.leftMouseDown, at: p, in: scene, clicks: clicks)
        let up = try mouse(.leftMouseUp, at: p, in: scene, clicks: clicks)
        let target: SKNode = scene.nodes(at: p).compactMap { $0 as? CardSpriteNode }
            .filter(\.isUserInteractionEnabled).max { $0.zPosition < $1.zPosition } ?? scene
        target.mouseDown(with: down)
        target.mouseUp(with: up)
    }

    private func played(_ card: Card, in scene: GameSKScene) -> Bool {
        scene.trickArea.sprite(named: TrickAreaNode.spriteName(1, card)) != nil
    }

    /// Runs the main run loop (the window ticks SpriteKit) until `done` or `timeout`.
    private func wait(_ timeout: TimeInterval, until done: () -> Bool) {
        let deadline = Date().addingTimeInterval(timeout)
        while !done() && Date() < deadline { RunLoop.main.run(until: Date().addingTimeInterval(0.02)) }
    }

    // MARK: - Clicks on cards

    func testAClickLiftsThenASecondClickPlaysUnderLiftThenConfirm() throws {
        let (h, scene) = try table()
        let (legal, _) = try legalAndDimmed(h)
        let p = try point(onCard: legal.id, in: scene)
        try click(p, in: scene)
        XCTAssertEqual(scene.handNode.liftedCardId, legal.id, "the first click lifts")
        XCTAssertFalse(played(legal, in: scene))
        XCTAssertEqual(h.emitter.sent.filter { if case .play = $0 { return true } else { return false } }, [])
        try click(try point(onCard: legal.id, in: scene), in: scene)
        XCTAssertTrue(played(legal, in: scene), "the second click on the lifted card plays it")
        XCTAssertEqual(h.emitter.sent.last, .play(legal, 1))
    }

    func testAClickPlaysAtOnceUnderClickPlays() throws {
        let (h, scene) = try table(policy: .clickPlays)
        let (legal, _) = try legalAndDimmed(h)
        try click(try point(onCard: legal.id, in: scene), in: scene)
        XCTAssertNil(scene.handNode.liftedCardId, "no lift")
        XCTAssertTrue(played(legal, in: scene), "one click plays")
        XCTAssertEqual(h.emitter.sent.last, .play(legal, 1))
    }

    func testTheActivationPolicyIsOneStoredPreferenceWithClickPlaysTheMacDefault() throws {
        XCTAssertEqual(HandNode.ActivationPolicy.platformDefault, .clickPlays, "owner 2026-12-02 (Q1): click plays on the Mac")
        let suite = "MacInputTests.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        XCTAssertEqual(HandNode.ActivationPolicy.stored(in: defaults), .clickPlays, "nothing stored")
        defaults.set("liftThenConfirm", forKey: HandNode.ActivationPolicy.defaultsKey)
        XCTAssertEqual(HandNode.ActivationPolicy.stored(in: defaults), .liftThenConfirm)
        defaults.set("nonsense", forKey: HandNode.ActivationPolicy.defaultsKey)
        XCTAssertEqual(HandNode.ActivationPolicy.stored(in: defaults), .clickPlays, "an unknown value: the default")
        // a hand with no override reads the stored preference
        let hand = HandNode()
        XCTAssertEqual(hand.activationPolicy, .stored())
    }

    func testAClickOnADimmedCardSaysWhyAndPlaysNothing() throws {
        let (h, scene) = try table()
        let (_, dimmed) = try legalAndDimmed(h)
        let why = try XCTUnwrap(scene.handNode.sprite(for: dimmed.id)?.blockedReason)
        try click(try point(onCard: dimmed.id, in: scene), in: scene)
        XCTAssertNil(scene.handNode.liftedCardId)
        XCTAssertEqual(h.store.notice?.text, why, "the toast says why")
        XCTAssertFalse(played(dimmed, in: scene))
    }

    /// The Mac idiom: a card activates on mouse-up inside it, never on a press dragged off.
    func testAPressDraggedOffTheCardDoesNothing() throws {
        let (h, scene) = try table(policy: .clickPlays)
        let (legal, _) = try legalAndDimmed(h)
        let sprite = try XCTUnwrap(scene.handNode.sprite(for: legal.id))
        let p = try point(onCard: legal.id, in: scene)
        sprite.mouseDown(with: try mouse(.leftMouseDown, at: p, in: scene))
        XCTAssertEqual(scene.handNode.pressedCardId, legal.id)
        XCTAssertFalse(played(legal, in: scene), "nothing on the press itself")
        let felt = CGPoint(x: 0, y: 0)  // the trick area's centre
        sprite.mouseUp(with: try mouse(.leftMouseUp, at: felt, in: scene))
        XCTAssertNil(scene.handNode.pressedCardId)
        XCTAssertFalse(played(legal, in: scene), "released off the card")
        XCTAssertNil(scene.handNode.liftedCardId)
    }

    /// A Control click is a right click: on a card (no menu) it does nothing.
    func testAControlClickOnACardDoesNothing() throws {
        let (h, scene) = try table(policy: .clickPlays)
        let (legal, _) = try legalAndDimmed(h)
        let p = try point(onCard: legal.id, in: scene)
        skView.mouseDown(with: try mouse(.leftMouseDown, at: p, in: scene, modifiers: .control))
        skView.mouseUp(with: try mouse(.leftMouseUp, at: p, in: scene, modifiers: .control))
        XCTAssertFalse(played(legal, in: scene))
        XCTAssertNil(scene.handNode.pressedCardId)
    }

    /// The SKView itself hit-tests a click to the card (SpriteKit's own dispatch on macOS).
    func testTheSKViewDeliversAClickToTheCard() throws {
        let (h, scene) = try table(policy: .clickPlays)
        let (legal, _) = try legalAndDimmed(h)
        let p = try point(onCard: legal.id, in: scene)
        skView.mouseDown(with: try mouse(.leftMouseDown, at: p, in: scene))
        skView.mouseUp(with: try mouse(.leftMouseUp, at: p, in: scene))
        XCTAssertTrue(played(legal, in: scene), "the click reached the card through the SKView")
    }

    // MARK: - Seats

    /// A down / up pair on a seat taps it exactly as the iOS touch path does (TableInput).
    func testAClickOnASeatTapsItAsTheTouchPathDoes() throws {
        let (_, scene) = try table()
        var names: [String] = []
        subs.append(SeatTaps.subject.sink { names.append($0) })
        for node in scene.opponentManager.nodes.values {
            let center = node.convert(CGPoint.zero, to: scene)
            // the iOS adapter's inputs
            scene.handle(.down(center, id: AnyHashable(1)))
            scene.handle(.up(center, id: AnyHashable(1), clicks: 1))
            // the Mac's events
            try click(center, in: scene)
            XCTAssertEqual(names, [node.fullName, node.fullName], "the same seat both ways")
            names = []
            // a double click is one tap (its second click counts 2)
            try click(center, in: scene, clicks: 1)
            try click(center, in: scene, clicks: 2)
            XCTAssertEqual(names, [node.fullName])
            names = []
            // pressed on the seat, released on the felt: nothing (as a touch dragged off)
            scene.mouseDown(with: try mouse(.leftMouseDown, at: center, in: scene))
            scene.mouseUp(with: try mouse(.leftMouseUp, at: .zero, in: scene))
            XCTAssertEqual(names, [])
        }
    }

    func testARightClickOnASeatOpensItsMenu() throws {
        let (_, scene) = try table()
        var shown: [NSMenu] = []
        let present = GameSKScene.presentSeatMenu
        GameSKScene.presentSeatMenu = { menu, _, _ in shown.append(menu) }
        defer { GameSKScene.presentSeatMenu = present }
        var names: [String] = []
        subs.append(SeatTaps.subject.sink { names.append($0) })
        let node = try XCTUnwrap(scene.opponentManager.nodes.values.first)
        let center = node.convert(CGPoint.zero, to: scene)
        scene.rightMouseDown(with: try mouse(.rightMouseDown, at: center, in: scene))
        let menu = try XCTUnwrap(shown.last)
        // a player gets no Watch Hand; another person's seat has the profile's Report and Block
        // (MacSeatMenuTests covers them)
        XCTAssertEqual(menu.items.map(\.title), ["View Profile", "", "Report\u{2026}", "Block\u{2026}"])
        XCTAssertTrue(menu.items[0].isEnabled)
        menu.performActionForItem(at: 0)
        XCTAssertEqual(names, [node.fullName], "View Profile opens the seat's profile")
        // a Control click is a right click
        scene.mouseDown(with: try mouse(.leftMouseDown, at: center, in: scene, modifiers: .control))
        XCTAssertEqual(shown.count, 2)
        // elsewhere: nothing
        scene.rightMouseDown(with: try mouse(.rightMouseDown, at: .zero, in: scene))
        XCTAssertEqual(shown.count, 2)
        XCTAssertNil(scene.seatMenu(at: .zero))
    }

    func testASpectatorsSeatMenuWatchesTheHand() throws {
        let (h, scene) = try table(spectator: true)
        h.emitter.sent = []
        let seats = scene.opponentManager.nodes
        XCTAssertFalse(seats.isEmpty)
        let (pos, node) = try XCTUnwrap(seats.first { ShoulderRules.tap(h.store.state, position: $0.key) == .watch })
        let menu = try XCTUnwrap(scene.seatMenu(at: node.convert(CGPoint.zero, to: scene)))
        XCTAssertEqual(menu.items.map(\.title), ["View Profile", "Watch Hand", "", "Report\u{2026}", "Block\u{2026}"])
        XCTAssertEqual(menu.items.map { $0.identifier?.rawValue },
                       ["seat.menu.profile", "seat.menu.watch", nil, "seat.menu.report", "seat.menu.block"])
        XCTAssertTrue(menu.items[1].isEnabled)
        menu.performActionForItem(at: 1)
        XCTAssertEqual(h.emitter.sent, [.watch(h.store.gameId ?? "", pos)], "Watch Hand sends watchHand")
    }

    // MARK: - Hover and cursor

    func testHoverRaisesOnlyAPlayableCard() throws {
        let (h, scene) = try table()
        let (legal, dimmed) = try legalAndDimmed(h)
        let lp = try point(onCard: legal.id, in: scene)
        let sprite = try XCTUnwrap(scene.handNode.sprite(for: legal.id))
        let rest = sprite.position.y
        scene.mouseMoved(with: try mouse(.mouseMoved, at: lp, in: scene))
        XCTAssertEqual(scene.handNode.hoveredCardId, legal.id)
        XCTAssertEqual(scene.handNode.raisedIds, [legal.id])
        XCTAssertNotNil(sprite.action(forKey: HandNode.hoverKey), "the hover's own key")
        XCTAssertNil(sprite.action(forKey: CardAnimations.liftKey), "never the lift's")
        XCTAssertNil(scene.handNode.liftedCardId, "a hover is not a lift")
        wait(2) { abs(sprite.position.y - (rest + HandNode.hoverLift)) < 0.5 }
        XCTAssertEqual(sprite.position.y, rest + HandNode.hoverLift, accuracy: 0.5, "raised by the web's hover lift")
        XCTAssertTrue(scene.pointsWithHand(at: lp), "the pointing hand over a playable card")

        // the pointer stays on the card over the strip its raise uncovered (no flicker)
        let low = scene.handNode.convert(CGPoint(x: sprite.frame.minX + 4, y: rest - sprite.size.height / 2 + 4), to: scene)
        scene.mouseMoved(with: try mouse(.mouseMoved, at: low, in: scene))
        XCTAssertEqual(scene.handNode.hoveredCardId, legal.id)

        // a dimmed card: no raise, no hand cursor, its reason after the delay
        let dp = try point(onCard: dimmed.id, in: scene)
        scene.mouseMoved(with: try mouse(.mouseMoved, at: dp, in: scene))
        XCTAssertEqual(scene.handNode.hoveredCardId, dimmed.id)
        XCTAssertEqual(scene.handNode.raisedIds, [], "the playable card went down, the dimmed one stays down")
        XCTAssertFalse(scene.pointsWithHand(at: dp))
        XCTAssertNil(scene.handNode.blockedTag, "not at once")
        wait(3) { scene.handNode.blockedTag != nil }
        let tag = try XCTUnwrap(scene.handNode.blockedTag, "the tag shows after \(HandNode.blockedTagDelay) s")
        XCTAssertEqual(tag.userData?["text"] as? String, scene.handNode.sprite(for: dimmed.id)?.blockedReason)
        XCTAssertEqual(tag.role, "hand.blockedTag")
        wait(2) { abs(sprite.position.y - rest) < 0.5 }
        XCTAssertEqual(sprite.position.y, rest, accuracy: 0.5, "the first card is back down")

        // the pointer leaves: everything resets
        scene.mouseExited(with: try mouse(.mouseMoved, at: .zero, in: scene))
        XCTAssertNil(scene.handNode.hoveredCardId)
        XCTAssertNil(scene.handNode.blockedTag)
        XCTAssertEqual(scene.handNode.raisedIds, [])
    }

    /// The hand cleaned up (no hand, the table hidden) forgets the hover, so the same card id in
    /// a later deal does not rise under a pointer that never moved onto it.
    func testCleanupForgetsTheHover() throws {
        let (h, scene) = try table()
        let (legal, _) = try legalAndDimmed(h)
        scene.mouseMoved(with: try mouse(.mouseMoved, at: try point(onCard: legal.id, in: scene), in: scene))
        XCTAssertEqual(scene.handNode.hoveredCardId, legal.id)
        scene.handNode.cleanup()
        XCTAssertNil(scene.handNode.hoveredCardId)
        XCTAssertEqual(scene.handNode.raisedIds, [])
    }

    func testNothingRisesOffMyTurnAndTheCursorShowsOverSeats() throws {
        let (h, scene) = try table()
        // off my turn (the trick taken elsewhere): every card is dimmed
        h.store.apply(T.ev("updateTurn", ["currentTurn": 2, "seq": (h.store.state.sync.lastSeq ?? 0) + 1]))
        let any = try XCTUnwrap(scene.handNode.sprites.keys.sorted().first)
        let p = try point(onCard: any, in: scene)
        scene.mouseMoved(with: try mouse(.mouseMoved, at: p, in: scene))
        XCTAssertEqual(scene.handNode.raisedIds, [])
        XCTAssertFalse(scene.pointsWithHand(at: p))
        let seat = try XCTUnwrap(scene.opponentManager.nodes.values.first).convert(CGPoint.zero, to: scene)
        XCTAssertTrue(scene.pointsWithHand(at: seat), "the pointing hand over a seat's avatar")
        XCTAssertFalse(scene.pointsWithHand(at: .zero), "the felt: the arrow")
    }

    /// A click on a hover-raised card lifts it in place (one lift height, not two).
    func testClickingAHoveredCardLiftsItWhereItIs() throws {
        let (h, scene) = try table()
        let (legal, _) = try legalAndDimmed(h)
        let sprite = try XCTUnwrap(scene.handNode.sprite(for: legal.id))
        let rest = sprite.position.y
        let p = try point(onCard: legal.id, in: scene)
        scene.mouseMoved(with: try mouse(.mouseMoved, at: p, in: scene))
        wait(2) { abs(sprite.position.y - (rest + HandNode.hoverLift)) < 0.5 }
        try click(p, in: scene)
        XCTAssertEqual(scene.handNode.liftedCardId, legal.id)
        XCTAssertEqual(scene.handNode.raisedIds, [], "lifted, no longer hover-raised")
        wait(1) { !sprite.hasActions() }
        XCTAssertEqual(sprite.position.y, rest + LayoutConstants.cardLiftY, accuracy: 0.5)
        // the pointer leaves: the lifted card stays lifted
        scene.mouseExited(with: try mouse(.mouseMoved, at: .zero, in: scene))
        wait(0.5) { !sprite.hasActions() }
        XCTAssertEqual(sprite.position.y, rest + LayoutConstants.cardLiftY, accuracy: 0.5)
    }

    func testTheHoverAreaIsInstalledOnceAndGoesWithTheScene() throws {
        let (_, scene) = try table()
        XCTAssertEqual(scene.pointerTrackingAreas(in: skView).count, 1)
        let area = try XCTUnwrap(scene.pointerTrackingAreas(in: skView).first)
        XCTAssertTrue(area.options.contains(.mouseMoved))
        XCTAssertTrue(area.options.contains(.inVisibleRect))
        scene.didMove(to: skView)  // SpriteView may present it again
        XCTAssertEqual(scene.pointerTrackingAreas(in: skView).count, 1)
        skView.presentScene(nil)
        XCTAssertEqual(scene.pointerTrackingAreas(in: skView).count, 0, "the area never outlives its owner's presentation")
    }

    // MARK: - Keys

    func testArrowsMoveTheFocusAndReturnDoesWhatAClickDoes() throws {
        let (h, scene) = try table()
        let hand = try XCTUnwrap(TableRenderModel(h.store.state).hand)
        let order = hand.cards.map(\.id)
        let firstPlayable = try XCTUnwrap(hand.cards.first { hand.legalIds.contains($0.id) })
        XCTAssertNil(scene.handNode.keyboard.focusedId)
        scene.keyDown(with: try key(GameSKScene.KeyCode.right))
        XCTAssertEqual(scene.handNode.keyboard.focusedId, firstPlayable.id, "the first key reaches the one stop")
        XCTAssertTrue(scene.handNode.keyboard.showsRing)
        XCTAssertTrue(scene.handNode.focusRing?.parent === scene.handNode.sprite(for: firstPlayable.id))
        XCTAssertEqual(scene.handNode.focusRing?.role, "glow.focus")
        XCTAssertEqual(scene.handNode.raisedIds, [firstPlayable.id], "the focused playable card rises")

        scene.keyDown(with: try key(GameSKScene.KeyCode.home))
        XCTAssertEqual(scene.handNode.keyboard.focusedId, order.first)
        scene.keyDown(with: try key(GameSKScene.KeyCode.end))
        XCTAssertEqual(scene.handNode.keyboard.focusedId, order.last)
        XCTAssertFalse(scene.handleTableKey(try key(GameSKScene.KeyCode.right, modifiers: .command)), "Command keys go to the menus")
        XCTAssertFalse(scene.handleTableKey(try key(0)), "a letter is not the hand's")

        // to the first playable card, then Return lifts and Return again plays (lift then confirm)
        scene.keyDown(with: try key(GameSKScene.KeyCode.home))
        while scene.handNode.keyboard.focusedId != firstPlayable.id { scene.keyDown(with: try key(GameSKScene.KeyCode.right)) }
        scene.keyDown(with: try key(GameSKScene.KeyCode.returnKey))
        XCTAssertEqual(scene.handNode.liftedCardId, firstPlayable.id)
        scene.keyDown(with: try key(GameSKScene.KeyCode.space))
        XCTAssertTrue(played(firstPlayable, in: scene), "Space plays the lifted card")
        XCTAssertEqual(h.emitter.sent.last, .play(firstPlayable, 1))
        XCTAssertNotNil(scene.handNode.keyboard.focusedId, "focus passed to a neighbour")
        XCTAssertNotEqual(scene.handNode.keyboard.focusedId, firstPlayable.id)

        // a mouse press hides the ring; Esc clears the focus
        scene.mouseDown(with: try mouse(.leftMouseDown, at: .zero, in: scene))
        scene.mouseUp(with: try mouse(.leftMouseUp, at: .zero, in: scene))
        XCTAssertNil(scene.handNode.focusRing?.parent)
        scene.keyDown(with: try key(GameSKScene.KeyCode.escape))
        XCTAssertNil(scene.handNode.keyboard.focusedId)
    }

    func testReturnOnADimmedCardSaysWhy() throws {
        let (h, scene) = try table()
        let (_, dimmed) = try legalAndDimmed(h)
        scene.keyDown(with: try key(GameSKScene.KeyCode.right))
        scene.handNode.press(.home)
        while scene.handNode.keyboard.focusedId != dimmed.id { XCTAssertTrue(scene.handNode.press(.right)) }
        XCTAssertEqual(scene.handNode.raisedIds, [], "a dimmed focused card stays down")
        scene.keyDown(with: try key(GameSKScene.KeyCode.returnKey))
        XCTAssertEqual(h.store.notice?.text, scene.handNode.sprite(for: dimmed.id)?.blockedReason)
        XCTAssertNil(scene.handNode.liftedCardId)
    }

    /// Plan §3.5: the keyboard plays my last card, and the focus goes to the announcer: the
    /// table keeps the keys (the SKView stays first responder) and the hook runs once; a new deal
    /// clearing the hand (cleanup) is not a played last card.
    func testPlayingTheLastCardByKeyboardFocusesTheAnnouncer() throws {
        window = TestWindow(size: Self.size)
        skView = SKView(frame: window.bounds)
        window.add(skView)
        window.show()
        let h = ReplayHarness()
        let scene = GameSKScene(size: Self.size)
        scene.animator = InstantAnimator()
        scene.configure(gameState: h.store, actions: h.actions)
        skView.presentScene(scene)
        scene.handNode.activationPolicyOverride = .clickPlays
        // trick-mid-lead3 with my hand cut to one card of the led suit (always legal)
        h.store.apply(.snapshot(try T.snapshot("trick-mid-lead3") { snap in
            let hand = snap["hand"] as? [[String: Any]] ?? []
            let lead = ((snap["trick"] as? [String: Any])?["cards"] as? [[String: Any]])?.first
                .flatMap { ($0["card"] as? [String: Any])?["suit"] as? String }
            let kept = [hand.first { $0["suit"] as? String == lead } ?? hand[0]]
            snap["hand"] = kept
            if var seats = snap["seats"] as? [[String: Any]], let i = seats.firstIndex(where: { $0["position"] as? Int == 1 }) {
                seats[i]["cardsInHand"] = 1
                snap["seats"] = seats
            }
        }, .rejoin, hints: nil))
        let hand = try XCTUnwrap(TableRenderModel(h.store.state).hand)
        XCTAssertEqual(hand.cards.count, 1)
        let last = try XCTUnwrap(hand.cards.first)
        XCTAssertTrue(hand.legalIds.contains(last.id))
        XCTAssertNotNil(scene.handNode.onAnnouncerFocus, "the scene wires the announcer")
        let wired = scene.handNode.onAnnouncerFocus
        var announced = 0
        scene.handNode.onAnnouncerFocus = { announced += 1; wired?() }
        window.window.makeFirstResponder(skView)

        scene.keyDown(with: try key(GameSKScene.KeyCode.right))
        XCTAssertEqual(scene.handNode.keyboard.focusedId, last.id)
        scene.keyDown(with: try key(GameSKScene.KeyCode.returnKey))
        XCTAssertTrue(played(last, in: scene), "Return plays the last card")
        XCTAssertEqual(scene.handNode.keyboard.focus, .announcer)
        XCTAssertEqual(announced, 1, "the announcer takes the focus once")
        XCTAssertTrue(window.window.firstResponder === skView, "the table keeps the keys for the next hand")

        // a new deal's cleanup with the focus on the announcer says nothing more
        scene.handNode.cleanup()
        XCTAssertEqual(announced, 1)
    }

    /// My play window opening gives the hand the keys only from nowhere (after a navigation
    /// key) or from the table itself, never from elsewhere (a text field, a sheet).
    func testMyTurnTakesTheKeysOnlyFromNowhereOrTheTable() throws {
        for (owner, takes) in [(HandKeyboard.FocusOwner.elsewhere, false), (.table, true), (.nowhere, true)] {
            let (h, scene) = try table()
            var asked = 0
            scene.handNode.turnFocusOwner = { owner }
            scene.handNode.onTurnFocus = { asked += 1 }
            // a navigation key, then off my turn and back
            scene.handNode.press(.right)
            scene.handNode.clearKeyboardFocus()
            var seq = (h.store.state.sync.lastSeq ?? 0) + 1
            h.store.apply(T.ev("updateTurn", ["currentTurn": 2, "seq": seq]))
            seq += 1
            h.store.apply(T.ev("updateTurn", ["currentTurn": 1, "seq": seq]))
            let hand = try XCTUnwrap(TableRenderModel(h.store.state).hand)
            if takes {
                XCTAssertEqual(scene.handNode.keyboard.focusedId, hand.cards.first { hand.legalIds.contains($0.id) }?.id, "\(owner)")
            } else {
                XCTAssertNil(scene.handNode.keyboard.focusedId, "\(owner)")
            }
            XCTAssertEqual(asked, owner == .nowhere ? 1 : 0, "only from nowhere does the table take the first responder")
            tearDown()
        }
    }

    /// Keyboard-only play (2026-12-04, found in the VM: a table opens with the window itself as
    /// the first responder, so with no click on the felt the arrows went nowhere): TableKeyboard
    /// hands a hand key to the scene while no control has the keys, and gives the SKView the keys.
    func testTheHandsKeysReachTheTableFromNowhere() throws {
        let (h, scene) = try table(policy: .clickPlays)
        let keys = TableKeyboard.shared
        keys.attach(scene: scene, voiceOn: false) { _ in }
        keys.keysFreeOverride = { _ in true }
        defer {
            keys.detach(scene: scene)
            keys.keysFreeOverride = nil
        }
        let hand = try XCTUnwrap(TableRenderModel(h.store.state).hand)
        let firstPlayable = try XCTUnwrap(hand.cards.first { hand.legalIds.contains($0.id) })
        window.window.makeFirstResponder(nil)
        XCTAssertTrue(window.window.firstResponder === window.window, "the window has the keys, as at a table's launch")

        // Return with nothing focused is not the hand's: it goes on
        XCTAssertNotNil(keys.handle(try key(GameSKScene.KeyCode.returnKey)))
        // a Command arrow is the menus'
        XCTAssertNotNil(keys.handle(try key(GameSKScene.KeyCode.right, modifiers: .command)))
        XCTAssertNil(scene.handNode.keyboard.focusedId)
        // a text field (or any control) with the keys keeps them
        let field = NSTextField(frame: CGRect(x: 0, y: 0, width: 50, height: 20))
        window.window.contentView?.addSubview(field)
        window.window.makeFirstResponder(field)
        XCTAssertNotNil(keys.handle(try key(GameSKScene.KeyCode.right)))
        XCTAssertNil(scene.handNode.keyboard.focusedId, "the field kept the arrow")
        field.removeFromSuperview()
        window.window.makeFirstResponder(nil)

        // the first arrow from nowhere: the hand's stop, and the table has the keys
        XCTAssertNil(keys.handle(try key(GameSKScene.KeyCode.right)), "the hand used it")
        XCTAssertEqual(scene.handNode.keyboard.focusedId, firstPlayable.id)
        XCTAssertTrue(scene.handNode.keyboard.showsRing)
        XCTAssertTrue(window.window.firstResponder === skView, "the SKView has the keys now")
        // from here the scene's own keyDown has them: the monitor routes nothing more
        XCTAssertNil(keys.routeHandKey(try key(GameSKScene.KeyCode.right)))

        // the keys left for the window again (a click on the toolbar): Return still plays the focused card
        window.window.makeFirstResponder(nil)
        XCTAssertNil(keys.handle(try key(GameSKScene.KeyCode.returnKey)))
        XCTAssertTrue(played(firstPlayable, in: scene), "Return plays the focused card")
        XCTAssertEqual(h.emitter.sent.last, .play(firstPlayable, 1))
    }

    /// Review 2026-12-04: on my bid turn with a card still focused (arrowed through the hand
    /// earlier) and the keys back with the window (a removed inspector's field), Return went to
    /// the card (a dimmed card's refusal, no bid) although a bid was highlighted. TableKeys'
    /// order wins: Return submits the highlighted bid; with none highlighted it is the card's.
    func testReturnSubmitsAHighlightedBidEvenWithACardFocused() throws {
        let (_, scene) = try table("bidding-mid", policy: .clickPlays)
        let keys = TableKeyboard.shared
        keys.attach(scene: scene, voiceOn: false) { _ in }
        keys.keysFreeOverride = { _ in true }
        var selected: String?
        var submits = 0
        let panelId = UUID()
        defer {
            keys.clearBidPanel(id: panelId)
            keys.detach(scene: scene)
            keys.keysFreeOverride = nil
        }
        keys.setBidPanel(BidPanelKeyHandle(panel: .init(maxBid: 12),
                                           selection: Binding(get: { selected }, set: { selected = $0 }),
                                           submit: { submits += 1 }), id: panelId)
        window.window.makeFirstResponder(nil)
        // arrow into the hand from nowhere: a card has the focus, the SKView the keys
        XCTAssertNil(keys.handle(try key(GameSKScene.KeyCode.right)))
        XCTAssertNotNil(scene.handNode.keyboard.focusedId, "a card has the focus")
        // the keys go back to the window (the inspector's field removed); a bid is highlighted
        window.window.makeFirstResponder(nil)
        selected = "3"
        XCTAssertNil(keys.routeHandKey(try key(GameSKScene.KeyCode.returnKey)), "Return is not the hand's")
        XCTAssertNil(keys.handle(try key(GameSKScene.KeyCode.returnKey)), "the table used it")
        XCTAssertEqual(submits, 1, "Return submits the highlighted bid")
        XCTAssertNotNil(scene.handNode.keyboard.focusedId, "the card keeps its focus")
        // with no bid highlighted, Return from nowhere is the focused card's again
        selected = nil
        XCTAssertNotNil(keys.routeHandKey(try key(GameSKScene.KeyCode.returnKey)), "the focused card's")
        XCTAssertEqual(submits, 1)
    }

    /// Review 2026-12-04 (audit item 3): with the voice panel's popover holding the keys, AppKit
    /// sends a hand key to the popover's window, so the table's SKView being first responder in
    /// its own window (a click on the felt, or the first routed arrow) must not stop the route:
    /// every arrow typed in the popover moves the hand's focus, not just the first.
    func testTheHandsArrowsReachTheTableFromTheVoicePopover() throws {
        let (h, scene) = try table(policy: .clickPlays)
        let keys = TableKeyboard.shared
        let panel = NSWindow(contentRect: CGRect(origin: TestWindow.offscreenOrigin, size: CGSize(width: 40, height: 40)),
                             styleMask: [.borderless], backing: .buffered, defer: false)
        panel.isReleasedWhenClosed = false
        keys.attach(scene: scene, voiceOn: true) { _ in }
        keys.keysFreeOverride = { _ in true }
        keys.voicePanelWindow = { panel }
        defer {
            keys.detach(scene: scene)
            keys.keysFreeOverride = nil
            keys.voicePanelWindow = { VoicePanelPresenter.shared.openPopoverWindow }
            panel.close()
        }
        func arrow(_ code: UInt16) throws -> NSEvent {
            try XCTUnwrap(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0,
                                           windowNumber: panel.windowNumber, context: nil, characters: "",
                                           charactersIgnoringModifiers: "", isARepeat: false, keyCode: code))
        }
        let first = try arrow(GameSKScene.KeyCode.right)
        XCTAssertTrue(first.window === panel, "the event is the popover's")
        let hand = try XCTUnwrap(TableRenderModel(h.store.state).hand)
        let order = hand.cards.map(\.id)
        // the felt was clicked before the panel opened: the SKView has the table window's keys
        XCTAssertTrue(window.window.makeFirstResponder(skView))
        XCTAssertGreaterThan(order.count, 2)
        XCTAssertNil(keys.handle(first), "the first arrow from the popover")
        XCTAssertNotNil(scene.handNode.keyboard.focusedId)
        XCTAssertNil(keys.handle(try arrow(GameSKScene.KeyCode.home)), "Home from the popover")
        XCTAssertEqual(scene.handNode.keyboard.focusedId, order.first)
        XCTAssertNil(keys.handle(try arrow(GameSKScene.KeyCode.right)), "a second arrow from the popover")
        XCTAssertEqual(scene.handNode.keyboard.focusedId, order[1], "the second arrow moved the focus")
        XCTAssertNil(keys.handle(try arrow(GameSKScene.KeyCode.end)), "End too")
        XCTAssertEqual(scene.handNode.keyboard.focusedId, order.last)
        XCTAssertTrue(window.window.firstResponder === skView)
        // a control of the popover with the keys (a slider under Full Keyboard Access) keeps its arrows
        let slider = NSSlider(frame: CGRect(x: 0, y: 0, width: 30, height: 20))
        panel.contentView?.addSubview(slider)
        XCTAssertTrue(panel.makeFirstResponder(slider))
        XCTAssertNotNil(keys.handle(try arrow(GameSKScene.KeyCode.left)), "the slider's arrow")
        XCTAssertEqual(scene.handNode.keyboard.focusedId, order.last)
        // a button of the popover with the keys (my row's mic, which AppKit focuses as the popover
        // opens under Full Keyboard Access) leaves the arrows, Home and End to the hand
        let mic = KeyViewButton(frame: CGRect(x: 0, y: 0, width: 20, height: 20))
        panel.contentView?.addSubview(mic)
        XCTAssertTrue(panel.makeFirstResponder(mic))
        XCTAssertNil(keys.handle(try arrow(GameSKScene.KeyCode.left)), "an arrow past the focused button")
        XCTAssertEqual(scene.handNode.keyboard.focusedId, order[order.count - 2], "it moved the hand's focus")
        XCTAssertNil(keys.handle(try arrow(GameSKScene.KeyCode.end)), "End past the focused button")
        XCTAssertEqual(scene.handNode.keyboard.focusedId, order.last)
        XCTAssertTrue(panel.firstResponder === mic, "the button keeps the popover's focus")
        mic.removeFromSuperview()
        // a text field in the table's window keeps that window's keys: the arrow from the popover
        // still moves the hand, the field stays first responder there
        panel.makeFirstResponder(nil)
        let field = NSTextField(frame: CGRect(x: 0, y: 0, width: 50, height: 20))
        window.window.contentView?.addSubview(field)
        XCTAssertTrue(window.window.makeFirstResponder(field))
        XCTAssertNil(keys.handle(try arrow(GameSKScene.KeyCode.home)))
        XCTAssertEqual(scene.handNode.keyboard.focusedId, order.first)
        XCTAssertFalse(window.window.firstResponder === skView, "the field keeps the table window's keys")
        field.removeFromSuperview()
        // (the popover's mic as the TABLE window's first responder, which AppKit does not keep in an
        // off-screen test window: VoicePanelPopoverTests.testThePopoverHoldsTheKeysFromEitherWindow
        // and testClosingThePopoverGivesTheKeysBack, and MacVoicePopoverUITests on the VM)
    }

    func testWhichKeysAndRespondersLeaveTheHandItsKeys() {
        for k in [HandKeyboard.Key.left, .right, .up, .down, .home, .end] {
            XCTAssertTrue(TableKeyboard.routesToHand(k, handFocused: false), "\(k)")
        }
        XCTAssertFalse(TableKeyboard.routesToHand(.enter, handFocused: false))
        XCTAssertFalse(TableKeyboard.routesToHand(.space, handFocused: false))
        XCTAssertTrue(TableKeyboard.routesToHand(.enter, handFocused: true))
        XCTAssertTrue(TableKeyboard.routesToHand(.space, handFocused: true))
        XCTAssertFalse(TableKeyboard.routesToHand(.enter, handFocused: true, bidHighlighted: true), "the bid's Return")
        XCTAssertTrue(TableKeyboard.routesToHand(.space, handFocused: true, bidHighlighted: true))
        XCTAssertTrue(TableKeyboard.routesToHand(.right, handFocused: true, bidHighlighted: true))
        XCTAssertFalse(TableKeyboard.routesToHand(.tab, handFocused: true))
        XCTAssertFalse(TableKeyboard.routesToHand(.other, handFocused: true))

        let w = TestWindow(size: CGSize(width: 200, height: 200))
        defer { w.hide() }
        let holder = NSView(frame: w.bounds)
        let view = SKView(frame: holder.bounds)
        holder.addSubview(view)
        w.window.contentView?.addSubview(holder)
        XCTAssertTrue(TableKeyboard.leavesKeysToTable(nil, window: w.window, view: view))
        XCTAssertTrue(TableKeyboard.leavesKeysToTable(w.window, window: w.window, view: view))
        XCTAssertTrue(TableKeyboard.leavesKeysToTable(holder, window: w.window, view: view), "a view the table sits in")
        XCTAssertTrue(TableKeyboard.leavesKeysToTable(w.window.contentView, window: w.window, view: view))
        XCTAssertFalse(TableKeyboard.leavesKeysToTable(view, window: w.window, view: view), "the scene's own keyDown")
        XCTAssertFalse(TableKeyboard.leavesKeysToTable(NSButton(), window: w.window, view: view))
        XCTAssertFalse(TableKeyboard.leavesKeysToTable(NSTextField(), window: w.window, view: view))
        XCTAssertFalse(TableKeyboard.leavesKeysToTable(NSTextView(), window: w.window, view: view))
        XCTAssertFalse(TableKeyboard.leavesKeysToTable(NSView(), window: w.window, view: view), "another view")
    }

    func testTheWindowsFocusOwner() throws {
        let (_, scene) = try table()
        XCTAssertEqual(scene.keyFocusOwner(), .elsewhere, "a window that is not key never gives the table the keys")
        XCTAssertTrue(skView.acceptsFirstResponder, "a click (or my turn from nowhere) can give the table the keys")
        XCTAssertEqual(GameSKScene.handKey(GameSKScene.KeyCode.keypadEnter), .enter)
        XCTAssertEqual(GameSKScene.handKey(GameSKScene.KeyCode.up), .up)
        XCTAssertEqual(GameSKScene.handKey(GameSKScene.KeyCode.down), .down)
        XCTAssertEqual(GameSKScene.handKey(GameSKScene.KeyCode.left), .left)
        XCTAssertEqual(GameSKScene.handKey(GameSKScene.KeyCode.tab), .tab)
        XCTAssertEqual(GameSKScene.handKey(46), .other)
    }
}

/// A button that takes the keys as one does under Full Keyboard Access (the host's setting
/// decides an NSButton's own `acceptsFirstResponder`).
private final class KeyViewButton: NSButton {
    override var acceptsFirstResponder: Bool { true }
}
#endif
