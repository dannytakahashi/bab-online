import XCTest

/// Launching the app in fixture mode (`-uiFixture`, DEBUG builds) and
/// reading its accessibility probes ("ui.pose", "table.layoutCheck",
/// "table.state", "table.zoom"). No socket, no voice, no network.
enum Fixture {
    static let tableFixtures = ["trick-mid-lead3", "bidding-mid", "between-tricks", "spectator-mid-hand", "lazy-at-seat",
                                "presence-mixed", "tournament-game", "draw-in-progress"]
    static let screenFixtures = ["main-room": "screen.mainRoom", "game-lobby": "screen.gameLobby",
                                 "main-room-cards": "screen.mainRoom", "game-lobby-reconnecting": "screen.gameLobby",
                                 "tournament-deadline": "screen.tournamentLobby", "tournament-results": "screen.tournamentLobby",
                                 "game-lobby-bots": "screen.gameLobby",
                                 "game-lobby-family": "screen.gameLobby", "game-lobby-family-full": "screen.gameLobby",
                                 "main-room-family": "screen.mainRoom", "main-room-empty": "screen.mainRoom",
                                 "tournament-lobby": "screen.tournamentLobby", "tournament-round": "screen.tournamentLobby",
                                 "tournament-between": "screen.tournamentLobby", "sign-in": "screen.signIn",
                                 "tournament-pairings": "screen.tournamentLobby", "tournament-rounds": "screen.tournamentLobby", "tournament-cut": "screen.tournamentLobby",
                                 "update-required": "updateRequired"]

    /// The element that says the fixture's screen is up.
    static func readyElement(_ app: XCUIApplication, _ fixture: String) -> XCUIElement {
        if fixture.hasPrefix("game-end") { return app.descendants(matching: .any)["gameEnd"] }
        if let id = screenFixtures[fixture] { return app.descendants(matching: .any)[id] }
        return app.buttons["leave"]
    }

    /// After New Game (Get Your Bid, 2026-11-25: New Game asks which game): the base game's
    /// choice, "Back Alley Bridge", as every live test before the second game meant.
    static func chooseClassicGame(timeout: TimeInterval = 5) {
        let choice = newGameChoice(XCUIApplication(), "classic")
        if choice.waitForExistence(timeout: timeout) { choice.tap() }
    }

    /// New Game's menu item (owner 2026-11-26: a native Menu whose items carry the rules as a
    /// subtitle, so the label may read "Back Alley Bridge, 4 players in two teams."): `classic`,
    /// `gyb` or `tournament`, by identifier or by the label's start.
    /// (macOS: the menu's items are MenuItems, titled without the subtitle.)
    static func newGameChoice(_ app: XCUIApplication, _ mode: String) -> XCUIElement {
        let title = ["gyb": "Get Your Bid", "tournament": "Tournament"][mode] ?? "Back Alley Bridge"
        #if os(macOS)
        return app.menuItems.matching(NSPredicate(format: "identifier == %@ OR title == %@",
                                                  "newGame.\(mode)", title)).firstMatch
        #else
        return app.buttons.matching(NSPredicate(format: "identifier == %@ OR label == %@ OR label BEGINSWITH %@",
                                                "newGame.\(mode)", title, title + ",")).firstMatch
        #endif
    }

    /// The main room's New Game (the spade's Menu). iOS: the button labelled "New Game". macOS:
    /// SwiftUI's Menu is a MenuButton (not among `app.buttons`) whose words are its title; in
    /// the window's toolbar (Mac PR4b) a Menu may also be a pop-up button or a plain button, so
    /// any of the three whose title or label is "New Game".
    static func newGameButton(_ app: XCUIApplication) -> XCUIElement {
        #if os(macOS)
        let types = [XCUIElement.ElementType.menuButton, .popUpButton, .button].map(\.rawValue)
        return app.descendants(matching: .any).matching(NSPredicate(format: "elementType IN %@ AND (title == %@ OR label == %@)",
                                                                    types, "New Game", "New Game")).firstMatch
        #else
        return app.buttons["New Game"].firstMatch
        #endif
    }

    /// The run is on the Mac (BABOnlineUI-macOS). A test that branches on the platform reads
    /// this, never `#if`, so its iOS half is plainly today's.
    static var isMac: Bool {
        #if os(macOS)
        return true
        #else
        return false
        #endif
    }

    /// An empty seat's words in the game lobby: iOS "Waiting for player...", the Mac's native lobby
    /// the typographic ellipsis (MacLobbyRules.emptySeat).
    static var emptySeatText: String { isMac ? "Waiting for player\u{2026}" : "Waiting for player..." }

    /// The game lobby's name on screen. iOS: the header's title. macOS (the native lobby,
    /// 2026-12-04): the name is shown once, as the main window's title.
    static func showsLobbyTitle(_ app: XCUIApplication, _ name: String) -> Bool {
        #if os(macOS)
        return mainWindow(app).title == name || app.staticTexts[name].exists
        #else
        return app.staticTexts[name].exists
        #endif
    }

    /// The app's main window. iOS: `app.windows.firstMatch`. macOS: the window identified
    /// `main` (BABOnlineApp's `Window(..., id: MacWindowID.main)`), else the first window: with
    /// the Settings, Stats or Admin window up, `windows.firstMatch` can be one of those.
    static func mainWindow(_ app: XCUIApplication) -> XCUIElement {
        #if os(macOS)
        let main = app.windows["main"]
        return main.exists ? main : app.windows.firstMatch
        #else
        return app.windows.firstMatch
        #endif
    }

    /// Drags the main window's bottom-right corner so the window's frame is `size` (its content
    /// keeps `MacWindow.minSize` as its floor, so the smallest frame is 960 x 692 with the toolbar). `-uiWindowSize` sets only a new window's size, and a
    /// window SwiftUI restores keeps its own, so a test that needs the smallest window drags it.
    /// Returns the window's size afterwards (on iOS, where nothing resizes, the window's size).
    @discardableResult
    static func resizeMainWindow(_ app: XCUIApplication, to size: CGSize) -> CGSize {
        let window = mainWindow(app)
        let f = window.frame
        #if os(macOS)
        guard abs(f.width - size.width) > 1 || abs(f.height - size.height) > 1 else { return f.size }
        let corner = window.coordinate(withNormalizedOffset: CGVector(dx: 1, dy: 1)).withOffset(CGVector(dx: -2, dy: -2))
        let target = corner.withOffset(CGVector(dx: size.width - f.width, dy: size.height - f.height))
        corner.press(forDuration: 0.3, thenDragTo: target)
        Thread.sleep(forTimeInterval: 0.8)
        // a drag lands within a few points (the VM's run of 2026-12-04 was 7 pt short after two):
        // up to 3 more from where the corner is now, stopping once it holds still or is within 1 pt
        var last = f.size
        for _ in 0..<3 {
            let g = window.frame
            guard abs(g.width - size.width) > 1 || abs(g.height - size.height) > 1 else { break }
            if attemptStalled(g.size, last) { break }
            last = g.size
            let again = window.coordinate(withNormalizedOffset: CGVector(dx: 1, dy: 1)).withOffset(CGVector(dx: -2, dy: -2))
            again.press(forDuration: 0.3, thenDragTo: again.withOffset(CGVector(dx: size.width - g.width, dy: size.height - g.height)))
            Thread.sleep(forTimeInterval: 0.8)
        }
        return window.frame.size
        #else
        return f.size
        #endif
    }

    /// Whether a corrective drag left the frame where the previous one did (a minimum or a maximum
    /// size holds it there; another drag would not move it).
    private static func attemptStalled(_ now: CGSize, _ before: CGSize) -> Bool {
        abs(now.width - before.width) < 0.5 && abs(now.height - before.height) < 0.5
    }

    /// Whether `e` sits in the main window's toolbar (Mac PR4b: the main room's controls).
    /// iOS: false (no window toolbar).
    static func inWindowToolbar(_ app: XCUIApplication, _ e: XCUIElement) -> Bool {
        #if os(macOS)
        let bar = mainWindow(app).toolbars.firstMatch
        guard bar.exists, let f = (try? e.firstMatch.snapshot())?.frame, !f.isEmpty else { return false }
        return bar.frame.insetBy(dx: -1, dy: -1).contains(f)
        #else
        return false
        #endif
    }

