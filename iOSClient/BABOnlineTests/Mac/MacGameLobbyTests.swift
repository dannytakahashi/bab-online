#if os(macOS)
import XCTest
@testable import BAB_Online

/// The Mac's native game lobby (2026-12-04; owner: "I think this page could also be given some
/// native macOS design thought? at least the ready button doesn't need to be so far toward the
/// bottom?"): the Ready button's three forms, a row's secondary words and their ids, the empty
/// seats, the header probe, the toolbar mic's words, and what the views must keep, read from the
/// checkout (no felt, no slab, no custom header on the Mac; iOS's layout untouched).
@MainActor
final class MacGameLobbyTests: XCTestCase {
    private static let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
        .deletingLastPathComponent().deletingLastPathComponent()

    private func source(_ path: String) throws -> String {
        try String(contentsOf: Self.root.appendingPathComponent(path), encoding: .utf8)
    }

    private func player(_ name: String, ready: Bool = false, bot: Bool = false, returning: Bool = false,
                        onResults: Bool = false) -> LobbyPlayer {
        LobbyPlayer(id: bot ? "bot:\(name)" : "sid-\(name)", username: name, pic: nil, isReady: ready, isBot: bot,
                    returning: returning, onResults: onResults)
    }

    // MARK: - Ready

    func testTheReadyButtonsThreeForms() {
        typealias R = MacLobbyRules.ReadyButton
        XCTAssertEqual(R.of(isReady: false, watchesOnly: false), .ready)
        XCTAssertEqual(R.of(isReady: true, watchesOnly: false), .unready)
        XCTAssertEqual(R.of(isReady: false, watchesOnly: true), .tableFull)
        // the iOS button's words, which the UI tests and the Game menu read
        XCTAssertEqual(R.ready.title, "Ready")
        XCTAssertEqual(R.unready.title, "Unready")
        XCTAssertEqual(R.tableFull.title, "Table full \u{2014} you'll watch")
        XCTAssertEqual(R.tableFull.title, VoiceCopy.tableFull)
        // only Ready is the default button (Return): a Return never unreadies
        XCTAssertTrue(R.ready.isDefault)
        XCTAssertFalse(R.unready.isDefault)
        XCTAssertFalse(R.tableFull.isDefault)
    }

    // MARK: - A row's secondary line

    private func notes(_ p: LobbyPlayer, me: Bool = false, host: Bool = false, reconnecting: Bool = false,
                       status: LobbySeatStatus? = nil) -> [MacLobbyRules.Note] {
        MacLobbyRules.notes(p, isCurrentUser: me, isHost: host, isReconnecting: reconnecting, status: status)
    }

    func testMyRowSaysYouAndHost() {
        let n = notes(player("ivy"), me: true, host: true)
        XCTAssertEqual(n.map(\.text), ["You", "Host"])
        XCTAssertEqual(n.map(\.id), [nil, "lobby.host"])
    }

    func testABotSaysBotAndItsStatus() {
        let n = notes(player("🤖 Bot", bot: true), status: .sittingOut)
        XCTAssertEqual(n.map(\.text), ["Bot", "Sitting out"])
        XCTAssertEqual(n.last?.id, "lobby.status.🤖 Bot")
        XCTAssertFalse(n.last?.positive ?? true)
    }

    func testPlayingIsTheGreenStatus() {
        let n = notes(player("kim", ready: true), status: .playing)
        XCTAssertEqual(n, [MacLobbyRules.Note(text: "Playing", id: "lobby.status.kim", positive: true)])
        XCTAssertEqual(notes(player("max"), status: .willWatch).map(\.text), ["Will watch"])
    }

    func testAHeldRowsWordsComeFirstAsOnIOS() {
        // a play-again hold is also reconnecting: Not back yet wins
        XCTAssertEqual(notes(player("ivy", returning: true), reconnecting: true, status: .playing).map(\.id), ["lobby.returning"])
        XCTAssertEqual(notes(player("hal"), reconnecting: true, status: .playing).map(\.text), ["Reconnecting\u{2026}"])
        XCTAssertEqual(notes(player("hal"), reconnecting: true).map(\.id), ["lobby.reconnecting"])
        XCTAssertEqual(notes(player("kim", onResults: true)).map(\.text), [PlayAgainCopy.stillOnResults])
        XCTAssertEqual(notes(player("kim", onResults: true)).map(\.id), ["lobby.onResults"])
        // never on my own row, a ready row or a bot
        XCTAssertTrue(notes(player("ivy", onResults: true), me: true).filter { $0.id == "lobby.onResults" }.isEmpty)
        XCTAssertTrue(notes(player("kim", ready: true, onResults: true)).isEmpty)
    }

    func testAPlainRowHasNoSecondaryLine() {
        XCTAssertTrue(notes(player("kim")).isEmpty)
    }

    func testNamesNeverTeamNumbers() {
        let all = [notes(player("ivy"), me: true, host: true), notes(player("🤖 Bot", bot: true), status: .sittingOut),
                   notes(player("kim"), status: .playing), notes(player("max"), status: .willWatch),
                   notes(player("ivy", returning: true)), notes(player("hal"), reconnecting: true)]
        for text in all.flatMap({ $0 }).map(\.text) {
            for banned in ["Team", "T1", "T2", "Your Team", "Opponents"] {
                XCTAssertFalse(text.contains(banned), text)
            }
        }
        for words in [MacLobbyRules.playersHeader, MacLobbyRules.optionsHeader, MacLobbyRules.emptySeat] {
            XCTAssertFalse(words.contains("Team"), words)
        }
    }

