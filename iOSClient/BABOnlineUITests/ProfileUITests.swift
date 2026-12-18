import XCTest
import ImageIO
import UniformTypeIdentifiers

/// Profiles in fixture mode (iOS 1.2.2; the replies come from UIFixture+Profile, `-uiProfile`
/// picks them): my own profile on the Settings sheet's Profile page (picture, the twelve stats, the scope),
/// Choose Avatar and Upload Photo with their confirmations and errors, and another player's
/// profile sheet (stats, Report, Block / Unblock) opened from a chat line's long-press menu,
/// the online list and a seat's avatar at the table; my own name opens my profile there too,
/// with no Report or Block. Runs on any device.
///
/// With `TEST_RUNNER_BAB_SHOTS=<folder>` every `shot` is also written there as a PNG, and with
/// `TEST_RUNNER_BAB_AVATARS=<repo>/client/assets` the stock avatars show their art.
final class ProfileUITests: XCTestCase {
    override func setUpWithError() throws {
        // the Mac has no Dynamic Type: the text-size tests cannot apply there
        try MacUIGuard.require(self, [(.tableInput, ["testSeatAvatarOpensProfile"]),
                                      (.textSize, ["testChooseAvatarWithTheHeroScrolledAway",
                                                   "testOwnProfileAtTheLargestTextSize",
                                                   "testPlayerProfileAtTheLargestTextSize"])])
    }

    override func setUp() {
        continueAfterFailure = false
    }

    private var env: [String: String] {
        ProcessInfo.processInfo.environment["BAB_AVATARS"].map { ["UI_FIXTURE_AVATARS": $0] } ?? [:]
    }

    private func shot(_ name: String) {
        let screenshot = XCUIScreen.main.screenshot()
        let a = XCTAttachment(screenshot: screenshot)
        a.name = name
        a.lifetime = .keepAlways
        add(a)
        if let dir = ProcessInfo.processInfo.environment["BAB_SHOTS"] {
            let idiom = Fixture.isPad ? "ipad" : "iphone"
            try? screenshot.pngRepresentation.write(to: URL(fileURLWithPath: dir).appendingPathComponent("\(idiom)-\(name).png"))
        }
    }

    enum MacForm { case inspector, sheet }

    /// How another player's profile shows on the Mac (2026-12-04): the Players window's
    /// inspector from the online list's rows (`.inspector`: no sheet titled `name`, no popover, the
    /// profile on the list's trailing side, a Form row for a stat, no close button), the sheet
    /// from a chat line (`.sheet`: no profile popover). iOS: nothing (always the sheet, which the
    /// tests check by its title).
    private func assertProfileFormOnMac(_ app: XCUIApplication, _ name: String, _ form: MacForm,
                                        file: StaticString = #filePath, line: UInt = #line) {
        guard Fixture.isMac else { return }
        let p = app.popovers.containing(.any, identifier: "profile.name").firstMatch
        XCTAssertFalse(p.exists, "\(name)'s profile is no popover", file: file, line: line)
        switch form {
        case .inspector:
            let panel = app.windows["players"].descendants(matching: .any)["playerProfile"].firstMatch
            XCTAssertTrue(panel.waitForExistence(timeout: 5), "\(name)'s profile is the Players window's inspector", file: file, line: line)
            XCTAssertTrue(Fixture.hasProfile(app, name, within: 5), "the inspector shows \(name)", file: file, line: line)
            XCTAssertFalse(Fixture.hasSheet(app, name), "not a sheet titled \(name)", file: file, line: line)
            let list = app.windows["players"].descendants(matching: .any)["players.list"].firstMatch
            XCTAssertGreaterThanOrEqual(panel.frame.minX, list.frame.maxX - 1, "on the list's trailing side", file: file, line: line)
            XCTAssertFalse(panel.descendants(matching: .any)["profile.close"].exists, "no close button in an inspector", file: file, line: line)
        case .sheet:
            XCTAssertTrue(Fixture.hasSheet(app, name, within: 5), "\(name)'s profile is a sheet", file: file, line: line)
            // the native Form, not the iOS page: a statistic is a row across the sheet, no tiles
            let games = element(app, "profile.stat.gamesPlayed")
            XCTAssertTrue(games.waitForExistence(timeout: 6), "\(name)'s statistics rows", file: file, line: line)
            let sheet = app.sheets.firstMatch.frame
            XCTAssertGreaterThan(games.frame.width, sheet.width * 0.6, "a Form row, not a tile: \(games.frame) in \(sheet)",
                                 file: file, line: line)
            XCTAssertFalse(element(app, "profile.stats").exists, "no iOS tile grid", file: file, line: line)
        }
    }

    private func element(_ app: XCUIApplication, _ id: String) -> XCUIElement {
        app.descendants(matching: .any)[id].firstMatch
    }

    /// Choose Avatar's title: iOS's navigation title; the Mac's native sheet (AvatarPickerMacSheet)
    /// is named by its command.
    static var avatarPickerTitle: String {
        #if os(macOS)
        return "Choose Avatar"
        #else
        return "Select Profile Picture"
        #endif
    }

    /// Choose Avatar's sheet is up, polling up to `within` seconds. iOS: the navigation sheet so
    /// titled. The Mac: the native sheet's own title element (a container, so the generic sheet
    /// title read, `Fixture.sheetTitles`, does not reach it).
    static func hasAvatarPicker(_ app: XCUIApplication, within: TimeInterval = 5) -> Bool {
        #if os(macOS)
        let title = app.descendants(matching: .any)["avatarPicker.title"].firstMatch
        return title.waitForExistence(timeout: within) && title.shownText == avatarPickerTitle
        #else
        return Fixture.hasSheet(app, avatarPickerTitle, within: within)
        #endif
    }

