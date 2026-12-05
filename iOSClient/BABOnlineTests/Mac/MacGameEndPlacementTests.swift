#if os(macOS)
import XCTest
import SwiftUI
import AppKit
@testable import BAB_Online

/// The Mac's results inside the kept window (the Mac native-design audit's item 1, 2026-12-04:
/// "Keep the window intact when a game ends ... show the results over the table area only, the way
/// the draw already does. Keep the chat, the mic and the toolbar. Make Return to Lobby a standard
/// default button so Return triggers it."): the placement rule, the menus and the subtitle under
/// the results, the default button's key, the closed chat field, and the game screen at the
/// `game-end` fixture hosted off screen with the inspector beside the results.
@MainActor
final class MacGameEndPlacementTests: XCTestCase {

    /// The fixture seeding sets two app-wide values (signed in, the fixture's avatars): each test
    /// that seeds puts them back.
    private var savedSessionReady = false
    private var savedAvatarLoader: AvatarLoading?

    override func setUp() {
        super.setUp()
        savedSessionReady = SocketService.shared.isSessionReady
        savedAvatarLoader = OpponentHandNode.avatarLoader
    }

    override func tearDown() {
        SocketService.shared.isSessionReady = savedSessionReady
        if let savedAvatarLoader { OpponentHandNode.avatarLoader = savedAvatarLoader }
        super.tearDown()
    }

    // MARK: - The placement rule

    func testTheMacPutsTheResultsOverTheTablePane() {
        XCTAssertEqual(GameEndPlacement.platform, .tablePane)
    }

    func testTheResultsAreUpOnlyOnceTheGameEndedWithItsResults() {
        XCTAssertTrue(GameEndPlacement.resultsUp(phase: .ended, hasResults: true))
        XCTAssertFalse(GameEndPlacement.resultsUp(phase: .ended, hasResults: false), "gameEnd still in the seq gate")
        XCTAssertFalse(GameEndPlacement.resultsUp(phase: .playing, hasResults: true))
        XCTAssertFalse(GameEndPlacement.resultsUp(phase: .draw, hasResults: false))
    }

    func testTheTableChromeStaysUnderResultsOverTheTablePaneOnly() {
        // at the table and its draw, in either place
        for place in [GameEndPlacement.window, .tablePane] {
            XCTAssertTrue(GameEndPlacement.keepsTableChrome(inGame: true, resultsUp: false, placement: place))
            XCTAssertFalse(GameEndPlacement.keepsTableChrome(inGame: false, resultsUp: false, placement: place))
        }
        // the results: the Mac keeps the toolbar, the mic and the inspector; iOS's cover the window
        XCTAssertTrue(GameEndPlacement.keepsTableChrome(inGame: false, resultsUp: true, placement: .tablePane))
        XCTAssertFalse(GameEndPlacement.keepsTableChrome(inGame: false, resultsUp: true, placement: .window))
        XCTAssertTrue(GameEndPlacement.keepsTableChrome(inGame: false, resultsUp: true), "the Mac's own placement")
    }

    func testExitIsTheResultsWayOutOnTheMac() {
        XCTAssertFalse(GameEndPlacement.exitReturns(resultsUp: false), "at the table Exit is the Leave flow")
        XCTAssertTrue(GameEndPlacement.exitReturns(resultsUp: true, placement: .tablePane))
        XCTAssertTrue(GameEndPlacement.exitReturns(resultsUp: true), "the Mac's own placement")
        XCTAssertFalse(GameEndPlacement.exitReturns(resultsUp: true, placement: .window),
                       "iOS shows no bar Exit under its results; its Leave flow is unchanged")
        XCTAssertEqual(GameEndPlacement.returnTitle(inTournament: false), "Return to Lobby")
        XCTAssertEqual(GameEndPlacement.returnTitle(inTournament: true), "Return to Tournament")
    }

    // MARK: - Return

    func testReturnIsTheResultsButtonUnlessATextFieldHasTheKeys() {
        XCTAssertEqual(GameEndKeys.primaryShortcut(editingText: false), .defaultAction)
        XCTAssertNil(GameEndKeys.primaryShortcut(editingText: true), "Return in a text field is the field's")
        XCTAssertEqual(GameEndPrimaryButton.help("Return to Lobby"), "Return to Lobby (\u{21A9})")
    }

    func testTheClosedChatSaysTheGameEndedAndChatIsClosed() {
        XCTAssertEqual(GameEndKeys.chatClosedNote, "The game has ended. Chat is closed.")
        XCTAssertEqual(GameEndKeys.gameOverLine, "Game over")
        for words in [GameEndKeys.chatClosedNote, GameEndKeys.gameOverLine, GameEndPlacement.returnTitle(inTournament: false),
                      GameEndPlacement.returnTitle(inTournament: true)] {
            XCTAssertFalse(words.lowercased().contains("tap"), "Mac words never say tap")
        }
    }

    // MARK: - Menus and the window's subtitle

