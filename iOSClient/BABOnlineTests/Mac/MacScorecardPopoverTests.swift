#if os(macOS)
import XCTest
import AppKit
import SwiftUI
@testable import BAB_Online

/// The mid-game scorecard on the Mac is a popover (owner 2026-12-04: "it should also be
/// closable by clicking outside of it"): presented over an off-screen window as the toolbar's
/// score presents it (`scorecardPopover`), it is a popover window, never a sheet, of the
/// scorecard's width and its content's height up to what the table's window leaves (read from
/// the anchor's window, never the key window, which is the popover's own once it is up), with
/// no close button, and a click outside it, Escape or the phase change closes it; the click on
/// the score that closes it does not open it again.
@MainActor
final class MacScorecardPopoverTests: XCTestCase {
    private func spin(_ seconds: TimeInterval) {
        RunLoop.main.run(until: Date().addingTimeInterval(seconds))
    }

    /// The visible popover windows, made transparent and click-through (AppKit keeps a popover on
    /// a screen even beside an off-screen window).
    private func popoverWindows() -> [NSWindow] {
        let found = NSApp.windows.filter { $0.isVisible && String(describing: type(of: $0)).contains("Popover") }
        for w in found {
            w.alphaValue = 0
            w.ignoresMouseEvents = true
        }
        return found
    }

    private func waitForPopover(_ timeout: TimeInterval = 5) -> NSWindow? {
        let deadline = Date().addingTimeInterval(timeout)
        while Date() < deadline {
            if let w = popoverWindows().first { return w }
            spin(0.02)
        }
        return nil
    }

    private func waitForNoPopover(_ timeout: TimeInterval = 3) -> Bool {
        let deadline = Date().addingTimeInterval(timeout)
        while !popoverWindows().isEmpty, Date() < deadline { spin(0.05) }
        return popoverWindows().isEmpty
    }

    private func closeLeftovers(_ w: TestWindow) {
        w.hide()
        for p in NSApp.windows where String(describing: type(of: p)).contains("Popover") { p.orderOut(nil) }
    }

    /// A table store with `rows` completed hands on its scorecard (the hand in play after them).
    private func store(rows: Int) throws -> GameState {
        let h = ReplayHarness()
        let list: [[String: Any]] = (1...rows).map { n in
            ["handNo": n, "handSize": 12, "trump": T.card("hearts", "9"), "dealer": 2, "bids": ["3", "2", "2", "1"],
             "took": [3, 3, 3, 3], "points": [51, 33], "scores": [51 * n, 33 * n], "faults": [Int](), "set": [false, false]]
        }
        h.store.apply(.snapshot(try T.snapshot("trick-mid-lead3") { raw in raw["scorecard"] = list }, .rejoin, hints: nil))
        XCTAssertTrue(h.store.hasScorecard)
        return h.store
    }

    /// The popover's drawing as a PNG beside the score renders (`BAB_SCORE_SHEET`).
    private func snapshot(_ popover: NSWindow, _ name: String) {
        guard let view = popover.contentView else { return }
        view.layoutSubtreeIfNeeded()
        guard let rep = view.bitmapImageRepForCachingDisplay(in: view.bounds) else { return }
        view.cacheDisplay(in: view.bounds, to: rep)
        let dir = ScoreToolbarRenderTests.outputDirectory
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        try? rep.representation(using: .png, properties: [:])?.write(to: dir.appendingPathComponent("\(name).png"))
    }

    final class Flag: ObservableObject { @Published var shown = true }

    /// The score's place in the window (the toolbar's top middle) with the popover hanging from it;
    /// it reads the store, as the toolbar's score does, so every publish runs the popover's content
    /// closure again.
    private struct Opener: View {
        @ObservedObject var flag: Flag
        @ObservedObject var gameState: GameState
        var body: some View {
            Color.gray.frame(width: 300, height: 36)
                .scorecardPopover(isPresented: $flag.shown, gameState: gameState)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        }
    }