    /// Picks stock picture `n`: on iOS a tap sends it and closes the picker; on the Mac a click
    /// selects it and Choose (the default button) sends it and closes the sheet.
    private func pickAvatar(_ app: XCUIApplication, _ n: Int) {
        let cell = element(app, "avatarPicker.\(n)")
        XCTAssertTrue(cell.waitForExistence(timeout: 5), "avatar \(n)")
        cell.tap()
        #if os(macOS)
        XCTAssertTrue(cell.isSelected, "a click selects")
        let choose = element(app, "avatarPicker.choose")
        XCTAssertTrue(choose.isEnabled, "Choose is on for another picture")
        choose.tap()
        #endif
    }

    private func stat(_ app: XCUIApplication, _ id: String) -> String {
        let e = element(app, "profile.stat.\(id)")
        return e.exists ? (e.value as? String ?? "<nil>") : "<none>"
    }

    private func waitForStat(_ app: XCUIApplication, _ id: String, _ value: String, timeout: TimeInterval = 6) -> Bool {
        let deadline = Date().addingTimeInterval(timeout)
        while Date() < deadline {
            if stat(app, id) == value { return true }
            Thread.sleep(forTimeInterval: 0.25)
        }
        return false
    }

    private func openOwnProfile(_ extra: [String] = []) -> XCUIApplication {
        let app = Fixture.launch("main-room", extra: extra, env: env)
        XCTAssertTrue(Fixture.readyElement(app, "main-room").waitForExistence(timeout: 20))
        // the Settings sheet's Profile page; on the Mac Settings > Profile
        XCTAssertTrue(Fixture.openOwnProfile(app), "my profile: the Settings sheet's Profile page")
        return app
    }

    /// Brings `e` on screen in the sheet's list.
    private func reveal(_ app: XCUIApplication, _ e: XCUIElement) {
        for _ in 0..<6 where !(e.exists && e.isHittable) { Fixture.scroll(app, velocity: .slow, toward: e) }
    }

    /// The profile reply's first stat (at the largest text size its row starts below the closed
    /// Duo's screen, and a List row off screen is not in the tree).
    private func waitForGames(_ app: XCUIApplication) -> Bool {
        reveal(app, element(app, "profile.stat.gamesPlayed"))
        return waitForStat(app, "gamesPlayed", "51")
    }

    private func waitForSent(_ app: XCUIApplication, containing text: String, timeout: TimeInterval = 5) -> String {
        let deadline = Date().addingTimeInterval(timeout)
        var sent = Fixture.probe(app, "fixture.sent")
        while !sent.contains(text) && Date() < deadline {
            Thread.sleep(forTimeInterval: 0.25)
            sent = Fixture.probe(app, "fixture.sent")
        }
        return sent
    }

    // MARK: - My own profile

    /// My Profile page opens on my picture and name, then the web's twelve stats for human
    /// games; Bots has none yet (the note), All sums both; the choice is the Stats sheet's.
    func testOwnProfileShowsPictureStatsAndScope() {
        let app = openOwnProfile()
        let hero = element(app, "profile.hero")
        XCTAssertTrue(hero.waitForExistence(timeout: 5))
        XCTAssertTrue(hero.shownText.contains("Signed in as"), hero.shownText)
        XCTAssertTrue(hero.shownText.contains("ivy"), hero.shownText)
        XCTAssertTrue(element(app, "profile.uploadPhoto").exists)
        XCTAssertTrue(element(app, "profile.chooseAvatar").exists)

        XCTAssertTrue(waitForStat(app, "gamesPlayed", "51"), "my human games: \(stat(app, "gamesPlayed"))")
        let expected = ["gamesPlayed": "51", "wins": "30", "losses": "21", "winRate": "58.8%", "pointsPerGame": "231.0",
                        "bidsPerGame": "12.5", "tricksPerGame": "12.7", "tricksPerBid": "1.02", "setRate": "11.5%",
                        "drag": "60.0", "faultsPerGame": "0.20", "hsi": "8.1"]
        shot("account-profile")
        let scope = app.segmentedPickers["profile.scope"]
        reveal(app, scope)
        XCTAssertEqual(scope.segments.count, 3)
        XCTAssertTrue(scope.segments["Human games"].isPickedSegment, "Humans by default")
        reveal(app, element(app, "profile.stat.hsi"))
        for (id, value) in expected {
            XCTAssertEqual(stat(app, id), value, id)
        }
        shot("account-profile-stats")

        scope.segments["Bot games"].tap()
        XCTAssertTrue(element(app, "profile.botsEmpty").waitForExistence(timeout: 5), "no bot games: the note")
        XCTAssertTrue(waitForStat(app, "gamesPlayed", "0"))
        XCTAssertEqual(stat(app, "winRate"), "0%")
        shot("account-profile-bots-empty")
        scope.segments["All games"].tap()
        XCTAssertTrue(waitForStat(app, "gamesPlayed", "51"))
        XCTAssertFalse(element(app, "profile.botsEmpty").exists)

        // one choice with the Stats sheet
        // (the close button stays in reach with the list scrolled down; on the closed Duo a bar's
        // text Done would not, iOS 27 minimizes the navigation bar there)
        // (the Mac's Settings window can cover the main room's trophy: closed first)
        XCTAssertTrue(Fixture.closeAccount(app), "Settings closed")
        StatsUITests.trophy(app).tap()
        let all = StatsUITests.segments(StatsUITests.scopeControl(app))["All games"]
        XCTAssertTrue(all.waitForExistence(timeout: 5))
        XCTAssertTrue(all.isPickedSegment)
        app.terminate()
    }

