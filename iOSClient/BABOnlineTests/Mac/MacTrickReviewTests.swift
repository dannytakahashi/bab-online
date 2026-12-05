#if os(macOS)
import XCTest
import AppKit
import SpriteKit
import SwiftUI
@testable import BAB_Online

/// The Mac's trick review (SpriteKit/GameSKScene+TrickReview+macOS.swift): hovering a won-trick
/// icon the viewer may look at shows that trick in a popover anchored on it; the opponents' icons
/// stay as they are for a seat; moving along a row keeps the one popover; moving off, a new trick
/// won and the scene going close it; the keys open it and step through the tricks; the popover
/// never takes the keys or a click and keeps clear of my hand and the cards in play. The table:
/// trick-mid-lead3 as `-uiTrickReview YES` makes it (UIFixture+TrickReview): ivy (seat 1, me) and
/// hal won tricks 1 and 3, jon trick 2.
@MainActor
final class MacTrickReviewTests: XCTestCase {
    private var window: TestWindow!
    private var skView: SKView!
    private static let size = CGSize(width: 900, height: 680)

    override func setUp() {
        super.setUp()
        OpponentHandNode.avatarLoader = StubAvatarLoader()
    }

    override func tearDown() {
        skView?.presentScene(nil)
        skView?.removeFromSuperview()
        window?.hide()
        for p in NSApp.windows where String(describing: type(of: p)).contains("Popover") { p.orderOut(nil) }
        skView = nil
        window = nil
        super.tearDown()
    }

    // MARK: - Builders

    private func table(spectator: Bool = false, popover: Bool = false, size: CGSize = MacTrickReviewTests.size) throws -> (ReplayHarness, GameSKScene) {
        skView?.presentScene(nil)
        window?.hide()
        window = TestWindow(size: size)
        skView = SKView(frame: window.bounds)
        window.add(skView)
        window.show()
        let h = ReplayHarness()
        let scene = GameSKScene(size: size)
        scene.animator = InstantAnimator()
        scene.trickReview.showsPopover = popover
        scene.trickReview.hoverDelay = 0
        scene.configure(gameState: h.store, actions: h.actions)
        skView.presentScene(scene)
        var raw = try FixtureLoader.v2Snapshot("trick-mid-lead3")
        UIFixture.trickReviewSnapshot(&raw)
        if spectator {
            h.store.apply(.local(.identity(username: "viewer", playerId: "sid-viewer")))
            var v = raw["viewer"] as? [String: Any] ?? [:]
            v["role"] = "spectator"; v["position"] = NSNull(); v["canAct"] = false; v["ownerView"] = NSNull()
            v.removeValue(forKey: "assist")
            raw["viewer"] = v
            raw["hand"] = NSNull()
            raw["hsi"] = NSNull()
            h.store.apply(.snapshot(try TableSnapshot.decode(raw, strict: true), .spectate, hints: nil))
        } else {
            h.store.apply(.snapshot(try TableSnapshot.decode(raw, strict: true), .rejoin, hints: nil))
        }
        return (h, scene)
    }

    /// The centre of icon `index` of `row`, in scene points.
    private func icon(_ row: TrickReview.Row, _ index: Int, in scene: GameSKScene) throws -> CGPoint {
        let node = scene.trickManager.trickHistory
        let f = try XCTUnwrap(node.iconFrame(row, index), "icon \(row).\(index)")
        return node.convert(CGPoint(x: f.midX, y: f.midY), to: scene)
    }

    private func hover(_ p: CGPoint?, _ scene: GameSKScene) {
        scene.handle(.hover(p))
    }