    /// The opener in a window, the popover opened once it is on screen (as a click opens it).
    private func hosted(_ flag: Flag, _ g: GameState, window: CGSize) -> TestWindow {
        let w = TestWindow(size: window)
        let open = flag.shown
        flag.shown = false
        w.host(Opener(flag: flag, gameState: g))
        w.show()
        spin(0.1)
        flag.shown = open
        return w
    }

    func testItIsAPopoverOfTheScorecardsWidthAndContentHeight() throws {
        let flag = Flag()
        let w = hosted(flag, try store(rows: 3), window: CGSize(width: 1180, height: 820))
        defer { closeLeftovers(w) }
        let popover = try XCTUnwrap(waitForPopover(), "the scorecard's popover window")
        spin(0.5)
        XCTAssertNil(w.window.attachedSheet, "a popover, never a sheet")
        let content = try XCTUnwrap(popover.contentView).frame.size
        print("[Scorecard] 3 rows: popover content \(content)")
        snapshot(popover, "scorecard-popover-3-rows")
        XCTAssertGreaterThanOrEqual(content.width, MacScorecardPopover.width, "\(content)")
        XCTAssertLessThan(content.width, MacScorecardPopover.width + 60, "the scorecard's width, not more: \(content)")
        XCTAssertGreaterThanOrEqual(content.height, MacScorecardPopover.minHeight, "\(content)")
        XCTAssertLessThan(content.height, MacScorecardPopover.maxHeight(windowHeight: 820) - 100,
                          "three rows: the content's height, not the window's: \(content)")
    }

    /// Thirteen rows in the smallest window: as tall as the window leaves, the rows scrolling.
    func testATallScorecardStopsAtTheWindowsRoom() throws {
        let flag = Flag()
        let w = hosted(flag, try store(rows: 13), window: MacWindow.minSize)
        defer { closeLeftovers(w) }
        let popover = try XCTUnwrap(waitForPopover())
        spin(0.5)
        let content = try XCTUnwrap(popover.contentView).frame.size
        print("[Scorecard] 13 rows: popover content \(content)")
        snapshot(popover, "scorecard-popover-13-rows")
        let cap = MacScorecardPopover.maxHeight(windowHeight: MacWindow.minSize.height)
        XCTAssertLessThanOrEqual(content.height, cap + 30, "capped at the window's room: \(content)")
        XCTAssertGreaterThan(content.height, cap - 30, "and using it: \(content)")
        XCTAssertLessThan(cap, MacWindow.minSize.height - 60, "the smallest window holds it under the toolbar")
    }