    // MARK: Settings: the iOS sheet (the gear's, titled "Settings"), the Mac's Settings window

    /// The iOS sheet's title (the Mac's window takes its pane's title).
    static let settingsSheetTitle = "Settings"

    /// The gear that opens Settings (its label is still "Account settings"). macOS: also the
    /// toolbar gear's identifier `mainRoom.settings` (Mac PR4b), in case its label reads otherwise.
    static func accountGear(_ app: XCUIApplication) -> XCUIElement {
        #if os(macOS)
        return app.buttons.matching(NSCompoundPredicate(orPredicateWithSubpredicates: [
            predicate("label == %@", "Account settings"), NSPredicate(format: "identifier == %@", "mainRoom.settings")])).firstMatch
        #else
        return app.buttons.matching(predicate("label == %@", "Account settings")).firstMatch
        #endif
    }

    /// Taps the gear and waits up to `within` seconds for Settings (`hasAccount`). iOS: the gear
    /// (waited for 5 s), then the sheet titled "Settings", at its top level (the profile row,
    /// Game History, the device's switches, Change Password, Blocked Users, Sign Out, Delete
    /// Account). macOS: the Settings window on its Profile pane (the gear selects it), which this
    /// clicks when the window came up on another pane. What sits one step further in:
    /// `openOwnProfile` (the `profile.*` elements), `openAccountPane` (the Mac's `account.*`
    /// rows), `openSoundSettings`, `openNotificationSettings`.
    @discardableResult
    static func openAccount(_ app: XCUIApplication, within: TimeInterval = 5) -> Bool {
        let gear = accountGear(app)
        guard gear.waitForExistence(timeout: 5) else { return false }
        gear.tap()
        #if os(macOS)
        if hasAccount(app, within: within) { return true }
        // Settings up on another pane (should the selection not have landed)
        if settingsWindow(app).exists { _ = settingsTab(app, "Profile") }
        return hasAccount(app, within: 1)
        #else
        return hasAccount(app, within: within)
        #endif
    }

    /// Settings is up at the place the gear opens, polling up to `within` seconds. iOS: the
    /// sheet titled "Settings" (`hasSheet`; a pushed page has its own title). macOS: the Settings
    /// window showing its Profile pane: titled "Profile" (the window takes its pane's title), or,
    /// should the title not follow the pane, holding the pane's own profile hero (`profile.hero`).
    static func hasAccount(_ app: XCUIApplication, within: TimeInterval = 0) -> Bool {
        #if os(macOS)
        let deadline = Date().addingTimeInterval(within)
        repeat {
            let settings = settingsWindow(app)
            if settings.exists, let snap = try? settings.snapshot() {
                if snap.title == "Profile" || snapshot(snap, holds: "profile.hero") { return true }
            }
            if Date() < deadline { usleep(250_000) }
        } while Date() < deadline
        return false
        #else
        return hasSheet(app, settingsSheetTitle, within: within)
        #endif
    }

    /// My own profile (`profile.hero`, `profile.chooseAvatar`, `profile.uploadPhoto`,
    /// `profile.scope`, `profile.stat.*`, `profile.badge.*`, `profile.tournament*`), from the main
    /// room. iOS: the gear, then the sheet's profile row (`account.profile`) and its pushed page
    /// titled "Profile". macOS: the gear (Settings > Profile).
    @discardableResult
    static func openOwnProfile(_ app: XCUIApplication, within: TimeInterval = 5) -> Bool {
        guard openAccount(app, within: within) else { return false }
        #if os(macOS)
        return true
        #else
        return pushSettingsPage(app, "account.profile", titled: "Profile", within: within)
        #endif
    }

    /// The account's own rows (`account.changePassword`, `account.blockedUsers`,
    /// `account.signOut`, `account.delete`), from the main room. iOS: the gear (they are on the
    /// sheet's top level). macOS: the gear, then Settings > Account.
    @discardableResult
    static func openAccountPane(_ app: XCUIApplication, within: TimeInterval = 5) -> Bool {
        guard openAccount(app, within: within) else { return false }
        #if os(macOS)
        return settingsTab(app, "Account", within: within)
        #else
        return true
        #endif
    }

    /// iOS: taps the Settings sheet's row `id` (scrolled to if needed) and waits for the page it
    /// pushes, titled `title` ("Profile", "Change Password", "Blocked Users", "Delete Account").
    @discardableResult
    static func pushSettingsPage(_ app: XCUIApplication, _ id: String, titled title: String, within: TimeInterval = 5) -> Bool {
        let row = app.descendants(matching: .any).matching(identifier: id).firstMatch
        // a row below the fold of the List is not in the tree until the list scrolls to it
        _ = row.waitForExistence(timeout: 1)
        for _ in 0..<6 where !(row.exists && row.isHittable) { scroll(app, velocity: .slow, toward: row) }
        guard row.waitForExistence(timeout: within) else { return false }
        row.tap()
        return app.navigationBars[title].waitForExistence(timeout: within)
    }

    /// Closes Settings from wherever it is. iOS: Back from a pushed page until the sheet's own
    /// close button (`account.close`, the top level's) is there, then that. macOS: the Settings
    /// window's close button. Returns once the panel is gone (up to 5 s).
    @discardableResult
    static func closeAccount(_ app: XCUIApplication) -> Bool {
        #if !os(macOS)
        let close = app.buttons["account.close"]
        for _ in 0..<4 where !close.exists {
            // the navigation bar's, or the closed Duo's vertical bar's
            let back = app.buttons.matching(predicate("identifier == 'BackButton' OR label == 'Back'")).firstMatch
            guard back.exists else { break }
            back.tap()
            _ = close.waitForExistence(timeout: 2)
        }
        #endif
        let panel = accountPanel(app)
        accountClose(app).tap()
        return panel.waitForNonExistence(timeout: 5)
    }

    /// A page of Settings is up titled `title` (Game History's pushed pages, the sheet's own, or
    /// "Settings" itself after Back), polling up to `within` seconds. iOS: `hasSheet`. macOS: a
    /// sheet so titled (`hasSheet`), or, in the Settings window, the window's title,
    /// a static text in its toolbar (a NavigationStack's title there) or its top group's first
    /// static text (the way `sheetTitles` reads a sheet), or the Game History window titled so
    /// (its pages, "Game History", "Game", "Hand 3 of 13").
    static func hasAccountPage(_ app: XCUIApplication, _ title: String, within: TimeInterval = 0) -> Bool {
        #if os(macOS)
        let deadline = Date().addingTimeInterval(within)
        repeat {
            if sheetTitles(app).contains(title) || settingsTitles(app).contains(title) { return true }
            // Game History's own window (Settings > Profile's Show Game History): its page's title
            let history = app.windows["gameHistory"]
            if history.exists, history.title == title { return true }
            if Date() < deadline { usleep(250_000) }
        } while Date() < deadline
        return false
        #else
        return hasSheet(app, title, within: within)
        #endif
    }

    /// Settings itself, as a container to wait for it to go. iOS: the sheet's top-level
    /// navigation bar (`sheet(app, "Settings")`). macOS: the Settings window.
    static func accountPanel(_ app: XCUIApplication) -> XCUIElement {
        #if os(macOS)
        return settingsWindow(app)
        #else
        return sheet(app, settingsSheetTitle)
        #endif
    }

    /// Settings' close control. iOS: the sheet's `account.close`, on its top level only (from a
    /// pushed page use `closeAccount`). macOS: the Settings window's close button (the window
    /// has no Close of its own). Close Settings before clicking in the main window: it can cover it.
    static func accountClose(_ app: XCUIApplication) -> XCUIElement {
        #if os(macOS)
        return settingsWindow(app).buttons[XCUIIdentifierCloseWindow]
        #else
        return app.buttons["account.close"]
        #endif
    }

    /// Opens the sound settings (`settings.sound`, `settings.soundVolume`): iOS the Settings
    /// sheet (its device group, on the top level); macOS Settings > Sound & Voice.
    @discardableResult
    static func openSoundSettings(_ app: XCUIApplication, within: TimeInterval = 5) -> Bool {
        guard openAccount(app, within: within) else { return false }
        #if os(macOS)
        return settingsTab(app, "Sound & Voice")
        #else
        return true
        #endif
    }

