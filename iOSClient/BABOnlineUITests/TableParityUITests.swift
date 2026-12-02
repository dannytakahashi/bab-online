import XCTest

/// iOS 1.2.2 table parity with the web, in fixture mode: the idle-seat offer's
/// wording, a tied game, a refused action's reason, the bid-total chips, an
/// unknown chat command's hint, the dealer marker and the opponent card backs
/// (iOS 1.2.2 (12): red on odd hands, blue on even ones, as the web's).
final class TableParityUITests: XCTestCase {
    override func setUpWithError() throws {
        try MacUIGuard.require(.tableInput)
    }

    override func setUp() {
        continueAfterFailure = false
    }

    private func element(_ app: XCUIApplication, _ id: String) -> XCUIElement {
        app.descendants(matching: .any)[id]
    }

    private func attach(_ app: XCUIApplication, _ name: String) {
        let shot = XCTAttachment(screenshot: app.screenshot())
        shot.name = name
        shot.lifetime = .keepAlways
        add(shot)
    }

    // MARK: (a) idle-seat offer

    func testAnIdleSeatOfferSaysIdleNotDisconnected() {
        // seat 2 (kim) is connected; the server offers it as idle (resignationAvailable idle: true)
        let app = Fixture.launch("trick-mid-lead3", extra: ["-uiIdleOffer", "2"])
        XCTAssertTrue(app.buttons["leave"].waitForExistence(timeout: 20))
        let message = element(app, "resignOffer.message")
        XCTAssertTrue(message.waitForExistence(timeout: 5))
        XCTAssertEqual(message.label, "kim seems idle. Replace with a bot?")
        let wrong = NSPredicate(format: "label CONTAINS[c] 'disconnected' OR label CONTAINS[c] 'timed out' OR label CONTAINS[c] 'reconnection'")
        XCTAssertEqual(app.staticTexts.matching(wrong).count, 0, "an idle player is not disconnected")
        let replace = element(app, "resignOffer.replace"), wait = element(app, "resignOffer.wait")
        XCTAssertTrue(replace.isHittable)
        XCTAssertTrue(wait.isHittable)
        let window = app.windows.firstMatch.frame
        for e in [message, replace, wait] {
            XCTAssertGreaterThanOrEqual(e.frame.minX, window.minX)
            XCTAssertLessThanOrEqual(e.frame.maxX, window.maxX, "\(e.identifier) inside the window: \(e.frame)")
        }
        XCTAssertEqual(Fixture.probe(app, "table.layoutCheck"), "ok")
        // the banner stays until someone answers: no seat's card backs sit under it
        for pos in 2...4 {
            let fan = element(app, "fan.\(pos)")
            guard fan.exists else { continue }
            for e in [message, replace, wait] {
                XCTAssertFalse(fan.frame.intersects(e.frame), "fan.\(pos) \(fan.frame) under the banner's \(e.identifier) \(e.frame)")
            }
        }
        attach(app, "idle-offer")
        // Wait: the offer goes (until the server asks again)
        wait.tap()
        XCTAssertTrue(message.waitForNonExistence(timeout: 5))
        app.terminate()
    }

    // MARK: (c) tie game

    func testATiedGameSaysTieGame() {
        let app = Fixture.launch("game-end", extra: ["-uiTie", "YES"])
        XCTAssertTrue(Fixture.readyElement(app, "game-end").waitForExistence(timeout: 20))
        let title = element(app, "gameEnd.title")
        XCTAssertTrue(title.waitForExistence(timeout: 5))
        XCTAssertEqual(title.label, "Tie game")
        XCTAssertFalse(app.staticTexts["Victory!"].exists)
        XCTAssertFalse(app.staticTexts["Defeat"].exists)
        XCTAssertEqual(app.staticTexts.matching(NSPredicate(format: "label == '312'")).count, 2, "both teams' equal scores")
        attach(app, "tie-game")
        app.terminate()
    }

    /// The web's overlay says GAME OVER to a spectator whatever the score (ScoreModal.js); so does iOS.
    func testATiedGameIsStillGameOverToASpectator() {
        let app = Fixture.launch("game-end-spectator", extra: ["-uiTie", "YES"])
        XCTAssertTrue(Fixture.readyElement(app, "game-end-spectator").waitForExistence(timeout: 20))
        let title = element(app, "gameEnd.title")
        XCTAssertTrue(title.waitForExistence(timeout: 5))
        XCTAssertEqual(title.label, "Game Over")
        app.terminate()
    }

