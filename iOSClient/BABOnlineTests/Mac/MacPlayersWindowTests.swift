#if os(macOS)
import XCTest
@testable import BAB_Online

/// The Mac's Players window (owner 2026-12-04, "the ui for online players doesn't feel like native
/// macOS design language"): what the list shows for each search phase, the words of its empty
/// states, which selection opens a profile, when the window stays open, and what the views must
/// keep, read from the checkout (the iOS Players sheet unchanged, the main room's toolbar opening
/// the window, the window's native pieces).
@MainActor
final class MacPlayersWindowTests: XCTestCase {
    private static let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
        .deletingLastPathComponent().deletingLastPathComponent()

    private func source(_ path: String) throws -> String {
        try String(contentsOf: Self.root.appendingPathComponent(path), encoding: .utf8)
    }

    private let online = ["ivy", "kim", "hal"]

    private func content(_ phase: PlayerSearchState.Phase, progress: Bool = false, online: [String]? = nil,
                         answered: String? = nil) -> PlayersWindowContent {
        PlayersWindowRules.content(phase: phase, showsProgress: progress, online: online ?? self.online, me: "ivy",
                                   cards: ["kim": "/avatar/kim?v=3"], answeredQuery: answered)
    }

    // MARK: Content

    func testAnEmptyFieldListsWhoIsOnlineWithTheirPicturesAndMine() {
        guard case .online(let rows) = content(.idle) else { return XCTFail("the online list") }
        XCTAssertEqual(rows.map(\.username), ["ivy", "kim", "hal"], "the server's order")
        XCTAssertEqual(rows.map(\.isMe), [true, false, false], "my own row, marked")
        XCTAssertEqual(rows.map(\.pictureKey), [nil, "/avatar/kim?v=3", nil], "a known card's picture, else the initial")
        XCTAssertTrue(rows.allSatisfy(\.inOnlineList))
        XCTAssertFalse(rows.contains(where: PlayersWindowRules.showsOnlineDot), "no dot in the online list: everyone there is")
        XCTAssertEqual(PlayersWindowRules.onlineHeader(rows.count), "Online now \u{00B7} 3", "the iOS sheet's header")
    }

    func testNobodyOnlineIsAnEmptyStateNotAnEmptySection() {
        XCTAssertEqual(content(.idle, online: []), .noOneOnline)
        XCTAssertEqual(content(.idle, online: ["", ""]), .noOneOnline, "names the list drops")
    }

    func testTheSpinnerOnlyAfterTheSearchHasWaited() {
        XCTAssertEqual(content(.searching), .waiting, "a quick reply never flashes a spinner")
        XCTAssertEqual(content(.searching, progress: true), .searching)
    }

    func testResultsCarryTheOnlineDotAndMyName() {
        let results = [PlayerSearchResult(username: "kim", pictureKey: "5"), PlayerSearchResult(username: "kimberly", pictureKey: "6"),
                       PlayerSearchResult(username: "ivy", pictureKey: "31")]
        guard case .results(let rows) = content(.results(results), answered: "ki") else { return XCTFail("results") }
        XCTAssertEqual(rows.map(\.username), ["kim", "kimberly", "ivy"])
        XCTAssertEqual(rows.map(PlayersWindowRules.showsOnlineDot), [true, false, true], "online results get the dot")
        XCTAssertEqual(rows.map(\.isMe), [false, false, true])
        XCTAssertEqual(rows.map(\.spokenLabel), ["kim, online", "kimberly", "ivy, you, online"])
        XCTAssertFalse(rows.contains(where: \.inOnlineList))
    }

    func testNoResultsNamesTheQuery() {
        XCTAssertEqual(content(.results([]), answered: "zzz"), .noResults(query: "zzz"))
        XCTAssertEqual(PlayersWindowRules.noResultsTitle, "No Players Found")
        XCTAssertEqual(PlayersWindowRules.noResultsDescription(query: "zzz"), "No username matches \u{201C}zzz\u{201D}.")
        XCTAssertEqual(PlayersWindowRules.noResultsDescription(query: ""), "No username matches.", "never empty quotes")
    }