    /// Opens the notification settings (`settings.newGamePush`; the Mac's `settings.bounceOnTurn`
    /// and `settings.notifyOnTurn`): iOS the Settings sheet (its device group); macOS Settings >
    /// Notifications.
    @discardableResult
    static func openNotificationSettings(_ app: XCUIApplication, within: TimeInterval = 5) -> Bool {
        guard openAccount(app, within: within) else { return false }
        #if os(macOS)
        return settingsTab(app, "Notifications")
        #else
        return true
        #endif
    }

    #if os(macOS)
    /// SwiftUI's Settings window's identifier (believed; to confirm in the VM).
    static let settingsWindowID = "com_apple_SwiftUI_Settings_window"
    /// MacSettingsView's tab titles (the Settings window takes the shown tab's title).
    static let settingsTabTitles = ["Profile", "Account", "Table", "Sound & Voice", "Notifications", "Advanced"]

    /// The Settings window: SwiftUI's settings identifier, any identifier naming settings, or a
    /// window that is none of the app's scenes (MacWindowID) titled by a Settings tab.
    static func settingsWindow(_ app: XCUIApplication) -> XCUIElement {
        app.windows.matching(NSPredicate(format: "identifier == %@ OR identifier CONTAINS[c] %@ OR (NOT (identifier IN %@) AND title IN %@)",
                                         settingsWindowID, "settings", ["main", "stats", "admin", "gameHistory"], settingsTabTitles)).firstMatch
    }

    /// Clicks the Settings window's tab `title` (a toolbar item) and waits up to `within` seconds
    /// for the window to show it (its title). True when it does.
    @discardableResult
    static func settingsTab(_ app: XCUIApplication, _ title: String, within: TimeInterval = 5) -> Bool {
        let window = settingsWindow(app)
        guard window.waitForExistence(timeout: within) else { return false }
        if window.title == title { return true }
        let words = NSPredicate(format: "label == %@ OR title == %@ OR identifier == %@", title, title, title)
        let clickable = NSPredicate(format: "elementType IN %@", [XCUIElement.ElementType.button, .toolbarButton, .radioButton,
                                                                  .checkBox, .tab].map(\.rawValue))
        var tab = window.toolbars.descendants(matching: .any).matching(words).matching(clickable).firstMatch
        if !tab.exists { tab = window.toolbars.descendants(matching: .any).matching(words).firstMatch }
        if !tab.exists { tab = window.descendants(matching: .any).matching(words).matching(clickable).firstMatch }
        guard tab.exists else { return false }
        tab.click()
        let deadline = Date().addingTimeInterval(within)
        repeat {
            if window.exists && window.title == title { return true }
            usleep(250_000)
        } while Date() < deadline
        return window.exists && window.title == title
    }

    /// The Settings window's titles (see `hasAccountPage`), from one snapshot; none when it is
    /// not up.
    static func settingsTitles(_ app: XCUIApplication) -> [String] {
        let settings = settingsWindow(app)
        guard settings.exists, let snap = try? settings.snapshot() else { return [] }
        var titles = [snap.title]
        func words(_ s: XCUIElementSnapshot) -> String { s.label.isEmpty ? (s.value as? String) ?? "" : s.label }
        func texts(_ s: XCUIElementSnapshot, _ out: inout [String]) {
            if s.elementType == .staticText { out.append(words(s)) }
            s.children.forEach { texts($0, &out) }
        }
        for bar in snap.children where bar.elementType == .toolbar { texts(bar, &titles) }
        if let group = snap.children.first(where: { $0.elementType == .group }),
           let first = group.children.first(where: { $0.elementType == .staticText }) {
            titles.append(words(first))
        }
        return titles.filter { !$0.isEmpty }
    }

    /// Whether `snap` or anything under it has the identifier `id`.
    static func snapshot(_ snap: XCUIElementSnapshot, holds id: String) -> Bool {
        snap.identifier == id || snap.children.contains { snapshot($0, holds: id) }
    }
    #endif

    // MARK: Another player's profile: a sheet; on the Mac an inspector, a popover or a sheet

    /// Another player's profile as a container. iOS: the `playerProfile` element (the sheet's
    /// root). macOS: the popover holding `profile.name` when one is up (a seat, a lobby card's
    /// players), else the `playerProfile` element (a window's inspector, 2026-12-04, or the chat
    /// lines' sheet).
    static func profilePanel(_ app: XCUIApplication) -> XCUIElement {
        #if os(macOS)
        let popover = app.popovers.containing(.any, identifier: "profile.name").firstMatch
        return popover.exists ? popover : app.descendants(matching: .any)["playerProfile"].firstMatch
        #else
        return app.descendants(matching: .any)["playerProfile"].firstMatch
        #endif
    }

    /// `name`'s profile is up, polling up to `within` seconds. iOS: the sheet titled `name`
    /// (`hasSheet`). macOS: a sheet titled `name` (the chat lines'), a popover whose `profile.name`
    /// reads `name` (a seat, a lobby card's players), or the Players, Admin or Stats window's
    /// inspector showing it (2026-12-04).
    static func hasProfile(_ app: XCUIApplication, _ name: String, within: TimeInterval = 0) -> Bool {
        #if os(macOS)
        func named(_ s: XCUIElementSnapshot) -> Bool {
            if s.identifier == "profile.name", s.label == name || (s.value as? String) == name || s.title == name { return true }
            return s.children.contains(where: named)
        }
        let deadline = Date().addingTimeInterval(within)
        repeat {
            if sheetTitles(app).contains(name) { return true }
            for p in app.popovers.allElementsBoundByIndex {
                if let snap = try? p.snapshot(), named(snap) { return true }
            }
            for id in ["players", "admin", "stats"] {
                let panel = app.windows[id].descendants(matching: .any)["playerProfile"].firstMatch
                if panel.exists, let snap = try? panel.snapshot(), named(snap) { return true }
            }
            if Date() < deadline { usleep(250_000) }
        } while Date() < deadline
        return false
        #else
        return hasSheet(app, name, within: within)
        #endif
    }

    /// Closes the profile: its close button (iOS's sheet; the Mac's popover and sheet), or on the
    /// Mac a window's inspector by the toolbar's Hide Profile (it has no close button).
    static func closeProfile(_ app: XCUIApplication) {
        let close = app.descendants(matching: .any)["profile.close"].firstMatch
        #if os(macOS)
        if !close.exists {
            app.descendants(matching: .any)["profile.inspectorToggle"].firstMatch.tap()
            return
        }
        #endif
        close.tap()
    }

    /// The profile's statistics as one element to wait for: iOS the tiles' container
    /// (`profile.stats`); the Mac's Form has rows, the first one (`profile.stat.gamesPlayed`).
    static func profileStats(_ app: XCUIApplication) -> XCUIElement {
        app.descendants(matching: .any)[isMac ? "profile.stat.gamesPlayed" : "profile.stats"].firstMatch
    }

    /// The frame `e` must be inside to be seen (a test's "on screen" check, and how far a reveal
    /// drags). iOS: the window (`app.windows.firstMatch.frame`). macOS: the popover holding `e`
    /// (PR4b: a profile, which can stand past the main window's edge), else the Settings, Admin
    /// or Stats window holding it, else the main window; for an element with no identifier the
    /// top-most popover, else the Settings window, else `auxWindow`, else the main window.
    static func visibleFrame(_ app: XCUIApplication, holding e: XCUIElement) -> CGRect {
        #if os(macOS)
        func frame(_ w: XCUIElement) -> CGRect? {
            guard let f = (try? w.snapshot())?.frame, !f.isEmpty else { return nil }
            return f
        }
        let windows = [app.windows["gameHistory"], settingsWindow(app), app.windows["admin"], app.windows["stats"], app.windows["players"]]
        if let id = (try? e.firstMatch.snapshot())?.identifier, !id.isEmpty {
            if let f = app.popovers.containing(.any, identifier: id).allElementsBoundByIndex.lazy.compactMap(frame).last { return f }
            for w in windows where w.exists && w.descendants(matching: .any).matching(identifier: id).firstMatch.exists {
                if let f = frame(w) { return f }
            }
        } else {
            if let f = app.popovers.allElementsBoundByIndex.compactMap(frame).last { return f }
            for w in windows where w.exists { if let f = frame(w) { return f } }
        }
        return mainWindow(app).frame
        #else
        return app.windows.firstMatch.frame
        #endif
    }

