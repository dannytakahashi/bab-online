#if os(macOS)
import XCTest
import AppKit

/// The Mac's empty main room (owner 2026-12-04, on the big empty window: "I think we could
/// probably increase the size of the suits and message here a lot?"): a ContentUnavailableView
/// centred in the list's area under the toolbar (`LobbyListView.macEmptyState`), not iOS's small
/// suits and caption 60 pt from the top. Its title and line are one VoiceOver element
/// (`mainRoom.emptyTitle`, "No Games, Create a game or tournament to get started."); its
/// "New Game…" opens the toolbar's New Game choices and waits for the session as the toolbar's
/// does. At the default window (1180 x 820) and the smallest (960 x 640), with the chat open
/// and closed. Screenshots kept.
final class MacEmptyRoomUITests: XCTestCase {
    override func setUpWithError() throws {
        try MacUIGuard.require()
        continueAfterFailure = false
    }

    private func launch(size: String, extra: [String] = []) -> XCUIApplication {
        let app = XCUIApplication()
        // -uiWindowSize here, not Fixture.launch's 1180 x 820 after it
        app.launchArguments = ["-uiFixture", "main-room-empty"] + extra
            + ["-ApplePersistenceIgnoreState", "YES", "-uiWindowSize", size]
        app.launch()
        XCTAssertTrue(app.descendants(matching: .any)["screen.mainRoom"].waitForExistence(timeout: 15), "the main room")
        return app
    }

    private func element(_ app: XCUIApplication, _ id: String) -> XCUIElement {
        app.descendants(matching: .any).matching(identifier: id).firstMatch
    }

    private func shoot(_ app: XCUIApplication, _ name: String) {
        let shot = XCTAttachment(screenshot: Fixture.mainWindow(app).screenshot())
        shot.name = name
        shot.lifetime = .keepAlways
        add(shot)
    }

    /// The empty view's content (the suits and the title, `mainRoom.emptyTitle`, down to New
    /// Game) sits in the middle of the list's area: under the window's toolbar, and across from
    /// the window's leading edge to the chat inspector (its field's leading edge, a margin
    /// inside it) or, with the chat closed, the window's trailing edge. (The empty view's own
    /// accessibility frame is its content's, not the area's, so the area is the window's.)
    @discardableResult
    private func assertCentred(_ app: XCUIApplication, _ tag: String, chatOpen: Bool = true) -> (title: XCUIElement, newGame: XCUIElement) {
        let title = element(app, "mainRoom.emptyTitle")
        let newGame = element(app, "mainRoom.emptyNewGame")
        // the empty view by its title: with the chat tray closed SwiftUI folds the empty view's
        // group (`mainRoom.empty`) into the screen's (`screen.mainRoom`), which has the same
        // children (MacTray: no AppKit split between them any more)
        XCTAssertTrue(title.waitForExistence(timeout: 5), "\(tag): the empty view")
        XCTAssertTrue(title.exists, "\(tag): its title")
        XCTAssertTrue(newGame.exists, "\(tag): its New Game")
        XCTAssertEqual(title.label, "No Games, Create a game or tournament to get started.",
                       "\(tag): the title and the line read as one")
        XCTAssertFalse(app.staticTexts.matching(Fixture.predicate("label == %@", "No games available")).firstMatch.exists,
                       "\(tag): not iOS's caption")

        let window = Fixture.mainWindow(app).frame
        let toolbar = Fixture.mainWindow(app).toolbars.firstMatch
        XCTAssertTrue(toolbar.exists, "\(tag): the window's toolbar")
        let chat = app.textFields["mainRoomChatField"]
        XCTAssertEqual(chat.exists, chatOpen, "\(tag): the chat inspector \(chatOpen ? "open" : "closed")")
        let top = toolbar.frame.maxY, bottom = window.maxY
        let leading = window.minX, trailing = chatOpen ? chat.frame.minX : window.maxX
        let t = title.frame, n = newGame.frame
        let content = t.union(n)
        print("[empty-room] \(tag): window \(window) toolbar \(toolbar.frame) chat \(chatOpen ? chat.frame : .zero) title \(t) newGame \(n)")
        XCTAssertGreaterThan(t.height, 80, "\(tag): the suits and a title, not a caption row (\(t))")
        XCTAssertGreaterThan(t.minY, top, "\(tag): under the toolbar")
        XCTAssertLessThan(content.maxX, trailing, "\(tag): clear of the chat")
        XCTAssertEqual(content.midY, (top + bottom) / 2, accuracy: 12,
                       "\(tag): centred down the list's area, not stuck at the top (\(content), \(top)...\(bottom))")
        // the chat field sits a margin inside the inspector: the list's middle is a little left
        // of the halfway point to the field
        XCTAssertEqual(t.midX, (leading + trailing) / 2, accuracy: chatOpen ? 16 : 4,
                       "\(tag): the title centred across the list (\(t.midX), \(leading)...\(trailing))")
        XCTAssertEqual(n.midX, t.midX, accuracy: 2, "\(tag): New Game under the title")
        return (title, newGame)
    }

