#if os(macOS)
import XCTest
import AppKit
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

    /// While the chat field has the cursor the bare keys are the field's (MacKeyFocus.keysFree:
    /// a text view is the first responder), so a typed "m" is text, never the mic.
    func testTheTablesBareKeysWaitWhileTheChatFieldHasTheCursor() {
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 400, height: 300), styleMask: [.titled], backing: .buffered, defer: true)
        let field = NSTextField(frame: NSRect(x: 10, y: 10, width: 200, height: 24))
        window.contentView?.addSubview(field)
        window.makeFirstResponder(field)
        XCTAssertTrue(MacKeyFocus.isText(window.firstResponder), "the field's editor has the keys")
        window.makeFirstResponder(nil)
        XCTAssertFalse(MacKeyFocus.isText(window.firstResponder), "Esc / a click on the felt: the table's again")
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
#endif