    /// The sheet titled `title`, as a container (its Done / Close buttons, a wait for it to go).
    /// iOS: its navigation bar. macOS: a sheet has no navigation bar, so the sheet that shows
    /// those words anywhere (a static text's value or label). That is looser than a title: an
    /// assertion that a sheet IS titled `title` uses `hasSheet(_:_:within:)`, which reads the
    /// title alone on both platforms.
    static func sheet(_ app: XCUIApplication, _ title: String) -> XCUIElement {
        #if os(macOS)
        return app.sheets.containing(NSPredicate(format: "elementType == %lu AND (value == %@ OR label == %@)",
                                                 XCUIElement.ElementType.staticText.rawValue, title, title)).firstMatch
        #else
        return app.navigationBars[title]
        #endif
    }

    /// Whether a sheet titled `title` is up, polling up to `within` seconds: the check that a
    /// sheet is (or is not) titled so. iOS: its navigation bar (`waitForExistence(timeout:
    /// within)`, or `exists` for 0). macOS: a sheet whose title reads `title`; the Mac's sheet
    /// tree is Sheet > Group > [Back button] > the title, the group's first static text, then the
    /// content (seen 2026-12-02 for Leaderboard, Records, Account, Game History, a game, a hand),
    /// so a sheet that merely shows those words lower down (the Leaderboard sheet's "Stats"
    /// picker label) does not count. Read from one snapshot per sheet, so a sheet that closes
    /// while it is read counts as gone instead of failing the test.
    static func hasSheet(_ app: XCUIApplication, _ title: String, within: TimeInterval = 0) -> Bool {
        #if os(macOS)
        let deadline = Date().addingTimeInterval(within)
        repeat {
            if sheetTitles(app).contains(title) { return true }
            if Date() < deadline { usleep(250_000) }
        } while Date() < deadline
        return false
        #else
        return within > 0 ? app.navigationBars[title].waitForExistence(timeout: within) : app.navigationBars[title].exists
        #endif
    }

    // MARK: The Stats and Admin panels: iOS sheets, macOS windows

    /// The Stats panel (the trophy: Leaderboard and Records) is up showing `tab`, polling up to
    /// `within` seconds. iOS: the sheet, titled by its tab (`hasSheet`). macOS: the Stats window
    /// (Mac PR4, MacAuxWindows' `Window("Stats", id: "stats")`), which the window's title names
    /// by its tab (seen in the VM 2026-12-03: identifier `stats`, title "Leaderboard" / "Records").
    static func hasStats(_ app: XCUIApplication, _ tab: String, within: TimeInterval = 0) -> Bool {
        #if os(macOS)
        return hasWindow(app, "stats", titled: tab, within: within)
        #else
        return hasSheet(app, tab, within: within)
        #endif
    }

    /// The Players list (the main room's "N online") is up, polling up to `within` seconds. iOS:
    /// the sheet titled "Players". macOS: the Players window (2026-12-04, MacAuxWindows'
    /// `Window("Players", id: "players")`), titled "Players".
    static func hasPlayers(_ app: XCUIApplication, within: TimeInterval = 0) -> Bool {
        #if os(macOS)
        return hasWindow(app, "players", titled: "Players", within: within)
        #else
        return hasSheet(app, "Players", within: within)
        #endif
    }

    /// Opens a player's profile from a Players row. iOS: a tap (the row is a button). macOS: a
    /// double click (the window's List selects on a single click; the double click is the
    /// context menu's primary action, as in Finder).
    static func openPlayerRow(_ row: XCUIElement) {
        #if os(macOS)
        row.doubleTap()
        #else
        row.tap()
        #endif
    }

    /// Closes the Players list: iOS the sheet's close button (`players.done`, the system xmark),
    /// macOS the window's close button.
    static func closePlayers(_ app: XCUIApplication) {
        panelClose(app, "players.done", window: "players").tap()
    }

    /// The Admin panel is up, polling up to `within` seconds. iOS: the sheet titled "Admin".
    /// macOS: the Admin window (Mac PR4, identifier `admin`, titled by its section).
    static func hasAdmin(_ app: XCUIApplication, within: TimeInterval = 0) -> Bool {
        #if os(macOS)
        return hasWindow(app, "admin", titled: nil, within: within)
        #else
        return hasSheet(app, "Admin", within: within)
        #endif
    }

    /// One of the Stats panel's tabs (Leaderboard / Records): iOS the sheet's segment; macOS the
    /// Stats window toolbar's segment (`stats.tabs`).
    static func statsTab(_ app: XCUIApplication, _ title: String) -> XCUIElement {
        #if os(macOS)
        // the window toolbar's segmented control (2026-12-04; a radio group to XCUITest)
        return app.windows["stats"].radioGroups["stats.tabs"].radioButtons[title]
        #else
        return app.segmentedPickers.segments[title]
        #endif
    }

    /// The Stats panel itself, to wait for it to go: the sheet (iOS) or the window (macOS).
    static func statsPanel(_ app: XCUIApplication) -> XCUIElement {
        #if os(macOS)
        return app.windows["stats"]
        #else
        return app.segmentedPickers["stats.tabs"]
        #endif
    }

    /// The Admin panel itself, to wait for it to go: the sheet (iOS) or the window (macOS).
    static func adminPanel(_ app: XCUIApplication) -> XCUIElement {
        #if os(macOS)
        return app.windows["admin"]
        #else
        return sheet(app, "Admin")
        #endif
    }

    /// An iOS sheet's close control (`identifier`, a `SheetCloseButton`) is the system's icon,
    /// never a word (owner 2026-12-18): on the closed Duo (`TEST_RUNNER_BAB_POSE=closed`) it sits
    /// in the vertical bar, the column right of the sheet, never at the sheet's top left; on any
    /// device it is about as wide as it is tall (a text Close / Cancel / Done is a wide capsule),
    /// and its label is `label`: the system's "Close" for the xmark, or the sheet's own
    /// accessibility label (a text "OK" or "Done", narrow enough to pass the shape, is labelled
    /// by its word). Returns the control. Not for the Mac (its windows and sheets keep their own
    /// buttons); iOS 26+ (iOS 17-25 has no xmark and shows the words, `fallbackTitle`).
    @discardableResult
    static func assertSheetCloseIsTheIcon(_ app: XCUIApplication, _ identifier: String, label: String = "Close",
                                          file: StaticString = #filePath, line: UInt = #line) -> XCUIElement {
        let close = app.buttons[identifier].firstMatch
        XCTAssertTrue(close.waitForExistence(timeout: 5), "\(identifier) is there", file: file, line: line)
        let f = close.frame, window = app.windows.firstMatch.frame
        print("[SheetClose] \(identifier) \(f) label \(close.label) window \(window)")
        XCTAssertLessThan(f.width, f.height * 1.5, "\(identifier) is an icon, not a word: \(f)", file: file, line: line)
        XCTAssertEqual(close.label, label, "\(identifier) is the system's xmark (or the sheet's label for it)", file: file, line: line)
        XCTAssertEqual(close.staticTexts.count, 0, "\(identifier) draws no word", file: file, line: line)
        if ProcessInfo.processInfo.environment["BAB_POSE"] == "closed" {
            XCTAssertGreaterThan(f.minX, window.minX + window.width * 0.8,
                                 "\(identifier) in the closed Duo's vertical bar: \(f) window \(window)", file: file, line: line)
        }
        return close
    }

    /// The panel's close control: iOS the sheet's close button (`identifier`), macOS the
    /// window's close button (a window has no Close of its own).
    static func panelClose(_ app: XCUIApplication, _ identifier: String, window id: String) -> XCUIElement {
        #if os(macOS)
        return app.windows[id].buttons[XCUIIdentifierCloseWindow]
        #else
        return app.buttons[identifier]
        #endif
    }

