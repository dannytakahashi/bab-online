#if os(macOS)
import XCTest
import AppKit
import SwiftUI
@testable import BAB_Online

/// One Show Chat / Hide Chat command and Exit Game… (Mac native-design audit item 6, 2026-12-04):
/// "Keep Opt-Cmd-I with the button's wording everywhere, and put the cursor in the message field
/// when chat opens ... Make it "Exit Game…" and add a matching item for leaving a lobby or
/// tournament."
@MainActor
final class MacChatCommandTests: XCTestCase {
    // MARK: - The cursor in the chat field when the player opens the chat

    func testAnOpenAsksForTheFieldOnce() {
        var r = MacChatFocusRequest()
        XCTAssertFalse(r.take(at: 10), "nothing asked: a chat shown by itself never takes the cursor")
        r.toggled(open: true, at: 10)
        XCTAssertTrue(r.take(at: 10.1), "the field that appears takes it")
        XCTAssertFalse(r.take(at: 10.2), "once")
    }

    func testClosingDropsTheRequest() {
        var r = MacChatFocusRequest()
        r.toggled(open: true, at: 5)
        r.toggled(open: false, at: 5.1)
        XCTAssertFalse(r.take(at: 5.2))
    }

    /// A request nobody took (a chat that never showed) lapses: a later chat shown by itself (a
    /// window grown back to room for the table's inspector, the next screen's remembered chat)
    /// keeps the bare keys the table's.
    func testAStaleRequestLapses() {
        var r = MacChatFocusRequest()
        r.toggled(open: true, at: 1)
        XCTAssertFalse(r.take(at: 1 + MacChatFocusRequest.window + 0.1))
        XCTAssertNil(r.requestedAt, "a lapsed request is spent")
        r.toggled(open: true, at: 1)
        XCTAssertTrue(r.take(at: 1 + MacChatFocusRequest.window))
        r.toggled(open: true, at: 3)
        XCTAssertFalse(r.take(at: 2), "a clock behind the request takes nothing")
    }

    func testTheSharedRequestBumpsItsGeneration() {
        let focus = MacChatFocus.shared
        let before = focus.generation
        focus.toggled(open: true, now: 100)
        XCTAssertEqual(focus.generation, before &+ 1, "a field already on screen hears it")
        XCTAssertTrue(focus.take(now: 100.5))
        XCTAssertFalse(focus.take(now: 100.6))
        focus.toggled(open: false, now: 101)
        XCTAssertFalse(focus.take(now: 101))
    }

    // MARK: - The field itself (`.macChatField()`, hosted)

    /// No request left by another test.
    private func clearRequest() {
        _ = MacChatFocus.shared.take(now: .greatestFiniteMagnitude)
    }

