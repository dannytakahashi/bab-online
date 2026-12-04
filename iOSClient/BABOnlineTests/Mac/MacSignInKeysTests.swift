#if os(macOS)
import XCTest
import AppKit
import SwiftUI
@testable import BAB_Online

/// The Mac's sign-in and register keys and buttons (Mac native-design audit 2026-12-04, item 5:
/// "Return should sign in from either field, with Sign In as the blue default button and Esc
/// going back from Register. Put the cursor in the password field when the username is already
/// filled in. Swap the web-style buttons for system ones"). The rule (`MacAuthKeys`) as a
/// table, then the real SignInView / RegisterView in an offscreen window: where the cursor
/// starts, what Return does in each field, Esc on the register, and the system buttons as
/// VoiceOver (and so XCUITest) sees them.
@MainActor
final class MacSignInKeysTests: XCTestCase {
    private enum F: Equatable { case a, b, c }

    // MARK: - The rule

    func testReturnSubmitsFromAnyFieldWhenTheFormCanGo() {
        for field in [F.a, .b, .c] {
            XCTAssertEqual(MacAuthKeys.onReturn(in: field, order: [.a, .b, .c], canSubmit: true), .submit)
        }
    }

    func testReturnMovesOnWhenTheFormCannotGoAndStaysInTheLastField() {
        XCTAssertEqual(MacAuthKeys.onReturn(in: F.a, order: [.a, .b, .c], canSubmit: false), .focus(.b))
        XCTAssertEqual(MacAuthKeys.onReturn(in: F.b, order: [.a, .b, .c], canSubmit: false), .focus(.c))
        XCTAssertEqual(MacAuthKeys.onReturn(in: F.c, order: [.a, .b, .c], canSubmit: false), .stay)
        XCTAssertEqual(MacAuthKeys.onReturn(in: F.c, order: [.a, .b], canSubmit: false), .stay, "a field not in the form")
    }

    func testTheCursorStartsInPasswordUnderARememberedUsername() {
        XCTAssertEqual(MacAuthKeys.firstFocus(username: "ivy", usernameField: F.a, passwordField: F.b), .b)
        XCTAssertEqual(MacAuthKeys.firstFocus(username: "", usernameField: F.a, passwordField: F.b), .a)
    }

    // MARK: - The screens

    private var window: TestWindow!
    private var wasConnected = false

    override func setUp() {
        super.setUp()
        wasConnected = SocketService.shared.isConnected
    }

    override func tearDown() {
        window?.hide()
        window = nil
        SocketService.shared.isConnected = wasConnected
        super.tearDown()
    }

    private struct Screens {
        let app: AppState
        let auth: AuthState
    }

    /// The real sign-in (or register) as ContentView shows it, connected or not.
    @discardableResult
    private func show(register: Bool = false, rememberedUser: String = "", connected: Bool = true) -> Screens {
        SocketService.shared.isConnected = connected
        let app = AppState(), auth = AuthState()
        auth.username = rememberedUser
        app.screen = register ? .register : .signIn
        window = TestWindow(size: CGSize(width: 820, height: 760))
        let root = Group {
            if register { RegisterView() } else { SignInView() }
        }
        .environmentObject(app)
        .environmentObject(auth)
        .environmentObject(SocketService.shared)
        .preferredColorScheme(.dark)
        window.host(root)
        window.show()
        window.layout()
        settle(0.4)
        return Screens(app: app, auth: auth)
    }

    private func settle(_ seconds: TimeInterval = 0.2) {
        RunLoop.main.run(until: Date().addingTimeInterval(seconds))
    }

    private func fields() -> [NSTextField] {
        func walk(_ v: NSView) -> [NSTextField] {
            ((v as? NSTextField).flatMap { $0.isEditable ? [$0] : nil } ?? []) + v.subviews.flatMap(walk)
        }
        return walk(window.window.contentView!)
    }