    #if os(macOS)
    /// A window by its scene id (MacWindowID: "main", "stats", "admin"), with `titled` its title
    /// (nil: any), polling up to `within` seconds.
    static func hasWindow(_ app: XCUIApplication, _ id: String, titled: String?, within: TimeInterval) -> Bool {
        let window = app.windows[id]
        let deadline = Date().addingTimeInterval(within)
        repeat {
            if window.exists && (titled == nil || window.title == titled) { return true }
            if Date() < deadline { usleep(250_000) }
        } while Date() < deadline
        return false
    }
    #endif

    #if os(macOS)
    /// The titles of the sheets up (alerts left out): each sheet's top group's first static
    /// text, its label or else its value. A sheet that left the tree is skipped.
    static func sheetTitles(_ app: XCUIApplication) -> [String] {
        app.sheets.allElementsBoundByIndex.compactMap { sheet in
            guard let snap = try? sheet.snapshot(), snap.label != "alert",
                  let group = snap.children.first(where: { $0.elementType == .group }),
                  let title = group.children.first(where: { $0.elementType == .staticText }) else { return nil }
            return title.label.isEmpty ? (title.value as? String) ?? "" : title.label
        }
    }
    #endif

    /// The element whose normalized coordinates span the screen. iOS: the application.
    /// macOS: its window (the application element has no frame there, so a coordinate on it
    /// is at infinity and a click on it throws).
    static func screen(_ app: XCUIApplication) -> XCUIElement {
        #if os(macOS)
        // the main window: with Settings, Stats or Admin up, windows.firstMatch can be one of them
        return mainWindow(app)
        #else
        return app
        #endif
    }

    /// How wide the same words are drawn here against iOS: the body text is 13 pt on the Mac and
    /// 17 pt on iOS (SwiftUI's `.body`), so a width a test expects of a line of text scales by
    /// 13/17 there. iOS: 1.
    static var bodyTextScale: CGFloat {
        #if os(macOS)
        return 13.0 / 17.0
        #else
        return 1
        #endif
    }

    /// Opens an element's context menu. iOS: touch and hold (`press(forDuration:)`, 1.2 s).
    /// macOS: a right click (a `.contextMenu` opens on the secondary click there; a held click
    /// opens nothing). Its items are `menuItem`s.
    static func openContextMenu(_ element: XCUIElement) {
        #if os(macOS)
        element.rightClick()
        #else
        element.press(forDuration: 1.2)
        #endif
    }

    /// The element types of a toggle (a control with the `.isToggle` trait or a Toggle). iOS:
    /// switch, toggle. macOS: also checkbox, which is what the Mac makes of both.
    static var toggleTypes: [XCUIElement.ElementType] {
        #if os(macOS)
        return [.switch, .toggle, .checkBox]
        #else
        return [.switch, .toggle]
        #endif
    }

    /// A line of words shown under `root`. iOS: the static text. macOS: also a progress
    /// indicator's label (a SwiftUI `ProgressView("Connecting to server...")` is one
    /// AXProgressIndicator with the words as its label, no static text).
    static func words(_ root: XCUIElement, _ text: String) -> XCUIElement {
        #if os(macOS)
        return root.descendants(matching: .any).matching(NSPredicate(format: "elementType IN %@ AND (label == %@ OR value == %@)",
            [XCUIElement.ElementType.staticText.rawValue, XCUIElement.ElementType.activityIndicator.rawValue], text, text)).firstMatch
        #else
        return root.staticTexts[text]
        #endif
    }

    /// The static texts identified `id` that show `words` (a chip, a tag). iOS: those identified
    /// `id`. macOS: a card combined into one element (`.accessibilityElement(children:
    /// .combine)`, a main-room card) is one static text there, its parts with no identifier of
    /// their own, so also each static text whose value holds `words`: the card's Texts joined
    /// with ", " ("Friday night, 1/4 players, ..."), or, for a card with its own spoken label,
    /// that label ("ora, max and pat. Get Your Bid. Hand 5. ...", seen 2026-12-02).
    static func texts(_ app: XCUIApplication, identifier id: String, words: String) -> XCUIElementQuery {
        #if os(macOS)
        return app.staticTexts.matching(NSPredicate(format: "identifier == %@ OR value CONTAINS %@", id, words))
        #else
        return app.staticTexts.matching(identifier: id)
        #endif
    }

    /// A line of words drawn on a main-room card. iOS: the static text with those words
    /// (`app.staticTexts[words]`). macOS: the card is one static text whose value joins its Texts
    /// with ", " (`.accessibilityElement(children: .combine)` without a label of its own), so the
    /// static text whose value is those words or holds them as one whole ", " part (the first
    /// such). A card with its own spoken label exposes only that label (MacUIGuard.Reason.combinedCard).
    static func cardWords(_ app: XCUIApplication, _ words: String) -> XCUIElement {
        #if os(macOS)
        return app.staticTexts.matching(NSPredicate(format: "value == %@ OR value BEGINSWITH %@ OR value ENDSWITH %@ OR value CONTAINS %@",
                                                    words, words + ", ", ", " + words, ", " + words + ", ")).firstMatch
        #else
        return app.staticTexts[words]
        #endif
    }

    /// Types into an alert's text field. iOS: the field has the keyboard as the alert opens, so
    /// it types straight in. macOS: an alert's field does not take the keyboard by itself there
    /// ("Neither element nor any descendant has keyboard focus"), so it is clicked first.
    static func typeIntoAlertField(_ field: XCUIElement, _ text: String) {
        #if os(macOS)
        field.click()
        #endif
        field.typeText(text)
    }

    /// An item of the menu that is open. iOS: the button with that label or identifier.
    /// macOS: the menu item, in the window (a SwiftUI menu hangs under its menu button), never
    /// the menu bar's.
    static func menuItem(_ app: XCUIApplication, _ name: String) -> XCUIElement {
        #if os(macOS)
        return app.windows.menuItems.matching(NSPredicate(format: "identifier == %@ OR title == %@", name, name)).firstMatch
        #else
        return app.buttons[name].firstMatch
        #endif
    }

    /// `NSPredicate(format:argumentArray:)` for a query by an element's words. iOS: exactly
    /// that. macOS: each `label <op> <arg>` comparison also tries the value and the title,
    /// since a StaticText's text is its value there (its label empty) and a MenuButton's its
    /// title: `label CONTAINS %@` reads `(label CONTAINS %@ OR title CONTAINS %@ OR
    /// (elementType == staticText AND label == '' AND value CONTAINS %@))`, its argument given
    /// three times. Only the positive operators are widened: a `label != X` is left as it is
    /// (an OR would match the very element it excludes), so such a query reads the label alone.
    static func predicate(_ format: String, _ args: Any...) -> NSPredicate {
        #if os(macOS)
        let pattern = #"(?<![A-Za-z_.])label\s+(==|CONTAINS|BEGINSWITH|ENDSWITH|LIKE|MATCHES)(\[[cd]+\])?\s+(%@|'[^']*'|"[^"]*")|%@"#
        let regex = try! NSRegularExpression(pattern: pattern)
        let ns = format as NSString
        var out = "", argIndex = 0, newArgs: [Any] = [], last = 0
        for m in regex.matches(in: format, range: NSRange(location: 0, length: ns.length)) {
            out += ns.substring(with: NSRange(location: last, length: m.range.location - last))
            last = m.range.location + m.range.length
            let whole = ns.substring(with: m.range)
            guard whole != "%@" else {
                newArgs.append(args[argIndex]); argIndex += 1; out += whole; continue
            }
            let op = ns.substring(with: m.range(at: 1))
            let mods = m.range(at: 2).location == NSNotFound ? "" : ns.substring(with: m.range(at: 2))
            let rhs = ns.substring(with: m.range(at: 3))
            // the value only on a static text with no label: a Text's words (a checkbox's
            // NSNumber value would make CONTAINS throw; a DEBUG probe dot is labelled with its
            // name and its value is data, not words)
            out += "(label \(op)\(mods) \(rhs) OR title \(op)\(mods) \(rhs) OR (elementType == \(XCUIElement.ElementType.staticText.rawValue) AND label == '' AND value \(op)\(mods) \(rhs)))"
            if rhs == "%@" {
                newArgs += [args[argIndex], args[argIndex], args[argIndex]]; argIndex += 1
            }
        }
        out += ns.substring(from: last)
        return NSPredicate(format: out, argumentArray: newArgs)
        #else
        return NSPredicate(format: format, argumentArray: args)
        #endif
    }

