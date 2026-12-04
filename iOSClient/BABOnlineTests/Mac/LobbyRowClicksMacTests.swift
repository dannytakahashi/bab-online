#if os(macOS)
import XCTest
import AppKit
import SwiftUI
import Carbon
@testable import BAB_Online

/// A main-room card's own button (Join, Rejoin, Spectate: `bareButtonStyle()`, no push-button
/// bezel round its face) inside a card with `lobbyRowClicks` (a click selects, a double click
/// runs the card's action). Real NSEvent mouse events synthesized in an offscreen TestWindow,
/// posted to the app's queue and dispatched by `NSApp.sendEvent`, as AppKit delivers them (so
/// `NSApp.currentEvent` is each click's event, whose clickCount the card reads).
///
/// The Join delay (2026-12-04): the card had a `TapGesture(count: 2)` (exclusive) beside a
/// simultaneous single tap, and a button inside it waited for the double-click recognizer to
/// fail: Join acted ~0.35 s after the click. Measured with the old gestures here (same events):
/// one click on Join sent nothing for the first 68 ms and Join after the wait; a double click on
/// Join ran the card's action and not Join's. Measured with one exclusive single tap reading
/// the click count: Join on the click itself (within the first event pump), the card never
/// seeing the button's clicks; a simultaneous single tap saw them too. A double click on Join
/// fires the button twice, so the button asks the card first (`lobbyCardButtonClick`,
/// `LobbySelection.buttonClick`): one join per click run.
@MainActor
final class LobbyRowClicksMacTests: XCTestCase {
    private var window: TestWindow!

    override func tearDown() {
        window?.hide()
        window = nil
        super.tearDown()
    }

    private final class Counts: ObservableObject {
        var button = 0
        var performed = 0
        /// The gate the card hands its button (`lobbyCardButtonClick`).
        var gate: (() -> Bool)?
        @Published var selection = LobbySelection()
        /// Every join sent, from the button or the card's double click.
        var joins: Int { button + performed }
    }

    private enum Style { case bare, systemDefault }

    private struct Card: View {
        @ObservedObject var counts: Counts
        let style: Style
        /// The card's action goes out (false: as LobbyListView's while the session is not ready).
        var sends = true
        var body: some View {
            HStack {
                Text("Friday night").frame(maxWidth: .infinity, alignment: .leading)
                face
            }
            .padding()
            .frame(width: 400, height: 80)
            .lobbyRowClicks(id: "l1", action: .join(lobbyId: "l1"), selection: $counts.selection,
                            perform: { _ in
                                guard sends else { return false }
                                counts.performed += 1
                                return true
                            })
        }

        /// The card's button as LobbyRowView makes it: its action through `lobbyCardAction`.
        private struct Face: View {
            @ObservedObject var counts: Counts
            let style: Style
            @Environment(\.lobbyCardButtonClick) private var buttonClick

            var body: some View {
                let button = Button { lobbyCardAction(buttonClick) { counts.button += 1 } } label: {
                    Text("Join")
                        .padding(.horizontal, 20).padding(.vertical, 8)
                        .background(Color.green)
                        .cornerRadius(6)
                }
                Group {
                    switch style {
                    case .bare: button.bareButtonStyle()
                    case .systemDefault: button  // the bordered push button the cards had before
                    }
                }
                .onAppear { counts.gate = buttonClick }
            }
        }

        private var face: some View { Face(counts: counts, style: style) }
    }

    private func spin(_ seconds: TimeInterval) {
        RunLoop.main.run(until: Date().addingTimeInterval(seconds))
    }

    /// Dispatches the queued events (as NSApp.run does) for `seconds`.
    private func pump(_ seconds: TimeInterval) {
        let end = Date().addingTimeInterval(seconds)
        while Date() < end {
            if let e = NSApp.nextEvent(matching: .any, until: Date().addingTimeInterval(0.005), inMode: .default, dequeue: true) {
                NSApp.sendEvent(e)
            }
        }
    }

    private func card(_ counts: Counts, style: Style = .bare, sends: Bool = true) -> NSView {
        window = TestWindow(size: CGSize(width: 400, height: 80))
        let host = window.host(Card(counts: counts, style: style, sends: sends))
        window.show()
        window.layout()
        spin(0.2)
        return host
    }

    /// One click run: a click at each x in turn (y the card's middle), counted 1, 2, 3..., each
    /// down / up pair dispatched for 20 ms. Nothing more is pumped: the caller reads what the
    /// clicks did at once, then `settle()`s past the double-click interval.
    private func clicks(_ xs: [CGFloat], host: NSView) throws {
        let y = host.isFlipped ? 40 : host.bounds.height - 40
        for (i, x) in xs.enumerated() {
            let inWindow = host.convert(CGPoint(x: x, y: y), to: nil)
            for type in [NSEvent.EventType.leftMouseDown, .leftMouseUp] {
                let e = try XCTUnwrap(NSEvent.mouseEvent(with: type, location: inWindow, modifierFlags: [],
                                                         timestamp: ProcessInfo.processInfo.systemUptime,
                                                         windowNumber: window.window.windowNumber, context: nil,
                                                         eventNumber: 0, clickCount: i + 1, pressure: type == .leftMouseDown ? 1 : 0))
                NSApp.postEvent(e, atStart: false)
                pump(0.02)
            }
        }
    }

