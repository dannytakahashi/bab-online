import SpriteKit
import XCTest
@testable import BAB_Online

/// A spectator's chat bubble keeps as much of a line as a seat's where the table has room by the
/// eye (owner 2026-12-07, macOS: "the spectator bubble above [the eye] seems to truncate line
/// length more aggressively"). Measured first (iOS simulator and the Mac, 2026-12-07): the
/// spectator bubble was always 200 pt (`spectatorMaxWidth`) with the "name: " prefix sharing its
/// two lines, so a 40-character line a seat's 260 pt bubble shows on one line took two, and with a
/// 19-character name it was cut ("…"); the same on both platforms (HelveticaNeue 13 pt; the Mac's
/// labels drawn 1.4x and scaled back measure within a point of iOS's, and kept slightly more), so
/// the cause is the width, seen most on the Mac's large table. Now the bubble is a seat's width
/// wherever that bubble has a clear spot by the eye (`TableLayout.spectatorBubblePlacement`: off
/// the trick cards and the seats, and on the Mac the card backs), never a less clear spot than the narrow one's (a
/// Mac seat-wide bubble may cover a seat's bid bubble for its 5 s, where the narrow one slid past it).
@MainActor
final class SpectatorBubbleWidthTests: XCTestCase {
    static let lines: [(name: String, message: String)] = [
        ("lou", "that bore is still alive and so is ours!"),  // 40 characters
        ("Wolfgang_Amadeus_20", "nice play partner, keep it going now ok?"),  // 40, a 19-character name
        ("lou", "gg"),
    ]

    private func label(_ node: SKNode) -> SKLabelNode { node.children.compactMap { $0 as? SKLabelNode }.first! }

    /// (tag, layout, spectating, watcherBidding)
    static var cases: [(String, TableLayout, Bool, Bool?)] {
        var out: [(String, TableLayout, Bool, Bool?)] = []
        for (device, size, ins) in PolishLayoutFixtures.devices {
            out.append(("\(device) seated", TableLayout(size: size, chrome: PolishLayoutFixtures.chrome(ins)), false, nil))
            out.append(("\(device) spectating", TableLayout(size: size, chrome: PolishLayoutFixtures.chrome(ins, bottomBar: 45)), true, nil))
            out.append(("\(device) watcher", TableLayout(size: size, chrome: PolishLayoutFixtures.chrome(ins, bottomBar: 45)), false, false))
            out.append(("\(device) watcher bidding", TableLayout(size: size, chrome: PolishLayoutFixtures.chrome(ins, bottomBar: 45)), false, true))
        }
        #if os(macOS)
        for window in MacTableSizesTests.windows + [CGSize(width: 1440, height: 900)] {
            let content = CGSize(width: window.width, height: window.height - MacWindowLayoutTests.toolbar)
            for open in [false, true] {
                var state = MacInspectorState(closedByPlayer: !open)
                if open && !state.isOpen(in: content) { state.toggle(in: content) }
                let L = TableLayout(size: state.tablePane(in: content), chrome: MacTableSizesTests.macChrome)
                let tag = "Mac \(Int(window.width))x\(Int(window.height)) inspector \(open ? "open" : "closed")"
                out.append(("\(tag) seated", L, false, nil))
                out.append(("\(tag) spectating", L, true, nil))
            }
        }
        #endif
        return out
    }

    private func badge(_ L: TableLayout, spectating: Bool, watcherBidding: Bool?) -> (CGRect, CGRect?) {
        if let bidding = watcherBidding {
            let c = L.watcherCluster(bidding: bidding)
            return (c.badge, c.voice)
        }
        return (L.spectatorBadge(spectating: spectating), nil)
    }