    /// Choose Avatar: the 82 stock pictures; a tap sends it, closes the picker and confirms.
    func testChooseAvatar() {
        let app = openOwnProfile()
        XCTAssertTrue(waitForStat(app, "gamesPlayed", "51"))
        element(app, "profile.chooseAvatar").tap()
        XCTAssertTrue(Self.hasAvatarPicker(app))
        // the current picture (31) is marked and scrolled to
        let current = element(app, "avatarPicker.31")
        XCTAssertTrue(current.waitForExistence(timeout: 5))
        XCTAssertTrue(current.isSelected, "my picture is marked")
        XCTAssertEqual(current.shownText, "Avatar 31")
        shot("avatar-picker")
        pickAvatar(app, 33)
        let notice = element(app, "profile.pictureNotice")
        XCTAssertTrue(notice.waitForExistence(timeout: 5), "the confirmation on the Settings sheet's Profile page")
        XCTAssertEqual(notice.shownText, "Profile picture updated!")
        XCTAssertTrue(waitForSent(app, containing: "updateProfilePic:33").contains("updateProfilePic:33"))
        shot("avatar-updated")
        element(app, "profile.chooseAvatar").tap()
        XCTAssertTrue(element(app, "avatarPicker.33").waitForExistence(timeout: 5))
        XCTAssertTrue(element(app, "avatarPicker.33").isSelected, "the new picture is the marked one")
        XCTAssertFalse(element(app, "avatarPicker.31").isSelected)
        element(app, "avatarPicker.close").tap()
        app.terminate()
    }