    private func table(inGame: Bool, returnTitle: String? = nil) -> TableCommands {
        TableCommands(inGame: inGame, drawing: false, resultsReturnTitle: returnTitle, showsAssistAsk: false,
                      showsAssistBarItem: false, tutorialShowsOn: false, tutorialWaits: false, tutorialNeedsConfirm: false,
                      zoom: nil, ask: {}, toggleTutorial: {}, leave: {}, voicePanel: {})
    }

    private func enablement(_ t: TableCommands, editing: Bool = false, chatShown: Bool? = nil) -> CommandsEnablement {
        CommandsEnablement.of(.init(app: AppCommandState(screen: .game, signedIn: true), canSendMainRoomActions: true,
                                    lobby: nil, table: t,
                                    inspector: chatShown.map { InspectorCommand(isOpen: true, enabled: $0, toggle: {}) },
                                    voiceActive: true, muted: false, editingText: editing, zoomCeiling: .automatic))
    }

    func testUnderTheResultsTheChatStaysOfferedAndExitIsReturnToLobby() {
        // GameContainerView enables the inspector command by GameEndPlacement.keepsTableChrome
        XCTAssertTrue(GameEndPlacement.keepsTableChrome(inGame: false, resultsUp: true) || GameEndPlacement.platform != .tablePane,
                      "the Mac keeps the window's chrome under the results")
        let e = enablement(table(inGame: false, returnTitle: "Return to Lobby"), chatShown: true)
        XCTAssertTrue(e.inspector, "View > Hide Chat (Opt-Cmd-I) still works under the results")
        XCTAssertEqual(e.inspectorTitle, MacChatInspectorPlace.label(open: true))
        // the way out by the menu bar too, under the card's name (the audit's review, 2026-12-04)
        XCTAssertTrue(e.leave, "Game > Return to Lobby under the results")
        XCTAssertEqual(e.leaveTitle, "Return to Lobby")
        XCTAssertEqual(e.leaveFrom, .table)
        XCTAssertFalse(enablement(table(inGame: false, returnTitle: "Return to Lobby"), editing: true).leave,
                       "Cmd-Delete stays the chat field's while it has the keys")
        let tournament = enablement(table(inGame: false, returnTitle: "Return to Tournament"))
        XCTAssertTrue(tournament.leave)
        XCTAssertEqual(tournament.leaveTitle, "Return to Tournament")
        // at the table it is still Exit Game… (its alert)
        let seated = enablement(table(inGame: true))
        XCTAssertTrue(seated.leave)
        XCTAssertEqual(seated.leaveTitle, CommandsEnablement.exitGameTitle)
        XCTAssertFalse(e.askBot)
        XCTAssertFalse(e.tutorial)
        XCTAssertTrue(e.mute, "the mic stays")
        XCTAssertTrue(e.voicePanel)
        // a table that is gone (no results kept) offers no way out, as before
        let gone = enablement(table(inGame: false))
        XCTAssertFalse(gone.leave)
    }

    func testTheTablesCommandsKnowTheResultsFromTheStore() {
        let (ended, _, _) = PreviewFixtures.make("game-end")
        let atEnd = TableCommands(gameState: ended, inGame: false, zoom: nil, ask: {}, toggleTutorial: {},
                                  leave: {}, voicePanel: nil)
        XCTAssertEqual(atEnd.resultsReturnTitle, "Return to Lobby", "Game > Exit Game\u{2026} reads as the card's button")
        let (tournamentEnd, _, _) = PreviewFixtures.make("game-end-tournament")
        let atTournamentEnd = TableCommands(gameState: tournamentEnd, inGame: false, zoom: nil, ask: {},
                                            toggleTutorial: {}, leave: {}, voicePanel: nil)
        XCTAssertEqual(atTournamentEnd.resultsReturnTitle, "Return to Tournament")
        XCTAssertFalse(ended.showsAssistBarItem, "Ask a bot and the tutorial's switch leave the toolbar at the end")
        let (playing, _, _) = PreviewFixtures.make("trick-mid-lead3")
        let mid = TableCommands(gameState: playing, inGame: true, zoom: nil, ask: {}, toggleTutorial: {},
                                leave: {}, voicePanel: nil)
        XCTAssertNil(mid.resultsReturnTitle, "at the table: Exit Game\u{2026}")
    }

    func testTheSubtitleSaysGameOverUnderTheResults() {
        XCTAssertEqual(MacWindowSubtitle.text(screen: .game, hand: 13, trump: nil, gameOver: true), "Game over")
        XCTAssertEqual(MacWindowSubtitle.text(screen: .game, hand: 13, trump: nil), "Hand 13")
        XCTAssertEqual(MacWindowSubtitle.text(screen: .gameLobby, gameOver: true), "", "only the table has a subtitle")
    }

    // MARK: - The game screen at the results, hosted off screen