    func testADecidedGameStillSaysWhoWon() {
        let app = Fixture.launch("game-end")
        XCTAssertTrue(Fixture.readyElement(app, "game-end").waitForExistence(timeout: 20))
        let title = element(app, "gameEnd.title")
        XCTAssertTrue(title.waitForExistence(timeout: 5))
        XCTAssertTrue(["Victory!", "Defeat"].contains(title.label), title.label)
        app.terminate()
    }

    // MARK: (d) a refused action

    func testARefusedPlaySaysWhyWithoutBlockingTheTable() {
        let app = Fixture.launch("trick-mid-lead3", extra: ["-uiReject", "not_your_turn"])
        XCTAssertTrue(app.buttons["leave"].waitForExistence(timeout: 20))
        let toast = element(app, "serverErrorToast")
        XCTAssertTrue(toast.waitForExistence(timeout: 8))
        XCTAssertTrue(toast.label.contains("Not your turn"), toast.label)
        let window = app.windows.firstMatch.frame
        XCTAssertLessThan(toast.frame.height, 60, "a short line: \(toast.frame)")
        XCTAssertLessThanOrEqual(toast.frame.maxX, window.maxX)
        // non-blocking: the table and its controls stay usable under it
        XCTAssertTrue(app.buttons["leave"].isHittable)
        XCTAssertEqual(Fixture.probe(app, "table.layoutCheck"), "ok")
        XCTAssertTrue(Fixture.settledState(app).contains("hand=12"), "the hand is whole")
        attach(app, "rejected-play")
        app.terminate()
    }

    /// A tap on a dimmed card says why it cannot be played (the web's illegalReason), in the
    /// same toast; the card stays in the hand and the table stays usable.
    func testATapOnADimmedCardSaysWhy() {
        // my turn, clubs led, I hold clubs: the 5 of Spades (the hand's first card) must follow suit
        let app = Fixture.launch("trick-mid-lead3", extra: ["-uiToasts", "YES"])
        XCTAssertTrue(app.buttons["leave"].waitForExistence(timeout: 20))
        _ = Fixture.settledState(app)
        let card = element(app, "5 of Spades")
        XCTAssertTrue(card.waitForExistence(timeout: 5))
        XCTAssertFalse(element(app, "serverErrorToast").exists)
        card.coordinate(withNormalizedOffset: CGVector(dx: 0.08, dy: 0.5)).tap()
        let toast = element(app, "serverErrorToast")
        XCTAssertTrue(toast.waitForExistence(timeout: 8))
        XCTAssertTrue(toast.label.contains("Must follow suit."), toast.label)
        XCTAssertTrue(app.buttons["leave"].isHittable)
        XCTAssertTrue(Fixture.settledState(app).contains("hand=12"), "nothing was played")
        XCTAssertTrue(Fixture.settledState(app).contains("lifted=-"), "a dimmed card does not lift")
        attach(app, "dimmed-card-reason")
        app.terminate()
    }

    // MARK: (e) bid chips

    func testTheBidPanelShowsTheBidTotalChips() {
        // ned (seat 4) to bid; max bid B (the whole 12-card hand) and pat 1: an overbid by 1
        let app = Fixture.launch("bidding-mid")
        XCTAssertTrue(app.buttons["leave"].waitForExistence(timeout: 20))
        let panel = element(app, "bidOverlay")
        XCTAssertTrue(panel.waitForExistence(timeout: 5))
        let chips = element(app, "bidChips")
        XCTAssertTrue(chips.waitForExistence(timeout: 5))
        XCTAssertEqual(chips.value as? String, "12+1/12")
        XCTAssertEqual(chips.label, "Bids: ned and max 12, ora and pat 1, of 12 tricks. Over by 1")
        XCTAssertTrue(panel.frame.insetBy(dx: -1, dy: -1).contains(chips.frame), "\(chips.frame) inside \(panel.frame)")
        XCTAssertGreaterThan(chips.frame.width, 120)
        // 13 chips of a set width (16 pt and a 2 pt gap, times the zoom), not a bar across the panel
        let zoomed = Fixture.tableZoom(app) ?? 1
        XCTAssertLessThanOrEqual(chips.frame.width, (13 * 16 + 12 * 2) * zoomed + 1, "\(chips.frame)")
        // the panel still fits the layout's 340 x 140 bid band (times the table's zoom)
        let zoom = Fixture.tableZoom(app) ?? 1
        XCTAssertLessThanOrEqual(panel.frame.height, 140 * zoom + 0.5, "\(panel.frame)")
        XCTAssertLessThanOrEqual(panel.frame.width, 340 * zoom + 0.5)
        // the chips sit above the bid buttons
        let zero = app.buttons["0"]
        XCTAssertTrue(zero.exists)
        XCTAssertLessThanOrEqual(chips.frame.maxY, zero.frame.minY + 4)
        attach(app, "bid-chips")
        app.terminate()
    }

