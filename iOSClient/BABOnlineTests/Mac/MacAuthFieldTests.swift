#if os(macOS)
import XCTest
import AppKit
import SwiftUI
@testable import BAB_Online

/// The Mac's sign-in / register fields (`AuthField` -> `MacAuthTextField`; owner 2026-12-04, Mac
/// App Store 1.2.12 (69): "when I try to sign in I get the accurate 1password popup, but when I
/// click it to fill it doesn't fill"). AppKit's AutoFill writes a credential the ways the block
/// in `-[NSAutoFillHeuristicController performTextOperations:resultHandler:]` does (macOS 27.2):
/// `setStringValue:` + NSControlTextDidChangeNotification on a text field of its group,
/// `-[NSTextView setString:]` when the group holds the FIELD EDITOR (no notification at all),
/// and `insertText:replacementRange:` into the focused client. Each is done here to the real
/// AuthField in an offscreen window, and the text must reach the binding (what Sign In's
/// enabled state and its request read). SwiftUI's own TextField / SecureField, which the Mac
/// used before, missed the field editor's `setString:` and a value set with no notification
/// (the text showed, the binding stayed empty: measured on macOS 27.2 in a scratch probe).
@MainActor
final class MacAuthFieldTests: XCTestCase {
    private var window: TestWindow!

    override func tearDown() {
        window?.hide()
        window = nil
        super.tearDown()
    }

    private final class Model: ObservableObject {
        @Published var username = ""
        @Published var password = ""
        @Published var confirm = ""
        @Published var tick = 0
        var returns: [String] = []
    }

    private enum Field: Hashable { case username, password, confirm }

    /// The sign-in's two fields (and the register's third), wired as SignInView / RegisterView.
    private struct Form: View {
        @ObservedObject var model: Model
        var register = false
        @FocusState private var focus: Field?

        var body: some View {
            VStack(spacing: 12) {
                Text("tick \(model.tick)")
                AuthField(label: "Username", text: $model.username, contentType: .username, focus: $focus, field: .username,
                          onReturn: { model.returns.append("username"); focus = .password })
                AuthField(label: "Password", text: $model.password, secure: true, contentType: register ? .newPassword : .password,
                          focus: $focus, field: .password,
                          onReturn: { model.returns.append("password"); if register { focus = .confirm } })
                if register {
                    AuthField(label: "Confirm Password", text: $model.confirm, secure: true, contentType: .newPassword,
                              focus: $focus, field: .confirm, onReturn: { model.returns.append("confirm") })
                }
            }
            .padding(24)
            .frame(width: 360)
        }
    }

    private func show(register: Bool = false, prefill: String = "") -> Model {
        let model = Model()
        model.username = prefill
        window = TestWindow(size: CGSize(width: 360, height: 320))
        window.host(Form(model: model, register: register))
        window.show()
        window.layout()
        settle()
        return model
    }

