#if os(macOS)
import XCTest
import AppKit
import SwiftUI
import SpriteKit
@testable import BAB_Online

/// Profiles as popovers on the Mac (PR4b): where a seat's popover points (`SeatProfileSpot`: the
/// seat for a name, the side it opens on, its anchor on the drawn avatar at the Mac's sizes,
/// larger and capped tables included), and the profile's popover as AppKit shows it: a popover
/// window (never a sheet) of `MacProfilePopover.size`, closed by Escape (its close button), and an
/// alert from its content shown as a sheet on the popover's window while the popover stays up
/// (the Report prompt, the Block confirmation and the Safety answer are such alerts).
///
/// The hosted cases show a popover beside an off-screen test window; AppKit keeps a popover on a
/// screen, so each is made transparent and click-through the moment it appears and closed after.
@MainActor
final class MacProfilePopoverTests: XCTestCase {
    override func setUp() {
        super.setUp()
        OpponentHandNode.avatarLoader = StubAvatarLoader()
    }

    // MARK: - The seat's spot

    private func opponent(_ rel: Positions.RelativePosition, _ position: Int, _ name: String, label: String? = nil) -> TableRenderModel.Opponent {
        TableRenderModel.Opponent(rel: rel, position: position, name: name, pic: .avatar(1), isBot: false, lazy: false,
                                  presence: .connected, isTurn: false, socketId: nil, label: label)
    }

    func testTheSpotForEachNameAndTheSideItOpensOn() {
        let opponents = [opponent(.left, 2, "kim"), opponent(.top, 3, "🤖 Mike", label: "hal"), opponent(.right, 4, "jon")]
        XCTAssertEqual(SeatProfileSpot.spot(for: "kim", opponents: opponents, watchedOwner: nil), .seat(.left))
        XCTAssertEqual(SeatProfileSpot.spot(for: "jon", opponents: opponents, watchedOwner: nil), .seat(.right))
        XCTAssertEqual(SeatProfileSpot.spot(for: "🤖 Mike", opponents: opponents, watchedOwner: nil), .seat(.top), "a bot's name, as a click sends it")
        XCTAssertEqual(SeatProfileSpot.spot(for: "hal", opponents: opponents, watchedOwner: nil), .seat(.top), "a lazy seat's owner")
        XCTAssertEqual(SeatProfileSpot.spot(for: "ora", opponents: opponents, watchedOwner: "ora"), .watchingPill, "the watched seat: the pill")
        XCTAssertEqual(SeatProfileSpot.spot(for: "kim", opponents: opponents, watchedOwner: "kim"), .watchingPill, "the pill's name wins")
        XCTAssertEqual(SeatProfileSpot.spot(for: "zed", opponents: opponents, watchedOwner: "ora"), .pane, "no seat shows it")
        XCTAssertEqual(SeatProfileSpot.spot(for: "kim", opponents: [], watchedOwner: nil), .pane)

        XCTAssertEqual(SeatProfileSpot.seat(.top).arrowEdge, .bottom, "the top seat's opens below it")
        XCTAssertEqual(SeatProfileSpot.seat(.left).arrowEdge, .trailing)
        XCTAssertEqual(SeatProfileSpot.seat(.right).arrowEdge, .leading)
        XCTAssertEqual(SeatProfileSpot.seat(.bottom).arrowEdge, .top)
        XCTAssertEqual(SeatProfileSpot.watchingPill.arrowEdge, .top)
        XCTAssertEqual(SeatProfileSpot.pane.arrowEdge, .top)
        XCTAssertTrue(SeatProfileSpot.pane.onFelt)
        XCTAssertTrue(SeatProfileSpot.seat(.top).onFelt)
        XCTAssertFalse(SeatProfileSpot.watchingPill.onFelt)
    }

    func testThePanesSpotIsItsCentreAndThePillHasNone() {
        let full = CGSize(width: 1180, height: 760)
        let layout = TableLayout(size: full, chrome: MacTableSizesTests.macChrome)
        XCTAssertEqual(SeatProfileSpot.pane.rect(in: layout, full: full), CGRect(x: 590, y: 380, width: 1, height: 1))
        XCTAssertNil(SeatProfileSpot.watchingPill.rect(in: layout, full: full))
    }

    /// The scene for `fixture` in an SKView of `pane` (presented, so points convert to the view).
    private func presentedScene(_ fixture: String, pane: CGSize, chrome: TableChrome) throws -> (ReplayHarness, SKView, GameSKScene) {
        let h = ReplayHarness()
        let snap = try T.snapshot(fixture)
        let me = snap.seats.first { $0.position == snap.viewer.position }?.username
        h.store.apply(.local(.identity(username: me ?? "viewer", playerId: "sid-viewer")))
        h.store.apply(.snapshot(snap, .rejoin, hints: nil))
        let scene = GameSKScene(size: pane)
        scene.scaleMode = .resizeFill
        scene.animator = InstantAnimator()
        scene.chrome = chrome
        scene.configure(gameState: h.store, actions: h.actions)
        let view = SKView(frame: CGRect(origin: .zero, size: pane))
        view.presentScene(scene)
        return (h, view, scene)
    }