    func testTheEmptyRoomIsCentredAtTheDefaultSizeAndNewGameOpensItsChoices() {
        let app = launch(size: "1180x820")
        let (_, newGame) = assertCentred(app, "1180x820")
        shoot(app, "mac-empty-room-1180x820")
        XCTAssertTrue(newGame.isEnabled, "signed in: New Game enabled")
        newGame.click()
        for mode in ["classic", "gyb", "tournament"] {
            XCTAssertTrue(Fixture.newGameChoice(app, mode).waitForExistence(timeout: 3), "New Game's \(mode) choice")
        }
        app.typeKey(.escape, modifierFlags: [])
        XCTAssertTrue(Fixture.newGameChoice(app, "classic").waitForNonExistence(timeout: 3), "Escape closes the menu")
        XCTAssertTrue(element(app, "mainRoom.empty").exists, "nothing sent, still empty")
        app.terminate()
    }

    func testTheEmptyRoomIsCentredInTheSmallestWindow() {
        let app = launch(size: "960x640")
        let window = Fixture.mainWindow(app).frame
        XCTAssertEqual(window.width, 960, accuracy: 2, "the smallest window (MacWindow.minSize)")
        assertCentred(app, "960x640")
        shoot(app, "mac-empty-room-960x640")
        app.terminate()
    }

    /// The room arriving through the screen change (owner 2026-12-05: "the suits ... seem to
    /// zoom into the center from the top left"): `-uiRoomAfter` shows the sign-in, then the room
    /// as a plain assignment under ContentView's 0.3 s screen animation, as a sign-in, a restore
    /// or leaving a game does. Accessibility frames are the final layout from the first read, so
    /// the test reads the drawn pixels (`watchTheSuits`).
    func testTheSuitsAppearInPlaceThroughTheScreenChange() {
        let app = XCUIApplication()
        app.launchArguments = ["-uiFixture", "main-room-empty", "-uiRoomAfter", "3",
                               "-ApplePersistenceIgnoreState", "YES", "-uiWindowSize", "1180x820"]
        app.launch()
        XCTAssertTrue(element(app, "screen.signIn").waitForExistence(timeout: 15), "the sign-in first")
        XCTAssertFalse(element(app, "mainRoom.emptyTitle").exists, "the room came before the test could watch it")
        watchTheSuits(app, "the screen change")
    }