    /// Review of the window: an empty answer stays up while the next query waits (the debounce,
    /// the round trip), and the field already holds that next query. The description names the
    /// query that came back empty, never the field, until the next answer replaces it.
    func testNoResultsNamesTheAnsweredQueryNotTheFieldWhileTheNextOneWaits() {
        let state = PlayerSearchState()
        var sent: [String] = []
        var due: [() -> Void] = []
        state.send = { sent.append($0) }
        state.isConnected = { true }
        // the debounce waits until run below; the spinner's and the answer's timers never fire
        state.schedule = { [debounce = state.debounce] delay, work in
            if delay == debounce { due.append(work) }
            return {}
        }
        func now() -> PlayersWindowContent {
            PlayersWindowRules.content(phase: state.phase, showsProgress: state.showsProgress, online: online, me: "ivy",
                                       cards: state.cards, answeredQuery: state.answeredQuery)
        }
        state.setText(" zzz ")
        due.removeAll(); state.submit()
        XCTAssertEqual(sent, ["zzz"])
        state.apply(response: ["success": true, "query": "zzz", "players": []])
        XCTAssertEqual(now(), .noResults(query: "zzz"))
        // deleting back to "k": the empty answer stays up while "k" waits, still about "zzz"
        state.setText("k")
        XCTAssertEqual(state.text, "k")
        XCTAssertEqual(now(), .noResults(query: "zzz"), "the answered query, not the field's \"k\"")
        due.forEach { $0() }
        XCTAssertEqual(sent, ["zzz", "k"])
        XCTAssertEqual(now(), .noResults(query: "zzz"), "sent, not yet answered")
        state.apply(response: ["success": true, "query": "k", "players": [["username": "kim", "profilePic": 5]]])
        guard case .results(let rows) = now() else { return XCTFail("kim: \(now())") }
        XCTAssertEqual(rows.map(\.username), ["kim"])
        // a query too long for any username is answered here: it names that query
        state.setText(String(repeating: "q", count: PlayerSearchState.maxQueryLength + 1))
        due.removeAll(); state.submit()
        XCTAssertEqual(now(), .noResults(query: String(repeating: "q", count: PlayerSearchState.maxQueryLength + 1)))
        state.setText("")
        XCTAssertNil(state.answeredQuery, "cleared with the field")
    }

    func testTheQuietLinesAreTheEmptyStatesDescriptions() {
        for line in [PlayerSearchState.offlineLine, PlayerSearchState.noAnswerLine, PlayerSearchState.rateLimitedLine] {
            XCTAssertEqual(content(.unavailable(line)), .unavailable(line), "the line itself, never an alert")
        }
        XCTAssertEqual(PlayersWindowRules.unavailableTitle(PlayerSearchState.offlineLine), "Not Connected")
        XCTAssertEqual(PlayersWindowRules.unavailableTitle(PlayerSearchState.noAnswerLine), "Search Unavailable")
        XCTAssertEqual(PlayersWindowRules.unavailableTitle(PlayerSearchState.rateLimitedLine), "Search Unavailable")
        XCTAssertEqual(PlayersWindowRules.unavailableSymbol(PlayerSearchState.offlineLine), "wifi.slash")
        XCTAssertEqual(PlayersWindowRules.unavailableSymbol(PlayerSearchState.rateLimitedLine), "hourglass")
        XCTAssertEqual(PlayersWindowRules.unavailableSymbol(PlayerSearchState.noAnswerLine), "magnifyingglass")
    }

