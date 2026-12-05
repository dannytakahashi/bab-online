#if os(macOS)
import XCTest

/// The toolbar's score follows the table (owner 2026-12-04, the chat / log inspector open: "the
/// table and players shift left to center (correct), but the top score bar does not - I think it
/// probably should?"): with the inspector closed the score is centred in the window, open it is
/// centred over the table pane (the felt left of the inspector), as far as the toolbar's items
/// leave it room (`MacScorePlacement.sideRoom` from either edge: the window controls and Exit
/// lead, the mic, the chat toggle, Ask and the tutorial trail), and it never overlaps them, in a
/// wide window (the inspector open by itself), the tests' default (opened by the player), the
/// smallest, with my mic in the toolbar and with a long lobby name. The table's toolbar shows no
/// title or subtitle (2026-12-05, `MacWindowSubtitle.showsTitle`); the window keeps the lobby's
/// name as its title (the Window menu, Mission Control, VoiceOver), and a lobby still shows it in
/// its toolbar. The room after the score (in its toolbar item) acts as the toolbar's empty space:
/// no tooltip (the score's is an AppKit one on the score), a click opens nothing, a press drags
/// the window. macOS only (the whole file); in the macOS UI plan, in the tart guest.
final class MacScoreCentreUITests: XCTestCase {
    override func setUpWithError() throws {
        try MacUIGuard.require()
        continueAfterFailure = false
    }

    /// MacScorePlacement's reserves (the app's constants; the UI tests cannot import them):
    /// `leadingItems` and `trailingItems` hold what this guest measures (136 and 127 / 198 with
    /// my mic), and `sideRoom`, the larger, with ScoreToolbarContent.minWidth is where the
    /// narrowest score stops when the pane's centre is nearer the window's edge than that.
    static let leadingItems: CGFloat = 150, trailingItems: CGFloat = 210
    static let sideRoom: CGFloat = max(leadingItems, trailingItems)
    static let minScore: CGFloat = 400

    private func any(_ app: XCUIApplication, _ id: String) -> XCUIElement {
        app.descendants(matching: .any).matching(identifier: id).firstMatch
    }

    private func keep(_ app: XCUIApplication, _ name: String) {
        let shot = XCTAttachment(screenshot: Fixture.mainWindow(app).screenshot())
        shot.name = name
        shot.lifetime = .keepAlways
        add(shot)
    }

    private func note(_ name: String, _ text: String) {
        let a = XCTAttachment(string: text)
        a.name = name
        a.lifetime = .keepAlways
        add(a)
        print("[ScoreCentre] \(name)\n\(text)")
    }

