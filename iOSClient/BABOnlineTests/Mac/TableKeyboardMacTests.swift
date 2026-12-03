#if os(macOS)
import XCTest
import AppKit
import SwiftUI
import SpriteKit
@testable import BAB_Online

/// The table's bare keys on the Mac (Views/Game/TableKeyboard+macOS.swift): real NSEvent key
/// events through `TableKeyboard.handle` (the local monitor's body), the bid panel driven
/// through its own selection and Submit, the voice keys, the focus guards
/// (`MacKeyFocus.keysFree`), and MacKeyFocus following a window's first responder. Nothing is
/// shown and no key window is taken.
@MainActor
final class TableKeyboardMacTests: XCTestCase {
    private var scene: GameSKScene!
    private var keys: TableKeyboard { .shared }
    private var overlay: [Bool] = []
    private var mutes = 0
    private var submits = 0
    private var selected: String?

    override func setUp() {
        super.setUp()
        scene = GameSKScene(size: CGSize(width: 400, height: 600))
        keys.attach(scene: scene, voiceOn: true) { [unowned self] in overlay.append($0) }
        keys.toggleMute = { [unowned self] in mutes += 1 }
        keys.keysFreeOverride = { _ in true }
    }

    override func tearDown() {
        keys.detach(scene: scene)
        keys.keysFreeOverride = nil
        keys.toggleMute = { VoiceChatManager.shared.toggleSelfMute() }
        scene = nil
        super.tearDown()
    }

    private func event(_ chars: String, code: UInt16, at t: TimeInterval = 0, modifiers: NSEvent.ModifierFlags = [],
                       isRepeat: Bool = false, type: NSEvent.EventType = .keyDown) throws -> NSEvent {
        try XCTUnwrap(NSEvent.keyEvent(with: type, location: .zero, modifierFlags: modifiers, timestamp: t, windowNumber: 0,
                                       context: nil, characters: chars, charactersIgnoringModifiers: chars,
                                       isARepeat: isRepeat, keyCode: code))
    }

    private func digit(_ d: Int, at t: TimeInterval) throws -> NSEvent {
        let code = TableKeyboard.KeyCode.digits.first { $0.value == d && $0.key < 80 }!.key
        return try event("\(d)", code: code, at: t)
    }

    private func showBidPanel(_ panel: BidKeyEntry.Panel) {
        let selection = Binding<String?>(get: { [unowned self] in selected }, set: { [unowned self] in selected = $0 })
        keys.setBidPanel(BidPanelKeyHandle(panel: panel, selection: selection, submit: { [unowned self] in submits += 1 }),
                         id: UUID())
    }

    // MARK: - Keys

    func testKeysByCharacterAndByPosition() throws {
        XCTAssertEqual(TableKeyboard.key(for: try event("m", code: 46)), .mute)
        XCTAssertEqual(TableKeyboard.key(for: try event("M", code: 46)), .mute)
        XCTAssertEqual(TableKeyboard.key(for: try event("b", code: 11)), .bore)
        XCTAssertEqual(TableKeyboard.key(for: try event("`", code: 50)), .overlay)
        XCTAssertEqual(TableKeyboard.key(for: try event("<", code: 50)), .overlay, "the ANSI grave key on another layout")
        XCTAssertEqual(TableKeyboard.key(for: try event("7", code: 26)), .digit(7))
        XCTAssertEqual(TableKeyboard.key(for: try event("&", code: 18)), .digit(1), "a layout that types 1 with Shift")
        XCTAssertEqual(TableKeyboard.key(for: try event("3", code: 85)), .digit(3), "the keypad")
        XCTAssertEqual(TableKeyboard.key(for: try event("\r", code: 36)), .enter)
        XCTAssertEqual(TableKeyboard.key(for: try event("\u{3}", code: 76)), .enter)
        XCTAssertEqual(TableKeyboard.key(for: try event("\u{1b}", code: 53)), .escape)
        XCTAssertEqual(TableKeyboard.key(for: try event("x", code: 7)), .other)
        XCTAssertEqual(TableKeyboard.key(for: try event("", code: 123)), .other, "the arrows are the hand's")
    }

    // MARK: - The bid panel

    func testDigitsReturnAndEscDriveTheBidPanel() throws {
        showBidPanel(.init(maxBid: 13, bores: ["B"]))
        XCTAssertNil(keys.handle(try digit(1, at: 10)), "the panel took the 1")
        XCTAssertEqual(selected, "1")
        XCTAssertNil(keys.handle(try digit(2, at: 10.4)))
        XCTAssertEqual(selected, "12", "two digits within 0.8 s")
        XCTAssertNil(keys.handle(try event("\r", code: 36, at: 11)))
        XCTAssertEqual(submits, 1, "Return submits through the panel's Submit")
        XCTAssertNil(keys.handle(try event("b", code: 11, at: 12)))
        XCTAssertEqual(selected, "B")
        XCTAssertNil(keys.handle(try event("\u{1b}", code: 53, at: 13)))
        XCTAssertNil(selected, "Esc clears it")
        // nothing highlighted: Return and Esc go on (to the hand)
        XCTAssertNotNil(keys.handle(try event("\r", code: 36, at: 14)))
        XCTAssertNotNil(keys.handle(try event("\u{1b}", code: 53, at: 14)))
        XCTAssertEqual(submits, 1)
        // a digit with Command is the menus'
        XCTAssertNotNil(keys.handle(try event("3", code: 20, at: 15, modifiers: .command)))
        XCTAssertNil(selected)
        // the key up of a digit is never ours to keep
        XCTAssertNotNil(keys.handle(try event("3", code: 20, at: 15, type: .keyUp)))
    }

