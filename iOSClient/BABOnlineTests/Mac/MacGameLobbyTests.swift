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
        // a bot whose name does not say so gets the "Bot" note
        let n = notes(player("Mike", bot: true), status: .sittingOut)
        XCTAssertEqual(n.map(\.text), ["Bot", "Sitting out"])
        XCTAssertEqual(n.last?.id, "lobby.status.Mike")
        XCTAssertFalse(n.last?.positive ?? true)
    }

    /// 2026-12-04 review: "🤖 Bot" with a "Bot" note and the Remove Bot control said bot three
    /// times; a name that starts with the robot has no note.
    func testABotNamedWithTheRobotHasNoBotNote() {
        let n = notes(player("🤖 Bot", bot: true), status: .sittingOut)
        XCTAssertEqual(n.map(\.text), ["Sitting out"])
        XCTAssertEqual(n.last?.id, "lobby.status.🤖 Bot")
        XCTAssertTrue(notes(player("🤖 Mike", bot: true)).isEmpty)
        XCTAssertTrue(MacLobbyRules.botNamed("🤖 Mike"))
        XCTAssertFalse(MacLobbyRules.botNamed("Mike"))
        XCTAssertFalse(MacLobbyRules.botNamed("Mike 🤖"))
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
        // the Mac's ellipsis (2026-12-04 review); iOS keeps "Waiting for player..." (Fixture.emptySeatText)
        XCTAssertEqual(MacLobbyRules.emptySeat, "Waiting for player\u{2026}")
    }

    func testTheCountIsTheIOSHeadersWords() {
        XCTAssertEqual(LobbyCount(ready: 2, seats: 4).text, "Ready 2/4")
        XCTAssertEqual(LobbyCount(ready: 2, seats: 4).spoken, "2 of 4 ready")
    }

    /// The probe measures the count's laid-out frame against its header row and the content column
    /// (2026-12-04 review: comparing the count with its own ideal width could never fail).
    func testTheHeaderProbe() {
        let column = CGRect(x: 100, y: 0, width: 600, height: 800)
        let row = CGRect(x: 120, y: 60, width: 560, height: 18)
        XCTAssertEqual(MacLobbyHeaderCheck.check(count: CGRect(x: 610, y: 60, width: 62, height: 18), row: row, column: column), "list ok")
        XCTAssertEqual(MacLobbyHeaderCheck.check(count: CGRect(x: 618.3, y: 60, width: 62, height: 18), row: row, column: column), "list ok",
                       "within the half-point slack")
        // pushed past the row's trailing edge (cut off by the form)
        XCTAssertTrue(MacLobbyHeaderCheck.check(count: CGRect(x: 650, y: 60, width: 62, height: 18), row: row, column: column)
            .hasPrefix("list: count outside the header"))
        // a row wider than the column (the window too narrow for it)
        let wideRow = CGRect(x: 80, y: 60, width: 700, height: 18)
        XCTAssertTrue(MacLobbyHeaderCheck.check(count: CGRect(x: 710, y: 60, width: 62, height: 18), row: wideRow, column: column)
            .hasPrefix("list: count outside the column"))
        XCTAssertEqual(MacLobbyHeaderCheck.check(count: .zero, row: row, column: column), "list: count not laid out")
    }

    func testTheWaitNotesWords() {
        XCTAssertEqual(MacLobbyRules.waitNote(rejoining: true), "Getting back into the lobby\u{2026}")
        XCTAssertEqual(MacLobbyRules.waitNote(rejoining: false), "Reconnecting\u{2026}")
        XCTAssertEqual(MacTournamentRules.waitNote(rejoining: true), "Getting back into the tournament\u{2026}")
    }

    /// The play-again line is a row of the Mac lobby's form, never a toast over its Players header
    /// (2026-12-04 review): the notice still goes out (VoiceOver) but draws no toast.
    func testTheBackInNoticeIsNoToastOnTheMac() {
        let notice = LobbyReturn.backInNotice("Family night")
        XCTAssertFalse(notice.drawsToast)
        XCTAssertTrue(notice.urgent)
        XCTAssertEqual(notice.message, "Back in \u{201C}Family night\u{201D}. Click Ready to play again.")
        XCTAssertTrue(ServerErrorNotice(message: "Lobby is full").drawsToast, "every other notice is a toast")
        let lobby = LobbyState()
        lobby.backInNote = notice.message
        lobby.reset()
        XCTAssertNil(lobby.backInNote, "another lobby forgets it")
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
        // ONE Ready button whose shortcut follows the state (2026-12-04 review: an if / else of two
        // buttons lost the keyboard focus at every click); Ready is the default button (Return)
        XCTAssertTrue(form.contains(".keyboardShortcut(readyButton.isDefault ? .defaultAction : nil)"))
        XCTAssertFalse(form.contains("if readyButton.isDefault"))
        XCTAssertEqual(form.components(separatedBy: ".accessibilityIdentifier(\"lobby.ready\")").count - 1, 1, "one Ready button")
        // table full is words with a symbol, not a disabled button
        XCTAssertTrue(form.contains("if readyButton == .tableFull {\n            Label(readyButton.title, systemImage: \"eye\")"))
        // the notices are rows of the form, never toasts over it
        XCTAssertTrue(form.contains("MacLobbyNoticeSection("))
        XCTAssertFalse(form.contains("VoicePanelTipToast"))
        // the button row and the cards share one margin
        XCTAssertTrue(form.contains(".contentMargins(.horizontal, MacLobbyRules.formMargin, for: .scrollContent)"))
        XCTAssertTrue(form.contains(".padding(.horizontal, MacLobbyRules.buttonRowInset)"))
        XCTAssertEqual(MacLobbyRules.buttonRowInset, MacLobbyRules.formMargin + MacLobbyRules.groupedCardInset)
        XCTAssertTrue(form.contains("ToolbarSpacer(.fixed, placement: .primaryAction)"), "the mic apart from the inspector toggle")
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
                   "lobby.rotate", "lobby.expected", "lobby.dontWait.", "lobby.mode", "lobby.mic", "lobby.tableFull",
                   "lobby.backIn", "lobby.waitNote", "lobby.rotateWaiting", "lobby.rotateNote", "voicePanelTip"] {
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

    // MARK: - The tournament lobby

    private func tPlayer(_ name: String, ready: Bool = false, creator: Bool = false, connected: Bool = true) -> TournamentPlayer {
        TournamentPlayer(id: "sid-\(name)", username: name, pic: nil, isReady: ready, isCreator: creator, connected: connected)
    }

    func testATournamentRowsWords() {
        typealias T = MacTournamentRules
        XCTAssertEqual(T.notes(tPlayer("ivy", creator: true), isMe: true, sitsOut: false).map(\.text), ["You", "Host"])
        XCTAssertEqual(T.notes(tPlayer("kim", connected: false), isMe: false, sitsOut: true).map(\.text), ["Reconnecting\u{2026}"],
                       "a disconnected member never reads as sitting out")
        let out = T.notes(tPlayer("kim"), isMe: false, sitsOut: true)
        XCTAssertEqual(out.map(\.text), ["Sitting out"])
        XCTAssertEqual(out.map(\.id), ["tournament.sittingOut"])
        XCTAssertTrue(T.notes(tPlayer("hal", ready: true), isMe: false, sitsOut: false).isEmpty)
        for note in [T.notes(tPlayer("ivy", creator: true), isMe: true, sitsOut: true), out].flatMap({ $0 }) {
            XCTAssertFalse(note.text.contains("Team"), note.text)
        }
    }

    func testTheSlotButtonsTitles() {
        XCTAssertEqual(MacTournamentLobbyForm.title(.ready), TournamentLobbySlot.Copy.ready)
        XCTAssertEqual(MacTournamentLobbyForm.title(.unready), TournamentLobbySlot.Copy.unready)
        XCTAssertEqual(MacTournamentLobbyForm.title(.begin("Begin Tournament")), "Begin Tournament")
    }

    /// The Mac tournament lobby (2026-12-04 review: it was left with the felt, an in-content header
    /// and a green slab): a grouped Form, one slot button under it with the fixed anchor, Leave /
    /// End / the mic in the window's toolbar; iOS keeps its own layout.
    func testTheMacTournamentLobbyIsANativeForm() throws {
        let form = try source("BABOnline/Views/Tournament/TournamentLobbyForm+macOS.swift")
        XCTAssertTrue(form.hasPrefix("#if os(macOS)"), "a whole-file macOS view")
        XCTAssertTrue(form.contains(".formStyle(.grouped)"))
        XCTAssertTrue(form.contains("TournamentRoundsPicker(enabled: canSend, inForm: true)"), "Rounds as a form row")
        XCTAssertTrue(form.contains("TournamentLobbySlot.anchorLabels(phase:"), "the button keeps its fixed anchor")
        XCTAssertTrue(form.contains(".keyboardShortcut(isDefault ? .defaultAction : nil)"), "one button, its shortcut by state")
        XCTAssertTrue(form.contains("ToolbarItem(placement: .navigation)"), "Leave is the navigation item")
        XCTAssertTrue(form.contains("VoiceBarButton(onPanel: openVoicePanel, identifier: \"tournament.mic\")"))
        XCTAssertTrue(form.contains(".contentMargins(.horizontal, MacLobbyRules.formMargin, for: .scrollContent)"))
        for banned in ["Theme.background", "Theme.surface", "bareButtonStyle", "Theme.buttonBackground", "Theme.warning"] {
            XCTAssertFalse(form.contains(banned), banned)
        }
        for id in ["tournament.players", "tournament.count", "tournament.roundLine", "tournament.voiceFull",
                   "tournament.slotCaption", "tournament.begin", "tournament.ready", "tournament.sittingOut",
                   "tournament.waitNote", "tournament.mic"] {
            XCTAssertTrue(form.contains("\"\(id)"), id)
        }
        // the slot's button keeps its anchor width; a narrow column puts the caption above it
        XCTAssertTrue(form.contains(".controlSize(.large)\n        .fixedSize()"), "the slot button is never cut short")
        XCTAssertTrue(form.contains("ViewThatFits(in: .horizontal)"))
        XCTAssertTrue(form.contains("idealWidth: MacLobbyRules.slotCaptionMinWidth"), "the form choice reads the width only")
        let view = try source("BABOnline/Views/Tournament/TournamentLobbyView.swift")
        XCTAssertTrue(view.contains("MacTournamentLobbyToolbar(shows: appState.screen == .tournamentLobby"))
        XCTAssertTrue(view.contains("MacTournamentLobbyForm(slot: slot"))
        // the in-content header is iOS only
        XCTAssertTrue(view.contains("#if os(iOS)\n            header(scrollsDetails: detailsScroll, top: top)"))
        let picker = try source("BABOnline/Views/Tournament/TournamentRoundsPicker.swift")
        XCTAssertTrue(picker.contains(".pickerStyle(.segmented)"))
    }
}
#endif