    /// The bubble showSpectator draws: never in a worse spot than the old narrow bubble's, and a
    /// seat's width (so the line a seat's shows) wherever that width has a clear spot.
    func testTheBubbleIsASeatsWidthWhereTheEyeHasRoom() {
        var wide: Set<String> = []
        for (tag, L, spectating, watcherBidding) in Self.cases {
            let (eye, voice) = badge(L, spectating: spectating, watcherBidding: watcherBidding)
            for (name, message) in Self.lines {
                let mgr = SKChatBubbleManager(layer: SKNode())
                mgr.showSpectator(username: name, message: message, spectating: spectating, watcherBidding: watcherBidding,
                                  layout: L, animator: PolishAccessibilityTests.KeepingAnimator())
                let got = mgr.spectatorBubble!
                let line = "\(name): \(message)"
                let (_, narrow) = SKChatBubbleManager.makeBubble(line, maxWidth: min(L.chatMaxWidth, SKChatBubbleManager.spectatorMaxWidth),
                                                                 name: "t", fill: .black, text: .white, limit: name.count + 2 + 40)
                let (_, seatWide) = SKChatBubbleManager.makeBubble(line, maxWidth: L.chatMaxWidth, name: "t", fill: .black, text: .white,
                                                                   limit: name.count + 2 + 40)
                func place(_ s: CGSize) -> (center: CGPoint, rank: Int, clear: Bool) {
                    L.spectatorBubblePlacement(badge: eye, bubbleSize: s, spectating: spectating, voice: voice)
                }
                func rank(_ s: CGSize) -> Int { place(s).rank }
                let what = "\(tag) \"\(line)\": got \(got.size) narrow \(narrow) (rank \(rank(narrow))) wide \(seatWide) (rank \(rank(seatWide)) clear \(place(seatWide).clear))"
                // never a spot that covers more than before: where the old bubble's was clear, this one's is
                if place(narrow).clear { XCTAssertTrue(place(got.size).clear, "never a worse spot than before: \(what)") }
                if got.size == narrow { XCTAssertLessThanOrEqual(rank(got.size), rank(narrow), what) }
                XCTAssertTrue(got.size == narrow || got.size == seatWide, what)
                if got.size != narrow {
                    XCTAssertTrue(place(got.size).clear, "a seat-wide bubble only in a clear spot: \(what)")
                    // off the trick cards and the seats
                    let r = TableLayout.rect(got.node.position, got.size)
                    let all: [Positions.RelativePosition] = [.top, .left, .right, .bottom]
                    for rel in all { XCTAssertFalse(TableLayout.overlaps(r, L.trickRect(rel)), "on the \(rel) trick card: \(what) \(r)") }
                    for rel in spectating ? all : [.top, .left, .right] {
                        XCTAssertFalse(TableLayout.overlaps(r, L.seatFootprint(rel)), "on the \(rel) seat: \(what) \(r)")
                    }
                    // on the Mac, off every seat's card backs too (review 2026-12-07: the shared phone tiers
                    // below the Mac's leave them out; iOS's rule lets a 5 s line cover them)
                    for (rel, fan) in L.spectatorBubbleHugsBadge ? (L.fans(spectating: spectating) ?? [:]) : [:] {
                        XCTAssertFalse(TableLayout.overlaps(r, fan), "on the \(rel) card backs: \(what) \(r)")
                    }
                }
                if place(seatWide).clear {
                    XCTAssertEqual(got.size, seatWide, "a seat's width where the eye has room: \(what)")
                }
                if got.size == seatWide && seatWide != narrow { wide.insert(tag) }
                // the node is where the layout puts that size
                let c = L.spectatorBubbleCenter(badge: eye, bubbleSize: got.size, spectating: spectating, voice: voice)
                XCTAssertEqual(got.node.position.x, c.x, accuracy: 0.01, what)
                XCTAssertEqual(got.node.position.y, c.y, accuracy: 0.01, what)
            }
        }
        print("[SpectatorBubbleWidth] seat-wide at: \(wide.sorted().joined(separator: "; "))")
        // the tables with room by the eye (measured): the old narrow bubble fails each of these
        var expected = ["iPad 13 landscape seated", "iPad 13 landscape spectating"]
        #if os(macOS)
        expected += ["Mac 1440x900 inspector closed seated", "Mac 1440x900 inspector closed spectating",
                     "Mac 1728x1117 inspector open seated", "Mac 2560x1440 inspector closed seated"]
        #endif
        for tag in expected { XCTAssertTrue(wide.contains(tag), "\(tag): the seat's width (got it at \(wide.sorted()))") }
    }