    // MARK: (f) unknown chat command

    func testAnUnknownCommandGetsAHintAndIsNotSent() {
        let app = Fixture.launch("trick-mid-lead3")
        XCTAssertTrue(app.buttons["leave"].waitForExistence(timeout: 20))
        let field = app.textFields["Chat..."]
        if !field.exists { app.buttons["log"].tap() }
        XCTAssertTrue(field.waitForExistence(timeout: 5))
        field.tap()
        field.typeText("/shrug")
        app.buttons["Send"].tap()
        let hint = element(app, "chat.commandHint")
        XCTAssertTrue(hint.waitForExistence(timeout: 5))
        XCTAssertTrue(hint.label.contains("Unknown command: /shrug"), hint.label)
        XCTAssertEqual(Fixture.probe(app, "fixture.sent"), "-", "nothing was sent")
        XCTAssertEqual(field.value as? String, "/shrug", "the line stays, to fix")
        // the commands are listed with it
        for command in ["/lazy", "/active", "/leave"] {
            XCTAssertTrue(app.staticTexts[command].exists, command)
        }
        attach(app, "unknown-command")
        // typing clears the hint; a unique prefix is sent as its command
        field.typeText(XCUIKeyboardKey.delete.rawValue + XCUIKeyboardKey.delete.rawValue + XCUIKeyboardKey.delete.rawValue
                       + XCUIKeyboardKey.delete.rawValue + XCUIKeyboardKey.delete.rawValue + "a")
        XCTAssertTrue(hint.waitForNonExistence(timeout: 5))
        XCTAssertEqual(field.value as? String, "/a")
        app.buttons["Send"].tap()
        let sent = NSPredicate { _, _ in Fixture.probe(app, "fixture.sent").contains("/active") }
        wait(for: [expectation(for: sent, evaluatedWith: nil)], timeout: 5)
        app.terminate()
    }

    // MARK: (b) dealer marker, (g) card backs

    func testTheDealerMarkerIsOnTheDealersSeat() {
        // hal (seat 3, my partner) dealt
        var app = Fixture.launch("trick-mid-lead3", extra: ["-uiDealer", "3"])
        XCTAssertTrue(app.buttons["leave"].waitForExistence(timeout: 20))
        _ = Fixture.settledState(app)
        var dealer = element(app, "dealer")
        XCTAssertTrue(dealer.waitForExistence(timeout: 5))
        XCTAssertEqual(dealer.label, "Dealer: hal")
        XCTAssertTrue(Fixture.probe(app, "table.extras").hasSuffix("dealer=3"), Fixture.probe(app, "table.extras"))
        XCTAssertEqual(Fixture.probe(app, "table.layoutCheck"), "ok")
        let window = app.windows.firstMatch.frame
        XCTAssertTrue(window.contains(dealer.frame), "\(dealer.frame)")
        attach(app, "dealer-partner")
        app.terminate()

        // the fixture's own deal: I (ivy, seat 1) dealt: the marker is by my hand
        app = Fixture.launch("trick-mid-lead3")
        XCTAssertTrue(app.buttons["leave"].waitForExistence(timeout: 20))
        _ = Fixture.settledState(app)
        dealer = element(app, "dealer")
        XCTAssertTrue(dealer.waitForExistence(timeout: 5))
        XCTAssertEqual(dealer.label, "You are the dealer")
        XCTAssertTrue(Fixture.probe(app, "table.extras").hasSuffix("dealer=me"), Fixture.probe(app, "table.extras"))
        XCTAssertTrue(app.windows.firstMatch.frame.contains(dealer.frame), "\(dealer.frame)")
        attach(app, "dealer-me")
        app.terminate()
    }

