import XCTest
import SwiftUI
@testable import BAB_Online

/// Item 27: orientation policy and the chat drafts.
final class AdaptivityTests: XCTestCase {
    func testOrientationMask() throws {
        #if os(macOS)
        throw XCTSkip("macOS: no orientation lock on the Mac (AppDelegate.mask is the iOS OrientationLock, plan §2.20)")
        #else
        let duoOpen = CGSize(width: 669, height: 951), duoClosed = CGSize(width: 466, height: 678)
        XCTAssertEqual(AppDelegate.mask(idiom: .pad, screen: CGSize(width: 820, height: 1180)), .all)
        XCTAssertEqual(AppDelegate.mask(idiom: .pad, screen: CGSize(width: 320, height: 1180)), .all, "iPad split view")
        XCTAssertEqual(AppDelegate.mask(idiom: .phone, screen: duoOpen), .allButUpsideDown, "the open Duo's inner display")
        XCTAssertEqual(AppDelegate.mask(idiom: .phone, screen: duoClosed), .portrait, "the Duo's outer display")
        for phone in [CGSize(width: 375, height: 667), CGSize(width: 393, height: 852), CGSize(width: 440, height: 956)] {
            XCTAssertEqual(AppDelegate.mask(idiom: .phone, screen: phone), .portrait, "\(phone)")
        }
        XCTAssertEqual(AppDelegate.mask(idiom: .phone, screen: .zero), .portrait)
        #endif
    }

    /// The mask depends only on the display's short side, so rotating the open Duo
    /// never changes it (no portrait / landscape feedback loop through size classes).
    func testOrientationMaskStableAcrossRotation() throws {
        #if os(macOS)
        throw XCTSkip("macOS: no orientation lock on the Mac (AppDelegate.mask is the iOS OrientationLock, plan §2.20)")
        #else
        for size in [CGSize(width: 669, height: 951), CGSize(width: 466, height: 678), CGSize(width: 393, height: 852)] {
            let rotated = CGSize(width: size.height, height: size.width)
            XCTAssertEqual(AppDelegate.mask(idiom: .phone, screen: size), AppDelegate.mask(idiom: .phone, screen: rotated), "\(size)")
        }
        #endif
    }

    @MainActor
    func testResetClearsEveryDraft() {
        let main = MainRoomState(), lobby = LobbyState(), tournament = TournamentState(), game = GameState()
        main.chatDraft = "a"; lobby.chatDraft = "b"; tournament.chatDraft = "c"; game.chatDraft = "d"
        main.reset(); lobby.reset(); tournament.reset(); game.reset()
        XCTAssertEqual([main.chatDraft, lobby.chatDraft, tournament.chatDraft, game.chatDraft], ["", "", "", ""])
        // the table state never carries the draft
        game.chatDraft = "typing"
        XCTAssertEqual(TableRenderModel(game.state), TableRenderModel(GameState().state))
    }

    /// Drafts survive a rotation, not their context.
    @MainActor
    func testDraftsClearedWithTheirContext() {
        let main = MainRoomState(), lobby = LobbyState(), tournament = TournamentState(), game = GameState()
        func fill() { main.chatDraft = "m"; lobby.chatDraft = "l"; tournament.chatDraft = "t"; game.chatDraft = "g" }
        func drafts() -> [String] { [main.chatDraft, lobby.chatDraft, tournament.chatDraft, game.chatDraft] }
        func go(_ a: AppState.Screen, _ b: AppState.Screen) {
            ChatDrafts.screenChanged(from: a, to: b, mainRoom: main, lobby: lobby, tournament: tournament, game: game)
        }
        fill(); go(.game, .signIn)                       // forced logout / account deletion / sign-out
        XCTAssertEqual(drafts(), ["", "", "", ""])
        fill(); go(.gameLobby, .game)                    // game start
        XCTAssertEqual(drafts(), ["m", "", "t", "g"])
        fill(); go(.game, .mainRoom)                     // leave / abort / game end
        XCTAssertEqual(drafts(), ["m", "l", "t", ""])
        fill(); go(.tournamentLobby, .game)              // a tournament round: the tournament draft waits
        XCTAssertEqual(drafts(), ["m", "l", "t", "g"])
        fill(); go(.tournamentLobby, .mainRoom)          // left the tournament
        XCTAssertEqual(drafts(), ["m", "l", "", "g"])
        fill(); go(.mainRoom, .mainRoom)
        XCTAssertEqual(drafts(), ["m", "l", "t", "g"])
    }

    final class SizeClassBox: ObservableObject { @Published var h: UserInterfaceSizeClass = .compact }
    struct SizeClassSwitch<V: View>: View {
        @ObservedObject var box: SizeClassBox
        let content: V
        var body: some View { content.environment(\.horizontalSizeClass, box.h) }
    }

