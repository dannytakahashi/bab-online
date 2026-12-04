#if os(macOS)
import XCTest
import AppKit
import SwiftUI
@testable import BAB_Online

/// A main-room card's own button (Join, Rejoin, Spectate: `bareButtonStyle()` since the native
/// controls pass, 2026-12-03, so no push-button bezel draws round its face) inside a card with
/// `lobbyRowClicks` (a click selects, a double click runs the card's action). Real NSEvent mouse
/// events synthesized in an offscreen TestWindow and sent through the window, as AppKit delivers
/// them.
///
/// Measured here (2026-12-03): the plain button routes clicks exactly as the default bordered
/// button did before that pass (a click joins once after the card's double-click wait, ~0.35 s,
/// and selects the card; a double click on Join runs the card's action once and not Join's), so
/// the bezel's removal changed nothing in how a click lands, and a double click on Join sends
/// ONE join. (`.borderless` would join at once but twice on a double click.)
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
        @Published var selection = LobbySelection()
        /// Every join sent, from the button or the card's double click.
        var joins: Int { button + performed }
    }

    private enum Style { case bare, systemDefault }

    private struct Card: View {
        @ObservedObject var counts: Counts
        let style: Style
        var body: some View {
            HStack {
                Text("Friday night").frame(maxWidth: .infinity, alignment: .leading)
                face
            }
            .padding()
            .frame(width: 400, height: 80)
            .lobbyRowClicks(id: "l1", action: .join(lobbyId: "l1"), selection: $counts.selection,
                            perform: { _ in counts.performed += 1 })
        }

        @ViewBuilder
        private var face: some View {
            let button = Button { counts.button += 1 } label: {
                Text("Join")
                    .padding(.horizontal, 20).padding(.vertical, 8)
                    .background(Color.green)
                    .cornerRadius(6)
            }
            switch style {
            case .bare: button.bareButtonStyle()
            case .systemDefault: button  // the bordered push button the cards had before
            }
        }
    }

    private func spin(_ seconds: TimeInterval) {
        RunLoop.main.run(until: Date().addingTimeInterval(seconds))
    }

    private func card(_ counts: Counts, style: Style = .bare) -> NSView {
        window = TestWindow(size: CGSize(width: 400, height: 80))
        let host = window.host(Card(counts: counts, style: style))
        window.show()
        window.layout()
        spin(0.2)
        return host
    }

    /// `count` clicks at a point in the host (y from the card's top), then the double-click wait.
    private func click(_ x: CGFloat, count: Int, host: NSView) throws {
        let y = host.isFlipped ? 40 : host.bounds.height - 40
        let inWindow = host.convert(CGPoint(x: x, y: y), to: nil)
        for n in 1...count {
            for type in [NSEvent.EventType.leftMouseDown, .leftMouseUp] {
                let e = try XCTUnwrap(NSEvent.mouseEvent(with: type, location: inWindow, modifierFlags: [],
                                                         timestamp: ProcessInfo.processInfo.systemUptime,
                                                         windowNumber: window.window.windowNumber, context: nil,
                                                         eventNumber: 0, clickCount: n, pressure: type == .leftMouseDown ? 1 : 0))
                window.window.sendEvent(e)
                spin(0.02)
            }
        }
        spin(0.8)
    }

    /// Join's face: trailing, inside the card's 16 pt padding.
    private let joinX: CGFloat = 400 - 16 - 30
    private let nameX: CGFloat = 60

    func testAClickOnTheCardSelectsAndADoubleClickRunsItsAction() throws {
        let counts = Counts()
        let host = card(counts)
        try click(nameX, count: 1, host: host)
        XCTAssertTrue(counts.selection.isSelected("l1"), "a click on the card selects it (the events reach SwiftUI)")
        XCTAssertEqual(counts.joins, 0)
        try click(nameX, count: 2, host: host)
        XCTAssertEqual(counts.performed, 1, "a double click on the card runs its action once")
        XCTAssertEqual(counts.button, 0)
    }

    func testAClickOnJoinJoinsOnce() throws {
        let counts = Counts()
        let host = card(counts)
        try click(joinX, count: 1, host: host)
        XCTAssertEqual(counts.button, 1, "Join's click is Join's")
        XCTAssertEqual(counts.performed, 0, "and never the card's action too")
    }

    func testADoubleClickOnJoinSendsOneJoin() throws {
        let counts = Counts()
        let host = card(counts)
        try click(joinX, count: 2, host: host)
        XCTAssertEqual(counts.joins, 1, "one join, never two (button \(counts.button), card \(counts.performed))")
    }

    /// The control: the default bordered button the cards had before routes every click the same
    /// way, so `bareButtonStyle()` changed the look only.
    func testTheBareButtonRoutesClicksAsTheOldBorderedOne() throws {
        for count in [1, 2] {
            var seen: [[Int]] = []
            for style in [Style.bare, .systemDefault] {
                let counts = Counts()
                let host = card(counts, style: style)
                try click(joinX, count: count, host: host)
                seen.append([counts.button, counts.performed, counts.selection.isSelected("l1") ? 1 : 0])
                window.hide()
                window = nil
            }
            XCTAssertEqual(seen[0], seen[1], "\(count) click(s): bare \(seen[0]) vs bordered \(seen[1]) (button, card, selected)")
        }
    }
}
#endif