    /// Past the double-click interval (and the old recognizer's wait).
    private func settle() { pump(max(0.8, NSEvent.doubleClickInterval + 0.3)) }

    /// Join's face: trailing, inside the card's 16 pt padding.
    private let joinX: CGFloat = 400 - 16 - 30
    private let nameX: CGFloat = 60

    // MARK: - Join on one click, at once

    func testAClickOnJoinJoinsAtOnce() throws {
        let counts = Counts()
        let host = card(counts)
        let start = ProcessInfo.processInfo.systemUptime
        try clicks([joinX], host: host)
        let elapsed = ProcessInfo.processInfo.systemUptime - start
        XCTAssertEqual(counts.button, 1, "Join on the click itself (\(Int(elapsed * 1000)) ms), never after a double-click wait")
        XCTAssertLessThan(elapsed, 0.25, "the check ran before the old ~0.35 s wait could end")
        XCTAssertTrue(counts.selection.isSelected("l1"), "and the card is selected")
        settle()
        XCTAssertEqual(counts.button, 1, "Join's click is Join's, once")
        XCTAssertEqual(counts.performed, 0, "and never the card's action too")
    }

    func testADoubleClickOnJoinSendsOneJoin() throws {
        let counts = Counts()
        let host = card(counts)
        try clicks([joinX, joinX], host: host)
        XCTAssertEqual(counts.button, 1, "the first click joined at once")
        settle()
        XCTAssertEqual(counts.joins, 1, "one join, never two (button \(counts.button), card \(counts.performed))")
    }

    func testATripleClickOnJoinSendsOneJoin() throws {
        let counts = Counts()
        let host = card(counts)
        try clicks([joinX, joinX, joinX], host: host)
        settle()
        XCTAssertEqual(counts.joins, 1, "button \(counts.button), card \(counts.performed)")
    }

    // MARK: - The card: select at once, double click activates once

    func testAClickOnTheCardSelectsAtOnceAndADoubleClickRunsItsActionOnce() throws {
        let counts = Counts()
        let host = card(counts)
        try clicks([nameX], host: host)
        XCTAssertTrue(counts.selection.isSelected("l1"), "a click on the card selects it at once")
        settle()
        XCTAssertEqual(counts.joins, 0, "a click only selects")
        try clicks([nameX, nameX], host: host)
        XCTAssertEqual(counts.performed, 1, "the double click's second click runs the card's action at once")
        settle()
        XCTAssertEqual(counts.performed, 1, "once")
        XCTAssertEqual(counts.button, 0)
    }

    func testATripleClickOnTheCardRunsItsActionOnce() throws {
        let counts = Counts()
        let host = card(counts)
        try clicks([nameX, nameX, nameX], host: host)
        settle()
        XCTAssertEqual(counts.joins, 1, "button \(counts.button), card \(counts.performed)")
    }

    // MARK: - A run split between the card and Join

    func testTheCardThenJoinSendsOneJoin() throws {
        let counts = Counts()
        let host = card(counts)
        try clicks([nameX, joinX], host: host)
        settle()
        XCTAssertEqual(counts.joins, 1, "the first click selected, Join's (count 2) joins: button \(counts.button), card \(counts.performed)")
        XCTAssertEqual(counts.button, 1)
    }

    func testJoinThenTheCardSendsOneJoin() throws {
        let counts = Counts()
        let host = card(counts)
        try clicks([joinX, nameX], host: host)
        settle()
        XCTAssertEqual(counts.joins, 1, "Join joined; the card's second click does not again: button \(counts.button), card \(counts.performed)")
        XCTAssertEqual(counts.button, 1)
    }

    /// The control: the default bordered button the cards had before routes every click the same
    /// way, so `bareButtonStyle()` changes the look only.
    func testTheBareButtonRoutesClicksAsTheOldBorderedOne() throws {
        for count in [1, 2] {
            var seen: [[Int]] = []
            for style in [Style.bare, .systemDefault] {
                let counts = Counts()
                let host = card(counts, style: style)
                try clicks(Array(repeating: joinX, count: count), host: host)
                settle()
                seen.append([counts.button, counts.performed, counts.selection.isSelected("l1") ? 1 : 0])
                window.hide()
                window = nil
            }
            XCTAssertEqual(seen[0], seen[1], "\(count) click(s): bare \(seen[0]) vs bordered \(seen[1]) (button, card, selected)")
        }
    }

    // MARK: - The click count