    /// The pixel at (x, y) in points (y down) as 0...255 RGB.
    private func rgb(_ rep: NSBitmapImageRep, _ x: CGFloat, _ y: CGFloat, scale: CGFloat) -> [Int] {
        guard let c = rep.colorAt(x: Int(x * scale), y: Int(y * scale))?.usingColorSpace(.deviceRGB) else { return [0, 0, 0] }
        return [c.redComponent, c.greenComponent, c.blueComponent].map { Int(($0 * 255).rounded()) }
    }

    private func near(_ a: [Int], _ b: [Int], _ tolerance: Int = 6) -> Bool {
        zip(a, b).allSatisfy { abs($0 - $1) <= tolerance }
    }

    /// The `game-end` fixture's game screen in a 1400 x 900 window (room for the inspector), drawn
    /// as the key window would (`controlActiveState`; the test window is never key) to
    /// `mac-game-end.png` in `BAB_SETTINGS_SHEET` (else the temporary folder). SwiftUI builds no
    /// accessibility tree for an off-screen window that no assistive app asked about, so the
    /// placement is read from the pixels: the results card is centred in the table pane (the
    /// window less the 300 pt inspector), not in the window, and ends left of the inspector; the
    /// card's Return to Lobby is the accent's blue (the default button) below it. The window kept
    /// as a whole (toolbar, Return, typing) is MacGameEndUITests' in the VM.
    func testTheResultsSitInTheTablePaneBesideTheInspector() throws {
        let defaults = UserDefaults.standard
        let keys = ["macInspectorClosed", "macInspectorOpenedWithoutRoom"]
        let saved = keys.map { defaults.object(forKey: $0) }
        defer { for (k, v) in zip(keys, saved) { defaults.set(v, forKey: k) } }
        defaults.set(false, forKey: "macInspectorClosed")
        defaults.set(false, forKey: "macInspectorOpenedWithoutRoom")

        let graph = AppGraph()
        UIFixture.seed(fixture: "game-end", graph.gameState, graph.appState, mainRoom: graph.mainRoomState,
                       lobby: graph.lobbyState, tournament: graph.tournamentState, auth: graph.authState)
        XCTAssertTrue(GameEndPlacement.resultsUp(phase: graph.gameState.phase, hasResults: graph.gameState.gameEndData != nil),
                      "the fixture's results")
        let size = CGSize(width: 1400, height: 900)
        let window = TestWindow(size: size)
        defer { window.hide() }
        window.host(GameContainerView().inject(graph).environment(\.lobbyStateLink, LobbyStateLink(state: graph.lobbyState))
            .environment(\.controlActiveState, .key)
            .frame(width: size.width, height: size.height).preferredColorScheme(.dark))
        window.show()
        window.layout()
        RunLoop.main.run(until: Date().addingTimeInterval(0.8))

        let folder = ProcessInfo.processInfo.environment["BAB_SETTINGS_SHEET"] ?? NSTemporaryDirectory()
        try FileManager.default.createDirectory(atPath: folder, withIntermediateDirectories: true)
        let image = window.snapshot()
        let png = try XCTUnwrap(PlatformImage(cgImage: image, scale: window.scale).pngData())
        let url = URL(fileURLWithPath: folder).appendingPathComponent("mac-game-end.png")
        try png.write(to: url)
        print("[GameEnd] -> \(url.path)")

        let rep = NSBitmapImageRep(cgImage: image)
        let k = window.scale
        let paneWidth = size.width - MacInspectorState.width
        let midX = paneWidth / 2
        // down the pane's middle from the top: the felt, then the card's top edge
        let felt = rgb(rep, midX, 4, scale: k)
        let top = try XCTUnwrap(stride(from: CGFloat(4), to: size.height / 2, by: 1).first { !near(rgb(rep, midX, $0, scale: k), felt, 10) },
                                "the results card in the middle of the table pane")
        // a row just inside the card (clear of its corner radius and above its content)
        let rowY = top + 20
        let card = rgb(rep, midX, rowY, scale: k)
        func edge(_ step: CGFloat) -> CGFloat {
            var x = midX
            while x + step > 0, x + step < size.width, near(rgb(rep, x + step, rowY, scale: k), card) { x += step }
            return x
        }
        let left = edge(-1), right = edge(1)
        print("[GameEnd] card \(left)...\(right) at y \(rowY), pane width \(paneWidth)")
        XCTAssertGreaterThan(right - left, 300, "a card, not a line")
        XCTAssertEqual((left + right) / 2, midX, accuracy: 3,
                       "centred in the table pane (\(midX)), not the window (\(size.width / 2)): the inspector is open beside it")
        XCTAssertLessThan(right, paneWidth, "the results end left of the inspector")

        // the default button: a run of the accent's blue across the card's middle, below its top
        let blue = stride(from: rowY, to: size.height - 4, by: 2).contains { y in
            let c = rgb(rep, midX, y, scale: k)
            return c[2] > 150 && c[2] > c[0] + 60 && c[2] > c[1] + 20
        }
        XCTAssertTrue(blue, "Return to Lobby is the window's blue default button")
    }
}
#endif