    private func settle(_ seconds: TimeInterval = 0.15) {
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

    private var editor: NSTextView? { window.window.firstResponder as? NSTextView }

    private func focus(_ field: NSTextField) {
        window.window.makeFirstResponder(field)
        settle()
    }

    /// What `_setStringValueAndPostNotification:` does to a field of the AutoFill group.
    private func autoFillControl(_ field: NSTextField, _ value: String) {
        field.stringValue = value
        NotificationCenter.default.post(name: NSControl.textDidChangeNotification, object: field)
        settle()
    }

    func testTheFieldsAreAppKitsWithTheirContentTypesNamesAndLook() throws {
        _ = show(register: true)
        let username = try field("Username"), password = try field("Password"), confirm = try field("Confirm Password")
        XCTAssertFalse(username is NSSecureTextField)
        XCTAssertTrue(password is NSSecureTextField)
        XCTAssertTrue(confirm is NSSecureTextField)
        XCTAssertEqual(username.contentType, .username)
        XCTAssertEqual(password.contentType, .newPassword)
        XCTAssertEqual(confirm.contentType, .newPassword)
        for (f, label) in [(username, "Username"), (password, "Password"), (confirm, "Confirm Password")] {
            XCTAssertEqual(f.accessibilityLabel(), label, "VoiceOver's name")
            XCTAssertEqual(f.accessibilityIdentifier(), label, "the UI tests find the field by it")
            // the system field alone (owner 2026-12-03): rounded bezel, extra large, its own ring
            XCTAssertTrue(f.isBezeled)
            XCTAssertEqual(f.bezelStyle, .roundedBezel)
            XCTAssertEqual(f.controlSize, .extraLarge)
            XCTAssertEqual(f.focusRingType, .default)
            XCTAssertGreaterThan(f.frame.width, 280, "the card's width")
        }
        XCTAssertEqual(fields().count, 3, "one AppKit field per AuthField, nothing else editable")
    }

    func testTheSignInsPasswordIsAPasswordField() throws {
        _ = show()
        XCTAssertEqual(try field("Password").contentType, .password)
    }

    func testTypingAndAutoFillsInsertTextReachTheBinding() throws {
        let model = show()
        focus(try field("Username"))
        editor?.insertText("ivy", replacementRange: NSRange(location: NSNotFound, length: 0))
        settle()
        XCTAssertEqual(model.username, "ivy")
    }

    /// The group holds the field editor of the field being edited (worked out from the window's
    /// first responder): AppKit writes it with `setString:`, which tells nobody.
    func testAutoFillIntoTheFieldEditorReachesTheBinding() throws {
        let model = show()
        let username = try field("Username")
        focus(username)
        let editor = try XCTUnwrap(editor)
        editor.string = "ivy"
        settle()
        XCTAssertEqual(model.username, "ivy", "the field editor's setString: reached the binding")
        XCTAssertEqual(username.stringValue, "ivy")
        // and it stays when the field ends editing
        window.window.makeFirstResponder(nil)
        settle()
        XCTAssertEqual(model.username, "ivy")
        XCTAssertEqual(username.stringValue, "ivy")
    }

    /// The other field of the group: setStringValue: and the change notification.
    func testAutoFillIntoTheOtherFieldReachesTheBinding() throws {
        let model = show()
        focus(try field("Username"))
        autoFillControl(try field("Password"), "s3cret-pass")
        XCTAssertEqual(model.password, "s3cret-pass")
        autoFillControl(try field("Username"), "ivy")
        XCTAssertEqual(model.username, "ivy", "the field being edited, written as a control")
    }

    /// A value set with no notification (an accessibility client's or another provider's).
    func testAValueSetWithNoNotificationReachesTheBinding() throws {
        let model = show()
        try field("Password").stringValue = "s3cret-pass"
        settle()
        XCTAssertEqual(model.password, "s3cret-pass")
    }

    /// A whole login fill as AppKit makes it with the username focused: the username's field
    /// editor and the password field, then a redraw; nothing is put back to empty.
    func testAWholeFillSurvivesARedrawAndTheEndOfEditing() throws {
        let model = show()
        let username = try field("Username"), password = try field("Password")
        focus(username)
        editor?.string = "ivy"
        autoFillControl(password, "s3cret-pass")
        model.tick += 1
        settle()
        XCTAssertEqual(model.username, "ivy")
        XCTAssertEqual(model.password, "s3cret-pass")
        XCTAssertEqual(username.stringValue, "ivy")
        XCTAssertEqual(password.stringValue, "s3cret-pass")
        focus(password)
        window.window.makeFirstResponder(nil)
        model.tick += 1
        settle()
        XCTAssertEqual(model.username, "ivy")
        XCTAssertEqual(model.password, "s3cret-pass")
        XCTAssertEqual(username.stringValue, "ivy")
        XCTAssertEqual(password.stringValue, "s3cret-pass")
    }

    /// The binding goes into the field (the saved username's pre-fill) and back out unchanged.
    func testTheBindingFillsTheFieldAndFollowsIt() throws {
        let model = show(prefill: "ivy")
        let username = try field("Username")
        XCTAssertEqual(username.stringValue, "ivy", "pre-filled")
        model.username = "kim"
        settle()
        XCTAssertEqual(username.stringValue, "kim")
        focus(username)
        model.username = "hal"
        settle()
        XCTAssertEqual(editor?.string, "hal", "while edited: the field editor")
        XCTAssertEqual(model.username, "hal")
    }

    /// Return runs the screen's action: Username's moves to Password (as the iOS keyboard's
    /// Next), Password's signs in; it never inserts a line.
    func testReturnRunsTheActionAndMovesTheFocus() throws {
        let model = show()
        let username = try field("Username"), password = try field("Password")
        focus(username)
        editor?.insertText("ivy", replacementRange: NSRange(location: NSNotFound, length: 0))
        editor?.doCommand(by: #selector(NSResponder.insertNewline(_:)))
        settle(0.3)
        XCTAssertEqual(model.returns, ["username"])
        XCTAssertTrue(password.currentEditor() != nil, "Return in Username moved to Password")
        XCTAssertNil(username.currentEditor())
        XCTAssertEqual(model.username, "ivy")
        editor?.insertText("pw", replacementRange: NSRange(location: NSNotFound, length: 0))
        editor?.doCommand(by: #selector(NSResponder.insertNewline(_:)))
        settle()
        XCTAssertEqual(model.returns, ["username", "password"])
        XCTAssertEqual(model.password, "pw", "no newline in the password")
    }

    func testTheRegistersReturnChainReachesConfirm() throws {
        let model = show(register: true)
        focus(try field("Username"))
        editor?.doCommand(by: #selector(NSResponder.insertNewline(_:)))
        settle(0.3)
        editor?.doCommand(by: #selector(NSResponder.insertNewline(_:)))
        settle(0.3)
        XCTAssertNotNil(try field("Confirm Password").currentEditor())
        editor?.doCommand(by: #selector(NSResponder.insertNewline(_:)))
        settle()
        XCTAssertEqual(model.returns, ["username", "password", "confirm"])
    }

    /// The shared field editor moves between fields: a write after it moved never reaches the
    /// field it left.
    func testTheFieldEditorsTextGoesOnlyToTheFieldItEdits() throws {
        let model = show(register: true)
        let password = try field("Password"), confirm = try field("Confirm Password")
        focus(password)
        editor?.string = "first-pass"
        settle()
        focus(confirm)
        editor?.string = "second-pass"
        settle()
        XCTAssertEqual(model.password, "first-pass")
        XCTAssertEqual(model.confirm, "second-pass")
        XCTAssertEqual(password.stringValue, "first-pass")
    }
}
#endif