    /// The owner's own path: a saved session's launch, where the room is not drawn under the
    /// splash but comes in at its hand-off (ContentView: `withAnimation` on `showSplash`), so the
    /// whole screen is inserted inside that animation. `-uiSplash YES` runs the real splash.
    func testTheSuitsAppearInPlaceAtTheSplashHandOff() {
        let app = XCUIApplication()
        app.launchArguments = ["-uiFixture", "main-room-empty", "-uiSplash", "YES",
                               "-ApplePersistenceIgnoreState", "YES", "-uiWindowSize", "1180x820"]
        app.launch()
        XCTAssertTrue(Fixture.mainWindow(app).waitForExistence(timeout: 15), "the window")
        watchTheSuits(app, "the splash hand-off")
    }

    /// Leaving to the main room (`-uiRoomLater`): from a table, the game lobby and the score
    /// screen, and from a table with the room first listing the game just left (`-uiRoomStale`,
    /// the swap from the list to the empty view when mainRoomJoined's lists come).
    func testTheSuitsAppearInPlaceAfterLeavingATable() { leave(from: "bidding-mid") }
    func testTheSuitsAppearInPlaceAfterLeavingTheGameLobby() { leave(from: "game-lobby") }
    func testTheSuitsAppearInPlaceAfterTheScoreScreen() { leave(from: "game-end") }
    func testTheSuitsAppearInPlaceWhenTheLeftGameGoesFromTheList() { leave(from: "bidding-mid", stale: true) }

    private func leave(from fixture: String, stale: Bool = false) {
        let app = XCUIApplication()
        app.launchArguments = ["-uiFixture", fixture, "-uiRoomLater", "4", "-uiRoomStale", stale ? "YES" : "NO",
                               "-ApplePersistenceIgnoreState", "YES", "-uiWindowSize", "1180x820"]
        app.launch()
        XCTAssertTrue(Fixture.mainWindow(app).waitForExistence(timeout: 15), "the window")
        XCTAssertFalse(element(app, "mainRoom.emptyTitle").exists, "the room came before the test could watch it")
        watchTheSuits(app, "leaving \(fixture)\(stale ? " (stale list)" : "")")
    }

    /// Window screenshots as fast as they come until 1.5 s after the room's title is in the tree,
    /// then in each the box of the diamond's periwinkle (card.blueOnDark 0x8ea2ff) in the list's
    /// area. A suit growing from the top-left corner is drawn up and left of where it ends, so
    /// every box must lie inside the last one (3 pt slack); a box inside it is the suit partly
    /// faded or covered (the splash's plaque fading over it). Not the suit: the screen before's
    /// own ink, unchanged from the first shot until it goes (the sign-in's, the splash's joker),
    /// and a box twice the diamond's size or more (that ink and the suit in one crossfade shot).
    private func watchTheSuits(_ app: XCUIApplication, _ path: String) {
        let title = element(app, "mainRoom.emptyTitle")
        let window = Fixture.mainWindow(app)
        var shots: [(t: TimeInterval, shot: XCUIScreenshot)] = []
        let t0 = Date()
        var seenAt: Date?
        while Date().timeIntervalSince(t0) < 15 {
            shots.append((Date().timeIntervalSince(t0), window.screenshot()))
            if seenAt == nil, title.exists { seenAt = Date() }
            if let s = seenAt, Date().timeIntervalSince(s) > 1.5 { break }
        }
        XCTAssertNotNil(seenAt, "the room never came")
        let frame = window.frame
        let chat = app.textFields["mainRoomChatField"]
        // the list's area in the window's points: under the toolbar, left of the chat
        let toolbarBottom = window.toolbars.firstMatch.frame.maxY - frame.minY
        let listRight = (chat.exists ? chat.frame.minX : frame.maxX) - frame.minX
        var boxes: [(t: TimeInterval, box: CGRect?)] = []
        for (t, shot) in shots {
            boxes.append((t, Self.diamondInk(shot, windowWidth: frame.width, top: toolbarBottom, right: listRight)))
        }
        let text = boxes.map { b in
            String(format: "%.2fs ", b.t) + (b.box.map { "\(Int($0.minX)),\(Int($0.minY)) \(Int($0.width))x\(Int($0.height))" } ?? "-")
        }.joined(separator: "; ")
        let a = XCTAttachment(string: text)
        a.name = "diamond-boxes"
        a.lifetime = .keepAlways
        add(a)
        print("[empty-room] the diamond through \(path) (window points): \(text)")
        guard let last = boxes.last?.box else { return XCTFail("the diamond is not drawn at the end: \(text)") }
        XCTAssertGreaterThan(last.width, 20, "the diamond is the empty room's large suit (\(last))")
        var suitShots = 0
        // the screen before's ink: the first shot's box, for as long as it stays the same
        let before = boxes.first?.box
        let leading = before.map { b in boxes.prefix { $0.box.map { Self.same($0, b) } ?? false }.count } ?? 0
        let slack = last.insetBy(dx: -3, dy: -3)
        for (t, box) in boxes.dropFirst(leading) {
            guard let box, box.width < last.width * 2, box.height < last.height * 2 else { continue }
            suitShots += 1
            let off = !slack.contains(box)
            if off, let shot = shots.first(where: { $0.t == t })?.shot {
                let keep = XCTAttachment(screenshot: shot)
                keep.name = String(format: "suits-moving-%.2fs", t)
                keep.lifetime = .keepAlways
                add(keep)
            }
            XCTAssertFalse(off, String(format: "\(path): at %.2f s the diamond was drawn at ", t) + "\(box), it ends at \(last)")
        }
        print("[empty-room] \(path): \(suitShots) shots show the suit (\(leading) of the screen before skipped)")
        assertCentred(app, "after \(path)")
        app.terminate()
    }