    /// "fans=2:12,3:11,4:11 dealer=me" -> [2: 12, 3: 11, 4: 11]; nil where the table shows no fans ("fans=-").
    private func fans(_ app: XCUIApplication) -> [Int: Int]? {
        let extras = Fixture.probe(app, "table.extras")
        guard let field = extras.split(separator: " ").first(where: { $0.hasPrefix("fans=") })?.dropFirst(5), field != "-" else { return nil }
        var out: [Int: Int] = [:]
        for pair in field.split(separator: ",") {
            let kv = pair.split(separator: ":").compactMap { Int($0) }
            if kv.count == 2 { out[kv[0]] = kv[1] }
        }
        return out
    }

    func testOpponentsShowTheirCardBacksWhereTheTableHasRoom() throws {
        let app = Fixture.launch("trick-mid-lead3")
        XCTAssertTrue(app.buttons["leave"].waitForExistence(timeout: 20))
        _ = Fixture.settledState(app)
        XCTAssertEqual(Fixture.probe(app, "table.layoutCheck"), "ok")
        attach(app, "card-backs-seated")
        guard let shown = fans(app) else {
            // every phone from the SE (375 pt) up has room (a side seat's fan beside its avatar where the corner
            // buttons leave none above it); a narrower window: the lightweight seats of before, no fan elements
            XCTAssertLessThan(app.windows.firstMatch.frame.width, 375, "this screen has room for the fans")
            XCTAssertFalse(element(app, "fan.2").exists)
            app.terminate()
            return
        }
        // the snapshot's cardsInHand: kim 12, hal 11, jon 11
        XCTAssertEqual(shown, [2: 12, 3: 11, 4: 11])
        let window = app.windows.firstMatch.frame
        for (pos, name, cards) in [(2, "kim", 12), (3, "hal", 11), (4, "jon", 11)] {
            let fan = element(app, "fan.\(pos)")
            XCTAssertTrue(fan.waitForExistence(timeout: 5), "fan.\(pos)")
            XCTAssertEqual(fan.label, "\(name): \(cards) cards")
            XCTAssertTrue(window.contains(fan.frame), "\(fan.frame)")
        }
        // no fan covers another, my hand's cards or the bid/score chrome
        let frames = [2, 3, 4].map { element(app, "fan.\($0)").frame }
        for i in frames.indices { for j in frames.indices where j > i { XCTAssertFalse(frames[i].intersects(frames[j])) } }
        assertClearOfTheCornerButtons(app, frames)
        app.terminate()
    }

    /// No fan under Exit or the log button (where they are on the felt; the closed Duo puts them in its bar).
    private func assertClearOfTheCornerButtons(_ app: XCUIApplication, _ fans: [CGRect], file: StaticString = #filePath, line: UInt = #line) {
        for id in ["leave", "log"] {
            let button = app.buttons[id]
            guard button.exists, !button.frame.isEmpty else { continue }
            for f in fans { XCTAssertFalse(f.intersects(button.frame), "fan \(f) under \(id) \(button.frame)", file: file, line: line) }
        }
    }

    /// "fans=... back=blue dealer=me" -> "blue" (the colour the fans' sprites are drawn in).
    private func backColour(_ app: XCUIApplication) -> String? {
        let extras = Fixture.probe(app, "table.extras")
        return extras.split(separator: " ").first(where: { $0.hasPrefix("back=") }).map { String($0.dropFirst(5)) }
    }