    private func field(_ label: String) throws -> NSTextField {
        try XCTUnwrap(fields().first { $0.accessibilityIdentifier() == label }, "no field \(label)")
    }

    private func edited(_ label: String) throws -> Bool { try field(label).currentEditor() != nil }

    private var editor: NSTextView? { window.window.firstResponder as? NSTextView }

    private func type(_ text: String, into label: String) throws {
        window.window.makeFirstResponder(try field(label))
        settle(0.1)
        editor?.insertText(text, replacementRange: NSRange(location: NSNotFound, length: 0))
        settle(0.1)
    }

    private func press(_ selector: Selector) {
        editor?.doCommand(by: selector)
        settle(0.3)
    }

    /// A request went: SignInView.signIn / RegisterView.signUp clear the last error first (no
    /// socket under XCTest, and SwiftUI's disabled state does not reach the AppKit button), so a
    /// stale error set before the key is the witness.
    private func arm(_ screens: Screens) {
        screens.auth.error = "stale"
        settle(0.1)
    }

    private func sent(_ screens: Screens) -> Bool { screens.auth.error == nil }

    /// The screen's default button (Sign In / Register): SwiftUI's `.borderedProminent` is an
    /// AppKit button (`SwiftUIAppKitButton`), the only one on these screens (the links are
    /// drawn by SwiftUI). Enabled = the form can go and no request is out.
    private func defaultButton() throws -> NSButton {
        func walk(_ v: NSView) -> [NSButton] { ((v as? NSButton).map { [$0] } ?? []) + v.subviews.flatMap(walk) }
        let buttons = walk(window.window.contentView!)
        XCTAssertEqual(buttons.count, 1, "one AppKit button: \(buttons)")
        return try XCTUnwrap(buttons.first)
    }


