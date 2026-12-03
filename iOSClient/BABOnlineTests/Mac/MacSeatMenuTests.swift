#if os(macOS)
import XCTest
import AppKit
import Combine
import SpriteKit
@testable import BAB_Online

/// The seat's right-click menu with the profile's Report and Block / Unblock, and the ring a
/// hovered seat gets (Mac PR4; GameSKScene+Mouse `seatMenu`, SeatSafetyHost,
/// OpponentHandNode+Hover), through real NSEvents in the offscreen TestWindow (no real cursor,
/// no menu tracking: `presentSeatMenu` is replaced).
@MainActor
final class MacSeatMenuTests: XCTestCase {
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
        SeatSafety.blocked = []
        skView?.presentScene(nil)
        skView?.removeFromSuperview()
        window?.hide()
        skView = nil
        window = nil
        super.tearDown()
    }

    /// trick-mid-lead3 in an SKView in the offscreen window: I am ivy at seat 1.
    private func table() throws -> GameSKScene {
        window = TestWindow(size: Self.size)
        skView = SKView(frame: window.bounds)
        window.add(skView)
        window.show()
        let h = ReplayHarness()
        h.store.apply(.local(.identity(username: "ivy", playerId: "sid-ivy")))
        let scene = GameSKScene(size: Self.size)
        scene.animator = InstantAnimator()
        scene.configure(gameState: h.store, actions: h.actions)
        skView.presentScene(scene)
        h.store.apply(.snapshot(try T.snapshot("trick-mid-lead3"), .rejoin, hints: nil))
        return scene
    }

    private func center(of position: Int, in scene: GameSKScene) throws -> CGPoint {
        try XCTUnwrap(scene.opponentManager.nodes[position]).convert(CGPoint.zero, to: scene)
    }

    private func mouse(_ type: NSEvent.EventType, at p: CGPoint, in scene: GameSKScene) throws -> NSEvent {
        let inWindow = skView.convert(scene.convertPoint(toView: p), to: nil)
        return try XCTUnwrap(NSEvent.mouseEvent(with: type, location: inWindow, modifierFlags: [], timestamp: 0,
                                                windowNumber: window.window.windowNumber, context: nil, eventNumber: 0,
                                                clickCount: 1, pressure: 1))
    }

    func testTheMenuOffersReportAndBlockBelowASeparator() throws {
        let scene = try table()
        var shown: [NSMenu] = []
        let present = GameSKScene.presentSeatMenu
        GameSKScene.presentSeatMenu = { menu, _, _ in shown.append(menu) }
        defer { GameSKScene.presentSeatMenu = present }
        var got: [SeatSafety.Request] = []
        subs.append(SeatSafety.subject.sink { got.append($0) })

        scene.rightMouseDown(with: try mouse(.rightMouseDown, at: try center(of: 2, in: scene), in: scene))
        let menu = try XCTUnwrap(shown.last)
        XCTAssertEqual(menu.title, "kim")
        XCTAssertEqual(menu.items.map(\.title), ["View Profile", "", "Report\u{2026}", "Block\u{2026}"])
        XCTAssertTrue(menu.items[1].isSeparatorItem)
        XCTAssertEqual(menu.items.map { $0.identifier?.rawValue }, ["seat.menu.profile", nil, "seat.menu.report", "seat.menu.block"])
        XCTAssertTrue(menu.items[2].isEnabled && menu.items[3].isEnabled)
        menu.performActionForItem(at: 2)
        menu.performActionForItem(at: 3)
        XCTAssertEqual(got, [.report("kim"), .block("kim")], "the host asks for the reason and confirms the block")

        // a name I block: Unblock
        SeatSafety.blocked = ["kim"]
        let again = try XCTUnwrap(scene.seatMenu(at: try center(of: 2, in: scene)))
        XCTAssertEqual(again.items.map(\.title), ["View Profile", "", "Report\u{2026}", "Unblock"])
        XCTAssertEqual(again.items.last?.identifier?.rawValue, "seat.menu.unblock")
        again.performActionForItem(at: 3)
        XCTAssertEqual(got.last, .unblock("kim"))
    }

    func testHoveringASeatRingsItAndLeavingClearsIt() throws {
        let scene = try table()
        scene.mouseMoved(with: try mouse(.mouseMoved, at: try center(of: 4, in: scene), in: scene))
        XCTAssertEqual(scene.hoveredSeat, 4)
        XCTAssertNotNil(scene.opponentManager.nodes[4]?.hoverRing)
        scene.mouseMoved(with: try mouse(.mouseMoved, at: try center(of: 3, in: scene), in: scene))
        XCTAssertEqual(scene.hoveredSeat, 3, "the ring follows the pointer")
        XCTAssertNil(scene.opponentManager.nodes[4]?.hoverRing)
        scene.mouseExited(with: try mouse(.mouseMoved, at: .zero, in: scene))  // mouseExited reads no location
        XCTAssertNil(scene.hoveredSeat, "the pointer left the table")
        // the scene leaving its view clears it too
        scene.mouseMoved(with: try mouse(.mouseMoved, at: try center(of: 3, in: scene), in: scene))
        XCTAssertEqual(scene.hoveredSeat, 3)
        skView.presentScene(nil)
        XCTAssertNil(scene.hoveredSeat)
    }
}
#endif