    /// The window at `size`, the table's inspector choice cleared (a window with room shows it).
    private func launch(_ size: String, _ extra: [String] = []) -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments = ["-uiFixture", "trick-mid-lead3", "-uiScorecard", "YES", "-uiTableInspectorOpen", "YES",
                               "-ApplePersistenceIgnoreState", "YES", "-uiWindowSize", size] + extra
        app.launch()
        XCTAssertTrue(Fixture.readyElement(app, "trick-mid-lead3").waitForExistence(timeout: 20))
        XCTAssertTrue(any(app, "scoreBar.teamScore").waitForExistence(timeout: 5), "the toolbar's score")
        return app
    }

    /// Where the score and its neighbours are, in screen points.
    struct Measure: CustomStringConvertible {
        var window: CGRect
        /// The score's centre: its middle column (the Scorecard entry, at the content's centre:
        /// the columns mirror about it), and between the two scores (which mirror each other).
        var scoreMid: CGFloat, scoresMid: CGFloat
        /// The score's drawn extent (the outer scores and names).
        var scoreMinX: CGFloat, scoreMaxX: CGFloat
        /// The principal item (the score and the room after it) as the toolbar laid it out.
        var item: CGRect
        /// The table pane's centre: the window left of the inspector and its 1 pt separator.
        var paneMid: CGFloat
        var inspectorOpen: Bool
        /// Exit; any text in the toolbar's band between Exit and the item (the window's title and
        /// subtitle when the toolbar showed them: none at the table now); the trailing items (my
        /// mic when voice runs, the chat toggle, Ask, the tutorial).
        var exit: CGRect, title: CGRect, trailing: [String: CGRect]
        /// The window's own title (the Window menu's), and the toolbar's texts that carry it.
        var windowTitle: String, titleInToolbar: [String]
        /// What the leading items take from the window's edge (to Exit's end) and the trailing
        /// items from the other edge (from the first one's start).
        var leadingEnd: CGFloat { exit.maxX - window.minX }
        var trailingStart: CGFloat { window.maxX - (trailing.values.map(\.minX).min() ?? window.maxX) }
        var description: String {
            "window \(window) title \"\(windowTitle)\" inspector \(inspectorOpen) paneMid \(paneMid) windowMid \(window.midX) "
                + "scoreMid \(scoreMid) scoresMid \(scoresMid) score \(scoreMinX)...\(scoreMaxX) item \(item) exit \(exit) "
                + "leadingEnd \(leadingEnd) trailingStart \(trailingStart) toolbarTitle \(title) \(titleInToolbar) trailing \(trailing)"
        }
    }

    private func frame(_ e: XCUIElement) -> CGRect? {
        guard let f = (try? e.snapshot())?.frame, !f.isEmpty else { return nil }
        return f
    }

    /// Every toolbar element's identifier, label and frame (the record a failure needs).
    private func toolbarDump(_ app: XCUIApplication) -> String {
        let bar = Fixture.mainWindow(app).toolbars.firstMatch
        guard let snap = try? bar.snapshot() else { return "<no toolbar>" }
        var lines = ["toolbar \(snap.frame)"]
        func walk(_ s: XCUIElementSnapshot, _ depth: Int) {
            for c in s.children {
                lines.append(String(repeating: "  ", count: depth) + "\(c.elementType.rawValue) id=\(c.identifier) label=\(c.label) value=\(String(describing: c.value)) \(c.frame)")
                walk(c, depth + 1)
            }
        }
        walk(snap, 1)
        return lines.joined(separator: "\n")
    }

    private func measure(_ app: XCUIApplication) -> Measure {
        let main = Fixture.mainWindow(app)
        let window = main.frame
        let f = { (id: String) -> CGRect? in self.frame(self.any(app, id)) }
        let team = f("scoreBar.teamScore") ?? .zero, opp = f("scoreBar.oppScore") ?? .zero
        let teamNames = f("scoreBar.teamNames") ?? team, oppNames = f("scoreBar.oppNames") ?? opp
        let entry = f("scoreBar.scorecard") ?? .zero
        let inspector = f("inspector")
        let paneMaxX = inspector.map { $0.minX - 1 } ?? window.maxX
        // the principal item: the toolbar's child that holds the score
        var item = CGRect.zero
        if let snap = try? main.toolbars.firstMatch.snapshot() {
            func holdsScore(_ s: XCUIElementSnapshot) -> Bool {
                s.identifier == "scoreBar.teamScore" || s.children.contains(where: holdsScore)
            }
            item = snap.children.first(where: holdsScore)?.frame ?? .zero
        }
        // the title: the texts in the toolbar's band between Exit and the item (not the score's,
        // nor a DEBUG probe's text over the window's corner)
        let exit = f("leave") ?? .zero
        let band = main.toolbars.firstMatch.frame
        var title = CGRect.zero
        for t in main.staticTexts.allElementsBoundByIndex.prefix(12) {
            guard let tf = frame(t), tf.minY >= band.minY - 1, tf.maxY <= band.maxY + 1, tf.minX >= exit.maxX - 1,
                  tf.maxX <= item.minX + 1, !t.identifier.hasPrefix("scoreBar") else { continue }
            title = title.isEmpty ? tf : title.union(tf)
        }
        var trailing: [String: CGRect] = [:]
        for id in ["voice.bar", "log", "assist.ask", "tutorial.chip"] { trailing[id] = f(id) }
        let windowTitle = main.title
        var carried: [String] = []
        // the window's accessibility title is "<title> – <subtitle>": a toolbar text with the
        // title alone, the whole, or the subtitle's "Hand 6 ·" would be the toolbar showing them
        let name = windowTitle.components(separatedBy: " \u{2013} ").first ?? windowTitle
        if let snap = try? main.toolbars.firstMatch.snapshot() {
            func walk(_ e: XCUIElementSnapshot) {
                for c in e.children {
                    let words = [c.label, c.value as? String ?? ""]
                    if c.elementType == .staticText, !c.identifier.hasPrefix("scoreBar"),
                       words.contains(where: { !$0.isEmpty && ($0 == name || $0 == windowTitle || $0.contains("Hand 6 \u{00B7}")) }) {
                        carried.append("\(words) \(c.frame)")
                    }
                    walk(c)
                }
            }
            walk(snap)
        }
        // the same search the lobby's test proves finds a shown title (its text carries the name
        // in its value)
        if !name.isEmpty {
            let named = main.staticTexts.matching(NSPredicate(format: "label == %@ OR value == %@ OR label == %@ OR value == %@",
                                                              name, name, windowTitle, windowTitle))
            for t in named.allElementsBoundByIndex.prefix(6) {
                if let tf = frame(t), band.insetBy(dx: -1, dy: -1).contains(tf) { carried.append("\(t.label)|\(String(describing: t.value)) \(tf)") }
            }
        }
        return Measure(window: window, scoreMid: entry.midX, scoresMid: (team.maxX + opp.minX) / 2,
                       scoreMinX: min(team.minX, teamNames.minX), scoreMaxX: max(opp.maxX, oppNames.maxX), item: item,
                       paneMid: (window.minX + paneMaxX) / 2, inspectorOpen: inspector != nil,
                       exit: exit, title: title, trailing: trailing, windowTitle: windowTitle, titleInToolbar: carried)
    }

    /// Waits for the score to settle (the toolbar lays its items out after the store's update).
    private func settled(_ app: XCUIApplication) -> Measure {
        var last = measure(app)
        for _ in 0..<10 {
            Thread.sleep(forTimeInterval: 0.3)
            let m = measure(app)
            if abs(m.scoreMid - last.scoreMid) < 0.5 && abs(m.paneMid - last.paneMid) < 0.5 { return m }
            last = m
        }
        return last
    }

    /// The score is clear of the toolbar's other items: Exit, then the item (the score and the
    /// room after it) with no title or subtitle between them (the table hides them; the window
    /// keeps its title), then the trailing items, all on screen and clickable. `name`: the
    /// window's expected title.
    private func assertClear(_ app: XCUIApplication, _ m: Measure, _ what: String, name: String? = nil,
                             file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertFalse(m.item.isEmpty, "\(what): the score's toolbar item: \(m)", file: file, line: line)
        XCTAssertLessThanOrEqual(m.item.minX, m.scoreMinX, "\(what): the item holds the score: \(m)", file: file, line: line)
        XCTAssertGreaterThanOrEqual(m.item.maxX, m.scoreMaxX, "\(what): the item holds the score: \(m)", file: file, line: line)
        XCTAssertFalse(m.exit.isEmpty, "\(what): Exit: \(m)", file: file, line: line)
        XCTAssertLessThanOrEqual(m.exit.maxX, m.item.minX + 1, "\(what): Exit before the item: \(m)", file: file, line: line)
        XCTAssertLessThanOrEqual(m.exit.maxX + 8, m.scoreMinX, "\(what): the score 8 pt or more clear of Exit: \(m)", file: file, line: line)
        XCTAssertTrue(m.title.isEmpty, "\(what): no title or subtitle in the table's toolbar: \(m)", file: file, line: line)
        XCTAssertTrue(m.titleInToolbar.isEmpty, "\(what): the window's title not shown in the toolbar: \(m)", file: file, line: line)
        // the window's accessibility title is its title and subtitle ("<name> – Hand 6 · Trump 8♥")
        XCTAssertFalse(m.windowTitle.isEmpty, "\(what): the window keeps its title: \(m)", file: file, line: line)
        XCTAssertTrue(m.windowTitle.contains("Hand 6"), "\(what): and its subtitle: \(m)", file: file, line: line)
        if let name { XCTAssertTrue(m.windowTitle.hasPrefix(name), "\(what): the window's title is the lobby's name: \(m)", file: file, line: line) }
        XCTAssertGreaterThanOrEqual(m.trailing.count, 3, "\(what): the trailing items: \(m)", file: file, line: line)
        for (id, tf) in m.trailing {
            XCTAssertGreaterThanOrEqual(tf.minX, m.item.maxX - 1, "\(what): \(id) after the item: \(m)", file: file, line: line)
            XCTAssertGreaterThanOrEqual(tf.minX, m.scoreMaxX + 8, "\(what): \(id) 8 pt or more clear of the score: \(m)", file: file, line: line)
            XCTAssertLessThanOrEqual(tf.maxX, m.window.maxX, "\(what): \(id) in the window: \(m)", file: file, line: line)
        }
        // the measured reserves hold, with a margin: the score keeps sideRoom from either edge
        XCTAssertLessThanOrEqual(m.leadingEnd + 8, Self.leadingItems, "\(what): the leading items inside their reserve: \(m)", file: file, line: line)
        XCTAssertLessThanOrEqual(m.trailingStart + 8, Self.trailingItems, "\(what): the trailing items inside their reserve: \(m)", file: file, line: line)
        XCTAssertTrue(any(app, "log").isHittable, "\(what): the chat toggle clickable", file: file, line: line)
        XCTAssertTrue(any(app, "tutorial.chip").isHittable, "\(what): the tutorial switch clickable", file: file, line: line)
        XCTAssertTrue(any(app, "leave").isHittable, "\(what): Exit clickable", file: file, line: line)
        // the score's own two centres agree (its columns mirror about the middle one)
        XCTAssertEqual(m.scoreMid, m.scoresMid, accuracy: 3, "\(what): \(m)", file: file, line: line)
    }

    /// Closed: centred in the window.
    private func assertCentredInWindow(_ app: XCUIApplication, _ m: Measure, _ what: String, name: String? = nil,
                                       file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertFalse(m.inspectorOpen, "\(what): the inspector closed", file: file, line: line)
        XCTAssertEqual(m.scoreMid, m.window.midX, accuracy: 2, "\(what): the score centred in the window: \(m)", file: file, line: line)
        assertClear(app, m, what, name: name, file: file, line: line)
    }

    /// Open: centred over the table pane.
    private func assertCentredOverThePane(_ app: XCUIApplication, _ m: Measure, _ what: String, name: String? = nil,
                                          file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertTrue(m.inspectorOpen, "\(what): the inspector open", file: file, line: line)
        XCTAssertEqual(m.scoreMid, m.paneMid, accuracy: 2, "\(what): the score centred over the table pane: \(m)", file: file, line: line)
        assertClear(app, m, what, name: name, file: file, line: line)
    }

    /// Open where the toolbar's items leave too little room to centre it over the pane (a pane
    /// under 2 x (sideRoom + 200) pt): the narrowest score (400 pt) starting sideRoom from the
    /// window's edge; never right of the window's centre.
    private func assertAsNearAsTheRoomAllows(_ app: XCUIApplication, _ m: Measure, _ what: String,
                                             file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertTrue(m.inspectorOpen, "\(what): the inspector open", file: file, line: line)
        let expected = min(m.window.midX, max(m.paneMid, m.window.minX + Self.sideRoom + Self.minScore / 2))
        XCTAssertEqual(m.scoreMid, expected, accuracy: 2, "\(what): as near the pane's centre as the room allows: \(m)", file: file, line: line)
        assertClear(app, m, what, file: file, line: line)
    }

    /// A wide window (1400 pt): the inspector shows by itself; the score is over the pane, moves
    /// to the window's centre when the chat toggle hides the inspector, and back when it shows.
    func testTheScoreFollowsTheTablePaneInAWideWindow() {
        let app = launch("1400x900")
        let toggle = app.buttons["log"]
        let inspector = any(app, "inspector")
        XCTAssertTrue(inspector.waitForExistence(timeout: 5), "a 1400 pt window shows the inspector by itself")
        note("toolbar-1400-open", toolbarDump(app))
        let open = settled(app)
        note("measure-1400-open", "\(open)")
        keep(app, "score-1400-inspector-open")
        assertCentredOverThePane(app, open, "1400 open")

        toggle.tap()
        XCTAssertTrue(inspector.waitForNonExistence(timeout: 5), "the chat toggle hides the inspector")
        let closed = settled(app)
        note("measure-1400-closed", "\(closed)\n" + toolbarDump(app))
        keep(app, "score-1400-inspector-closed")
        assertCentredInWindow(app, closed, "1400 closed")

        app.typeKey("i", modifierFlags: [.option, .command])
        XCTAssertTrue(inspector.waitForExistence(timeout: 5), "Opt-Cmd-I shows it again")
        let again = settled(app)
        note("measure-1400-reopened", "\(again)")
        assertCentredOverThePane(app, again, "1400 reopened")
        // the scorecard still opens from the moved score, under it
        let entry = any(app, "scoreBar.scorecard")
        entry.tap()
        let card = any(app, "scorecard.sheet")
        XCTAssertTrue(card.waitForExistence(timeout: 5), "the scorecard opens from the score over the pane")
        XCTAssertEqual(card.frame.midX, entry.frame.midX, accuracy: 30, "the popover under the score")
        // Escape closes it, with the cursor in the chat field (Opt-Cmd-I has just put it there):
        // the popover is not key, and its Escape monitor still closes it
        app.typeKey(.escape, modifierFlags: [])
        XCTAssertTrue(card.waitForNonExistence(timeout: 3), "Escape closes the scorecard with the chat field focused")

        // the room after the score is the toolbar's empty space: no tooltip ("Click for the
        // scorecard" shows over the score only), a click there opens nothing, a press drags the
        // window, a double-click does what one on the toolbar's empty space does
        let window = Fixture.mainWindow(app)
        let bar = window.toolbars.firstMatch.frame
        // window-relative x (the window moves under the drags)
        func at(_ x: CGFloat) -> XCUICoordinate {
            window.coordinate(withNormalizedOffset: .zero).withOffset(CGVector(dx: x, dy: bar.midY - again.window.minY))
        }
        let left = again.window.minX
        let room1 = again.scoreMaxX + 30 - left, room2 = again.item.maxX - 30 - left
        XCTAssertGreaterThan(room2, room1 + 100, "1400 open: the room after the score: \(again)")
        func tooltips(over x: CGFloat) -> [String] {
            window.coordinate(withNormalizedOffset: CGVector(dx: 0.3, dy: 0.6)).hover()
            Thread.sleep(forTimeInterval: 1)
            at(x).hover()
            Thread.sleep(forTimeInterval: 3.5)
            return app.descendants(matching: .helpTag).allElementsBoundByIndex.map { "\($0.label) \($0.frame)" }
        }
        let overScore = tooltips(over: again.scoreMid - 80 - left)
        note("tooltip-score", "\(overScore)")
        XCTAssertFalse(overScore.isEmpty, "the score's tooltip shows over the score (the check's control)")
        for x in [room1, room2] {
            let tips = tooltips(over: x)
            note("tooltip-room-\(Int(x))", "\(tips)")
            XCTAssertTrue(tips.isEmpty, "no tooltip over the room after the score at x \(x): \(tips) \(again)")
        }
        let roomShot = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        roomShot.name = "score-1400-hover-room"
        roomShot.lifetime = .keepAlways
        add(roomShot)
        at(room1).click()
        XCTAssertFalse(card.waitForExistence(timeout: 2), "a click on the room after the score opens nothing")
        for (x, d) in [(room1, CGVector(dx: 60, dy: 30)), (room2, CGVector(dx: -60, dy: 30))] {
            let from = window.frame
            let start = at(x)
            start.press(forDuration: 0.3, thenDragTo: start.withOffset(d))
            Thread.sleep(forTimeInterval: 0.6)
            let to = window.frame
            note("drag-\(Int(x))", "\(from) -> \(to)")
            XCTAssertEqual(to.minX - from.minX, d.dx, accuracy: 6, "a press on the room at window x \(x) drags the window: \(from) -> \(to)")
            XCTAssertEqual(to.minY - from.minY, d.dy, accuracy: 6, "a press on the room at window x \(x) drags the window: \(from) -> \(to)")
        }
        // a double-click: the same as on the toolbar's empty space past the item (a zoom with the
        // system's default setting; undone by a double-click on that empty space, measured again)
        func emptySpace() -> CGFloat {
            let m = settled(app)
            return (m.item.maxX + (m.trailing["log"]?.minX ?? m.window.maxX)) / 2 - m.window.minX
        }
        func doubleClickChange(_ x: CGFloat) -> Bool {
            let from = window.frame
            at(x).doubleClick()
            Thread.sleep(forTimeInterval: 1.5)
            let changed = window.frame != from
            note("double-click-\(Int(x))", "\(from) -> \(window.frame)")
            if changed {
                at(emptySpace()).doubleClick()
                Thread.sleep(forTimeInterval: 1.5)
                XCTAssertEqual(window.frame, from, "the zoom undone")
            }
            return changed
        }
        let moved = settled(app)
        XCTAssertEqual(doubleClickChange(moved.scoreMaxX + 30 - moved.window.minX), doubleClickChange(emptySpace()),
                       "a double-click on the room does what one on the toolbar's empty space does")
        XCTAssertFalse(card.exists, "no scorecard from the double-clicks")
        let after = window.frame

        // a person's resize (the window's right edge dragged 150 pt in, the inspector kept: a
        // 949 pt pane): the score follows, as near the pane's centre as the leading items allow
        let edge = window.coordinate(withNormalizedOffset: .zero).withOffset(CGVector(dx: after.width - 1, dy: after.height / 2))
        edge.press(forDuration: 0.3, thenDragTo: edge.withOffset(CGVector(dx: -150, dy: 0)))
        Thread.sleep(forTimeInterval: 0.5)
        let resized = settled(app)
        note("measure-resized", "\(resized)\n" + toolbarDump(app))
        keep(app, "score-resized-1250-inspector-open")
        XCTAssertEqual(resized.window.width, after.width - 150, accuracy: 8, "the window resized: \(resized)")
        assertAsNearAsTheRoomAllows(app, resized, "resized open")
        XCTAssertLessThan(resized.scoreMid, resized.window.midX - 40, "resized: still left of the window's centre: \(resized)")
        app.terminate()
    }

    /// The tests' default window (1180 pt): the inspector has no room by the automatic rule
    /// (closed at launch, the score centred in the window); the player's open docks it anyway, and
    /// the score goes over the pane's centre (within 2 pt), 150.5 pt left of the window's.
    func testTheDefaultWindow() {
        let app = launch("1180x820")
        let inspector = any(app, "inspector")
        XCTAssertFalse(inspector.waitForExistence(timeout: 2), "1180 pt: no room for the inspector by itself")
        let closed = settled(app)
        note("measure-1180-closed", "\(closed)\n" + toolbarDump(app))
        keep(app, "score-1180-inspector-closed")
        assertCentredInWindow(app, closed, "1180 closed")

        app.buttons["log"].tap()
        XCTAssertTrue(inspector.waitForExistence(timeout: 5), "the player's open docks it")
        let open = settled(app)
        note("measure-1180-open", "\(open)\n" + toolbarDump(app))
        keep(app, "score-1180-inspector-open")
        assertCentredOverThePane(app, open, "1180 open")
        XCTAssertLessThan(open.scoreMid, closed.scoreMid - 150, "1180: the score moves left with the inspector: \(open) vs \(closed)")
        app.terminate()
    }

    /// 1300 pt (the inspector open by itself, the narrowest such: a 999 pt pane) and the smallest
    /// window (960 pt, the inspector opened by the player): 1300 over the pane's centre; at 960
    /// closed centred in the window (the title no longer pushes it right), open the narrowest
    /// score as near the pane's centre as the toolbar's items allow, sideRoom from the edge.
    func testANarrowWideWindowAndTheSmallest() {
        var app = launch("1300x820")
        let inspector = any(app, "inspector")
        XCTAssertTrue(inspector.waitForExistence(timeout: 5), "1300 pt shows the inspector by itself")
        let open = settled(app)
        note("measure-1300-open", "\(open)\n" + toolbarDump(app))
        keep(app, "score-1300-inspector-open")
        assertCentredOverThePane(app, open, "1300 open")
        app.buttons["log"].tap()
        XCTAssertTrue(inspector.waitForNonExistence(timeout: 5))
        let closed = settled(app)
        note("measure-1300-closed", "\(closed)")
        keep(app, "score-1300-inspector-closed")
        assertCentredInWindow(app, closed, "1300 closed")
        app.terminate()

        app = launch("960x640")
        let small = settled(app)
        note("measure-960-closed", "\(small)\n" + toolbarDump(app))
        keep(app, "score-960-inspector-closed")
        assertCentredInWindow(app, small, "960 closed")
        app.buttons["log"].tap()
        XCTAssertTrue(any(app, "inspector").waitForExistence(timeout: 5))
        let smallOpen = settled(app)
        note("measure-960-open", "\(smallOpen)\n" + toolbarDump(app))
        keep(app, "score-960-inspector-open")
        assertAsNearAsTheRoomAllows(app, smallOpen, "960 open")
        XCTAssertLessThan(smallOpen.scoreMid, small.scoreMid - 50, "960: the score moves left with the inspector: \(smallOpen) vs \(small)")
        app.terminate()
    }

    /// My mic in the toolbar (voice on: the trailing side's widest): 960 and 1180, closed and
    /// open; the mic after the score's room with the others, clear of the score.
    func testWithMyMicInTheToolbar() {
        for size in ["960x640", "1180x820"] {
            let app = launch(size, ["-uiVoice", "YES"])
            let w = size.prefix(size.hasPrefix("9") ? 3 : 4)
            XCTAssertTrue(any(app, "voice.bar").waitForExistence(timeout: 5), "\(w): my mic in the toolbar")
            let closed = settled(app)
            note("measure-mic-\(w)-closed", "\(closed)\n" + toolbarDump(app))
            keep(app, "score-mic-\(w)-inspector-closed")
            XCTAssertNotNil(closed.trailing["voice.bar"], "\(w): the mic measured")
            assertCentredInWindow(app, closed, "mic \(w) closed")
            app.buttons["log"].tap()
            XCTAssertTrue(any(app, "inspector").waitForExistence(timeout: 5))
            let open = settled(app)
            note("measure-mic-\(w)-open", "\(open)\n" + toolbarDump(app))
            keep(app, "score-mic-\(w)-inspector-open")
            if size.hasPrefix("9") {
                assertAsNearAsTheRoomAllows(app, open, "mic \(w) open")
            } else {
                assertCentredOverThePane(app, open, "mic \(w) open")
            }
            // the mic works where it sits: its pull-down (a click on the chevron, as a person
            // opens it) opens the voice panel (a menu button reports no hit point itself)
            Fixture.holdForVoicePanel(app, any(app, "voice.bar"))
            XCTAssertTrue(Fixture.hasVoicePanel(app, within: 5), "\(w): the mic's menu opens the voice panel")
            XCTAssertTrue(Fixture.closeVoicePanel(app), "\(w): Esc closes it")
            app.terminate()
        }
    }

    /// A lobby keeps its name in the toolbar (the name is the point there), and the window's
    /// title is that name; at its table the toolbar drops it and the window keeps it.
    func testALobbyShowsItsTitleInTheToolbar() {
        let name = "Zach's Game"
        let app = Fixture.launch("game-lobby-family", extra: ["-uiMembers", "1"],
                                 env: ["UI_FIXTURE_LOBBY_NAME": name])
        XCTAssertTrue(Fixture.readyElement(app, "game-lobby-family").waitForExistence(timeout: 20))
        sleep(1)
        let window = Fixture.mainWindow(app)
        XCTAssertEqual(window.title, name, "the lobby's name is the window's title")
        let shown = window.staticTexts.matching(NSPredicate(format: "label == %@ OR value == %@", name, name))
            .allElementsBoundByIndex.filter { Fixture.inWindowToolbar(app, $0) }
        note("lobby-title", "window title \"\(window.title)\" toolbar texts \(shown.map { "\($0.label)|\(String(describing: $0.value)) \($0.frame)" })\n"
             + toolbarDump(app))
        keep(app, "lobby-title-1180")
        XCTAssertFalse(shown.isEmpty, "the lobby's toolbar shows its name")
        app.terminate()
    }

    /// A long lobby name (the window's title; the default is "<host>'s Game"): at the table it is
    /// the window's title only (the Window menu, Mission Control), never in the toolbar, so it
    /// moves nothing: the score centred in the window closed and over the pane open, clear of
    /// Exit and the trailing items, which stay in the bar (none in its overflow menu) and
    /// clickable. 1400 (open by itself, then closed) and 1180 (closed, then opened by hand).
    func testALongLobbyName() {
        let name = "The Thursday Night Card Club Game"
        for size in ["1400x900", "1180x820"] {
            let app = launch(size, ["-uiLobbyName", name])
            let w = size.prefix(4)
            for step in ["launch", "toggled"] {
                if step == "toggled" {
                    let wasOpen = any(app, "inspector").exists
                    app.buttons["log"].tap()
                    XCTAssertTrue(wasOpen ? any(app, "inspector").waitForNonExistence(timeout: 5)
                                          : any(app, "inspector").waitForExistence(timeout: 5), "\(w): the toggle")
                }
                let m = settled(app)
                let state = m.inspectorOpen ? "open" : "closed"
                note("measure-long-name-\(w)-\(state)", "\(m)\n" + toolbarDump(app))
                keep(app, "score-long-name-\(w)-inspector-\(state)")
                if m.inspectorOpen {
                    assertCentredOverThePane(app, m, "long name \(w) \(state)", name: name)
                } else {
                    assertCentredInWindow(app, m, "long name \(w) \(state)", name: name)
                }
                XCTAssertTrue(any(app, "assist.ask").isHittable, "\(w) \(state): Ask clickable")
            }
            app.terminate()
        }
    }
}
#endif