    /// Each seat's anchor (`SeatProfileSpot.rect`, as GameScreen computes it from the layout) holds
    /// the avatar the scene draws, in the view's points from its top left: at the app's window
    /// (1180 x 820 less the toolbar), the smallest one, a large window the cap centres, and with the
    /// player's table size at 1.0 and at the most.
    func testEachSeatsAnchorIsOnItsDrawnAvatar() throws {
        var capped = MacTableSizesTests.macChrome
        capped.zoomCeiling = 1.0
        var larger = MacTableSizesTests.macChrome
        larger.zoomCeiling = TableLayout.maxZoom
        let cases: [(String, CGSize, TableChrome)] = [
            ("app window", CGSize(width: 1180, height: 768), MacTableSizesTests.macChrome),
            ("smallest window", CGSize(width: 960, height: 588), MacTableSizesTests.macChrome),
            ("large window (capped pane)", CGSize(width: 2400, height: 1400), MacTableSizesTests.macChrome),
            ("table size 1.0", CGSize(width: 1600, height: 1000), capped),
            ("table size largest", CGSize(width: 1600, height: 1000), larger),
        ]
        for fixture in ["trick-mid-lead3", "spectator-mid-hand"] {
            for (what, pane, chrome) in cases {
                let (h, view, scene) = try presentedScene(fixture, pane: pane, chrome: chrome)
                defer { withExtendedLifetime(h) {} }
                let model = try XCTUnwrap(scene.lastModel, "\(fixture) \(what)")
                XCTAssertFalse(model.opponents.isEmpty)
                for node in scene.opponentManager.nodes.values {
                    let o = try XCTUnwrap(model.opponents.first { $0.rel == node.relativePosition }, "\(fixture) \(what)")
                    let spot = SeatProfileSpot.spot(for: o.name, opponents: model.opponents, watchedOwner: nil)
                    XCTAssertEqual(spot, .seat(o.rel))
                    let rect = try XCTUnwrap(spot.rect(in: scene.layout, full: pane))
                    let inView = view.convert(scene.convertPoint(toView: node.convert(.zero, to: scene)), to: nil)
                    // an NSView's y runs up; the popover's anchor is in SwiftUI's top-left points
                    let centre = CGPoint(x: inView.x, y: pane.height - inView.y)
                    XCTAssertTrue(rect.insetBy(dx: -0.5, dy: -0.5).contains(centre),
                                  "\(fixture) \(what): \(o.name) (\(o.rel)) avatar at \(centre), anchor \(rect)")
                    XCTAssertEqual(rect.midX, centre.x, accuracy: 1, "\(fixture) \(what): \(o.name) centred")
                    XCTAssertEqual(rect.midY, centre.y, accuracy: 1, "\(fixture) \(what): \(o.name) centred")
                    XCTAssertTrue(CGRect(origin: .zero, size: pane).contains(rect), "\(fixture) \(what): \(o.name) in the pane")
                }
            }
        }
    }

    // MARK: - The popover as AppKit shows it

    private func spin(_ seconds: TimeInterval) {
        RunLoop.main.run(until: Date().addingTimeInterval(seconds))
    }

    /// The visible popover windows, made transparent and click-through (AppKit keeps a popover on
    /// a screen even beside an off-screen window: nothing shows, nothing takes a click).
    private func popoverWindows() -> [NSWindow] {
        let found = NSApp.windows.filter { $0.isVisible && String(describing: type(of: $0)).contains("Popover") }
        for w in found {
            w.alphaValue = 0
            w.ignoresMouseEvents = true
            w.attachedSheet?.alphaValue = 0
            w.attachedSheet?.ignoresMouseEvents = true
        }
        return found
    }

    private func waitForPopover(_ timeout: TimeInterval = 5) -> NSWindow? {
        let deadline = Date().addingTimeInterval(timeout)
        while Date() < deadline {
            if let w = popoverWindows().first { return w }
            RunLoop.main.run(until: Date().addingTimeInterval(0.02))
        }
        return nil
    }

    private func closeLeftovers(_ w: TestWindow) {
        w.hide()
        // the count the profile's onAppear made (its onDisappear never runs off screen)
        ProfileSheets.shared.screenChanged()
        for p in NSApp.windows where String(describing: type(of: p)).contains("Popover") { p.orderOut(nil) }
    }