    /// A chat field in a window (never ordered on screen).
    private func hostField(draft: String = "") -> NSWindow {
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 320, height: 80), styleMask: [.titled],
                              backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = NSHostingView(rootView: ChatFieldProbe(text: draft))
        return window
    }

    private func spin(_ seconds: TimeInterval = 0.4) {
        RunLoop.main.run(until: Date().addingTimeInterval(seconds))
    }

    /// The fails-without-the-change half: a field that appears just after the player's open (the
    /// toolbar toggle, View > Show Chat, Opt-Cmd-I) has the cursor, so typed keys are its text and
    /// the table's bare keys wait (MacKeyFocus.keysFree: a text view is the first responder).
    func testTheFieldTakesTheCursorAfterThePlayersOpen() {
        clearRequest()
        MacChatFocus.shared.toggled(open: true)
        let window = hostField()
        defer { window.close() }
        spin()
        XCTAssertTrue(MacKeyFocus.isText(window.firstResponder),
                      "the chat field has the cursor after an open: \(String(describing: window.firstResponder))")
    }

    /// A chat that shows by itself (the remembered choice at launch, a new screen, a window grown
    /// back to room for the table's inspector) never takes the cursor: the bare keys stay the table's.
    func testAFieldShownByItselfLeavesTheKeysAlone() {
        clearRequest()
        let window = hostField()
        defer { window.close() }
        spin()
        XCTAssertFalse(MacKeyFocus.isText(window.firstResponder), "no request: no cursor")
        // the same field shown again later (a resize re-showing the inspector) after an open long
        // since taken
        MacChatFocus.shared.toggled(open: true, now: 1)
        window.contentView = NSHostingView(rootView: ChatFieldProbe())
        spin()
        XCTAssertFalse(MacKeyFocus.isText(window.firstResponder), "a lapsed request takes nothing")
    }

    /// The open's cursor goes after a draft kept from before the chat was hidden: AppKit selects a
    /// field's whole text when code focuses it, so the first key typed replaced the draft (VM run
    /// chatcmd3: "gl", then "!" read "!"). Fails without MacChatFieldCaret.
    func testTheOpensCursorGoesAfterTheDraft() throws {
        clearRequest()
        let window = hostField(draft: "gl")
        defer { window.close() }
        spin()
        MacChatFocus.shared.toggled(open: true)
        spin()
        let editor = try XCTUnwrap(window.firstResponder as? NSTextView, "the field has the cursor")
        XCTAssertEqual(editor.string, "gl")
        XCTAssertEqual(editor.selectedRange(), NSRange(location: 2, length: 0), "a caret after the draft, nothing selected")
        editor.insertText("!", replacementRange: editor.selectedRange())
        XCTAssertEqual(editor.string, "gl!", "the first key adds to the draft")
    }

    /// A field already on screen hears an open (`generation`), and a close drops the request.
    func testAFieldOnScreenHearsTheOpenAndNotTheClose() {
        clearRequest()
        let window = hostField()
        defer { window.close() }
        spin()
        MacChatFocus.shared.toggled(open: true)
        MacChatFocus.shared.toggled(open: false)
        spin()
        XCTAssertFalse(MacKeyFocus.isText(window.firstResponder), "a close drops the request")
        MacChatFocus.shared.toggled(open: true)
        spin()
        XCTAssertTrue(MacKeyFocus.isText(window.firstResponder), "the field on screen takes the open's cursor")
    }

    /// `-uiTableInspectorOpen YES` (MacGameInspectorUITests' launch): a fixture launch clears the
    /// table's remembered choice too, so a wide window starts with the inspector shown by itself;
    /// without it the table's choice is kept, as before.
    func testTheTableInspectorFlagClearsOnlyWhenAsked() throws {
        let name = "MacChatCommandTests.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: name))
        defer { defaults.removePersistentDomain(forName: name) }
        defaults.set(true, forKey: "macInspectorClosed")
        defaults.set(true, forKey: "macInspectorOpenedWithoutRoom")
        UIFixture.resetMacInspectors(defaults, active: true)
        XCTAssertTrue(defaults.bool(forKey: "macInspectorClosed"), "kept without the flag")
        defaults.set(true, forKey: "uiTableInspectorOpen")
        UIFixture.resetMacInspectors(defaults, active: false)
        XCTAssertTrue(defaults.bool(forKey: "macInspectorClosed"), "never outside fixture mode")
        UIFixture.resetMacInspectors(defaults, active: true)
        XCTAssertNil(defaults.object(forKey: "macInspectorClosed"))
        XCTAssertNil(defaults.object(forKey: "macInspectorOpenedWithoutRoom"))
    }

    /// `-uiWindowSize` (every Mac UI test's launch) forgets AppKit's saved main-window frame,
    /// which `-ApplePersistenceIgnoreState` does not cover and which otherwise wins over the size
    /// asked for (VM run chatcmd3: every window 960 x 692, so the 1300 pt test had no inspector).
    func testTheWindowSizeFlagForgetsTheSavedFrame() throws {
        let name = "MacChatCommandTests.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: name))
        defer { defaults.removePersistentDomain(forName: name) }
        let saved = "40 438 960 692 0 0 1920 1170 "
        defaults.set(saved, forKey: MacProbes.savedMainFrameKey)
        MacProbes.forgetSavedMainFrame(defaults)
        XCTAssertEqual(defaults.string(forKey: MacProbes.savedMainFrameKey), saved, "kept without the flag")
        defaults.set("1300x820", forKey: "uiWindowSize")
        MacProbes.forgetSavedMainFrame(defaults)
        XCTAssertNil(defaults.object(forKey: MacProbes.savedMainFrameKey))
        XCTAssertEqual(MacProbes.savedMainFrameKey, "NSWindow Frame main", "AppKit's key for Window(id: \"main\")")
    }

    // MARK: - The tournament lobby's leave item (review: the results' way out)

    func testTheTournamentLobbysLeaveItemInEveryPhase() {
        var asked: [TournamentLobbyMenu.Item] = []
        var back = 0
        func leave(_ phase: String, creator: Bool = false, spectator: Bool = false, canSend: Bool = true) -> ScreenCommand {
            TournamentLobbyMenu.leaveCommand(TournamentLobbyMenu.entry(phase: phase, isCreator: creator, isSpectator: spectator),
                                             phase: phase, canSend: canSend, ask: { asked.append($0) },
                                             returnToMainRoom: { back += 1 })
        }
        func end(_ phase: String, canSend: Bool = true) -> ScreenCommand? {
            TournamentLobbyMenu.endCommand(TournamentLobbyMenu.entry(phase: phase, isCreator: true, isSpectator: false),
                                           canSend: canSend, ask: { asked.append($0) })
        }
        var c = leave("lobby")
        XCTAssertEqual(c.title, "Leave Tournament\u{2026}")
        XCTAssertTrue(c.enabled)
        c.perform()
        XCTAssertEqual(asked, [.leave], "through the lobby's alert")
        c = leave("between_rounds", spectator: true)
        XCTAssertEqual(c.title, "Stop Watching\u{2026}")
        XCTAssertTrue(leave("lobby", canSend: false).enabled, "Leave never waits for the session")
        XCTAssertEqual(leave(CutForABuck.phase, creator: true).title, "Leave Tournament\u{2026}")
        // the results: the screen's own "Return to Main Room", enabled, asking nothing
        c = leave("complete", canSend: false)
        XCTAssertEqual(c.title, "Return to Main Room")
        XCTAssertTrue(c.enabled, "as the results' button, never greyed")
        c.perform()
        XCTAssertEqual(back, 1)
        XCTAssertEqual(asked, [.leave], "the results ask nothing")
        // the host's End Tournament…: waits for the session, none in the cut or on the results
        asked = []
        XCTAssertEqual(end("lobby")?.title, "End Tournament\u{2026}")
        XCTAssertEqual(end("lobby", canSend: false)?.enabled, false)
        end("lobby")?.perform()
        XCTAssertEqual(asked, [.end])
        XCTAssertNil(end(CutForABuck.phase))
        XCTAssertNil(end("complete"))
    }

    // MARK: - The menus' words (from the checkout)

    private static let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
        .deletingLastPathComponent()

    private func source(_ path: String) throws -> String {
        try String(contentsOf: Self.root.appendingPathComponent(path), encoding: .utf8)
    }

    /// Game > Show Game Log (Cmd-L) is gone: View's Show Chat / Hide Chat (Opt-Cmd-I) is the one
    /// command, with the toolbar toggles' words ("Show Chat" / "Hide Chat") on every screen.
    func testOneChatCommandWithTheToolbarsWords() throws {
        let commands = try source("BABOnline/App/BABCommands.swift")
        XCTAssertFalse(commands.contains(".keyboardShortcut(\"l\""), "no Cmd-L")
        XCTAssertFalse(commands.contains("Game Log"), "no Show / Hide Game Log item")
        XCTAssertFalse(commands.contains("Inspector\""), "never \"Show Inspector\"")
        XCTAssertTrue(commands.contains("Button(e.inspectorTitle) { inspector?.toggle() }\n                .keyboardShortcut(\"i\", modifiers: [.command, .option])"))
        XCTAssertEqual(MacChatInspectorPlace.label(open: false), "Show Chat")
        XCTAssertEqual(MacChatInspectorPlace.label(open: true), "Hide Chat")
        // the toolbar toggles read the same words: the main room's, the lobbies', the table's
        XCTAssertTrue(try source("BABOnline/Views/MainRoom/MainRoomView.swift").contains("Label(MacChatInspectorPlace.label(open: !inspectorClosed)"))
        XCTAssertTrue(try source("BABOnline/Views/Components/MacChatInspector.swift").contains("Label(MacChatInspectorPlace.label(open: !closed)"))
        XCTAssertTrue(try source("BABOnline/Views/Game/GameContainerView.swift").contains("return MacChatInspectorPlace.label(open: logIsOpen)"))
    }

    /// Every chat field the Mac shows in an inspector takes the cursor when its chat opens.
    func testEveryChatFieldTakesTheCursor() throws {
        for path in ["BABOnline/Views/Game/GameLogView.swift", "BABOnline/Views/MainRoom/MainRoomChatView.swift",
                     "BABOnline/Views/GameLobby/LobbyChatView.swift", "BABOnline/Views/Tournament/TournamentChatView.swift"] {
            XCTAssertTrue(try source(path).contains(".macChatField()"), path)
        }
        // every toggle asks (the toolbar's and the menu's go through one function on each screen)
        for path in ["BABOnline/Views/Game/GameContainerView.swift", "BABOnline/Views/MainRoom/MainRoomView.swift",
                     "BABOnline/Views/Components/MacChatInspector.swift"] {
            XCTAssertTrue(try source(path).contains("MacChatFocus.shared.toggled(open:"), path)
        }
    }

    /// Exit Game… (Cmd-Delete) in the Game menu, one item for every screen's way out, and the
    /// host's End Tournament… beside it.
    func testExitGameAndTheLobbiesLeave() throws {
        let commands = try source("BABOnline/App/BABCommands.swift")
        XCTAssertFalse(commands.contains("Leave Game"), "the menu says Exit, as the button and its alert")
        XCTAssertTrue(commands.contains("Button(e.leaveTitle) { leave(e.leaveFrom) }\n                .keyboardShortcut(.delete, modifiers: .command)"))
        XCTAssertTrue(commands.contains("Button(CommandsEnablement.endTournamentTitle) { lobby?.end?.perform() }"))
        XCTAssertTrue(try source("BABOnline/Views/GameLobby/GameLobbyView.swift").contains("leave: ScreenCommand(title: CommandsEnablement.leaveLobbyTitle"))
        XCTAssertTrue(try source("BABOnline/Views/Tournament/TournamentLobbyView.swift").contains("leave: menuCommand(side: .leading), end: menuCommand(side: .trailing)"))
        // the alert's words match the item's
        XCTAssertEqual(LeaveAlertPresenter.Words.exitGame(message: "").confirm, "Exit Game")
        XCTAssertEqual(LeaveAlertPresenter.title, "Exit game?")
    }
}
/// A chat field as the inspectors' (`.macChatField()`), alone in a window.
private struct ChatFieldProbe: View {
    @State var text = ""
    var body: some View {
        TextField("Chat...", text: $text)
            .macChatField()
            .padding()
    }
}
#endif