    func testTheClickCountIsTheMouseEventsAndOneOtherwise() throws {
        XCTAssertEqual(MacClickCount.of(nil), 1)
        for (type, n) in [(NSEvent.EventType.leftMouseUp, 2), (.leftMouseDown, 3), (.rightMouseUp, 1), (.leftMouseUp, 0)] {
            // stamped now: the click being handled (`testAStaleMouseEventCountsAsOneClick`: older)
            let e = try XCTUnwrap(NSEvent.mouseEvent(with: type, location: .zero, modifierFlags: [],
                                                     timestamp: ProcessInfo.processInfo.systemUptime,
                                                     windowNumber: 0, context: nil, eventNumber: 0, clickCount: n, pressure: 0))
            XCTAssertEqual(MacClickCount.of(e), max(1, n), "\(type.rawValue) x\(n)")
        }
        // a key press (Space on a focused Join): clickCount would raise; counted as one click
        let key = try XCTUnwrap(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0, windowNumber: 0,
                                                 context: nil, characters: " ", charactersIgnoringModifiers: " ",
                                                 isARepeat: false, keyCode: 49))
        XCTAssertEqual(MacClickCount.of(key), 1)
    }

    /// Only the mouse event being handled counts (review, 2026-12-04): a press with no event of
    /// its own (VoiceOver, Voice Control) reads the last mouse-up AppKit dequeued, which may be
    /// a past double click's second click. Older than `maxAge`: counted 1.
    func testAStaleMouseEventCountsAsOneClick() throws {
        func up(_ n: Int, at t: TimeInterval) throws -> NSEvent {
            try XCTUnwrap(NSEvent.mouseEvent(with: .leftMouseUp, location: .zero, modifierFlags: [], timestamp: t,
                                             windowNumber: 0, context: nil, eventNumber: 0, clickCount: n, pressure: 0))
        }
        let now = ProcessInfo.processInfo.systemUptime
        XCTAssertEqual(MacClickCount.of(try up(2, at: now - 0.01), now: now), 2, "a click being handled: its count")
        XCTAssertEqual(MacClickCount.of(try up(2, at: now - MacClickCount.maxAge), now: now), 2, "at the limit, still counted")
        XCTAssertEqual(MacClickCount.of(try up(2, at: now - MacClickCount.maxAge - 0.05), now: now), 1, "older: a stale event")
        XCTAssertEqual(MacClickCount.of(try up(3, at: now - 30), now: now), 1)
        XCTAssertEqual(MacClickCount.of(try up(2, at: now + 0.2), now: now), 2, "stamped after now: handled now")
        // the clock: event times share ProcessInfo's (Carbon's event time is the same clock)
        XCTAssertEqual(GetCurrentEventTime(), ProcessInfo.processInfo.systemUptime, accuracy: 0.5)
        // the review's case: the card double clicked (its action went out), then a VoiceOver
        // press on Join reading that double click's aged count-2 mouse-up still sends
        var s = LobbySelection()
        _ = s.click("l1", count: 1)
        XCTAssertEqual(s.click("l1", count: 2), .activate("l1"))
        s.acted()
        let stale = try up(2, at: ProcessInfo.processInfo.systemUptime - 2)
        XCTAssertTrue(s.buttonClick("l1", count: MacClickCount.of(stale)), "the press sends")
    }

    /// The same through the card itself: a double click on it, then a press on Join with no
    /// event of its own, as VoiceOver's or Voice Control's (`NSApp.currentEvent` still that
    /// double click's count-2 mouse-up). The press runs Join's action as the button does, through
    /// the gate the card hands it (SwiftUI builds no accessibility tree in a unit test, so the
    /// press itself cannot be sent here). Sends whether or not the card's action went out.
    func testAPressWithNoEventAfterADoubleClickSends() throws {
        for sends in [true, false] {
            let counts = Counts()
            let host = card(counts, sends: sends)
            try clicks([nameX, nameX], host: host)
            settle()
            XCTAssertEqual(counts.performed, sends ? 1 : 0)
            XCTAssertEqual(NSApp.currentEvent?.type, .leftMouseUp, "the press reads the double click's mouse-up")
            XCTAssertEqual(NSApp.currentEvent?.clickCount, 2)
            let gate = try XCTUnwrap(counts.gate, "the card hands Join its gate")
            lobbyCardAction(gate) { counts.button += 1 }
            XCTAssertEqual(counts.button, 1, "the press on Join sends (the card's action went out: \(sends))")
            window.hide()
            window = nil
        }
    }

    /// Outside a card (no `lobbyRowClicks`) the gate is nil and the action runs; a gate that
    /// says no stops it.
    func testTheCardActionRunsUnlessTheCardSaysNo() {
        var ran = 0
        lobbyCardAction(nil) { ran += 1 }
        lobbyCardAction({ true }) { ran += 1 }
        lobbyCardAction({ false }) { ran += 1 }
        XCTAssertEqual(ran, 2)
    }
}
#endif