    /// A relayout (a window resized, the inspector, a fold) redraws a live bubble at the width the
    /// new table allows, in the same node (its fade keeps its time), and back again.
    func testARelayoutRedrawsTheBubbleAtTheNewTablesWidth() {
        let all = Self.cases
        let roomy = all.first { $0.0 == "iPad 13 landscape seated" }!.1
        let narrowTable = all.first { $0.0 == "iPhone 17e seated" }!.1
        let mgr = SKChatBubbleManager(layer: SKNode())
        let (name, message) = Self.lines[0]
        mgr.showSpectator(username: name, message: message, spectating: false, layout: roomy, animator: PolishAccessibilityTests.KeepingAnimator())
        let node = mgr.spectatorBubble!.node
        func expect(_ L: TableLayout, _ what: String) {
            let (_, size) = SKChatBubbleManager.spectatorBubble("\(name): \(message)", limit: name.count + 2 + 40, spectating: false,
                                                                watcherBidding: nil, layout: L)
            let b = mgr.spectatorBubble!
            XCTAssertTrue(b.node === node, "\(what): the same node")
            XCTAssertEqual(b.size, size, what)
            XCTAssertEqual(b.node.children.count, 2, "\(what): one background, one label")
            XCTAssertEqual(label(b.node).text, "\(name): \(message)", what)
            let c = L.spectatorBubbleCenter(badge: L.spectatorBadge(spectating: false), bubbleSize: size, spectating: false)
            XCTAssertEqual(b.node.position.x, c.x, accuracy: 0.01, what)
            XCTAssertEqual(b.node.position.y, c.y, accuracy: 0.01, what)
        }
        let wide = mgr.spectatorBubble!.size
        mgr.apply(layout: narrowTable)
        expect(narrowTable, "the phone")
        XCTAssertLessThan(mgr.spectatorBubble!.size.width, wide.width, "narrower on the phone")
        mgr.apply(layout: roomy)
        expect(roomy, "back on the iPad")
        XCTAssertEqual(mgr.spectatorBubble!.size, wide)
    }

    /// The owner's case: on the Mac's table (and wherever the eye has room) a 40-character line
    /// and its name show as a seat's does: the whole line, on one line for a short name, never cut.
    func testALongLineIsKeptAsASeatsIs() {
        var checked = 0
        for (tag, L, spectating, watcherBidding) in Self.cases where tag.hasPrefix("Mac 1440") || tag.hasPrefix("iPad 13 landscape") {
            guard watcherBidding == nil else { continue }
            let mgr = SKChatBubbleManager(layer: SKNode())
            let oneLine = { (n: SKNode) in self.label(n).frame.height }
            mgr.show(position: 2, message: Self.lines[0].message, viewPosition: 1, layout: L, animator: PolishAccessibilityTests.KeepingAnimator())
            let seatHeight = oneLine(mgr.bubbles[2]!.node)
            for (name, message) in Self.lines.prefix(2) {
                mgr.showSpectator(username: name, message: message, spectating: spectating, layout: L, animator: PolishAccessibilityTests.KeepingAnimator())
                let l = label(mgr.spectatorBubble!.node)
                XCTAssertEqual(l.text, "\(name): \(message)", "\(tag): the whole line, never cut")
                if name == "lou" {
                    XCTAssertEqual(l.frame.height, seatHeight, accuracy: 0.5, "\(tag): one line, as the seat's shows the message: \(l.frame)")
                }
                checked += 1
            }
        }
        XCTAssertGreaterThanOrEqual(checked, 4)
    }
}