    func testThePanelGoneLeavesTheDigitsAlone() throws {
        let id = UUID()
        keys.setBidPanel(BidPanelKeyHandle(panel: .init(maxBid: 5), selection: .constant(nil), submit: {}), id: id)
        keys.clearBidPanel(id: UUID())
        XCTAssertNotNil(keys.bidPanel, "only the panel that set it clears it")
        keys.clearBidPanel(id: id)
        XCTAssertNil(keys.bidPanel)
        XCTAssertNotNil(keys.handle(try digit(3, at: 1)), "no panel: the digit goes on")
    }

    func testNothingIsReadWhileATextFieldSheetOrPopoverHasTheKeys() throws {
        showBidPanel(.init(maxBid: 13))
        keys.keysFreeOverride = { _ in false }
        XCTAssertNotNil(keys.handle(try digit(4, at: 1)), "typed into chat")
        XCTAssertNotNil(keys.handle(try event("m", code: 46, at: 1)))
        XCTAssertNotNil(keys.handle(try event("`", code: 50, at: 1)))
        XCTAssertNil(selected)
        XCTAssertEqual(mutes, 0)
        XCTAssertEqual(overlay, [])
    }

    // MARK: - Voice keys

    func testMMutesAndHoldingTheGraveKeyShowsTheOverlay() throws {
        XCTAssertNil(keys.handle(try event("m", code: 46)))
        XCTAssertEqual(mutes, 1)
        XCTAssertNil(keys.handle(try event("`", code: 50)))
        XCTAssertNil(keys.handle(try event("`", code: 50, isRepeat: true)))
        XCTAssertEqual(overlay, [true])
        XCTAssertNil(keys.handle(try event("`", code: 50, type: .keyUp)))
        XCTAssertEqual(overlay, [true, false])
        // held, then the app loses the keys: closed
        _ = keys.handle(try event("`", code: 50))
        keys.appLostFocus()
        XCTAssertEqual(overlay, [true, false, true, false])
        // voice off: M and ` are plain keys
        keys.voiceOn = false
        XCTAssertNotNil(keys.handle(try event("m", code: 46)))
        XCTAssertNotNil(keys.handle(try event("`", code: 50)))
        XCTAssertEqual(mutes, 1)
    }

    // MARK: - The table

    func testOnlyTheTableThatAttachedDetachesAndTheMonitorGoesWithIt() throws {
        XCTAssertTrue(keys.isInstalled)
        let other = GameSKScene(size: CGSize(width: 10, height: 10))
        keys.detach(scene: other)
        XCTAssertTrue(keys.isInstalled, "another scene's disappear changes nothing")
        // a held overlay closes when the table goes
        _ = keys.handle(try event("`", code: 50))
        keys.detach(scene: scene)
        XCTAssertFalse(keys.isInstalled)
        XCTAssertEqual(overlay, [true, false])
        XCTAssertNotNil(keys.handle(try event("m", code: 46)), "no table: nothing is read")
        keys.attach(scene: scene, voiceOn: true) { [unowned self] in overlay.append($0) }
    }

    // MARK: - Where the keys are

    func testTheKeysAreFreeOnlyInTheKeyWindowWithNoTextFieldOrSheet() throws {
        keys.keysFreeOverride = nil
        // the scene is in no window: never free
        XCTAssertFalse(keys.context(for: try event("m", code: 46)).keysFree)
        // an offscreen window is never key
        let window = TestWindow(size: CGSize(width: 200, height: 200))
        defer { window.hide() }
        XCTAssertFalse(MacKeyFocus.keysFree(in: window.window))
        XCTAssertFalse(MacKeyFocus.keysFree(in: nil))
        // text takers
        XCTAssertTrue(MacKeyFocus.isText(NSTextView()))
        let label = NSTextView()
        label.isEditable = false
        XCTAssertFalse(MacKeyFocus.isText(label), "a selectable label takes no typing")
        XCTAssertTrue(MacKeyFocus.isText(NSTextField()))
        XCTAssertFalse(MacKeyFocus.isText(NSTextField(labelWithString: "x")))
        XCTAssertFalse(MacKeyFocus.isText(SKView()))
        XCTAssertFalse(MacKeyFocus.isText(nil))
    }

    func testMacKeyFocusFollowsTheFirstResponder() throws {
        let window = TestWindow(size: CGSize(width: 200, height: 200))
        defer { window.hide() }
        let text = NSTextView(frame: CGRect(x: 0, y: 0, width: 100, height: 40))
        window.add(text)
        let focus = MacKeyFocus(follow: false)
        focus.observe(window.window)
        XCTAssertFalse(focus.isEditingText)
        XCTAssertTrue(window.window.makeFirstResponder(text))
        XCTAssertTrue(focus.isEditingText, "a text view has the keys: Leave Game… gives Cmd-Delete back")
        XCTAssertTrue(window.window.makeFirstResponder(nil), "the window itself: nowhere")
        XCTAssertFalse(focus.isEditingText)
        focus.observe(nil)
        XCTAssertFalse(focus.isEditingText)
    }
}
#endif