    private func key(_ code: UInt16, modifiers: NSEvent.ModifierFlags = []) throws -> NSEvent {
        try XCTUnwrap(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: modifiers, timestamp: 0,
                                       windowNumber: window.window.windowNumber, context: nil, characters: "",
                                       charactersIgnoringModifiers: "", isARepeat: false, keyCode: code))
    }

    private func spin(_ seconds: TimeInterval) {
        RunLoop.main.run(until: Date().addingTimeInterval(seconds))
    }

    /// The next trick, as the server sends it: my 10♣, kim's 2♣ and the trick to me.
    private func finishTheTrick(_ h: ReplayHarness) {
        var seq = h.store.state.sync.lastSeq ?? 0
        func send(_ name: String, _ data: [String: Any]) {
            seq += 1
            var d = data
            d["seq"] = seq
            h.store.apply(T.ev(name, d))
        }
        send("cardPlayed", ["card": T.card("clubs", "10"), "position": 1, "trump": false])
        send("cardPlayed", ["card": T.card("clubs", "2"), "position": 2, "trump": false])
        send("trickComplete", ["winner": 1])
    }

    // MARK: - Hover

    func testTheFixtureHasTwoTricksOfMineAndOneOfTheirs() throws {
        let (h, scene) = try table()
        XCTAssertEqual(h.store.state.scores.wonTricks.map(\.winner), [1, 4, 3])
        XCTAssertFalse(h.store.state.scores.wonTricksUnknown)
        let node = scene.trickManager.trickHistory
        XCTAssertEqual(node.count(.team), 2)
        XCTAssertEqual(node.count(.opp), 1)
        XCTAssertEqual(TrickReview.reviewable(h.store.state).map(\.key),
                       [TrickReview.Key(row: .team, index: 0), TrickReview.Key(row: .team, index: 1)])
    }

    func testHoveringMyTeamsIconShowsItsCardsWithNamesInPlayOrder() throws {
        let (_, scene) = try table()
        hover(try icon(.team, 0, in: scene), scene)
        let review = scene.trickReview
        XCTAssertEqual(review.open?.key, TrickReview.Key(row: .team, index: 0))
        XCTAssertEqual(review.open?.source, .hover)
        let m = try XCTUnwrap(review.model)
        XCTAssertEqual(m.number, 1)
        XCTAssertEqual(m.winner, "ivy")
        XCTAssertEqual(m.cards.map(\.name), ["kim", "hal", "jon", "ivy"], "play order from kim's lead, names not teams")
        XCTAssertEqual(m.cards.map(\.card), [T.c("diamonds", "5"), T.c("diamonds", "7"), T.c("diamonds", "6"), T.c("diamonds", "9")])
        XCTAssertEqual(m.cards.map(\.led), [true, false, false, false])
        XCTAssertEqual(m.cards.map(\.won), [false, false, false, true], "the winner marked")
        XCTAssertEqual(m.label, "Trick 1, won by ivy")
        XCTAssertEqual(TrickReviewCard.spoken(m.cards[3]), "ivy: 9 of Diamonds, won the trick")
        XCTAssertEqual(TrickReviewCard.spoken(m.cards[0]), "kim: 5 of Diamonds, led")
        // the next icon along the row: the same review moves on, never closing in between
        hover(try icon(.team, 1, in: scene), scene)
        XCTAssertEqual(review.open?.key, TrickReview.Key(row: .team, index: 1))
        XCTAssertEqual(review.model?.number, 3)
        XCTAssertEqual(review.model?.winner, "hal")
        XCTAssertEqual(review.model?.cards.map(\.name), ["jon", "ivy", "kim", "hal"])
    }

    func testTheOpponentsIconShowsNothingToASeat() throws {
        let (_, scene) = try table()
        hover(try icon(.opp, 0, in: scene), scene)
        XCTAssertNil(scene.trickReview.open)
        // from my own icon to theirs: it closes
        hover(try icon(.team, 0, in: scene), scene)
        XCTAssertNotNil(scene.trickReview.open)
        hover(try icon(.opp, 0, in: scene), scene)
        XCTAssertNil(scene.trickReview.open)
    }

    func testAPureSpectatorSeesEveryPile() throws {
        let (h, scene) = try table(spectator: true)
        XCTAssertTrue(TrickReview.seesEveryPile(h.store.state))
        hover(try icon(.opp, 0, in: scene), scene)
        XCTAssertEqual(scene.trickReview.model?.number, 2)
        XCTAssertEqual(scene.trickReview.model?.winner, "jon")
        XCTAssertEqual(scene.trickReview.model?.cards.map(\.name), ["ivy", "kim", "hal", "jon"])
        hover(try icon(.team, 1, in: scene), scene)
        XCTAssertEqual(scene.trickReview.model?.number, 3)
    }

    func testMovingOffTheIconsClosesIt() throws {
        let (_, scene) = try table()
        hover(try icon(.team, 0, in: scene), scene)
        XCTAssertNotNil(scene.trickReview.open)
        hover(.zero, scene)  // the felt's centre: the trick in play
        XCTAssertNil(scene.trickReview.open)
        hover(try icon(.team, 1, in: scene), scene)
        XCTAssertNotNil(scene.trickReview.open)
        hover(nil, scene)  // out of the scene
        XCTAssertNil(scene.trickReview.open)
    }

    /// The icons of a row leave no gap between them: the pointer going from one to the next is
    /// always on one, so the popover never closes and reopens on the way.
    func testTheIconsHitTestWithoutGaps() throws {
        let (_, scene) = try table()
        let node = scene.trickManager.trickHistory
        let a = try XCTUnwrap(node.iconFrame(.team, 0))
        let b = try XCTUnwrap(node.iconFrame(.team, 1))
        var x = a.midX
        while x <= b.midX {
            let key = node.icon(at: CGPoint(x: x, y: a.midY))
            XCTAssertEqual(key?.row, .team, "x \(x)")
            x += 1
        }
        XCTAssertEqual(node.icon(at: CGPoint(x: a.midX, y: a.midY))?.index, 0)
        XCTAssertEqual(node.icon(at: CGPoint(x: b.midX, y: b.midY))?.index, 1)
        XCTAssertNil(node.icon(at: CGPoint(x: a.midX, y: a.midY + 200)), "far off the rows")
    }

    // MARK: - Closing

    func testANewTrickWonClosesIt() throws {
        let (h, scene) = try table()
        hover(try icon(.team, 1, in: scene), scene)
        XCTAssertNotNil(scene.trickReview.open)
        finishTheTrick(h)
        XCTAssertEqual(h.store.state.scores.wonTricks.count, 4)
        XCTAssertNil(scene.trickReview.open, "the history changed under it")
        // and the new trick is reviewable at once
        hover(try icon(.team, 2, in: scene), scene)
        XCTAssertEqual(scene.trickReview.model?.number, 4)
        XCTAssertEqual(scene.trickReview.model?.cards.map(\.name), ["hal", "jon", "ivy", "kim"])
    }

    func testTheTableGoingClosesIt() throws {
        let (h, scene) = try table()
        hover(try icon(.team, 0, in: scene), scene)
        XCTAssertNotNil(scene.trickReview.open)
        h.store.apply(.local(.reset))
        XCTAssertNil(scene.trickReview.open, "left the table")

        let (_, scene2) = try table()
        scene2.openTrickReview(toggles: true)
        XCTAssertNotNil(scene2.trickReview.open)
        skView.presentScene(nil)
        XCTAssertNil(scene2.trickReview.open, "the scene went")
    }

    // MARK: - Keys

    func testTheKeysOpenStepAndClose() throws {
        let (h, scene) = try table()
        scene.openTrickReview(toggles: true)
        XCTAssertEqual(scene.trickReview.open?.key, TrickReview.Key(row: .team, index: 1), "the latest")
        XCTAssertEqual(scene.trickReview.open?.source, .keys)
        XCTAssertTrue(scene.handleTrickReviewKey(try key(GameSKScene.KeyCode.left)))
        XCTAssertEqual(scene.trickReview.model?.number, 1)
        XCTAssertTrue(scene.handleTrickReviewKey(try key(GameSKScene.KeyCode.left)))
        XCTAssertEqual(scene.trickReview.model?.number, 1, "stays at the first")
        XCTAssertTrue(scene.handleTrickReviewKey(try key(GameSKScene.KeyCode.right)))
        XCTAssertEqual(scene.trickReview.model?.number, 3)
        XCTAssertFalse(scene.handleTrickReviewKey(try key(GameSKScene.KeyCode.left, modifiers: .command)), "Cmd-Left is not the review's")
        XCTAssertFalse(scene.handleTrickReviewKey(try key(GameSKScene.KeyCode.returnKey)), "Return plays, as before")
        // the pointer leaving does not close a review the keys opened
        hover(nil, scene)
        XCTAssertNotNil(scene.trickReview.open)
        XCTAssertTrue(scene.handleTrickReviewKey(try key(GameSKScene.KeyCode.escape)))
        XCTAssertNil(scene.trickReview.open)
        XCTAssertFalse(scene.handleTrickReviewKey(try key(GameSKScene.KeyCode.escape)), "closed: Escape is not the review's")
        // Cmd-T twice: open, then close
        scene.openTrickReview(toggles: true)
        XCTAssertNotNil(scene.trickReview.open)
        scene.openTrickReview(toggles: true)
        XCTAssertNil(scene.trickReview.open)
        // VoiceOver's action on an icon: that trick
        scene.openTrickReview(TrickReview.Key(row: .team, index: 0))
        XCTAssertEqual(scene.trickReview.model?.number, 1)
        // an icon I may not look at opens nothing
        scene.openTrickReview(TrickReview.Key(row: .opp, index: 0))
        XCTAssertNil(scene.trickReview.open)
        _ = h
    }

    /// A click anywhere closes a review the keys opened (as a native popover closes on a click
    /// outside it); a click on an icon I may look at keeps that icon's, as a hover; a hovered
    /// review is the pointer's, not the clicks'.
    func testAClickClosesAReviewTheKeysOpened() throws {
        let (_, scene) = try table()
        let review = scene.trickReview
        func click(at p: CGPoint) throws -> NSEvent {
            let inWindow = skView.convert(scene.convertPoint(toView: p), to: nil)
            return try XCTUnwrap(NSEvent.mouseEvent(with: .leftMouseDown, location: inWindow, modifierFlags: [], timestamp: 0,
                                                    windowNumber: window.window.windowNumber, context: nil, eventNumber: 0,
                                                    clickCount: 1, pressure: 1))
        }
        // on the felt (the trick in play): closed
        scene.openTrickReview(toggles: true)
        XCTAssertEqual(review.open?.source, .keys)
        review.clicked(try click(at: .zero))
        XCTAssertNil(review.open, "a click on the felt closes it")
        // on my own icon: that trick, now the pointer's (moving off closes it)
        scene.openTrickReview(toggles: true)
        review.clicked(try click(at: try icon(.team, 0, in: scene)))
        XCTAssertEqual(review.open?.key, TrickReview.Key(row: .team, index: 0))
        XCTAssertEqual(review.open?.source, .hover)
        XCTAssertFalse(scene.handleTrickReviewKey(try key(GameSKScene.KeyCode.left)), "the arrows are the hand's again")
        hover(nil, scene)
        XCTAssertNil(review.open)
        // on the opponents' icon: closed
        scene.openTrickReview(toggles: true)
        review.clicked(try click(at: try icon(.opp, 0, in: scene)))
        XCTAssertNil(review.open)
        // a click elsewhere in the app (no table point): closed
        scene.openTrickReview(toggles: true)
        review.clicked(over: nil)
        XCTAssertNil(review.open)
        // a hovered review stays the pointer's
        hover(try icon(.team, 1, in: scene), scene)
        review.clicked(over: nil)
        XCTAssertEqual(review.open?.key, TrickReview.Key(row: .team, index: 1))
    }

    /// The first open waits a moment (the pointer crossing the icons on its way to my hand opens
    /// nothing); along the row after that it follows at once.
    func testTheFirstOpenWaitsAMoment() throws {
        let (_, scene) = try table()
        let review = scene.trickReview
        review.hoverDelay = 0.2
        hover(try icon(.team, 0, in: scene), scene)
        XCTAssertNil(review.open, "not at once")
        XCTAssertEqual(review.pendingKey, TrickReview.Key(row: .team, index: 0))
        hover(try icon(.team, 1, in: scene), scene)
        spin(0.4)
        XCTAssertEqual(review.open?.key, TrickReview.Key(row: .team, index: 1), "the icon the pointer rests on")
        hover(try icon(.team, 0, in: scene), scene)
        XCTAssertEqual(review.open?.key, TrickReview.Key(row: .team, index: 0), "along the row: at once")
        hover(nil, scene)
        XCTAssertNil(review.open)
        // crossing: on and off before the wait ends opens nothing
        hover(try icon(.team, 1, in: scene), scene)
        hover(.zero, scene)
        spin(0.4)
        XCTAssertNil(review.open)
        XCTAssertNil(review.pendingKey)
        // the opponents' icon as a seat: nothing waits
        hover(try icon(.opp, 0, in: scene), scene)
        XCTAssertNil(review.pendingKey)
    }

    /// A seat changing hands (another name) while its trick shows: the popover's names follow,
    /// in place.
    func testANameChangingUpdatesItInPlace() throws {
        let (h, scene) = try table()
        scene.openTrickReview(TrickReview.Key(row: .team, index: 0))
        XCTAssertEqual(scene.trickReview.model?.cards.first?.name, "kim")
        var raw = try FixtureLoader.v2Snapshot("trick-mid-lead3")
        UIFixture.trickReviewSnapshot(&raw)
        if let seq = raw["seq"] as? Int { raw["seq"] = seq + 1 }
        raw["seats"] = (raw["seats"] as? [[String: Any]] ?? []).map { seat -> [String: Any] in
            var s = seat
            if s["position"] as? Int == 2 { s["username"] = "kat"; s["ownerUsername"] = "kat" }
            return s
        }
        h.store.apply(.snapshot(try TableSnapshot.decode(raw, strict: true), .rejoin, hints: nil))
        XCTAssertEqual(scene.trickReview.open?.key, TrickReview.Key(row: .team, index: 0), "still open")
        XCTAssertEqual(scene.trickReview.model?.cards.first?.name, "kat", "the new name")
    }

    /// The menu item follows the same rule: something to look at for a seat with tricks of its
    /// own, nothing before any.
    func testTheMenuItemFollowsWhatIMayLookAt() throws {
        let (h, _) = try table()
        let t = TableCommands(gameState: h.store, inGame: true, zoom: 1, ask: {}, toggleTutorial: {}, leave: {}, voicePanel: nil)
        XCTAssertTrue(t.canReviewTricks)
        let fresh = ReplayHarness()
        fresh.store.apply(.snapshot(try T.snapshot("trick-mid-lead3"), .rejoin, hints: nil))
        XCTAssertFalse(TableCommands(gameState: fresh.store, inGame: true, zoom: 1, ask: {}, toggleTutorial: {}, leave: {},
                                     voicePanel: nil).canReviewTricks)
    }

    // MARK: - The popover

    /// The table's view at the Mac window's sizes (MacTableSizesTests.windows, less the toolbar),
    /// and with the chat inspector open beside it.
    static let tableSizes: [CGSize] = [CGSize(width: 960, height: 612), CGSize(width: 1180, height: 792),
                                       CGSize(width: 1728, height: 1089), CGSize(width: 2560, height: 1412),
                                       CGSize(width: 700, height: 612), CGSize(width: 900, height: 792)]

    /// Where it goes: clear of my hand and the cards in play, inside the table's view where the
    /// table leaves room beside the icon.
    func testItKeepsClearOfMyHandAndTheTrickInPlay() throws {
        for size in Self.tableSizes {
            for spectator in [false, true] {
                let (_, scene) = try table(spectator: spectator, size: size)
                for k in TrickReview.reviewable(scene.gameState!.state).map(\.key) {
                    scene.openTrickReview(k)
                    let f = scene.trickReview.predictedFrame
                    let at = "\(size) \(k) spectator \(spectator) edge \(scene.trickReview.edge.rawValue)"
                    XCTAssertGreaterThan(f.width, 200, "\(at): four cards side by side")
                    for part in scene.trickReview.keepOutParts() {
                        XCTAssertFalse(f.insetBy(dx: 1, dy: 1).intersects(part.rect), "\(at): \(f) over the \(part.name) \(part.rect)")
                    }
                    // from the standard window up it fits beside the icon inside the table; at the
                    // smallest table it may hang past the window's edge, as AppKit's popovers do
                    if size.height >= 790 { XCTAssertTrue(skView.bounds.contains(f), "\(at): \(f) inside \(skView.bounds)") }
                }
            }
        }
    }

    /// A long name (usernames run to 50+ characters) wraps under its card and is cut in the
    /// title line: the popover is never wider than its four cards.
    func testALongNameNeverWidensThePopover() throws {
        let (h, scene) = try table()
        scene.openTrickReview(TrickReview.Key(row: .team, index: 1))
        let short = try XCTUnwrap(scene.trickReview.model)
        func width(_ m: TrickReviewModel, compact: Bool = false) -> CGFloat {
            NSHostingView(rootView: TrickReviewCard(model: m, compact: compact)).fittingSize.width
        }
        var raw = try FixtureLoader.v2Snapshot("trick-mid-lead3")
        UIFixture.trickReviewSnapshot(&raw)
        if let seq = raw["seq"] as? Int { raw["seq"] = seq + 1 }
        let long = String(repeating: "halberdier", count: 6)
        raw["seats"] = (raw["seats"] as? [[String: Any]] ?? []).map { seat -> [String: Any] in
            var s = seat
            if s["position"] as? Int == 3 { s["username"] = long; s["ownerUsername"] = long }
            return s
        }
        h.store.apply(.snapshot(try TableSnapshot.decode(raw, strict: true), .rejoin, hints: nil))
        let m = try XCTUnwrap(scene.trickReview.model)
        XCTAssertEqual(m.winner, long)
        XCTAssertEqual(width(m), width(short), accuracy: 0.5, "the cards' width, whatever the names")
        XCTAssertEqual(width(m, compact: true), width(short, compact: true), accuracy: 0.5)
        XCTAssertEqual(m.label, "Trick 3, won by \(long)", "the full name for VoiceOver")
    }

    /// Open, then the window shrinks (the inspector, a resize): placed again, still clear of my
    /// hand and the trick.
    func testAResizeWhileOpenKeepsItClear() throws {
        for small in [CGSize(width: 700, height: 612), CGSize(width: 960, height: 612)] {
            let (_, scene) = try table(size: CGSize(width: 1180, height: 792))
            scene.openTrickReview(toggles: true)
            XCTAssertNotNil(scene.trickReview.open)
            skView.frame = CGRect(origin: .zero, size: small)
            scene.size = small
            XCTAssertNotNil(scene.trickReview.open, "\(small): still open")
            let f = scene.trickReview.predictedFrame
            for part in scene.trickReview.keepOutParts() {
                XCTAssertFalse(f.insetBy(dx: 1, dy: 1).intersects(part.rect), "\(small): \(f) over the \(part.name) \(part.rect)")
            }
        }
    }

    func testThePlacementTakesTheFirstClearSide() {
        let chrome = TrickReviewPlacement.chrome
        let bounds = CGRect(x: 0, y: 0, width: 800, height: 600)
        let icon = CGRect(x: 100, y: 500, width: 16, height: 22)
        let content = CGSize(width: 300 - chrome.width, height: 120 - chrome.height)  // a 300 x 120 window
        // above runs off the top and the left off the left: the right is inside and clear
        let small = CGSize(width: 200 - chrome.width, height: 100 - chrome.height)   // a 200 x 100 window
        var p = TrickReviewPlacement.place(icon: icon, contents: [content, small], keepOut: [], bounds: bounds)
        XCTAssertEqual(p.edge, .maxX)
        XCTAssertEqual(p.frame, CGRect(x: 116, y: 451, width: 300, height: 120), "beside the icon, centred on it")
        // the right covers the trick: on a roomy screen the left, past the window's edge
        let trick = CGRect(x: 120, y: 420, width: 400, height: 140)
        let screen = CGRect(x: -400, y: -400, width: 1600, height: 1400)
        p = TrickReviewPlacement.place(icon: icon, contents: [content, small], keepOut: [trick], bounds: bounds, screen: screen)
        XCTAssertEqual(p.edge, .minX)
        XCTAssertFalse(p.compact)
        XCTAssertEqual(TrickReviewPlacement.covered(p.frame, [trick]), 0)
        // the window at the screen's corner: the left is off the screen (AppKit would not keep
        // it there); below, slid onto the screen, covers the least
        p = TrickReviewPlacement.place(icon: icon, contents: [content], keepOut: [trick], bounds: bounds, screen: bounds)
        XCTAssertEqual(p.edge, .minY)
        XCTAssertEqual(p.frame.minX, 0, "slid along the screen's edge")
        // the compact size where the regular one fits no side inside: above, under the trick
        let low2 = CGRect(x: 300, y: 300, width: 16, height: 22)
        let around = [CGRect(x: 0, y: 0, width: 800, height: 290), CGRect(x: 0, y: 430, width: 800, height: 170),
                      CGRect(x: 0, y: 0, width: 190, height: 600), CGRect(x: 440, y: 0, width: 360, height: 600)]
        p = TrickReviewPlacement.place(icon: low2, contents: [content, small], keepOut: around, bounds: bounds)
        XCTAssertTrue(p.compact, "\(p)")
        XCTAssertEqual(TrickReviewPlacement.covered(p.frame, around), 0)
        // a roomy spot: above
        let low = CGRect(x: 400, y: 100, width: 16, height: 22)
        XCTAssertEqual(TrickReviewPlacement.place(icon: low, contents: [content, small], keepOut: [], bounds: bounds).edge, .maxY)
    }

    /// A card played into an empty slot under the popover moves it off the card (here past the
    /// window's edge, on a roomy screen).
    func testACardLandingUnderItMovesIt() throws {
        let (h, scene) = try table(size: CGSize(width: 960, height: 612))
        let review = scene.trickReview
        review.screenOverride = CGRect(x: -800, y: -800, width: 2560, height: 2200)
        hover(try icon(.team, 0, in: scene), scene)
        let before = review.predictedFrame
        XCTAssertEqual(TrickReviewPlacement.covered(before, review.keepOut()), 0)
        // my card, then kim's (the left seat) into her slot
        var seq = h.store.state.sync.lastSeq ?? 0
        for (card, pos) in [(T.card("clubs", "10"), 1), (T.card("clubs", "2"), 2)] {
            seq += 1
            h.store.apply(T.ev("cardPlayed", ["card": card, "position": pos, "trump": false, "seq": seq]))
        }
        XCTAssertNotNil(review.open, "still the same history: it stays open")
        let kim = try XCTUnwrap(review.keepOutParts().filter { $0.name == "trick" }.map(\.rect).last)
        print("[trickReview] before \(before) after \(review.predictedFrame) edge \(review.edge.rawValue) kim \(kim)")
        XCTAssertFalse(review.predictedFrame.insetBy(dx: 1, dy: 1).intersects(kim), "off kim's card")
        XCTAssertEqual(TrickReviewPlacement.covered(review.predictedFrame, review.keepOut()), 0, "clear of every card")
    }

    /// A real popover: one for a whole row (moved, not reopened), its window click-through and
    /// never key, closed when the pointer leaves.
    func testThePopoverIsOneClickThroughWindowThatNeverTakesTheKeys() throws {
        let (_, scene) = try table(popover: true)
        hover(try icon(.team, 0, in: scene), scene)
        let popover = try XCTUnwrap(scene.trickReview.popover)
        spin(0.3)
        XCTAssertTrue(popover.isShown)
        XCTAssertEqual(popover.behavior, .applicationDefined)
        let w = try XCTUnwrap(popover.contentViewController?.view.window)
        XCTAssertTrue(w.ignoresMouseEvents, "clicks go through to the table")
        XCTAssertFalse(w.isKeyWindow, "the table keeps the keys")
        XCTAssertFalse(MacKeyFocus.blocksTableKeys(w), "the table's keys stay free (the hand, the review's arrows)")
        hover(try icon(.team, 1, in: scene), scene)
        spin(0.1)
        XCTAssertTrue(scene.trickReview.popover === popover, "the same popover moves along the row")
        XCTAssertTrue(popover.isShown)
        XCTAssertEqual(scene.trickReview.model?.number, 3)
        hover(nil, scene)
        XCTAssertNil(scene.trickReview.popover)
        let deadline = Date().addingTimeInterval(3)
        while w.isVisible, Date() < deadline { spin(0.05) }
        XCTAssertFalse(w.isVisible, "the popover's window is gone")
    }
}
#endif