    /// The window reads PlayerSearchState as the sheet does: a real search through the state's own
    /// closures lands in the window's content (offline, then results, then cleared).
    func testTheStatesPhasesReachTheWindow() {
        let state = PlayerSearchState()
        var sent: [String] = []
        var connected = false
        state.send = { sent.append($0) }
        state.isConnected = { connected }
        // the debounce runs at once; the spinner's and the answer's timers never fire here
        state.schedule = { [debounce = state.debounce] delay, work in
            if delay == debounce { work() }
            return {}
        }
        func now() -> PlayersWindowContent {
            PlayersWindowRules.content(phase: state.phase, showsProgress: state.showsProgress, online: online, me: "ivy",
                                       cards: state.cards, answeredQuery: state.answeredQuery)
        }
        state.setText("kim")
        XCTAssertEqual(now(), .unavailable(PlayerSearchState.offlineLine), "offline: the quiet line, nothing sent")
        XCTAssertTrue(sent.isEmpty)
        connected = true
        state.setText("kimb")
        XCTAssertEqual(sent, ["kimb"])
        state.apply(response: ["success": true, "query": "kimb", "players": [["username": "kimberly", "profilePic": 6]]])
        guard case .results(let rows) = now() else { return XCTFail("results: \(now())") }
        XCTAssertEqual(rows.map(\.username), ["kimberly"])
        state.setText("")
        guard case .online = now() else { return XCTFail("cleared: the online list") }
    }

    // MARK: Opening a profile

    func testExactlyOneSelectedRowOpensItsProfile() {
        XCTAssertEqual(PlayersWindowRules.profileTarget(["kim"]), ProfileTarget(username: "kim"))
        XCTAssertEqual(PlayersWindowRules.profileTarget(["ivy"]), ProfileTarget(username: "ivy"), "mine too, as others see it")
        XCTAssertNil(PlayersWindowRules.profileTarget([]), "the list's empty area: no menu item")
        XCTAssertNil(PlayersWindowRules.profileTarget(["kim", "hal"]))
        XCTAssertNil(PlayersWindowRules.profileTarget([""]))
        XCTAssertEqual(PlayersWindowRules.viewProfile, "View Profile")
    }

    /// The profile is the window's inspector (2026-12-04): it shows the selected row's player
    /// while that row is listed; when the row leaves the list (the player signs out, the search
    /// moves on) the selection goes, so the inspector says No Selection and never brings that
    /// player back unasked when the name returns.
    func testTheInspectorFollowsTheSelectionWhileItsRowIsListed() {
        XCTAssertEqual(PlayersWindowRules.keptSelection("kim", in: content(.idle)), "kim", "still listed")
        XCTAssertEqual(PlayersWindowRules.inspected("kim", in: content(.idle)), .player("kim"))
        XCTAssertEqual(PlayersWindowRules.inspected("hal", in: content(.idle)), .player("hal"), "another selection, another player")
        XCTAssertEqual(PlayersWindowRules.inspected("ivy", in: content(.idle)), .player("ivy"), "my own row too")
        XCTAssertNil(PlayersWindowRules.keptSelection("kim", in: content(.idle, online: ["ivy", "hal"])), "kim signed out")
        XCTAssertEqual(PlayersWindowRules.inspected("kim", in: content(.idle, online: ["ivy", "hal"])), .noSelection)
        XCTAssertNil(PlayersWindowRules.keptSelection("kim", in: content(.idle, online: [])), "nobody listed")
        let results = content(.results([PlayerSearchResult(username: "kim", pictureKey: "5")]), answered: "ki")
        XCTAssertEqual(PlayersWindowRules.keptSelection("kim", in: results), "kim", "kim among the results")
        XCTAssertNil(PlayersWindowRules.keptSelection("hal", in: results), "hal is not")
        for rowless in [content(.searching), content(.searching, progress: true), content(.results([]), answered: "zz"),
                        content(.unavailable(PlayerSearchState.offlineLine))] {
            XCTAssertNil(PlayersWindowRules.keptSelection("kim", in: rowless), "\(rowless)")
            XCTAssertEqual(PlayersWindowRules.inspected("kim", in: rowless), .noSelection, "\(rowless)")
        }
        XCTAssertNil(PlayersWindowRules.keptSelection(nil, in: content(.idle)))
        XCTAssertEqual(PlayersWindowRules.inspected(nil, in: content(.idle)), .noSelection, "nothing selected: No Selection")
        // and the window applies it whenever what it lists changes, and shows the selection
        let window = (try? source("BABOnline/Views/MainRoom/PlayersWindow+macOS.swift")) ?? ""
        XCTAssertTrue(window.contains(".onChange(of: content) { _, now in"))
        XCTAssertTrue(window.contains("PlayersWindowRules.keptSelection(selection, in: now)"))
        XCTAssertTrue(window.contains("MacProfileInspector(subject: PlayersWindowRules.inspected(selection, in: content), entry: .playersWindow)"))
    }