    /// A size-class change (the open Duo, an iPad split) with a part-typed main-room or
    /// tournament line: the draft stays (MainRoomView's AnyLayout also keeps the field focused).
    @MainActor
    func testDraftSurvivesASizeClassChange() throws {
        #if os(macOS)
        // The chat is in an inspector on the Mac, and a player (or another test, or a UI run on this
        // Mac) who closed it leaves `macMainRoomInspectorClosed` / `macLobbyInspectorClosed` true in
        // the app's defaults: then there is no field to type into. Open both for this test.
        let defaults = UserDefaults.standard
        let saved = MacChatInspectorPlace.defaultsKeys.map { ($0, defaults.object(forKey: $0)) }
        MacChatInspectorPlace.defaultsKeys.forEach { defaults.set(false, forKey: $0) }
        defer { saved.forEach { key, value in defaults.set(value, forKey: key) } }
        #endif
        let main = MainRoomState(), auth = AuthState(), app = AppState(), tournament = TournamentState()
        tournament.phase = "lobby"
        for screen in ["main", "tournament"] {
            let box = SizeClassBox()
            let root: AnyView = screen == "main" ? AnyView(MainRoomView()) : AnyView(TournamentLobbyView())
            let view = SizeClassSwitch(box: box, content: root.environmentObject(main).environmentObject(auth).environmentObject(app)
                .environmentObject(tournament).environmentObject(SafetyState()))
            let window = TestWindow(size: CGSize(width: 800, height: 900))
            let hosted = window.host(view)
            window.show()
            let field = try XCTUnwrap(waitForTextField(in: hosted), screen)
            type("half a thought", into: field, in: window)
            RunLoop.main.run(until: Date().addingTimeInterval(0.3))
            for h in [UserInterfaceSizeClass.regular, .compact, .regular] {
                box.h = h
                RunLoop.main.run(until: Date().addingTimeInterval(0.4))
                let now = try XCTUnwrap(waitForTextField(in: hosted), "\(screen) \(h)")
                XCTAssertEqual(text(of: now), "half a thought", "\(screen) after switching to \(h)")
                if screen == "main" { XCTAssertTrue(isFocused(now, in: window), "main room keeps the focus (\(h))") }
            }
            XCTAssertEqual(screen == "main" ? main.chatDraft : tournament.chatDraft, "half a thought")
            window.hide()
        }
    }

    #if os(iOS)
    typealias PlatformTextField = UITextField
    #else
    typealias PlatformTextField = NSTextField
    #endif

    /// The first editable text field under `view`, letting the run loop turn until SwiftUI has
    /// built it (up to `timeout`). A fixed 0.4 s was not always enough on a busy CI runner: the
    /// macOS main room's field was still missing then (seen 2026-12-02 on GitHub's macOS runner).
    private func waitForTextField(in view: TestPlatformView, timeout: TimeInterval = 5) -> PlatformTextField? {
        let end = Date().addingTimeInterval(timeout)
        repeat {
            if let t = textField(in: view) { return t }
            RunLoop.main.run(until: Date().addingTimeInterval(0.05))
        } while Date() < end
        return textField(in: view)
    }

    private func textField(in view: TestPlatformView) -> PlatformTextField? {
        #if os(iOS)
        if let t = view as? UITextField { return t }
        #else
        if let t = view as? NSTextField, t.isEditable { return t }
        #endif
        for v in view.subviews { if let t = textField(in: v) { return t } }
        return nil
    }

    /// Focus `field` and type `text` (iOS: first responder and insertText; macOS: the window's
    /// first responder and its field editor, as typing would).
    private func type(_ text: String, into field: PlatformTextField, in window: TestWindow) {
        #if os(iOS)
        field.becomeFirstResponder()
        field.insertText(text)
        #else
        window.window.makeFirstResponder(field)
        field.currentEditor()?.insertText(text)
        #endif
    }

    private func text(of field: PlatformTextField) -> String? {
        #if os(iOS)
        field.text
        #else
        field.stringValue
        #endif
    }

    private func isFocused(_ field: PlatformTextField, in window: TestWindow) -> Bool {
        #if os(iOS)
        field.isFirstResponder
        #else
        field.currentEditor() != nil && window.window.firstResponder === field.currentEditor()
        #endif
    }

    /// A chat view rebuilt by a rotation / fold picks the draft up from the store, and typing writes it back.
    @MainActor
    func testDraftSurvivesARecreatedChatView() throws {
        let main = MainRoomState()
        let auth = AuthState()
        func host() throws -> (TestWindow, PlatformTextField) {
            let window = TestWindow(size: CGSize(width: 400, height: 700))
            let hosted = window.host(MainRoomChatView().environmentObject(main).environmentObject(auth).environmentObject(SafetyState()))
            window.show()
            #if os(iOS)
            hosted.layoutIfNeeded()
            #else
            window.layout()
            #endif
            RunLoop.main.run(until: Date().addingTimeInterval(0.3))
            return (window, try XCTUnwrap(textField(in: hosted)))
        }
        var (w1, field) = try host()
        XCTAssertEqual(text(of: field) ?? "", "")
        type("half a sentence", into: field, in: w1)
        RunLoop.main.run(until: Date().addingTimeInterval(0.3))
        XCTAssertEqual(main.chatDraft, "half a sentence", "typing writes the draft to the store")
        w1.hide()
        (w1, field) = try host()  // a new view, as after a size-class change
        XCTAssertEqual(text(of: field), "half a sentence")
        w1.hide()
    }
}