    /// iOS 1.2.2 (12): the card backs alternate red / blue by hand as the web's (hand 1 red, hand 2
    /// blue, ...): the fixture's hand 1, then the same table as hand 2 and hand 3 (`-uiHandNo`),
    /// seated and spectating.
    func testTheCardBacksAreTheHandsColour() throws {
        for (fixture, handNo, want) in [("trick-mid-lead3", nil, "red"), ("trick-mid-lead3", 2, "blue"), ("trick-mid-lead3", 3, "red"),
                                         ("spectator-mid-hand", 4, "blue")] as [(String, Int?, String)] {
            let app = Fixture.launch(fixture, extra: handNo.map { ["-uiHandNo", String($0)] } ?? [])
            XCTAssertTrue(app.buttons["leave"].waitForExistence(timeout: 20))
            _ = Fixture.settledState(app)
            guard fans(app) != nil else {
                XCTAssertLessThan(app.windows.firstMatch.frame.width, 375, "this screen has room for the fans")
                XCTAssertEqual(backColour(app), "-")
                app.terminate()
                return
            }
            XCTAssertEqual(backColour(app), want, "\(fixture) hand \(handNo ?? 1): \(Fixture.probe(app, "table.extras"))")
            XCTAssertEqual(Fixture.probe(app, "table.layoutCheck"), "ok")
            attach(app, "card-backs-hand-\(handNo ?? 1)-\(fixture)")
            app.terminate()
        }
    }

    func testASpectatorSeesEverySeatsCardBacks() throws {
        let app = Fixture.launch("spectator-mid-hand")
        XCTAssertTrue(app.buttons["leave"].waitForExistence(timeout: 20))
        _ = Fixture.settledState(app)
        XCTAssertEqual(Fixture.probe(app, "table.layoutCheck"), "ok")
        attach(app, "card-backs-spectator")
        guard let shown = fans(app) else {
            XCTAssertLessThan(app.windows.firstMatch.frame.width, 375, "this screen has room for the fans")
            app.terminate()
            return
        }
        XCTAssertEqual(shown, [1: 12, 2: 12, 3: 11, 4: 11])
        XCTAssertEqual(element(app, "fan.1").label, "ivy: 12 cards")
        // every seat's fan on screen, none over another or under the corner buttons (a 390 pt
        // phone: the pill raises the side seats, so theirs sit beside the avatar)
        let window = app.windows.firstMatch.frame
        let frames = [1, 2, 3, 4].map { element(app, "fan.\($0)").frame }
        for f in frames { XCTAssertTrue(window.contains(f), "\(f)") }
        for i in frames.indices { for j in frames.indices where j > i { XCTAssertFalse(frames[i].intersects(frames[j])) } }
        assertClearOfTheCornerButtons(app, frames)
        XCTAssertEqual(element(app, "dealer").label, "Dealer: ivy")
        app.terminate()
    }

    // MARK: (h) the deal's fly-in (iOS 1.2.2 (12))

    /// "deals=1 cards=52 mode=fly peak=52 ... flying=52 fading=0 deck=1" -> ["deals": "1", "cards": "52", ...]
    private func dealProbe(_ app: XCUIApplication) -> [String: String] {
        var out: [String: String] = [:]
        for part in Fixture.probe(app, "table.deal").split(separator: " ") {
            let kv = part.split(separator: "=")
            if kv.count == 2 { out[String(kv[0])] = String(kv[1]) }
        }
        return out
    }

    /// Polls "table.deal" until `done` holds (nil at the deadline); `seen` gets every reading.
    private func waitForDeal(_ app: XCUIApplication, timeout: TimeInterval, seen: ([String: String]) -> Void = { _ in },
                             _ done: ([String: String]) -> Bool) -> [String: String]? {
        let deadline = Date().addingTimeInterval(timeout)
        while Date() < deadline {
            let d = dealProbe(app)
            seen(d)
            if done(d) { return d }
            Thread.sleep(forTimeInterval: 0.05)
        }
        return nil
    }

    private static let idle = ["flying": "0", "fading": "0", "deck": "0", "deckBack": "-", "hinge": "-"]

    private static func isIdle(_ d: [String: String]) -> Bool { idle.allSatisfy { d[$0.key] == $0.value } }

    func testARejoinShowsTheTableWithoutADeal() {
        let app = Fixture.launch("trick-mid-lead3")
        XCTAssertTrue(app.buttons["leave"].waitForExistence(timeout: 20))
        _ = Fixture.settledState(app)
        XCTAssertEqual(dealProbe(app), ["deals": "0", "cards": "0", "mode": "-", "peak": "0", "decks": "-", "hinges": "-",
                                        "flying": "0", "fading": "0", "deck": "0",
                                        "deckBack": "-", "hinge": "-", "fold": "-"])
        app.terminate()
    }