    /// The alerts on screen. iOS: `app.alerts`. macOS: an alert (SwiftUI's `.alert` and
    /// LeaveAlertPresenter's NSAlert alike) is a sheet labelled "alert", its title a StaticText;
    /// one from a popover's content (PR4b: a profile's Report / Block) may come as its own dialog
    /// window instead (no window to hang a sheet on), so a dialog labelled "alert" counts too.
    static func alerts(_ app: XCUIApplication) -> XCUIElementQuery {
        #if os(macOS)
        return app.descendants(matching: .any).matching(NSPredicate(format: "elementType IN %@ AND label == %@",
            [XCUIElement.ElementType.sheet, .dialog].map(\.rawValue), "alert"))
        #else
        return app.alerts
        #endif
    }

    /// The alert titled `title` (iOS: `app.alerts[title]`; macOS: the alert sheet that shows it).
    static func alert(_ app: XCUIApplication, _ title: String) -> XCUIElement {
        #if os(macOS)
        return alerts(app).containing(NSPredicate(format: "elementType == %lu AND (value == %@ OR label == %@)",
                                                  XCUIElement.ElementType.staticText.rawValue, title, title)).firstMatch
        #else
        return app.alerts[title]
        #endif
    }

    /// Scrolls the screen's list up (`up`: what is below comes into view, as a finger's swipe
    /// up) or down. iOS: a swipe on `element` (default the window), as the tests always did.
    /// macOS: a swipe there is a scroll whose length nobody controls (a `.slow` one moved past
    /// the row a loop waited for, and back, until the loop gave up: f2, 2026-12-02), and one on
    /// the window lands on no scroll view, so the Mac scrolls by a known amount
    /// (`scroll(byDeltaX:deltaY:)`, `macScrollDelta`) the scroll view that holds `target` when it
    /// is in the tree, else the top-most sheet's largest scroll view, else the window's: a
    /// laid-out `target` is brought to the view's middle (at most 0.9 of its
    /// height a step), else a step of the view's height (0.35 `.slow`, 0.6, 0.9 `.fast`).
    static func scroll(_ app: XCUIApplication, up: Bool = true, velocity: XCUIGestureVelocity = .default,
                       toward target: XCUIElement? = nil, swiping element: XCUIElement? = nil) {
        #if os(macOS)
        let view = scrollView(app, holding: target)
        guard let frame = (try? view.snapshot())?.frame, !frame.isEmpty else { return }
        let fraction: CGFloat = velocity == .slow ? 0.35 : velocity == .fast ? 0.9 : 0.6
        macScroll(view, by: macScrollDelta(view: frame, target: target, up: up, fraction: fraction))
        #else
        let view = element ?? app.windows.firstMatch
        up ? view.swipeUp(velocity: velocity) : view.swipeDown(velocity: velocity)
        #endif
    }

    /// A short drag from `start` to `end` that scrolls `view`. iOS: exactly that drag
    /// (`press(forDuration: 0.05, thenDragTo:)`, or with `velocity` and held `hold` at the end).
    /// macOS: a pressed drag is a click there (MacInput: it would press the row under it, e.g.
    /// open a list row) and never scrolls, so `view` scrolls by the drag's own length instead
    /// (content moves up by as much as the drag goes up).
    static func dragScroll(_ view: XCUIElement, from start: XCUICoordinate, to end: XCUICoordinate,
                           velocity: XCUIGestureVelocity? = nil, hold: TimeInterval = 0) {
        #if os(macOS)
        macScroll(view, by: end.screenPoint.y - start.screenPoint.y)
        #else
        if let velocity {
            start.press(forDuration: 0.05, thenDragTo: end, withVelocity: velocity, thenHoldForDuration: hold)
        } else {
            start.press(forDuration: 0.05, thenDragTo: end)
        }
        #endif
    }