    /// Presses Escape in `window` as AppKit does for a key down no text field takes (the window's
    /// key equivalents, where SwiftUI's `.cancelAction` shortcut answers).
    private func pressEscape(in window: NSWindow) -> Bool {
        guard let event = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0,
                                           windowNumber: window.windowNumber, context: nil,
                                           characters: "\u{1b}", charactersIgnoringModifiers: "\u{1b}",
                                           isARepeat: false, keyCode: 53) else { return false }
        return window.performKeyEquivalent(with: event)
    }

    /// A profile opened in a popover from a row, as the Players sheet's rows and the leaderboard's
    /// avatars do (`profilePopover`, their own state).
    final class Box: ObservableObject { @Published var target: ProfileTarget? = ProfileTarget(username: "kim") }
    private struct Opener: View {
        @ObservedObject var box: Box
        var body: some View {
            Color.clear.frame(width: 200, height: 44)
                .profilePopover(item: $box.target, entry: .seat, arrowEdge: .trailing)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        }
    }

    private func hostedProfile(_ box: Box) -> TestWindow {
        let w = TestWindow(size: CGSize(width: 1180, height: 820))
        w.host(Opener(box: box)
            .environmentObject(ProfileState())
            .environmentObject(SafetyState())
            .environmentObject(AuthState())
            .environmentObject(LeaderboardState())
            .environmentObject(RecordsState()))
        w.show()
        return w
    }

    func testTheProfileIsAPopoverOfItsSizeAndEscapeClosesIt() throws {
        let box = Box()
        let w = hostedProfile(box)
        defer { closeLeftovers(w) }
        let popover = try XCTUnwrap(waitForPopover(), "the profile's popover window")
        spin(0.5)
        XCTAssertNil(w.window.attachedSheet, "a popover, never a sheet")
        XCTAssertFalse(ProfileSheets.shared.isUp,
                       "a popover is not counted (review 2026-12-04: only a sheet covers its window; its own answers it claims)")
        let content = try XCTUnwrap(popover.contentView).frame.size
        XCTAssertGreaterThanOrEqual(content.width, MacProfilePopover.size.width, "\(content)")
        XCTAssertGreaterThanOrEqual(content.height, MacProfilePopover.size.height, "\(content)")
        XCTAssertLessThan(content.width, MacProfilePopover.size.width + 80, "the profile's width, not more: \(content)")
        XCTAssertLessThan(content.height, MacProfilePopover.size.height + 80, "\(content)")

        _ = pressEscape(in: popover)
        let deadline = Date().addingTimeInterval(3)
        while !popoverWindows().isEmpty, Date() < deadline { spin(0.05) }
        XCTAssertTrue(popoverWindows().isEmpty, "Escape presses the close button")
        XCTAssertNil(box.target, "the close button's dismiss cleared the opener's state")
        // (the content's onDisappear, which ends the count, does not run in an off-screen
        // window, a sheet's neither: the VM's UI tests cover it)
    }

    func testTheSmallestWindowHoldsThePopover() {
        XCTAssertLessThanOrEqual(MacProfilePopover.size.height, MacWindow.minSize.height - 60)
        XCTAssertLessThanOrEqual(MacProfilePopover.size.width, MacWindow.minSize.width / 2)
    }

    /// An alert from a popover's content, as the profile's Report / Block / Safety alerts are.
    private struct AlertInPopover: View {
        @State var shown = true
        @State var alert = false
        var body: some View {
            Color.clear.frame(width: 40, height: 40)
                .popover(isPresented: $shown, arrowEdge: .trailing) {
                    Text("inside").frame(width: 200, height: 200)
                        .onAppear { DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { alert = true } }
                        .alert("Block kim?", isPresented: $alert) {
                            Button("Cancel", role: .cancel) {}
                            Button("Block", role: .destructive) {}
                        }
                        .interactiveDismissDisabled(alert)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }

    func testAnAlertFromThePopoverIsASheetOnItAndThePopoverStays() throws {
        let w = TestWindow(size: CGSize(width: 600, height: 400))
        w.host(AlertInPopover())
        w.show()
        defer { closeLeftovers(w) }
        let popover = try XCTUnwrap(waitForPopover(), "the popover")
        let deadline = Date().addingTimeInterval(3)
        while popover.attachedSheet == nil, Date() < deadline { _ = popoverWindows(); spin(0.05) }
        _ = popoverWindows()
        let sheet = try XCTUnwrap(popover.attachedSheet, "the alert: a sheet on the popover's window")
        XCTAssertTrue(String(describing: type(of: sheet)).contains("Alert"), "\(type(of: sheet))")
        XCTAssertNil(w.window.attachedSheet, "not on the window under the popover")
        spin(0.5)
        XCTAssertTrue(popover.isVisible, "the popover stays up under its alert")
    }
}
#endif