    private static func same(_ a: CGRect, _ b: CGRect) -> Bool {
        abs(a.minX - b.minX) <= 1 && abs(a.minY - b.minY) <= 1 && abs(a.width - b.width) <= 1 && abs(a.height - b.height) <= 1
    }

    /// The box (window points, top-left origin) of the diamond's periwinkle in a window
    /// screenshot, within the list's area (below `top`, left of `right`). Faded copies count (the
    /// screen's crossfade): blue well above red and green at any opacity.
    static func diamondInk(_ shot: XCUIScreenshot, windowWidth: CGFloat, top: CGFloat, right: CGFloat) -> CGRect? {
        guard let cg = shot.image.cgImage(forProposedRect: nil, context: nil, hints: nil) else { return nil }
        let w = cg.width, h = cg.height
        let scale = CGFloat(w) / windowWidth
        var buf = [UInt8](repeating: 0, count: w * h * 4)
        let drawn: Bool = buf.withUnsafeMutableBytes { raw in
            guard let ctx = CGContext(data: raw.baseAddress, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4,
                                      space: CGColorSpaceCreateDeviceRGB(),
                                      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return false }
            ctx.draw(cg, in: CGRect(x: 0, y: 0, width: w, height: h))
            return true
        }
        guard drawn else { return nil }
        let y0 = max(0, Int(top * scale)), x1 = min(w, Int(right * scale))
        var minX = Int.max, minY = Int.max, maxX = -1, maxY = -1
        buf.withUnsafeBufferPointer { p in
            for y in y0..<h {
                let row = y * w * 4
                for x in 0..<x1 {
                    let i = row + x * 4
                    let r = Int(p[i]), g = Int(p[i + 1]), b = Int(p[i + 2])
                    // 0x8ea2ff: b/r 1.8, b/g 1.57; dimmed by the fade the ratios hold
                    if b > 50 && b * 10 > r * 15 && b * 10 > g * 13 {
                        minX = min(minX, x); maxX = max(maxX, x); minY = min(minY, y); maxY = max(maxY, y)
                    }
                }
            }
        }
        guard maxX >= 0 else { return nil }
        return CGRect(x: CGFloat(minX) / scale, y: CGFloat(minY) / scale,
                      width: CGFloat(maxX - minX + 1) / scale, height: CGFloat(maxY - minY + 1) / scale)
    }