    /// The fixture with a live deal of `size` cards (`-uiDeal`, `-uiDealSize`) and `extra` launch arguments.
    private func launchDeal(size: Int = 13, extra: [String] = []) -> XCUIApplication {
        let app = Fixture.launch("trick-mid-lead3", extra: ["-uiDeal", "YES", "-uiDealSize", String(size)] + extra)
        XCTAssertTrue(app.buttons["leave"].waitForExistence(timeout: 20))
        return app
    }

    /// A live deal of `size` cards (`launchDeal`): every card of the new hand (and every seat's
    /// backs) flies from the deck and lands; the deck is `back` (the hand's colour, as the fans it
    /// deals). `fold` is what the layout does with the fold (probe `fold`: kept, ignored, "-"
    /// none); where it keeps it, every reading while the deck is up is clear of it (`hinge` ok),
    /// else there is nothing to read ("-"). The probe's `peak` / `decks` / `hinges` hold the whole
    /// deal (the most cards in flight at once, the deck's colours and hinge readings while it was
    /// up), so the landed reading checks every card flew whenever the test happened to read it;
    /// its `flying` / `deck` are only the last refresh's (the HSI reveal 1 s in refreshes them
    /// after the first cards land and the deck went: "flying=40 deck=0" on a slow first reading).
    private func checkLiveDeal(_ app: XCUIApplication, size: Int = 13, back: String, fold: String = "-", shot: String) {
        let shown = fans(app)
        let hinge = fold == "kept" ? "ok" : "-"
        // the deal 8 s after launch: every card of the new hand (and every seat's backs) flies
        var mid: [String: String]?
        var sawBefore = false
        var backs = Set<String>(), hinges = Set<String>()
        let end = waitForDeal(app, timeout: 20, seen: { d in
            if d["deals"] == "0" { sawBefore = true }
            if d["deck"] == "1" {
                backs.insert(d["deckBack"] ?? "?")
                hinges.insert(d["hinge"] ?? "?")
            }
            if mid == nil, d["deals"] == "1", (Int(d["flying"] ?? "") ?? 0) > 0 {
                mid = d
                self.attach(app, "\(shot)-mid")
            }
        }) { $0["deals"] == "1" && Self.isIdle($0) }
        let cards = String(size + (shown == nil ? 0 : 3 * size))
        // every card was in the air at once and the deck, the hand's colour, was up and (on a
        // fold the layout keeps) clear of the hinge at every refresh; then landed
        XCTAssertEqual(end, ["deals": "1", "cards": cards, "mode": "fly", "peak": cards, "decks": back, "hinges": hinge,
                             "flying": "0", "fading": "0", "deck": "0", "deckBack": "-", "hinge": "-", "fold": fold],
                       "\(shot) landed: every card flew from the deck, nothing in flight [\(Fixture.probe(app, "ui.pose"))]")
        // seen in flight: the probe is read every few tenths of a second during the deal's 1.3 s,
        // so a test that was reading before the deal sees it in the air (a launch slower than the
        // fixture's 8 s cannot, and the landed reading above still checks the deal)
        XCTAssertTrue(sawBefore || mid != nil, "\(shot): the probe was never read before the deal ended")
        if sawBefore {
            XCTAssertNotNil(mid, "\(shot): never seen in flight")
            XCTAssertEqual(mid?["peak"], cards, "\(shot) mid-deal: \(String(describing: mid))")
            XCTAssertTrue(backs.isSubset(of: [back]), "\(shot): the deck is the hand's colour: \(backs)")
            XCTAssertTrue(hinges.isSubset(of: [hinge]), "\(shot): the deck against the hinge (want \(hinge)): \(hinges)")
        }
        XCTAssertTrue(Fixture.settledState(app).contains("hand=\(size) trick=0"), Fixture.probe(app, "table.state"))
        XCTAssertEqual(Fixture.probe(app, "table.layoutCheck"), "ok", shot)
        if shown != nil {
            XCTAssertEqual(fans(app), [2: size, 3: size, 4: size], shot)
            XCTAssertEqual(backColour(app), back, "\(shot): the fans it dealt are the deck's colour")
        }
        attach(app, "\(shot)-landed")
        app.terminate()
    }

    func testALiveDealFliesFromTheDeckAndLands() {
        checkLiveDeal(launchDeal(), back: "red", shot: "deal")
    }