    /// The picture rows work with the hero row scrolled out of the list (the picker sheet and
    /// the upload hang on the List, not on a row that is torn down off screen): at the largest
    /// text size the hero leaves the screen while Choose Avatar is still on it.
    func testChooseAvatarWithTheHeroScrolledAway() {
        let app = openOwnProfile(["-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityXXXL"])
        XCTAssertTrue(waitForGames(app))
        let hero = element(app, "profile.hero"), choose = element(app, "profile.chooseAvatar")
        let bar = Fixture.sheet(app, "Profile")
        let window = app.windows.firstMatch
        // back to the top, the hero on screen, before the short drags below
        for _ in 0..<8 where !(hero.exists && hero.isHittable && hero.frame.minY > bar.frame.maxY) {
            window.swipeDown(velocity: .slow)
        }
        func heroGone() -> Bool { !hero.exists || hero.frame.maxY <= bar.frame.maxY + 1 }
        // short drags that end at rest, so the list stops where the hero has just left
        for _ in 0..<30 where !heroGone() {
            window.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.6))
                .press(forDuration: 0.05, thenDragTo: window.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.56)),
                       withVelocity: .slow, thenHoldForDuration: 0.2)
        }
        XCTAssertTrue(heroGone(), "the hero row is off screen")
        XCTAssertTrue(choose.exists && choose.isHittable, "Choose Avatar is still on screen")
        XCTAssertGreaterThan(choose.frame.midY, bar.frame.maxY, "and below the bar")
        shot("account-hero-scrolled-away")
        choose.tap()
        XCTAssertTrue(Self.hasAvatarPicker(app), "the picker opens without the hero row")
        pickAvatar(app, 33)
        XCTAssertTrue(waitForSent(app, containing: "updateProfilePic:33").contains("updateProfilePic:33"))
        let notice = element(app, "profile.pictureNotice")
        XCTAssertTrue(notice.waitForExistence(timeout: 5))
        XCTAssertEqual(notice.shownText, "Profile picture updated!")
        app.terminate()
    }

    /// Upload Photo through the real system picker (the simulator's stock photo library): the
    /// first photo goes through the load, the crop and the send. Skipped where the picker's
    /// grid cannot be reached by the test.
    func testUploadPhotoWithTheSystemPicker() throws {
        #if os(macOS)
        throw XCTSkip("macOS: Choose Photo is a file panel, testChoosePhotoOpensTheFilePanelAndUploads")
        #endif
        let app = openOwnProfile()
        XCTAssertTrue(waitForStat(app, "gamesPlayed", "51"))
        element(app, "profile.uploadPhoto").tap()
        // a grid cell (the banner's app icon is an image too, and small)
        var cell: XCUIElement?
        let deadline = Date().addingTimeInterval(15)
        while cell == nil && Date() < deadline {
            // by index with an existence check: the picker's grid is still loading, and an index
            // read from `allElementsBoundByIndex` can be gone when it resolves (the iPad failed so)
            let images = app.images
            for i in 0..<images.count {
                let e = images.element(boundBy: i)
                if e.exists, e.frame.width > 100, e.isHittable { cell = e; break }
            }
            if cell == nil { Thread.sleep(forTimeInterval: 0.5) }
        }
        guard let photo = cell else {
            throw XCTSkip("the system photo picker's grid is not reachable here")
        }
        shot("system-picker")
        photo.tap()
        let notice = element(app, "profile.pictureNotice")
        if !notice.waitForExistence(timeout: 15) { shot("system-picker-after-tap") }
        XCTAssertTrue(notice.exists, "the picked photo was loaded, cropped and sent")
        XCTAssertEqual(notice.shownText, "Profile picture uploaded!")
        let sent = waitForSent(app, containing: "uploadProfilePic:png:")
        let length = sent.components(separatedBy: "uploadProfilePic:png:").last.flatMap { Int($0.split(separator: "|").first ?? "") } ?? -1
        XCTAssertGreaterThan(length, 1000, sent)
        XCTAssertLessThanOrEqual(length, 682_666)
        shot("photo-uploaded-system-picker")
        app.terminate()
    }

    /// The Mac's Choose Avatar sheet by keyboard (AvatarPickerMacSheet): it opens with my
    /// picture selected and Choose off; an arrow key moves the selection, Return chooses it;
    /// Escape cancels and sends nothing.
    func testChooseAvatarByKeyboardOnTheMac() throws {
        #if !os(macOS)
        throw XCTSkip("the Mac's native picker sheet")
        #else
        let app = openOwnProfile()
        XCTAssertTrue(waitForStat(app, "gamesPlayed", "51"))
        element(app, "profile.chooseAvatar").tap()
        XCTAssertTrue(Self.hasAvatarPicker(app))
        let current = element(app, "avatarPicker.31"), next = element(app, "avatarPicker.32")
        XCTAssertTrue(current.waitForExistence(timeout: 5))
        XCTAssertTrue(current.isSelected, "my picture is selected")
        XCTAssertFalse(element(app, "avatarPicker.choose").isEnabled, "Choose is off for my own picture")
        // no iOS chrome: no close xmark, no navigation bar
        XCTAssertEqual(app.sheets.firstMatch.navigationBars.count, 0)
        // Escape: Cancel, nothing sent
        app.typeKey(.escape, modifierFlags: [])
        XCTAssertTrue(element(app, "avatarPicker").waitForNonExistence(timeout: 5), "Escape closes the sheet")
        XCTAssertFalse(Fixture.probe(app, "fixture.sent").contains("updateProfilePic"), "Cancel sends nothing")

        element(app, "profile.chooseAvatar").tap()
        XCTAssertTrue(current.waitForExistence(timeout: 5))
        app.typeKey(.rightArrow, modifierFlags: [])
        XCTAssertTrue(next.isSelected, "the right arrow selects the next picture")
        XCTAssertFalse(current.isSelected)
        XCTAssertTrue(element(app, "avatarPicker.choose").isEnabled)
        shot("mac-avatar-picker-keyboard")
        app.typeKey(.return, modifierFlags: [])
        XCTAssertTrue(waitForSent(app, containing: "updateProfilePic:32").contains("updateProfilePic:32"))
        let notice = element(app, "profile.pictureNotice")
        XCTAssertTrue(notice.waitForExistence(timeout: 5))
        XCTAssertEqual(notice.shownText, "Profile picture updated!")
        XCTAssertTrue(element(app, "avatarPicker").waitForNonExistence(timeout: 5), "Return chose and closed")
        app.terminate()
        #endif
    }

    /// Choose Photo… on the Mac opens the real file panel (it did nothing before 2026-12-06: the
    /// pane read the panel's request from above the Form that set it), and a PNG picked there
    /// (Go to Folder, then Open) is cropped, sent and confirmed.
    func testChoosePhotoOpensTheFilePanelAndUploads() throws {
        #if !os(macOS)
        throw XCTSkip("the Mac's file panel")
        #else
        let file = URL(fileURLWithPath: "/private/tmp/bab-ui-photo-\(UUID().uuidString.prefix(8)).png")
        try Self.samplePNG().write(to: file)
        defer { try? FileManager.default.removeItem(at: file) }
        let app = openOwnProfile()
        XCTAssertTrue(waitForStat(app, "gamesPlayed", "51"))
        let button = element(app, "profile.uploadPhoto")
        XCTAssertEqual(button.shownText, "Choose Photo\u{2026}")
        XCTAssertTrue(button.isEnabled, "the request reaches the button")
        button.tap()
        XCTAssertTrue(Self.pickInOpenPanel(app, file) { shot("mac-choose-photo-panel") }, "Choose Photo opened a file panel")
        let notice = element(app, "profile.pictureNotice")
        XCTAssertTrue(notice.waitForExistence(timeout: 15), "the picked file was read, cropped and sent")
        XCTAssertEqual(notice.shownText, "Profile picture uploaded!")
        let sent = waitForSent(app, containing: "uploadProfilePic:png:")
        let length = sent.components(separatedBy: "uploadProfilePic:png:").last.flatMap { Int($0.split(separator: "|").first ?? "") } ?? -1
        XCTAssertGreaterThan(length, 1000, sent)
        XCTAssertLessThanOrEqual(length, 682_666)
        shot("mac-choose-photo-uploaded")
        app.terminate()
        #endif
    }

    #if os(macOS)
    /// The file panel Choose Photo opened: waits for it (its Open button; in the sandbox it is the
    /// system's Open panel service over the window), calls `shown`, then picks `file` with Go to
    /// Folder (Cmd-Shift-G, the path, Return) and Open (Return). False if no panel showed.
    static func pickInOpenPanel(_ app: XCUIApplication, _ file: URL, shown: () -> Void = {}) -> Bool {
        let open = app.buttons["Open"].firstMatch
        let showed = open.waitForExistence(timeout: 10) || app.sheets.count > 0 || app.dialogs.count > 0
        shown()
        guard showed else { return false }
        app.typeKey("g", modifierFlags: [.command, .shift])
        sleep(1)
        app.typeText(file.path)
        app.typeKey(.return, modifierFlags: [])
        sleep(1)
        app.typeKey(.return, modifierFlags: [])
        return true
    }

    /// A 600 x 400 PNG with a gradient and a disc (a landscape photo, so the crop has work).
    static func samplePNG() throws -> Data {
        let w = 600, h = 400
        let space = CGColorSpaceCreateDeviceRGB()
        guard let ctx = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0, space: space,
                                  bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { throw XCTSkip("no context") }
        let colors = [CGColor(red: 0.1, green: 0.4, blue: 0.8, alpha: 1), CGColor(red: 0.9, green: 0.6, blue: 0.2, alpha: 1)] as CFArray
        if let g = CGGradient(colorsSpace: space, colors: colors, locations: [0, 1]) {
            ctx.drawLinearGradient(g, start: .zero, end: CGPoint(x: w, y: h), options: [])
        }
        ctx.setFillColor(CGColor(red: 1, green: 1, blue: 1, alpha: 0.9))
        ctx.fillEllipse(in: CGRect(x: 220, y: 120, width: 160, height: 160))
        guard let image = ctx.makeImage() else { throw XCTSkip("no image") }
        let data = NSMutableData()
        guard let dest = CGImageDestinationCreateWithData(data, UTType.png.identifier as CFString, 1, nil) else { throw XCTSkip("no PNG") }
        CGImageDestinationAddImage(dest, image, nil)
        guard CGImageDestinationFinalize(dest) else { throw XCTSkip("no PNG") }
        return data as Data
    }
    #endif

    /// Upload Photo: the picked photo goes out as a PNG data URL within the server's limit and
    /// the confirmation shows (the fixture's sample replaces the system picker).
    func testUploadPhoto() {
        let app = openOwnProfile(["-uiPickPhoto", "YES"])
        XCTAssertTrue(waitForStat(app, "gamesPlayed", "51"))
        element(app, "profile.uploadPhoto").tap()
        let notice = element(app, "profile.pictureNotice")
        XCTAssertTrue(notice.waitForExistence(timeout: 6))
        XCTAssertEqual(notice.shownText, "Profile picture uploaded!")
        let sent = waitForSent(app, containing: "uploadProfilePic:png:")
        let length = sent.components(separatedBy: "uploadProfilePic:png:").last.flatMap { Int($0.split(separator: "|").first ?? "") } ?? -1
        XCTAssertGreaterThan(length, 1000, sent)
        XCTAssertLessThanOrEqual(length, 682_666, "within uploadProfilePic's limit")
        shot("photo-uploaded")
        // a custom picture: no stock avatar is marked
        element(app, "profile.chooseAvatar").tap()
        XCTAssertTrue(element(app, "avatarPicker.1").waitForExistence(timeout: 5))
        XCTAssertFalse(element(app, "avatarPicker.1").isSelected)
        app.terminate()
    }

    /// The server's refusals show in the sheet: the stats' failure with a retry, the picture
    /// change's message in red.
    func testErrorsShow() {
        let app = openOwnProfile(["-uiProfile", "error", "-uiPickPhoto", "YES"])
        let failed = element(app, "profile.statsError")
        XCTAssertTrue(failed.waitForExistence(timeout: 6), "the stats request failed")
        XCTAssertTrue(app.staticTexts["Couldn't load statistics: Database error"].exists)
        XCTAssertTrue(app.buttons["Try Again"].exists)
        shot("account-profile-error")
        element(app, "profile.uploadPhoto").tap()
        let notice = element(app, "profile.pictureNotice")
        XCTAssertTrue(notice.waitForExistence(timeout: 6))
        XCTAssertEqual(notice.shownText, "Could not read that image. Please try a PNG, JPEG, GIF or WebP.")
        element(app, "profile.chooseAvatar").tap()
        pickAvatar(app, 2)
        XCTAssertTrue(waitForLabel(notice, "Database error"), notice.shownText)
        app.terminate()
    }

    private func waitForLabel(_ e: XCUIElement, _ label: String, timeout: TimeInterval = 5) -> Bool {
        let deadline = Date().addingTimeInterval(timeout)
        while Date() < deadline {
            if e.exists && e.shownText == label { return true }
            Thread.sleep(forTimeInterval: 0.25)
        }
        return false
    }

    /// The largest text size: two columns, every stat still there and on screen after a scroll.
    func testOwnProfileAtTheLargestTextSize() {
        let app = openOwnProfile(["-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityXXXL"])
        XCTAssertTrue(waitForGames(app))
        let games = element(app, "profile.stat.gamesPlayed"), wins = element(app, "profile.stat.wins"), losses = element(app, "profile.stat.losses")
        reveal(app, losses)
        XCTAssertEqual(games.frame.midY, wins.frame.midY, accuracy: 2, "two cells side by side")
        XCTAssertLessThan(games.frame.maxX, wins.frame.minX + 1)
        XCTAssertGreaterThan(losses.frame.minY, games.frame.maxY - 1, "the third starts the next row")
        shot("account-profile-ax5")
        reveal(app, element(app, "profile.stat.hsi"))
        XCTAssertEqual(stat(app, "hsi"), "8.1")
        app.terminate()
    }

    // MARK: - Another player's profile

    private func openProfileFromChat(_ app: XCUIApplication, line: String) {
        let text = app.staticTexts[line].firstMatch
        XCTAssertTrue(text.waitForExistence(timeout: 5), "chat line \(line)")
        Fixture.openContextMenu(text)
        let view = Fixture.menuItem(app, "View Profile")
        XCTAssertTrue(view.waitForExistence(timeout: 5), "the long-press menu has View Profile")
        XCTAssertTrue(Fixture.menuItem(app, "Report User").exists)
        XCTAssertTrue(Fixture.menuItem(app, "Block User").exists)
        view.tap()
        XCTAssertTrue(element(app, "profile.name").waitForExistence(timeout: 5), "the profile sheet")
    }

    /// The iPad's profile sheet is a page sheet: all twelve stats and the badges are on screen, unscrolled.
    func testTheIPadProfileShowsEveryStat() throws {
        try MacUIGuard.skipOnMac(.pageSheet)
        try XCTSkipUnless(Fixture.isPad, "an iPad's page sheet")
        Fixture.setOrientation(.portrait)
        let app = Fixture.launch("main-room", env: env)
        XCTAssertTrue(Fixture.readyElement(app, "main-room").waitForExistence(timeout: 20))
        openProfileFromChat(app, line: "rematch?")
        let last = element(app, "profile.stat.hsi")
        XCTAssertTrue(last.waitForExistence(timeout: 6) && last.isHittable, "the last stat is on screen")
        let badges = app.staticTexts["Badges"].firstMatch
        XCTAssertTrue(badges.exists && badges.isHittable, "the badges are on screen")
        shot("player-profile-page")
    }

    /// A chat line's long-press menu opens the player's profile: name, stats by scope, Report
    /// (the reason prompt), Block (a confirmation) and Unblock (none, as on the web).
    func testPlayerProfileFromChatReportAndBlock() {
        let app = Fixture.launch("main-room", env: env)
        XCTAssertTrue(Fixture.readyElement(app, "main-room").waitForExistence(timeout: 20))
        openProfileFromChat(app, line: "rematch?")
        XCTAssertEqual(element(app, "profile.name").shownText, "kim")
        XCTAssertTrue(Fixture.hasProfile(app, "kim"))
        // chat lines keep the sheet on the Mac (PR4b moved the online list, the leaderboard and
        // the seats to popovers)
        assertProfileFormOnMac(app, "kim", .sheet)
        XCTAssertTrue(element(app, "profile.stat.gamesPlayed").waitForExistence(timeout: 6), "kim's stats")
        let humanGames = stat(app, "gamesPlayed")
        XCTAssertNotEqual(humanGames, "0")
        shot("player-profile")
        app.segmentedPickers["profile.scope"].segments["Bot games"].tap()
        XCTAssertTrue(waitForStat(app, "gamesPlayed", "4"), "kim's bot games")
        XCTAssertFalse(element(app, "profile.botsEmpty").exists)
        app.segmentedPickers["profile.scope"].segments["Human games"].tap()
        XCTAssertTrue(waitForStat(app, "gamesPlayed", humanGames))

        // Report: the reason prompt, then the server's thanks
        element(app, "profile.report").tap()
        let report = Fixture.alert(app, "Report kim")
        XCTAssertTrue(report.waitForExistence(timeout: 5))
        Fixture.typeIntoAlertField(report.textFields.firstMatch, "abusive chat")
        shot("player-profile-report")
        report.buttons["Submit Report"].tap()
        XCTAssertTrue(Fixture.alert(app, "Safety").staticTexts["Report submitted. Thank you."].waitForExistence(timeout: 5))
        Fixture.alert(app, "Safety").buttons["OK"].tap()
        XCTAssertTrue(waitForSent(app, containing: "reportUser:kim").contains("reportUser:kim"))

        // Block asks first; Cancel keeps them
        let block = element(app, "profile.block")
        XCTAssertEqual(block.shownText, "Block")
        block.tap()
        let confirm = Fixture.alert(app, "Block kim?")
        XCTAssertTrue(confirm.waitForExistence(timeout: 5))
        shot("player-profile-block-confirm")
        confirm.buttons["Cancel"].tap()
        XCTAssertFalse(Fixture.probe(app, "fixture.sent").contains("blockUser:kim"))
        block.tap()
        XCTAssertTrue(Fixture.alert(app, "Block kim?").waitForExistence(timeout: 5))
        Fixture.alert(app, "Block kim?").buttons["Block"].tap()
        XCTAssertTrue(Fixture.alert(app, "Safety").staticTexts["Block list updated."].waitForExistence(timeout: 5))
        Fixture.alert(app, "Safety").buttons["OK"].tap()
        XCTAssertTrue(waitForLabel(block, "Unblock"), "the block list says kim is blocked: \(block.shownText)")
        shot("player-profile-blocked")
        // Unblock is direct
        block.tap()
        XCTAssertTrue(Fixture.alert(app, "Safety").waitForExistence(timeout: 5))
        Fixture.alert(app, "Safety").buttons["OK"].tap()
        XCTAssertTrue(waitForLabel(block, "Block"), block.shownText)
        XCTAssertTrue(Fixture.probe(app, "fixture.sent").contains("unblockUser:kim"))

        element(app, "profile.close").tap()
        XCTAssertFalse(element(app, "profile.name").waitForExistence(timeout: 2))
        app.terminate()
    }

    /// Another player's sheet at the largest text size: the name, Report and Block (stacked
    /// where they do not fit side by side) and every stat, all reachable by scrolling.
    func testPlayerProfileAtTheLargestTextSize() {
        let app = Fixture.launch("main-room", extra: ["-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityXXXL"], env: env)
        XCTAssertTrue(Fixture.readyElement(app, "main-room").waitForExistence(timeout: 20))
        openProfileFromChat(app, line: "rematch?")
        XCTAssertEqual(element(app, "profile.name").shownText, "kim")
        let report = element(app, "profile.report"), block = element(app, "profile.block")
        XCTAssertTrue(report.waitForExistence(timeout: 6))
        let width = app.windows.firstMatch.frame.width
        for b in [report, block] {
            XCTAssertGreaterThanOrEqual(b.frame.minX, 0)
            XCTAssertLessThanOrEqual(b.frame.maxX, width + 1, "inside the sheet")
            XCTAssertGreaterThanOrEqual(b.frame.height, 44)
        }
        shot("player-profile-ax5")
        XCTAssertTrue(element(app, "profile.stat.gamesPlayed").waitForExistence(timeout: 6))
        let games = element(app, "profile.stat.gamesPlayed"), wins = element(app, "profile.stat.wins")
        reveal(app, wins)
        XCTAssertEqual(games.frame.midY, wins.frame.midY, accuracy: 2, "two cells side by side")
        shot("player-profile-ax5-stats")
        reveal(app, element(app, "profile.stat.hsi"))
        XCTAssertTrue(element(app, "profile.stat.hsi").isHittable)
        reveal(app, block)
        app.terminate()
    }

    /// The lobby and tournament chats have the same menu and sheet.
    func testViewProfileFromLobbyAndTournamentChat() {
        for fixture in ["game-lobby", "tournament-lobby"] {
            let app = Fixture.launch(fixture, env: env)
            XCTAssertTrue(Fixture.readyElement(app, fixture).waitForExistence(timeout: 20), fixture)
            openProfileFromChat(app, line: "sure, joining the queue")
            XCTAssertEqual(element(app, "profile.name").shownText, "hal", fixture)
            XCTAssertTrue(element(app, "profile.report").waitForExistence(timeout: 5), fixture)
            app.terminate()
        }
    }

    /// The online list: a name opens the profile (my own included: the next test).
    func testOnlineListOpensProfile() {
        let app = Fixture.launch("main-room", env: env)
        XCTAssertTrue(Fixture.readyElement(app, "main-room").waitForExistence(timeout: 20))
        let online = app.buttons.matching(Fixture.predicate("label == %@", "7 online")).firstMatch
        XCTAssertTrue(online.waitForExistence(timeout: 5))
        online.tap()
        XCTAssertTrue(Fixture.hasPlayers(app, within: 5))
        let row = element(app, "online.ora")
        XCTAssertTrue(row.waitForExistence(timeout: 3))
        Fixture.openPlayerRow(row)
        XCTAssertTrue(element(app, "profile.name").waitForExistence(timeout: 5))
        XCTAssertEqual(element(app, "profile.name").shownText, "ora")
        // a sheet titled ora; on the Mac that sheet, or a popover (PR4b)
        XCTAssertTrue(Fixture.hasProfile(app, "ora", within: 5), "ora's profile")
        assertProfileFormOnMac(app, "ora", .inspector)
        XCTAssertTrue(Fixture.profileStats(app).waitForExistence(timeout: 5))
        app.terminate()
    }

    /// The online list's profile: Report (the reason prompt, then the server's thanks), Block
    /// (Cancel, then Block) and Unblock, with the profile still up after every alert. Today a
    /// sheet over the Players sheet; on the Mac the Players window's inspector (2026-12-04), whose
    /// alerts are sheets on that window (`Fixture.alert` takes a sheet or a dialog labelled "alert").
    func testOnlineListProfileReportAndBlock() {
        let app = Fixture.launch("main-room", env: env)
        XCTAssertTrue(Fixture.readyElement(app, "main-room").waitForExistence(timeout: 20))
        let online = app.buttons.matching(Fixture.predicate("label == %@", "7 online")).firstMatch
        XCTAssertTrue(online.waitForExistence(timeout: 5))
        online.tap()
        XCTAssertTrue(Fixture.hasPlayers(app, within: 5))
        let row = element(app, "online.kim")
        XCTAssertTrue(row.waitForExistence(timeout: 3))
        Fixture.openPlayerRow(row)
        XCTAssertTrue(element(app, "profile.name").waitForExistence(timeout: 5), "kim's profile")
        XCTAssertEqual(element(app, "profile.name").shownText, "kim")
        XCTAssertTrue(Fixture.hasProfile(app, "kim", within: 5), "kim's profile")
        assertProfileFormOnMac(app, "kim", .inspector)
        func stillUp(_ step: String) {
            XCTAssertTrue(Fixture.hasProfile(app, "kim", within: 2), "the profile stays up after \(step)")
            XCTAssertTrue(element(app, "profile.name").exists, "the profile stays up after \(step)")
            // the Mac: the same inspector, its alert gone (an alert from it is a sheet on the window)
            assertProfileFormOnMac(app, "kim", .inspector)
            XCTAssertTrue(Fixture.alerts(app).firstMatch.waitForNonExistence(timeout: 3), "no alert left after \(step)")
        }

        // Report: the reason prompt, then the server's thanks
        let reportButton = element(app, "profile.report")
        XCTAssertTrue(reportButton.waitForExistence(timeout: 6))
        reportButton.tap()
        let report = Fixture.alert(app, "Report kim")
        XCTAssertTrue(report.waitForExistence(timeout: 5), "the report prompt")
        Fixture.typeIntoAlertField(report.textFields.firstMatch, "abusive chat")
        shot("online-profile-report")
        report.buttons["Submit Report"].tap()
        XCTAssertTrue(Fixture.alert(app, "Safety").staticTexts["Report submitted. Thank you."].waitForExistence(timeout: 5))
        Fixture.alert(app, "Safety").buttons["OK"].tap()
        XCTAssertTrue(waitForSent(app, containing: "reportUser:kim").contains("reportUser:kim"))
        stillUp("Report")

        // Block asks first; Cancel keeps them
        let block = element(app, "profile.block")
        XCTAssertEqual(block.shownText, "Block")
        block.tap()
        let confirm = Fixture.alert(app, "Block kim?")
        XCTAssertTrue(confirm.waitForExistence(timeout: 5), "the block confirmation")
        shot("online-profile-block-confirm")
        confirm.buttons["Cancel"].tap()
        XCTAssertFalse(Fixture.probe(app, "fixture.sent").contains("blockUser:kim"))
        stillUp("Block's Cancel")
        block.tap()
        XCTAssertTrue(Fixture.alert(app, "Block kim?").waitForExistence(timeout: 5))
        Fixture.alert(app, "Block kim?").buttons["Block"].tap()
        XCTAssertTrue(Fixture.alert(app, "Safety").staticTexts["Block list updated."].waitForExistence(timeout: 5))
        Fixture.alert(app, "Safety").buttons["OK"].tap()
        XCTAssertTrue(waitForLabel(block, "Unblock"), "the block list says kim is blocked: \(block.shownText)")
        stillUp("Block")
        shot("online-profile-blocked")

        // Unblock is direct
        block.tap()
        XCTAssertTrue(Fixture.alert(app, "Safety").waitForExistence(timeout: 5))
        Fixture.alert(app, "Safety").buttons["OK"].tap()
        XCTAssertTrue(waitForLabel(block, "Block"), block.shownText)
        XCTAssertTrue(Fixture.probe(app, "fixture.sent").contains("unblockUser:kim"))
        stillUp("Unblock")

        Fixture.closeProfile(app)
        XCTAssertFalse(element(app, "profile.name").waitForExistence(timeout: 2))
        XCTAssertTrue(Fixture.hasPlayers(app), "the Players sheet stays")
        app.terminate()
    }

    /// My own online row opens my profile as others see it (owner 2026-11-28: "players will
    /// expect that"): my name and stats, no Report or Block. The Settings sheet's own profile
    /// afterwards is still mine, with my own numbers.
    func testMyOwnOnlineRowOpensMyProfileAndAccountStaysMine() {
        let app = Fixture.launch("main-room", env: env)
        XCTAssertTrue(Fixture.readyElement(app, "main-room").waitForExistence(timeout: 20))
        let online = app.buttons.matching(Fixture.predicate("label == %@", "7 online")).firstMatch
        XCTAssertTrue(online.waitForExistence(timeout: 5))
        online.tap()
        XCTAssertTrue(Fixture.hasPlayers(app, within: 5))
        let me = element(app, "online.ivy")
        XCTAssertTrue(me.waitForExistence(timeout: 3), "my own row is a button")
        Fixture.openPlayerRow(me)
        XCTAssertTrue(element(app, "profile.name").waitForExistence(timeout: 5), "my row opens my profile")
        XCTAssertEqual(element(app, "profile.name").shownText, "ivy")
        XCTAssertTrue(Fixture.hasProfile(app, "ivy", within: 5), "my profile")
        assertProfileFormOnMac(app, "ivy", .inspector)
        XCTAssertTrue(element(app, "profile.stat.gamesPlayed").waitForExistence(timeout: 6), "my stats load")
        XCTAssertFalse(element(app, "profile.report").exists, "no Report for myself")
        XCTAssertFalse(element(app, "profile.block").exists, "no Block for myself")
        shot("own-player-profile")
        Fixture.closeProfile(app)
        XCTAssertFalse(element(app, "profile.name").waitForExistence(timeout: 2))
        Fixture.closePlayers(app)
        XCTAssertFalse(Fixture.hasPlayers(app, within: 2))

        // the Settings sheet's Profile page: still my own profile, my own numbers and controls
        XCTAssertTrue(Fixture.openOwnProfile(app), "my profile: the Settings sheet's Profile page")
        let hero = element(app, "profile.hero")
        XCTAssertTrue(hero.waitForExistence(timeout: 5))
        XCTAssertTrue(hero.shownText.contains("ivy"), hero.shownText)
        XCTAssertTrue(element(app, "profile.chooseAvatar").exists)
        XCTAssertTrue(waitForStat(app, "gamesPlayed", "51"), "my own human games: \(stat(app, "gamesPlayed"))")
        app.terminate()
    }

    /// My own chat line's long-press menu has View Profile only (owner 2026-11-28): never
    /// Report or Block myself.
    func testMyOwnChatLineOffersViewProfileOnly() {
        let app = Fixture.launch("main-room", env: env)
        XCTAssertTrue(Fixture.readyElement(app, "main-room").waitForExistence(timeout: 20))
        let text = app.staticTexts["that 4B was wild"].firstMatch
        XCTAssertTrue(text.waitForExistence(timeout: 5), "my chat line")
        Fixture.openContextMenu(text)
        let view = Fixture.menuItem(app, "View Profile")
        XCTAssertTrue(view.waitForExistence(timeout: 5), "my own line's menu has View Profile")
        XCTAssertFalse(Fixture.menuItem(app, "Report User").exists, "never Report myself")
        XCTAssertFalse(Fixture.menuItem(app, "Block User").exists, "never Block myself")
        shot("own-chat-menu")
        view.tap()
        XCTAssertTrue(element(app, "profile.name").waitForExistence(timeout: 5), "my profile")
        XCTAssertEqual(element(app, "profile.name").shownText, "ivy")
        XCTAssertTrue(Fixture.profileStats(app).waitForExistence(timeout: 5))
        XCTAssertFalse(element(app, "profile.report").exists)
        XCTAssertFalse(element(app, "profile.block").exists)
        app.terminate()
    }

    /// The table: a tap on a seat's avatar opens that player's profile; a bot seat says it has none.
    func testSeatAvatarOpensProfile() {
        var app = Fixture.launch("trick-mid-lead3", env: env)
        XCTAssertTrue(Fixture.readyElement(app, "trick-mid-lead3").waitForExistence(timeout: 20))
        _ = Fixture.settledState(app)
        tapSeat(app, name: "kim")
        XCTAssertTrue(element(app, "profile.name").waitForExistence(timeout: 5), "kim's seat opens the profile")
        XCTAssertEqual(element(app, "profile.name").shownText, "kim")
        XCTAssertTrue(element(app, "profile.block").waitForExistence(timeout: 5))
        shot("table-seat-profile")
        element(app, "profile.close").tap()
        XCTAssertFalse(element(app, "profile.name").waitForExistence(timeout: 2))
        XCTAssertEqual(Fixture.probe(app, "table.layoutCheck"), "ok", "the table is as it was")
        app.terminate()

        app = Fixture.launch("tournament-game", env: env)
        XCTAssertTrue(Fixture.readyElement(app, "tournament-game").waitForExistence(timeout: 20))
        _ = Fixture.settledState(app)
        tapSeat(app, name: "🤖 Mike")
        XCTAssertTrue(element(app, "profile.notFound").waitForExistence(timeout: 6), "a bot has no profile")
        XCTAssertTrue(app.staticTexts["Bots don't have a profile."].exists)
        XCTAssertFalse(element(app, "profile.report").exists)
        shot("table-seat-bot")
        app.terminate()
    }

    /// Taps the avatar above a seat's name label (the scene reads each seat's name).
    private func tapSeat(_ app: XCUIApplication, name: String) {
        let label = app.descendants(matching: .any).matching(Fixture.predicate("label == %@", name)).firstMatch
        XCTAssertTrue(label.waitForExistence(timeout: 5), "seat \(name)")
        let zoom = Fixture.tableZoom(app) ?? 1
        // the avatar's centre is 36 scene units above the name's baseline
        label.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).withOffset(CGVector(dx: 0, dy: -30 * zoom)).tap()
    }
}