    private func key(_ chars: String, _ code: UInt16) -> NSEvent {
        NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                         windowNumber: window.window.windowNumber, context: nil, characters: chars,
                         charactersIgnoringModifiers: chars, isARepeat: false, keyCode: code)!
    }

    // focus at appear (audit: "Put the cursor in the password field when the username is
    // already filled in")

    func testARememberedUserStartsInPassword() throws {
        show(rememberedUser: "ivy")
        XCTAssertEqual(try field("Username").stringValue, "ivy")
        XCTAssertTrue(try edited("Password"), "the cursor in Password")
        XCTAssertFalse(try edited("Username"))
    }

    func testNoRememberedUserStartsInUsername() throws {
        show()
        XCTAssertTrue(try edited("Username"), "the cursor in Username")
        XCTAssertFalse(try edited("Password"))
    }

    func testTheRegisterStartsInUsername() throws {
        show(register: true)
        XCTAssertTrue(try edited("Username"))
    }

    // Return in a field (the field's own Return: `MacAuthTextField.onReturn`)

    func testReturnInPasswordSignsIn() throws {
        let screens = show(rememberedUser: "ivy")
        try type("12345678", into: "Password")
        arm(screens)
        press(#selector(NSResponder.insertNewline(_:)))
        XCTAssertTrue(sent(screens))
        XCTAssertEqual(try field("Password").stringValue, "12345678", "no newline in the password")
    }

    func testReturnInUsernameSignsInWhenTheFormCanGo() throws {
        let screens = show(rememberedUser: "ivy")
        try type("12345678", into: "Password")
        window.window.makeFirstResponder(try field("Username"))
        settle(0.1)
        arm(screens)
        press(#selector(NSResponder.insertNewline(_:)))
        XCTAssertTrue(sent(screens), "Return in Username signed in")
        XCTAssertTrue(try edited("Username"), "and the cursor stayed")
    }

    func testReturnInUsernameMovesToPasswordWhenThereIsNone() throws {
        let screens = show()
        try type("ivy", into: "Username")
        arm(screens)
        press(#selector(NSResponder.insertNewline(_:)))
        XCTAssertTrue(try edited("Password"), "on to Password")
        press(#selector(NSResponder.insertNewline(_:)))
        XCTAssertTrue(try edited("Password"), "an empty Password stays, as a disabled default button")
        XCTAssertFalse(sent(screens))
    }

    func testReturnDoesNotSignInWhileNotConnected() throws {
        let screens = show(rememberedUser: "ivy", connected: false)
        try type("12345678", into: "Password")
        arm(screens)
        press(#selector(NSResponder.insertNewline(_:)))
        XCTAssertTrue(try edited("Password"))
        XCTAssertFalse(sent(screens))
    }

    func testTheRegistersReturnMovesOnThenRegisters() throws {
        let screens = show(register: true)
        try type("newbie", into: "Username")
        arm(screens)
        press(#selector(NSResponder.insertNewline(_:)))
        XCTAssertTrue(try edited("Password"))
        editor?.insertText("longpassword", replacementRange: NSRange(location: NSNotFound, length: 0))
        press(#selector(NSResponder.insertNewline(_:)))
        XCTAssertTrue(try edited("Confirm Password"))
        XCTAssertFalse(sent(screens), "no request while the form cannot go")
        editor?.insertText("longpassword", replacementRange: NSRange(location: NSNotFound, length: 0))
        settle(0.1)
        // back in Username with a whole form: Return registers from there too
        window.window.makeFirstResponder(try field("Username"))
        settle(0.1)
        press(#selector(NSResponder.insertNewline(_:)))
        XCTAssertTrue(sent(screens), "Return in Username registered")
    }

    // the Return KEY (what the window does with it): the default button's `.defaultAction`
    // takes it as a key equivalent, before the field, while it is enabled; disabled, it leaves
    // it to the field (measured here on macOS 27.2: performKeyEquivalent handled it with
    // Password being edited and a whole form, and did not with an empty password)

    func testTheReturnKeyInAFieldSignsIn() throws {
        let screens = show(rememberedUser: "ivy")
        try type("12345678", into: "Password")
        arm(screens)
        window.window.sendEvent(key("\r", 36))
        settle(0.3)
        XCTAssertTrue(sent(screens))
    }

    func testTheDefaultButtonTakesReturnBeforeTheField() throws {
        let screens = show(rememberedUser: "ivy")
        try type("12345678", into: "Password")
        arm(screens)
        XCTAssertTrue(window.window.performKeyEquivalent(with: key("\r", 36)), "Sign In is Return's key equivalent")
        settle(0.3)
        XCTAssertTrue(sent(screens))
    }

    func testTheReturnKeyWithNoFieldSignsIn() throws {
        let screens = show(rememberedUser: "ivy")
        try type("12345678", into: "Password")
        window.window.makeFirstResponder(nil)
        settle(0.2)
        arm(screens)
        window.window.sendEvent(key("\r", 36))
        settle(0.3)
        XCTAssertTrue(sent(screens))
    }

    func testADisabledSignInLeavesReturnToTheField() throws {
        let screens = show()
        try type("ivy", into: "Username")
        arm(screens)
        XCTAssertFalse(window.window.performKeyEquivalent(with: key("\r", 36)), "a disabled default button takes no key")
        window.window.sendEvent(key("\r", 36))
        settle(0.3)
        XCTAssertTrue(try edited("Password"), "the field's Return moved on")
        XCTAssertFalse(sent(screens))
    }

    // Esc

    func testEscInARegisterFieldGoesBackToTheSignIn() throws {
        let screens = show(register: true)
        try type("newbie", into: "Username")
        press(#selector(NSResponder.cancelOperation(_:)))
        XCTAssertEqual(screens.app.screen, .signIn)
    }

    func testTheEscKeyOnTheRegisterGoesBack() throws {
        var screens = show(register: true)
        try type("newbie", into: "Username")
        XCTAssertTrue(window.window.performKeyEquivalent(with: key("\u{1b}", 53)), "Back to Sign In is Esc's key equivalent")
        settle(0.3)
        XCTAssertEqual(screens.app.screen, .signIn)
        window.hide()
        screens = show(register: true)
        window.window.makeFirstResponder(nil)
        settle(0.2)
        window.window.sendEvent(key("\u{1b}", 53))
        settle(0.3)
        XCTAssertEqual(screens.app.screen, .signIn, "with no field too")
    }

    func testEscInASignInFieldStaysOnTheSignIn() throws {
        let screens = show(rememberedUser: "ivy")
        press(#selector(NSResponder.cancelOperation(_:)))
        window.window.sendEvent(key("\u{1b}", 53))
        settle(0.3)
        XCTAssertEqual(screens.app.screen, .signIn)
    }

    // the system's push button: one AppKit button on each screen (SwiftUI's
    // `.borderedProminent`), no kit-drawn button; the links are SwiftUI's own

    func testEachScreenHasOneSystemPushButton() throws {
        show(rememberedUser: "ivy")
        XCTAssertTrue(String(describing: Swift.type(of: try defaultButton())).contains("SwiftUIAppKitButton"))
        window.hide()
        show(register: true)
        XCTAssertTrue(String(describing: Swift.type(of: try defaultButton())).contains("SwiftUIAppKitButton"))
    }

    // focus with AppKit (review 2026-12-04): only the person's click or key, or the app's own
    // move, goes to the screen's focus; AppKit's first-key-view pick when the window becomes
    // key never does, and the screen's focus is applied again then, except during a click

    func testOnlyAClickOrAKeyIsThePersons() {
        typealias C = MacAuthTextField.Coordinator
        for type: NSEvent.EventType in [.leftMouseDown, .rightMouseDown, .otherMouseDown, .keyDown] {
            XCTAssertTrue(C.isPersonsEvent(type), "\(type)")
        }
        for type: NSEvent.EventType? in [nil, .leftMouseUp, .keyUp, .flagsChanged, .appKitDefined, .mouseMoved, .scrollWheel] {
            XCTAssertFalse(C.isPersonsEvent(type), "\(String(describing: type))")
        }
    }

    func testAppKitsOwnPickIsUndoneWhenTheWindowBecomesKey() throws {
        show(rememberedUser: "ivy")
        XCTAssertTrue(try edited("Password"))
        // AppKit's pick: the first key view, with no event of the person's
        window.window.makeFirstResponder(try field("Username"))
        settle(0.1)
        XCTAssertTrue(try edited("Username"))
        NotificationCenter.default.post(name: NSWindow.didBecomeKeyNotification, object: window.window)
        settle(0.2)
        XCTAssertTrue(try edited("Password"), "the screen's focus (Password) again, not AppKit's pick")
        XCTAssertFalse(try edited("Username"))
    }

    func testAClickThatMakesTheWindowKeyKeepsItsField() throws {
        show(rememberedUser: "ivy")
        let username = try field("Username")
        let coordinator = try XCTUnwrap(username.delegate as? MacAuthTextField.Coordinator)
        window.window.makeFirstResponder(username)
        settle(0.1)
        coordinator.windowBecameKey(during: .leftMouseDown)
        settle(0.2)
        XCTAssertTrue(try edited("Username"), "the click's field keeps the cursor")
        coordinator.windowBecameKey(during: nil)
        settle(0.2)
        XCTAssertTrue(try edited("Username"), "Username's own screen focus is not on it: nothing to apply")
        let password = try XCTUnwrap(try field("Password").delegate as? MacAuthTextField.Coordinator)
        password.windowBecameKey(during: .keyDown)
        settle(0.2)
        XCTAssertTrue(try edited("Username"), "a key that made the window key keeps the field too")
        XCTAssertTrue(password.reportsFocus(during: .leftMouseDown))
        XCTAssertFalse(password.reportsFocus(during: nil))
    }
}
#endif