    // MARK: - Seats, count, probe, mic

    func testEmptySeatsFillTheTableButNeverAnExpectedPlace() {
        XCTAssertEqual(MacLobbyRules.emptySeats(players: 1, seats: 4, expected: 0), 3)
        XCTAssertEqual(MacLobbyRules.emptySeats(players: 3, seats: 4, expected: 1), 0)
        XCTAssertEqual(MacLobbyRules.emptySeats(players: 7, seats: 4, expected: 0), 0)
        XCTAssertEqual(MacLobbyRules.emptySeats(players: 1, seats: 3, expected: 0), 2)
        XCTAssertEqual(MacLobbyRules.emptySeat, "Waiting for player...")  // LiveLobbyRejoinTests counts these
    }

    func testTheCountIsTheIOSHeadersWords() {
        XCTAssertEqual(LobbyCount(ready: 2, seats: 4).text, "Ready 2/4")
        XCTAssertEqual(LobbyCount(ready: 2, seats: 4).spoken, "2 of 4 ready")
    }

    func testTheHeaderProbe() {
        XCTAssertEqual(MacLobbyHeaderCheck.check(shown: 62, ideal: 62), "list ok")
        XCTAssertEqual(MacLobbyHeaderCheck.check(shown: 62, ideal: 62.4), "list ok")
        XCTAssertEqual(MacLobbyHeaderCheck.check(shown: 40, ideal: 62), "list: count cut off (40 of 62 pt)")
        XCTAssertEqual(MacLobbyHeaderCheck.check(shown: 0, ideal: 62), "list: count not laid out")
    }

    func testTheToolbarMicsTooltipIsTheTables() {
        XCTAssertEqual(MacLobbyRules.micHelp(listenOnly: false, muted: true), "Unmute microphone. Its menu opens the voice panel.")
        XCTAssertEqual(MacLobbyRules.micHelp(listenOnly: false, muted: false), "Mute microphone. Its menu opens the voice panel.")
        XCTAssertEqual(MacLobbyRules.micHelp(listenOnly: true, muted: true), "\(VoiceCopy.noMic). Its menu opens the voice panel.")
    }

    // MARK: - The views (read from the checkout)

    func testTheMacLobbyIsANativeFormWithItsButtonsAtTheFootOfTheContent() throws {
        let form = try source("BABOnline/Views/GameLobby/GameLobbyForm+macOS.swift")
        XCTAssertTrue(form.hasPrefix("#if os(macOS)"), "a whole-file macOS view")
        XCTAssertTrue(form.contains(".formStyle(.grouped)"))
        XCTAssertTrue(form.contains(".keyboardShortcut(.defaultAction)"), "Ready is the window's default button (Return)")
        XCTAssertTrue(form.contains(".buttonStyle(.borderedProminent)"))
        XCTAssertTrue(form.contains(".toggleStyle(.switch)"), "Rotate partners is a Mac switch")
        XCTAssertTrue(form.contains("ToolbarItem(placement: .navigation)"), "Leave is the toolbar's navigation item")
        XCTAssertTrue(form.contains("VoiceBarButton(onPanel: openVoicePanel, identifier: \"lobby.mic\")"), "the table's toolbar mic")
        // no felt, no custom faces, no slab
        for banned in ["Theme.background", "Theme.surface", "bareButtonStyle", "Theme.buttonBackground", ".safeAreaInset(edge: .bottom"] {
            XCTAssertFalse(form.contains(banned), banned)
        }
        // every id the UI tests read
        for id in ["lobby.players", "lobby.count", "lobby.headerCheck", "lobby.removeBot", "lobby.host", "lobby.returning",
                   "lobby.reconnecting", "lobby.onResults", "lobby.status.", "lobby.voiceHint", "lobby.rotatePartners",
                   "lobby.rotate", "lobby.expected", "lobby.dontWait.", "lobby.mode", "lobby.mic"] {
            XCTAssertTrue(form.contains("\"\(id)") || form.contains("id: \"\(id)"), id)
        }

        let lobby = try source("BABOnline/Views/GameLobby/GameLobbyView.swift")
        // the Mac shows the form, iOS its own layout (the header, the felt and the full-width Ready)
        let content = try XCTUnwrap(lobby.range(of: "private var lobbyContent: some View {"))
        let tail = String(lobby[content.upperBound...].prefix(700))
        XCTAssertTrue(tail.contains("#if os(macOS)\n        MacGameLobbyForm("), tail)
        XCTAssertTrue(tail.contains("#else\n        iosContent\n        #endif"), tail)
        XCTAssertTrue(lobby.contains("LobbyHeaderView(title:"), "iOS keeps its header")
        XCTAssertTrue(lobby.contains("MacGameLobbyToolbar(shows: appState.screen == .gameLobby"),
                      "the toolbar only while the lobby is the screen (ContentView crossfades)")
    }
}
#endif