    /// Opening the chat tray moves the middle of the list's area left by half the tray: the
    /// suits glide there with the tray (`Transaction.macTraySlide`), never jump. Window
    /// screenshots through the slide; the diamond's box (`diamondInk`) must be seen part way,
    /// clear of both its start and its end, and never move back.
    func testTheSuitsGlideWithTheChatTray() {
        // closed by its toggle, not by `-macMainRoomInspectorClosed`: a launch argument outranks
        // the toggle's own write, so the chat could never open again
        let app = launch(size: "1180x820")
        let toggle = app.buttons["mainRoom.inspector"]
        XCTAssertTrue(toggle.waitForExistence(timeout: 5), "the chat toggle")
        toggle.click()
        XCTAssertTrue(app.textFields["mainRoomChatField"].waitForNonExistence(timeout: 3), "the chat hidden")
        Thread.sleep(forTimeInterval: 0.8)
        assertCentred(app, "chat closed", chatOpen: false)
        let window = Fixture.mainWindow(app)
        let frame = window.frame
        let toolbarBottom = window.toolbars.firstMatch.frame.maxY - frame.minY
        // left of where the open tray starts, so its chat never counts
        let right = frame.width - 302  // MacTrayRules.chatWidth 300 (the app's, not visible here)
        func diamond() -> CGRect? {
            Self.diamondInk(window.screenshot(), windowWidth: frame.width, top: toolbarBottom, right: right)
        }
        guard let start = diamond() else { return XCTFail("no diamond before the tray opens") }
        toggle.click()
        var xs: [CGFloat] = []
        let t0 = Date()
        while Date().timeIntervalSince(t0) < 1.0 { if let b = diamond() { xs.append(b.midX) } }
        XCTAssertTrue(app.textFields["mainRoomChatField"].waitForExistence(timeout: 3), "the chat shown")
        Thread.sleep(forTimeInterval: 0.3)
        guard let end = diamond() else { return XCTFail("no diamond after the tray opened") }
        let trace = ([start.midX] + xs + [end.midX]).map { String(Int($0)) }.joined(separator: " ")
        print("[empty-room] the diamond's midX through the slide: \(trace)")
        XCTAssertLessThan(end.midX, start.midX - 100, "the middle moved left by half the tray (\(trace))")
        XCTAssertTrue(xs.contains { $0 < start.midX - 8 && $0 > end.midX + 8 },
                      "the suits jumped to the new middle instead of gliding (\(trace))")
        var last = start.midX
        for x in xs {
            XCTAssertLessThanOrEqual(x, last + 2, "the suits moved back (\(trace))")
            last = min(last, x)
        }
        assertCentred(app, "chat opened")
        app.terminate()
    }

    /// The chat closed (`macMainRoomInspectorClosed`, the View > Hide Chat state): centred
    /// across the whole window.
    func testTheEmptyRoomIsCentredAcrossTheWindowWithTheChatClosed() {
        let app = launch(size: "1180x820", extra: ["-macMainRoomInspectorClosed", "YES"])
        assertCentred(app, "chat closed", chatOpen: false)
        shoot(app, "mac-empty-room-chat-closed")
        app.terminate()
    }

    /// Signing in (`-uiSessionPending`): the empty view as ever, its New Game disabled, as the
    /// toolbar's (the session gate, SocketService.canSendMainRoomActions).
    func testNewGameWaitsForTheSession() {
        let app = launch(size: "1180x820", extra: ["-uiSessionPending", "YES"])
        let (_, newGame) = assertCentred(app, "session pending")
        XCTAssertFalse(newGame.isEnabled, "New Game waits for the session")
        XCTAssertFalse(Fixture.newGameButton(app).isEnabled, "as the toolbar's")
        shoot(app, "mac-empty-room-session-pending")
        app.terminate()
    }
}
#endif