    #if os(macOS)
    /// Scrolls `view` as a finger's drag of `dy` points would (negative: the drag goes up, what is
    /// below comes into view; `scroll(byDeltaX:deltaY:)` takes the same sign, checked 2026-12-02
    /// in the tart guest). The scroll goes to the view's middle by coordinate, so a view whose
    /// hit point XCUITest cannot find (a pinned bar over it) still gets it.
    static func macScroll(_ view: XCUIElement, by dy: CGFloat) {
        guard dy != 0 else { return }
        view.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).scroll(byDeltaX: 0, deltaY: dy)
    }

    /// How far one `scroll` goes (`macScroll`'s `dy`): a laid-out `target` (a frame more than 2 pt
    /// each way: a List row out of sight has a stand-in at the screen's bottom, `hasLaidOutFrame`) and more than 4 pt off the view's middle is brought to it, at most 0.9 of
    /// the view's height a step; otherwise `fraction` of the view's height toward `up`.
    static func macScrollDelta(view: CGRect, target: XCUIElement?, up: Bool, fraction: CGFloat) -> CGFloat {
        let reach = view.height * 0.9
        if let f = target.flatMap({ try? $0.firstMatch.snapshot() })?.frame,
           f.width > 2, f.height > 2, f.minY.isFinite, f.maxY.isFinite {
            let off = f.midY - view.midY
            if abs(off) > 4 { return -min(reach, max(-reach, off)) }
        }
        let step = max(40, view.height * fraction)
        return up ? -step : step
    }

    /// The scroll view a macOS scroll goes to (see `scroll`). Every frame and identifier is read
    /// from a snapshot, which throws instead of failing the test when a sheet or a List row left
    /// the tree between two reads (f1's failure at this function, 2026-12-02); such an element
    /// is skipped.
    static func scrollView(_ app: XCUIApplication, holding target: XCUIElement? = nil) -> XCUIElement {
        func frame(_ e: XCUIElement) -> CGRect? {
            guard let f = (try? e.snapshot())?.frame, !f.isEmpty else { return nil }
            return f
        }
        // (firstMatch: a query by label can match several elements)
        if let target = target?.firstMatch, let id = (try? target.snapshot())?.identifier, !id.isEmpty {
            let holder = app.scrollViews.containing(.any, identifier: id).allElementsBoundByIndex
                .last { frame($0) != nil }
            if let holder { return holder }
        }
        // a popover (PR4b: a profile) is above every sheet and window
        let popovers = app.popovers.allElementsBoundByIndex.filter { frame($0) != nil }
        let sheets = app.sheets.allElementsBoundByIndex.filter { s in
            guard let snap = try? s.snapshot() else { return false }
            return snap.label != "alert" && !snap.frame.isEmpty
        }
        let root = popovers.last ?? sheets.last ?? auxWindow(app) ?? mainWindow(app)
        let views = root.scrollViews.allElementsBoundByIndex.compactMap { v in frame(v).map { (v, $0) } }
        return views.max { $0.1.width * $0.1.height < $1.1.width * $1.1.height }?.0 ?? root
    }

    /// The Game History, Settings, Admin or Stats window when one is open (Mac PR4: windows
    /// beside the main one, which `app.windows.firstMatch` would pick), in that order: a test
    /// that scrolls without a target means the panel it is working in, never the main room
    /// behind it. Game History first (it opens from Settings > Profile, over it), then Settings
    /// (the gear opens it on Profile), since it opens over the others.
    static func auxWindow(_ app: XCUIApplication) -> XCUIElement? {
        for w in [app.windows["gameHistory"], settingsWindow(app), app.windows["admin"], app.windows["stats"], app.windows["players"]] {
            if w.exists, let f = (try? w.snapshot())?.frame, !f.isEmpty { return w }
        }
        return nil
    }
    #else
    /// iOS: the application, queried for nothing (a drag on iOS goes by its own coordinates;
    /// `dragScroll` reads the view only on the Mac).
    static func scrollView(_ app: XCUIApplication, holding target: XCUIElement? = nil) -> XCUIElement { app }
    #endif

    /// From the main room: New Game, then its Tournament choice (owner 2026-11-26: the trophy
    /// opens the leaderboard now; creating a tournament is New Game's third choice).
    static func createTournament(_ app: XCUIApplication, timeout: TimeInterval = 5) {
        newGameButton(app).tap()
        let choice = newGameChoice(app, "tournament")
        // fail here, at the step that broke, not at a later wait for the tournament lobby
        XCTAssertTrue(choice.waitForExistence(timeout: timeout), "New Game's Tournament choice")
        choice.tap()
    }

    static func launch(_ fixture: String, extra: [String] = [], env: [String: String] = [:]) -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments = ["-uiFixture", fixture] + extra + macLaunchArguments
        app.launchEnvironment = env
        app.launch()
        return app
    }

    /// The system shows the vertical bar (the iPhone Duo closed, open in landscape, book pose:
    /// "ui.pose" ends "vbar <edge>"): the table's controls and my mic are bar items there.
    static func usesVerticalBar(_ app: XCUIApplication) -> Bool {
        let pose = probe(app, "ui.pose")
        return pose.contains(" vbar ") && !pose.hasSuffix("vbar -")
    }

    /// A click on a mic button: on a Mac toolbar's split mic (VoiceBarButton, a pop-up whose
    /// leading half is the mute toggle and trailing half its menu's chevron) the leading half;
    /// else a tap.
    static func clickMic(_ mic: XCUIElement) {
        #if os(macOS)
        if mic.elementType == .popUpButton || mic.elementType == .menuButton {
            mic.coordinate(withNormalizedOffset: CGVector(dx: 0.25, dy: 0.5)).click()
            return
        }
        #endif
        mic.tap()
    }

    /// Touch and hold my mic for the voice panel: on the felt the hold opens it, in the vertical
    /// bar it opens the mic's menu, whose "Voice panel…" opens it (VoiceBarButton). macOS: every
    /// window toolbar mic (VoiceBarButton: the table's `voice.bar`, the native game lobby's
    /// `lobby.mic`, the tournament lobby's `tournament.mic`) is a pull-down with no hold: a click
    /// on its chevron, then its "Voice Panel…" item (the Voice menu's name), opens the panel's
    /// popover (`openToolbarMicMenu`); a felt mic (my seat's row) opens it on the hold itself.
    static func holdForVoicePanel(_ app: XCUIApplication, _ mic: XCUIElement, duration: TimeInterval = 1.0) {
        #if os(macOS)
        if let bar = toolbarMic(app, holding: mic) {
            openToolbarMicMenu(app, bar)
            return
        }
        // the felt's mic: its hold opens the popover
        mic.press(forDuration: duration)
        if hasVoicePanel(app) { return }
        // the pull-down's item, in the window: never the menu bar's Voice > Voice Panel… (disabled
        // without a voice session, so a click on it opens nothing)
        let item = menuItem(app, "Voice Panel\u{2026}")
        if item.waitForExistence(timeout: 1.5) { item.click() }
        #else
        mic.press(forDuration: duration)
        let item = app.buttons["Voice panel\u{2026}"]
        if item.waitForExistence(timeout: 1.5) { item.tap() }
        #endif
    }

    #if os(macOS)
    /// The window toolbar's split mic that `mic` is or sits in (a query by the mic's words can
    /// match the split control's click half, an image button inside it), else nil (a felt mic).
    static func toolbarMic(_ app: XCUIApplication, holding mic: XCUIElement) -> XCUIElement? {
        if mic.elementType == .popUpButton { return mic }
        let bar = app.popUpButtons.matching(NSPredicate(format: "identifier IN %@",
                                                        ["lobby.mic", "voice.bar", "tournament.mic"])).firstMatch
        return bar.exists && bar.frame.insetBy(dx: -1, dy: -1).contains(mic.frame) ? bar : nil
    }

    /// Opens a toolbar mic's pull-down and picks "Voice Panel…". The menu is the chevron's (its own
    /// element on every toolbar mic: the table's, the game lobby's, the tournament lobby's), opened
    /// by a click, as a person opens it. A held press is no way in: the element's centre is the
    /// seam of the two segments, and on the chevron the menu opens at the mouse-down and closes at
    /// the mouse-up with nothing picked (the VM run vpop3's recording, 2026-12-04). The item is
    /// the window's (`menuItem`), never the menu bar's Voice > Voice Panel….
    static func openToolbarMicMenu(_ app: XCUIApplication, _ bar: XCUIElement) {
        bar.menuButtons.firstMatch.click()
        let item = menuItem(app, "Voice Panel\u{2026}")
        if item.waitForExistence(timeout: 2) { item.click() }
    }
    #endif

    // MARK: The voice panel: the iOS sheet, the Mac's popover (audit 2026-12-04, item 3)

    /// The open voice panel. iOS: the sheet's navigation bar "Voice Chat". macOS: the popover
    /// holding the panel (`voice.panel`, VoicePanelPopoverContent), never a sheet.
    static func voicePanel(_ app: XCUIApplication) -> XCUIElement {
        #if os(macOS)
        return app.popovers.containing(.any, identifier: "voice.panel").firstMatch
        #else
        return app.navigationBars["Voice Chat"]
        #endif
    }

    /// Whether the voice panel is up, polling up to `within` seconds. iOS: the sheet titled
    /// "Voice Chat" (`hasSheet`). macOS: its popover.
    static func hasVoicePanel(_ app: XCUIApplication, within: TimeInterval = 0) -> Bool {
        #if os(macOS)
        let panel = voicePanel(app)
        return within > 0 ? panel.waitForExistence(timeout: within) : panel.exists
        #else
        return hasSheet(app, "Voice Chat", within: within)
        #endif
    }

    /// Closes the voice panel and says whether it went. iOS: the sheet's close button
    /// (`voice.panel.close`, the system xmark; in the closed Duo's vertical bar). macOS: Esc (a
    /// popover has no Done; Esc or a click outside closes it).
    @discardableResult
    static func closeVoicePanel(_ app: XCUIApplication) -> Bool {
        let panel = voicePanel(app)
        #if os(macOS)
        app.typeKey(.escape, modifierFlags: [])
        #else
        app.buttons["voice.panel.close"].tap()
        #endif
        return panel.waitForNonExistence(timeout: 5)
    }

    static func probe(_ app: XCUIApplication, _ id: String) -> String {
        let e = app.descendants(matching: .any)[id]
        guard e.waitForExistence(timeout: 5) else { return "<no \(id)>" }
        return (e.value as? String) ?? "<nil>"
    }

    /// The table's zoom ("table.zoom", TableLayout.zoom): one scene unit is this many points.
    /// nil while the probe is missing or unparsable.
    static func tableZoom(_ app: XCUIApplication) -> CGFloat? {
        Double(probe(app, "table.zoom")).map { CGFloat($0) }
    }

    /// "466x678 0/0/34/84 topBar 70 fold - occlusions 0" -> (466, 678)
    static func windowSize(_ pose: String) -> CGSize? {
        let wh = pose.split(separator: " ").first?.split(separator: "x").compactMap { Double($0) } ?? []
        return wh.count == 2 ? CGSize(width: wh[0], height: wh[1]) : nil
    }

    static func insets(_ pose: String) -> (top: CGFloat, left: CGFloat, bottom: CGFloat, right: CGFloat)? {
        let parts = pose.split(separator: " ")
        guard parts.count > 1 else { return nil }
        let v = parts[1].split(separator: "/").compactMap { Double($0) }
        return v.count == 4 ? (v[0], v[1], v[2], v[3]) : nil
    }

    /// The Duo's poses by window size; anything else is "WxH".
    static func poseName(_ pose: String) -> String {
        guard let s = windowSize(pose) else { return "unknown" }
        switch (Int(s.width), Int(s.height)) {
        case (466, 678): return "closed"
        case (669, 951): return "open-portrait"
        case (951, 669): return "open-landscape"
        default: return "\(Int(s.width))x\(Int(s.height))"
        }
    }

    /// Waits for the probes to settle (the scene renders a frame after the view appears).
    static func settledState(_ app: XCUIApplication, timeout: TimeInterval = 5) -> String {
        var last = probe(app, "table.state")
        let deadline = Date().addingTimeInterval(timeout)
        while Date() < deadline {
            Thread.sleep(forTimeInterval: 0.5)
            let now = probe(app, "table.state")
            if now == last && now != "-" { return now }
            last = now
        }
        return last
    }
}