    /// Escape presses the close button (the cancel action) and the opener's state goes false.
    func testEscapeClosesIt() throws {
        let flag = Flag()
        let w = hosted(flag, try store(rows: 3), window: CGSize(width: 1180, height: 820))
        defer { closeLeftovers(w) }
        let popover = try XCTUnwrap(waitForPopover())
        spin(0.3)
        let event = try XCTUnwrap(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0,
                                                   windowNumber: popover.windowNumber, context: nil, characters: "\u{1b}",
                                                   charactersIgnoringModifiers: "\u{1b}", isARepeat: false, keyCode: 53))
        _ = popover.performKeyEquivalent(with: event)
        XCTAssertTrue(waitForNoPopover(), "Escape closes the scorecard")
        XCTAssertFalse(flag.shown)
    }

    /// A click outside it closes it: SwiftUI's popover is AppKit's NSPopover with the transient
    /// behaviour ("the system will close the popover when the user interacts with a user
    /// interface element outside the popover"). A click posted to an off-screen window of an
    /// inactive test host is not one AppKit acts on, so the behaviour itself is checked here (the
    /// popover window's NSPopover, read through its `_popover`) and the real click on the felt in
    /// the macOS UI tests (MacScorecardPopoverUITests, in the tart guest).
    func testItIsATransientPopoverSoAClickOutsideClosesIt() throws {
        let flag = Flag()
        let w = hosted(flag, try store(rows: 3), window: CGSize(width: 1180, height: 820))
        defer { closeLeftovers(w) }
        let window = try XCTUnwrap(waitForPopover())
        spin(0.3)
        let popover = try XCTUnwrap(window.value(forKey: "_popover") as? NSPopover, "the popover window's NSPopover")
        XCTAssertEqual(popover.behavior, .transient, "closes on a click outside it")
        XCTAssertIdentical(window.parent, w.window, "hangs from the table's window")
        MacScorecardPopover.closedAt = .distantPast
        popover.performClose(nil)
        XCTAssertTrue(waitForNoPopover())
        XCTAssertFalse(flag.shown, "AppKit's close (a click outside) clears the opener's state")
        // the click that closed it (on the score) does not open it again on its mouse-up
        XCTAssertFalse(MacScorecardPopover.mayOpen(), "an open right after the close is that click's")
        XCTAssertTrue(MacScorecardPopover.mayOpen(now: Date().addingTimeInterval(MacScorecardPopover.reopenGuard + 0.05)))
    }

    /// The guard's rule: an open within `reopenGuard` of a close is refused, later ones go.
    func testAnOpenRightAfterACloseIsRefused() {
        let saved = MacScorecardPopover.closedAt
        defer { MacScorecardPopover.closedAt = saved }
        let t = Date()
        MacScorecardPopover.closedAt = t
        XCTAssertFalse(MacScorecardPopover.mayOpen(now: t))
        XCTAssertFalse(MacScorecardPopover.mayOpen(now: t.addingTimeInterval(0.2)))
        XCTAssertTrue(MacScorecardPopover.mayOpen(now: t.addingTimeInterval(MacScorecardPopover.reopenGuard + 0.01)))
        MacScorecardPopover.closedAt = .distantPast
        XCTAssertTrue(MacScorecardPopover.mayOpen(now: t))
    }

    /// The cap is the table window's room (not the 640 pt window's fallback), and it holds while
    /// the popover is the key window and the store publishes (it read the key window, the
    /// popover's own, and lost about 64 pt per update). Thirteen rows want 622 pt (the popover's
    /// own 26 pt of arrow and insets included), so a 660 pt window caps them at 570 + 26 and the
    /// smallest window (640 pt, whose cap is the fallback's 550) at 550 + 26: 20 pt apart.
    func testItsCapIsTheTableWindowsAndHoldsThroughStoreUpdates() throws {
        let g = try store(rows: 13)
        func opened(height: CGFloat) throws -> (TestWindow, NSWindow) {
            let w = hosted(Flag(), g, window: CGSize(width: 1180, height: height))
            let popover = try XCTUnwrap(waitForPopover())
            spin(0.5)
            return (w, popover)
        }
        let (small, smallPopover) = try opened(height: MacWindow.minSize.height)
        let smallest = try XCTUnwrap(smallPopover.contentView).frame.height
        closeLeftovers(small)
        XCTAssertTrue(waitForNoPopover())
        let (w, popover) = try opened(height: Self.tallTestHeight)
        defer { closeLeftovers(w) }
        let first = try XCTUnwrap(popover.contentView).frame.height
        let gain = MacScorecardPopover.maxHeight(windowHeight: Self.tallTestHeight) - MacScorecardPopover.maxHeight(windowHeight: MacWindow.minSize.height)
        print("[Scorecard] 13 rows: \(first) pt in a \(Self.tallTestHeight) pt window, \(smallest) pt in the smallest")
        XCTAssertEqual(first - smallest, gain, accuracy: 2, "the table window's room, not the fallback's")
        popover.makeKey()
        for _ in 0..<4 {
            g.objectWillChange.send()
            spin(0.3)
        }
        XCTAssertEqual(try XCTUnwrap(popover.contentView).frame.height, first, accuracy: 0.5, "the same height after the store's updates")
    }

    /// A window short enough that thirteen rows (576 pt) reach its cap (570 pt), taller than the
    /// smallest window (whose cap, 550 pt, is also the fallback's).
    static let tallTestHeight: CGFloat = 660
}
#endif