    /// Hand 2 (10 cards) is blue: the deck and the backs it deals (CardBackColour).
    func testABlueHandsDealComesFromABlueDeck() {
        checkLiveDeal(launchDeal(size: 10), size: 10, back: "blue", shot: "deal-blue")
    }

    /// The first of `positions` (`-uiFoldAt`) where the synthetic fold (`-uiFold`, FoldReader)
    /// is one the layout keeps, with the table inside the safe area (probes `fold=kept`,
    /// `table.layoutCheck` ok, read once the table settled, on a launch without the deal), or nil
    /// (every reading in `tried`).
    private func keptFoldPosition(_ fold: String, at positions: [String], tried: inout [String]) -> String? {
        for at in positions {
            let app = Fixture.launch("trick-mid-lead3", extra: ["-uiFold", fold, "-uiFoldAt", at])
            XCTAssertTrue(app.buttons["leave"].waitForExistence(timeout: 20))
            _ = Fixture.settledState(app)
            let state = dealProbe(app)["fold"] ?? "?", check = Fixture.probe(app, "table.layoutCheck")
            let pose = Fixture.probe(app, "ui.pose")
            app.terminate()
            if state == "kept", check == "ok" { return at }
            tried.append("\(fold)@\(at): fold=\(state) layoutCheck=\(check) [\(pose)]")
        }
        return nil
    }

    /// The Duo's poses (`-uiFold`, FoldReader's synthetic hinge): on a fold the layout keeps to,
    /// the deck keeps off it at every refresh while it is up (TableLayout.dealOrigin is the
    /// cluster's centre, on the cluster's page / above a tabletop hinge) and the deal lands inside
    /// the safe area. The centred fold is the open Duo's; other windows ignore it (a phone's:
    /// TableLayout.foldIgnored, so the deck reads no hinge) or dock the log at it (a landscape
    /// Duo, an iPad: the scene has no fold), so each fold moves off centre until the layout keeps
    /// it with the table in the safe area (run: the iPhone 18 Pro keeps a book hinge at 0.05 and
    /// a tabletop one at 0.1, the closed Duo a book one at 0.35; TableLayout's solves put the
    /// 17e's book hinge at 0.05, an iPad's in portrait at 0.2, the open Duo's at the centre). A
    /// window with no room for a tabletop split at either position (the closed Duo, the 17e) has
    /// no hinge there to keep off and checks the book fold alone.
    func testOnAFoldTheDealKeepsOffTheHinge() {
        var tried: [String] = []
        var checked: [String] = []
        for (fold, positions) in [("book", ["0", "0.05", "0.2", "0.35"]), ("tabletop", ["0", "0.1"])] {
            guard let at = keptFoldPosition(fold, at: positions, tried: &tried) else { continue }
            checkLiveDeal(launchDeal(extra: ["-uiFold", fold, "-uiFoldAt", at]), back: "red", fold: "kept", shot: "deal-\(fold)@\(at)")
            checked.append(fold)
        }
        print("[TableParityUITests] fold deal checked on \(checked); not kept: \(tried)")
        XCTAssertTrue(checked.contains("book"), "the layout kept no book fold to check the deck against: \(tried)")
    }

    func testUnderReduceMotionTheDealFadesInPlace() {
        let app = Fixture.launch("trick-mid-lead3", extra: ["-uiDeal", "YES", "-uiReduceMotion", "YES"])
        XCTAssertTrue(app.buttons["leave"].waitForExistence(timeout: 20))
        var flew = false, deck = false
        let end = waitForDeal(app, timeout: 15, seen: { d in
            if (d["flying"] ?? "0") != "0" { flew = true }
            if (d["deck"] ?? "0") != "0" { deck = true }
        }) { $0["deals"] == "1" && Self.isIdle($0) }
        XCTAssertEqual(end?["mode"], "fade")
        XCTAssertEqual(end?["peak"], "0", "nothing flew")
        XCTAssertEqual(end?["decks"], "-", "no deck")
        XCTAssertNotEqual(end?["cards"] ?? "0", "0")
        XCTAssertFalse(flew, "nothing crosses the table")
        XCTAssertFalse(deck, "no deck")
        XCTAssertTrue(Fixture.settledState(app).contains("hand=13 trick=0"), Fixture.probe(app, "table.state"))
        XCTAssertEqual(Fixture.probe(app, "table.layoutCheck"), "ok")
        app.terminate()
    }
}