extension XCUIElementTypeQueryProvider {
    /// The segmented pickers under this element. iOS: segmented controls. macOS: a segmented
    /// SwiftUI Picker is a RadioGroup.
    var segmentedPickers: XCUIElementQuery {
        #if os(macOS)
        return radioGroups
        #else
        return segmentedControls
        #endif
    }

    /// A segmented picker's segments. iOS: its buttons. macOS: its RadioButtons.
    var segments: XCUIElementQuery {
        #if os(macOS)
        return radioButtons
        #else
        return buttons
        #endif
    }
}

extension XCUIElement {
    /// Whether this segment is the picked one. iOS: `isSelected`. macOS: a RadioButton is picked
    /// when its value is 1 (`isSelected` stays false).
    var isPickedSegment: Bool {
        #if os(macOS)
        return isSelected || (value as? NSNumber)?.intValue == 1
        #else
        return isSelected
        #endif
    }

    /// The element's value as text. iOS: the string value (`value as? String`). macOS: a
    /// switch (a CheckBox) and a radio button hold a number there; it reads as "0" / "1".
    var valueText: String? {
        #if os(macOS)
        if let n = value as? NSNumber, !(value is String) { return n.stringValue }
        #endif
        return value as? String
    }

    /// A DEBUG probe value the fixture tests read on an element. iOS: `value as? String`.
    /// macOS: the same where the element exposes it; a container (an AXGroup: the scorecard, the
    /// bid panel) exposes none there, so its copy in the 1x1 `<identifier>.value` text the app
    /// puts beside it (`macContainerValueProbe`).
    var probeValue: String? {
        #if os(macOS)
        if let v = value as? String, !v.isEmpty { return v }
        guard exists, !identifier.isEmpty else { return value as? String }
        let probe = XCUIApplication().descendants(matching: .any)[identifier + ".value"].firstMatch
        return probe.exists ? probe.value as? String : value as? String
        #else
        return value as? String
        #endif
    }

    /// The element's frame in its window's points, as the app's DEBUG probes ("ui.pose",
    /// "splash.logo", ...) give theirs. iOS: `frame` (the window is the screen). macOS: XCUITest's
    /// frames are the screen's, so `frame` less the app window's origin (40, 70 for the plan's
    /// launch, `Fixture.macLaunchArguments`), read from the main window (`Fixture.mainWindow`:
    /// the probes are its, and `windows.firstMatch` can be the Settings, Stats or Admin window).
    var windowFrame: CGRect {
        #if os(macOS)
        let origin = Fixture.mainWindow(XCUIApplication()).frame.origin
        return frame.offsetBy(dx: -origin.x, dy: -origin.y)
        #else
        return frame
        #endif
    }

    /// Whether the element has a frame where it is laid out. iOS: a non-empty frame (a lazy
    /// list's row out of sight is not built at all). macOS: a List row scrolled out of sight
    /// stays in the tree with a stand-in frame pinned to the screen's bottom edge (`{{0, 1200},
    /// {0, 0}}`, `{{-1, 1199}, {2, 2}}`), so also more than 2 pt each way and on a window of the
    /// app: the first window, else the main window, a popover, or the Settings, Admin or Stats
    /// window (PR4b: an element in a popover or in Settings can stand outside the main window).
    var hasLaidOutFrame: Bool {
        let f = frame
        #if os(macOS)
        guard !f.isEmpty, f.width > 2, f.height > 2 else { return false }
        let app = XCUIApplication()
        if app.windows.firstMatch.frame.intersects(f) { return true }
        let others = [Fixture.mainWindow(app), Fixture.settingsWindow(app), app.windows["admin"], app.windows["stats"],
                      app.windows["gameHistory"]]
            + app.popovers.allElementsBoundByIndex
        return others.contains { w in
            guard let g = (try? w.snapshot())?.frame, !g.isEmpty else { return false }
            return g.intersects(f)
        }
        #else
        return !f.isEmpty
        #endif
    }

    /// The words the element shows. iOS: its label. macOS: its label, or, where the Mac puts a
    /// SwiftUI Text's words elsewhere, its title (a MenuButton) or its value (a StaticText's text
    /// is its value there and its label is empty).
    var shownText: String {
        #if os(macOS)
        if !label.isEmpty { return label }
        if !title.isEmpty { return title }
        return value as? String ?? ""
        #else
        return label
        #endif
    }
}

#if os(iOS)
/// The device a UI test runs on, so the tests never name UIDevice, turn XCUIDevice or press
/// its Home button themselves (the platform rules, iOSClient/CLAUDE.md). The macOS half is
/// below.
extension Fixture {
    /// Nothing on iOS (the macOS half's hermetic window arguments).
    static let macLaunchArguments: [String] = []

    /// The run is on an iPad.
    static var isPad: Bool { UIDevice.current.userInterfaceIdiom == .pad }
    /// A sheet has an iPad page sheet's room: on iOS, the iPad.
    static var hasPageSheetRoom: Bool { isPad }
    /// The run is on an iPhone.
    static var isPhone: Bool { UIDevice.current.userInterfaceIdiom == .phone }

    typealias Orientation = UIDeviceOrientation

    /// Turns the simulator to `orientation`.
    static func setOrientation(_ orientation: Orientation) {
        XCUIDevice.shared.orientation = orientation
    }

    /// Presses the simulator's Home button (the app goes to the background).
    static func pressHome() {
        XCUIDevice.shared.press(.home)
    }
}
#endif

#if os(macOS)
/// The Mac (BABOnlineUI-macOS.xctestplan, in a VM only: MacUIGuard). A Mac is neither an iPad
/// nor an iPhone (it has the iPad's regular size classes, no haptics and no Home button), and its
/// window never turns.
///
/// The macOS 27 SDK's XCUIElement and XCUICoordinate already have `tap()`, `doubleTap()`,
/// `press(forDuration:)`, `press(forDuration:thenDragTo:…)`, `swipeUp()` / `swipeDown()` (with
/// and without a velocity) and `adjust(toNormalizedSliderPosition:)` (only tvOS lacks them;
/// XCUIElement.h), so the iOS-shaped calls compile unchanged. The taps and presses are touch
/// events there, which a VM cannot deliver: `MacInput` points them at the mouse's `click()`
/// family (the swipes are scrolls already). What macOS lacks is the device: `isPad` /
/// `isPhone`, `Orientation`, `setOrientation(_:)`, `pressHome()`.
extension Fixture {
    /// Every launch on the Mac: no restored window frame, and the window at 1180 x 820 (the iPad
    /// Air 11 landscape pane, MacWindow.standardSize) at a fixed origin (MacProbes), so
    /// window-relative checks repeat (plan "macOS UI tests" rule 4).
    static let macLaunchArguments = ["-ApplePersistenceIgnoreState", "YES", "-uiWindowSize", "1180x820"]

    /// Never on the Mac.
    static var isPad: Bool { false }
    /// The plan's 1180 x 820 window gives a sheet an iPad page sheet's room (a sheet about 700 pt
    /// wide): the Records cards side by side, never the phone's one-period picker.
    static var hasPageSheetRoom: Bool { true }
    /// Never on the Mac.
    static var isPhone: Bool { false }

    /// UIDeviceOrientation's cases and raw values, for the call sites' loops and messages.
    enum Orientation: Int {
        case unknown, portrait, portraitUpsideDown, landscapeLeft, landscapeRight, faceUp, faceDown

        var isLandscape: Bool { self == .landscapeLeft || self == .landscapeRight }
        var isPortrait: Bool { self == .portrait || self == .portraitUpsideDown }
    }

    /// Nothing: a Mac window does not rotate (the rotation suites skip on macOS: MacUIGuard).
    static func setOrientation(_ orientation: Orientation) {}

    /// The Mac's nearest gesture: Cmd-H hides the app. It is no background there (MacPresence
    /// keeps the socket, sound and mic for a hidden window), so the suites that need iOS's
    /// background skip on macOS (MacUIGuard.Reason.background).
    static func pressHome() {
        XCUIApplication().typeKey("h", modifierFlags: .command)
    }
}
#endif