    // MARK: The window

    func testTheWindowLivesInTheMainRoomOnly() {
        XCTAssertTrue(MacAuxWindowRules.playersStaysOpen(screen: .mainRoom))
        for screen in [AppState.Screen.signIn, .register, .gameLobby, .tournamentLobby, .game] {
            XCTAssertFalse(MacAuxWindowRules.playersStaysOpen(screen: screen), "\(screen): the online list goes stale there")
        }
        XCTAssertEqual(MacWindowID.players, "players")
        XCTAssertGreaterThanOrEqual(PlayersWindowRules.defaultSize.width, PlayersWindowRules.minSize.width)
        XCTAssertGreaterThanOrEqual(PlayersWindowRules.defaultSize.height, PlayersWindowRules.minSize.height)
        // review: never narrower than the width the VM showed the title fitting beside the
        // focused search field (at 440 pt it read "Pl..." with an overflow chevron)
        XCTAssertGreaterThanOrEqual(PlayersWindowRules.minSize.width, 520)
    }

    func testTheWindowIsBuiltFromSystemPieces() throws {
        let window = try source("BABOnline/Views/MainRoom/PlayersWindow+macOS.swift")
        for piece in [".searchable(text: text, placement: .toolbar, prompt: PlayersSheet.prompt)", "List(selection: $selection)",
                      ".listStyle(.inset)", ".contextMenu(forSelectionType: String.self)", "primaryAction:", ".onKeyPress(.return)",
                      "ContentUnavailableView", ".macTray(isPresented: $showsProfile, width: MacProfileLayout.inspectorIdeal)",
                      "MacProfileInspectorToggle(isPresented: $showsProfile)",
                      "search.sheetOpened(online:", "search.onlineChanged(online)", "search.sessionRestored()", "search.reset()",
                      "search.submit()", "\"players.onlineHeader\"", "\"online.\\(row.username)\"", "\"players.result.\\(row.username)\"",
                      "\"players.searching\"", "\"players.noResults\"", "\"players.unavailable\"", "PlayerCardsProbe.Dots"] {
            XCTAssertTrue(window.contains(piece), piece)
        }
        // no felt or iOS chrome: no Theme colours, no Done button, no chevron, no custom row ground
        for chrome in ["Theme.", "\"Done\"", "chevron.right", "listRowBackground", "scrollContentBackground", "MacSearchField",
                       ".profilePopover("] {
            XCTAssertFalse(window.contains(chrome), chrome)
        }
        let scenes = try source("BABOnline/App/MacAuxWindows.swift")
        XCTAssertTrue(scenes.contains("Window(PlayersWindowRules.title, id: MacWindowID.players)"))
        XCTAssertTrue(scenes.contains("PlayersWindowView()"))
    }

    func testTheToolbarOpensTheWindowAndIOSKeepsTheSheet() throws {
        let main = try source("BABOnline/Views/MainRoom/MainRoomView.swift")
        XCTAssertTrue(main.contains("Button { openWindow(id: MacWindowID.players) } label: {"), "the toolbar's count opens the window")
        XCTAssertTrue(main.contains(".sheet(isPresented: $showOnlineUsers) {"), "iOS's sheet")
        XCTAssertTrue(main.contains("Button(action: { showOnlineUsers = true }) {"), "iOS's header and bar keep the sheet")
        let sheet = try source("BABOnline/Views/MainRoom/PlayersSheet.swift")
        XCTAssertTrue(sheet.contains(".searchable(text: text, placement: .barDrawer, prompt: Self.prompt)"), "iOS's search field")
    }
}
#endif
