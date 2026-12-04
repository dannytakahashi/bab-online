#if os(macOS)
import AppKit
import SwiftUI

/// The sign-in / register text fields on the Mac: AppKit's own NSTextField / NSSecureTextField
/// (rounded bezel, extra large, the system's focus ring: the look SwiftUI's `.roundedBorder`
/// field drew), wired so that text AutoFill puts in reaches the SwiftUI binding whichever way
/// AppKit writes it (owner 2026-12-04, Mac App Store 1.2.12 (69) from TestFlight: "when I try
/// to sign in I get the accurate 1password popup, but when I click it to fill it doesn't fill").
///
/// How AppKit fills (read from AppKit / AutoFillUI on macOS 27.2: the block in
/// `-[NSAutoFillHeuristicController performTextOperations:resultHandler:]`): every field of the
/// AutoFill group (`AFUITargetDetectionController.autoFillGroup`, content type -> responder)
/// gets its value by `-[NSControl _setStringValueAndPostNotification:]` (setStringValue: and
/// NSControlTextDidChangeNotification) when the group holds the text field, or by
/// `-[NSTextView setString:]` when it holds the FIELD EDITOR, which posts nothing; the focused
/// client also gets `insertText:replacementRange:`. The group holds the field editor for the
/// field being edited whenever it is worked out from the window's first responder
/// (`_windowDidBecomeKey:` -> `_showAutoFillPanelIfNecessaryForView:` with `firstResponder`,
/// e.g. the window becoming key again after a password manager's own window), for SwiftUI's
/// fields and plain AppKit ones alike (seen in the tart guest with `AFUIAdapter` /
/// `AFUITargetDetectionController`). SwiftUI's TextField / SecureField update their binding only
/// from controlTextDidChange (`PlatformTextFieldCoordinator`), so a `setString:` on the field
/// editor showed the text in the field while the binding, and with it Sign In's enabled state
/// and what it sends, kept the old value (empty): measured on SwiftUI's own fields, and the
/// same for a text field's value set with no notification. An AppKit app that reads
/// `stringValue` when it signs in never notices; a SwiftUI binding does.
///
/// So this field sends its text to the binding on every path: typing and `insertText`
/// (controlTextDidChange), `setStringValue:` with or without the notification (`onSet`), and
/// any change to the field editor's text while this field is being edited, `setString:`
/// included (the field editor's NSTextStorage `didProcessEditingNotification`, observed from
/// becoming first responder to the end of editing), plus once more when editing ends. Return
/// runs `onReturn` (SwiftUI's `onSubmit` never reaches an AppKit view), Esc `onEscape` when
/// given (the register's way back), the screen's focus
/// moves it to this field (a rising `focused`), and becoming first responder reports `onFocus`.
/// VoiceOver and the UI tests name it by `label` (its accessibility label and identifier).
///
/// What this does NOT fix (AppKit's own, measured on macOS 27.2 with
/// `AFUITargetDetectionController.autoFillModeForResponder:`, plain AppKit fields the same):
/// AutoFill's group worked out from the window's first responder (`_windowDidBecomeKey:`, e.g.
/// after a password manager's own window gave key back) with USERNAME being edited holds only
/// `username -> field editor`: `+[AFUIAdapter gatherRespondersFromResponder:]` collects the
/// text fields (never the field editor inside one), the field editor is not among them
/// (`textInputRespondersFromResponders:currentResponder:indexOfCurrent:` matches by identity),
/// and with no index for the current field no password field is "after" it. Such a fill
/// writes the username alone. So a write like that (the field editor's text replaced whole
/// with no typing: `setString:`, no `textDidChange`) reports `onFilled`, and the sign-in moves
/// the focus to Password when it is empty: Password becoming first responder shows the
/// AutoFill list again, built from the field this time (both fields), so a second pick fills
/// the login. With Password being edited the group holds both (the case fixed here).
///
/// The username field (not the password ones) turns the field editor's automatic spelling
/// correction and text replacement off while it edits, as the SwiftUI field's
/// `.autocorrectionDisabled()` did, and gives the shared field editor its settings back after.
struct MacAuthTextField: NSViewRepresentable {
    let label: String
    @Binding var text: String
    var secure = false
    let contentType: NSTextContentType
    /// The screen's focus is on this field: going true makes it first responder.
    var focused = false
    /// The field became first responder (a click, Tab, AutoFill's own focus).
    var onFocus: () -> Void = {}
    /// Return in the field.
    var onReturn: (() -> Void)?
    /// The field editor's text was replaced whole with no typing (AutoFill's `setString:`).
    var onFilled: (() -> Void)?
    /// Esc in the field (`cancelOperation:`); nil leaves Esc to the field editor.
    var onEscape: (() -> Void)?

    /// The width with no width proposed (the card always proposes its own).
    static let idealWidth: CGFloat = 240

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    func makeNSView(context: Context) -> NSTextField {
        let field: NSTextField
        if secure {
            let secureField = SecureField()
            secureField.sync = context.coordinator
            field = secureField
        } else {
            let plainField = PlainField()
            plainField.sync = context.coordinator
            field = plainField
        }
        field.bezelStyle = .roundedBezel
        field.isBezeled = true
        field.controlSize = .extraLarge
        // SwiftUI's `.roundedBorder` field at `.extraLarge` kept the 13 pt system font
        field.font = .systemFont(ofSize: NSFont.systemFontSize)
        field.usesSingleLineMode = true
        field.cell?.isScrollable = true
        field.cell?.wraps = false
        field.lineBreakMode = .byClipping
        field.placeholderString = ""
        field.delegate = context.coordinator
        field.setContentHuggingPriority(.defaultLow, for: .horizontal)
        field.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        context.coordinator.field = field
        context.coordinator.apply(self, to: field)
        return field
    }

    func updateNSView(_ field: NSTextField, context: Context) {
        context.coordinator.parent = self
        context.coordinator.apply(self, to: field)
    }

    static func dismantleNSView(_ field: NSTextField, coordinator: Coordinator) {
        coordinator.stopWatching()
        coordinator.restoreCorrections()
        coordinator.stopFollowingWindow()
    }

    func sizeThatFits(_ proposal: ProposedViewSize, nsView: NSTextField, context: Context) -> CGSize? {
        // the proposed width (the card's), the field's own height
        let width = proposal.width.flatMap { $0.isFinite ? $0 : nil } ?? Self.idealWidth
        return CGSize(width: width, height: nsView.intrinsicContentSize.height)
    }

    // MARK: - The two AppKit fields

    /// What the fields tell the coordinator.
    @MainActor
    protocol Sync: AnyObject {
        func fieldSet(_ field: NSTextField)
        func fieldBecameFirstResponder(_ field: NSTextField)
        func fieldEndedEditing(_ field: NSTextField)
        func fieldMovedToWindow(_ field: NSTextField)
    }

    /// The username field.
    final class PlainField: NSTextField {
        weak var sync: Sync?
        override var stringValue: String {
            get { super.stringValue }
            set {
                super.stringValue = newValue
                sync?.fieldSet(self)
            }
        }
        override func becomeFirstResponder() -> Bool {
            let became = super.becomeFirstResponder()
            if became { sync?.fieldBecameFirstResponder(self) }
            return became
        }
        override func textDidEndEditing(_ notification: Notification) {
            super.textDidEndEditing(notification)
            sync?.fieldEndedEditing(self)
        }
        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            sync?.fieldMovedToWindow(self)
        }
    }

    /// The password fields.
    final class SecureField: NSSecureTextField {
        weak var sync: Sync?
        override var stringValue: String {
            get { super.stringValue }
            set {
                super.stringValue = newValue
                sync?.fieldSet(self)
            }
        }
        override func becomeFirstResponder() -> Bool {
            let became = super.becomeFirstResponder()
            if became { sync?.fieldBecameFirstResponder(self) }
            return became
        }
        override func textDidEndEditing(_ notification: Notification) {
            super.textDidEndEditing(notification)
            sync?.fieldEndedEditing(self)
        }
        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            sync?.fieldMovedToWindow(self)
        }
    }

    // MARK: - Coordinator

    @MainActor
    final class Coordinator: NSObject, NSTextFieldDelegate, Sync {
        var parent: MacAuthTextField
        weak var field: NSTextField?
        /// The binding is being written into the field (`apply`): nothing goes back.
        private var applying = false
        /// `focused` as last applied, so only a rising edge moves the focus.
        private var wasFocused = false
        /// The field editor's text storage watched while this field is edited.
        private weak var watchedStorage: NSTextStorage?
        private var storageObserver: NSObjectProtocol?
        /// A whole replacement of the field editor's text not (yet) followed by a text change:
        /// AutoFill's `setString:` (typing, pasting and undo all end in `textDidChange`).
        private var silentWrite = false
        /// The field editor whose corrections the username field turned off, and their values.
        private weak var correctedEditor: NSTextView?
        private var savedCorrections: (spelling: Bool, replacement: Bool)?

        init(_ parent: MacAuthTextField) { self.parent = parent }

        /// The field's current text: the field editor's while it is edited.
        static func currentText(of field: NSTextField) -> String {
            if let editor = field.currentEditor() as? NSTextView { return editor.string }
            return field.stringValue
        }

        /// Writes the representable's values into the field.
        func apply(_ parent: MacAuthTextField, to field: NSTextField) {
            applying = true
            defer { applying = false }
            // SwiftUI writes the environment's control size into a hosted control after
            // makeNSView (AuthField sets `.controlSize(.extraLarge)`); kept here as well
            if field.controlSize != .extraLarge { field.controlSize = .extraLarge }
            if field.contentType != parent.contentType { field.contentType = parent.contentType }
            if field.accessibilityLabel() != parent.label { field.setAccessibilityLabel(parent.label) }
            if field.accessibilityIdentifier() != parent.label { field.setAccessibilityIdentifier(parent.label) }
            if Self.currentText(of: field) != parent.text {
                if let editor = field.currentEditor() as? NSTextView {
                    editor.string = parent.text
                } else {
                    field.stringValue = parent.text
                }
            }
            let rising = parent.focused && !wasFocused
            wasFocused = parent.focused
            // after this update, once the field is in its window
            if rising { DispatchQueue.main.async { [weak self] in self?.takeFocusIfWanted() } }
        }

        /// The screen's focus is on this field and the field is not being edited: make it first
        /// responder. Run on a rising `focused` and again when the field reaches a window and
        /// when that window becomes key (VM run 2026-12-04: a rising edge spent while the field
        /// had no window yet, or AppKit's own pick of the first key view (Username) when the
        /// window became key, left the cursor out of Password for good).
        func takeFocusIfWanted() {
            guard parent.focused, let field, let window = field.window, field.currentEditor() == nil else { return }
            movingFocus = true
            defer { movingFocus = false }
            window.makeFirstResponder(field)
        }

        /// `takeFocusIfWanted` is moving the cursor (its first-responder change is reported).
        private var movingFocus = false

        /// A first-responder change the person made: a click or a key (Tab, Shift-Tab). Others
        /// (AppKit's own pick of the window's first key view when it becomes key, or one made in
        /// code elsewhere) are not reported to the screen's focus, so they never overrule the
        /// field the screen chose (review of the VM fix, 2026-12-04: AppKit's pick of Username,
        /// reported after the sign-in's focus = .password, left the cursor in Username).
        nonisolated static func isPersonsEvent(_ type: NSEvent.EventType?) -> Bool {
            switch type {
            case .leftMouseDown, .rightMouseDown, .otherMouseDown, .keyDown: true
            default: false
            }
        }

        /// The window that `takeFocusIfWanted` follows: its becoming key re-applies the focus.
        private weak var keyWindow: NSWindow?
        private var keyObserver: NSObjectProtocol?

        func fieldMovedToWindow(_ field: NSTextField) {
            if keyWindow !== field.window {
                if let keyObserver { NotificationCenter.default.removeObserver(keyObserver) }
                keyObserver = nil
                keyWindow = field.window
                if let window = field.window {
                    // no queue: run inside the post (AppKit posts it on the main thread), while
                    // the event that made the window key is still `NSApp.currentEvent`
                    keyObserver = NotificationCenter.default.addObserver(
                        forName: NSWindow.didBecomeKeyNotification, object: window, queue: nil
                    ) { [weak self] _ in
                        MainActor.assumeIsolated {
                            self?.windowBecameKey(during: NSApp.currentEvent?.type)
                        }
                    }
                }
            }
            DispatchQueue.main.async { [weak self] in self?.takeFocusIfWanted() }
        }

        /// The field's window became key during an event of `type`. A click that made it key
        /// also picks the field it lands on: the cursor is never pulled back from it (review,
        /// 2026-12-04: a click on Username after another window was key went back to Password).
        /// Otherwise the screen's focus is applied again after AppKit's own first-responder pick.
        func windowBecameKey(during type: NSEvent.EventType?) {
            guard !Self.isPersonsEvent(type) else { return }
            DispatchQueue.main.async { [weak self] in self?.takeFocusIfWanted() }
        }

        /// Whether a first-responder change during an event of `type` goes to the screen's focus:
        /// the person's own (`isPersonsEvent`) and `takeFocusIfWanted`'s.
        func reportsFocus(during type: NSEvent.EventType?) -> Bool {
            movingFocus || Self.isPersonsEvent(type)
        }

        func stopFollowingWindow() {
            if let keyObserver { NotificationCenter.default.removeObserver(keyObserver) }
            keyObserver = nil
            keyWindow = nil
        }

        /// The field's text to the binding (never while the binding is written into it).
        func push(_ value: String) {
            guard !applying, parent.text != value else { return }
            parent.text = value
        }

        // Sync

        func fieldSet(_ field: NSTextField) {
            push(Self.currentText(of: field))
        }

        func fieldBecameFirstResponder(_ field: NSTextField) {
            watchEditor(of: field)
            suppressCorrections(in: field)
            // Only the person's own moves (a click, Tab) and this field's `takeFocusIfWanted`
            // change the screen's focus (`isPersonsEvent`). Read now: the event is current only
            // inside AppKit's responder change.
            guard reportsFocus(during: NSApp.currentEvent?.type) else { return }
            // not inside AppKit's responder change: SwiftUI state is set after it, and only if
            // this field still has the cursor then
            DispatchQueue.main.async { [weak self, weak field] in
                guard let self, let field, field.currentEditor() != nil else { return }
                self.parent.onFocus()
            }
        }

        func fieldEndedEditing(_ field: NSTextField) {
            stopWatching()
            restoreCorrections()
            push(field.stringValue)
        }

        /// The username field: no automatic spelling correction or text replacement (a username
        /// is sent as typed), as SwiftUI's `.autocorrectionDisabled()` did on the Mac.
        private func suppressCorrections(in field: NSTextField) {
            guard !parent.secure, let editor = field.currentEditor() as? NSTextView else { return }
            if correctedEditor !== editor {
                restoreCorrections()
                correctedEditor = editor
                savedCorrections = (editor.isAutomaticSpellingCorrectionEnabled, editor.isAutomaticTextReplacementEnabled)
            }
            editor.isAutomaticSpellingCorrectionEnabled = false
            editor.isAutomaticTextReplacementEnabled = false
        }

        /// The window's field editor is shared (chat, the other fields): its settings go back.
        func restoreCorrections() {
            if let editor = correctedEditor, let saved = savedCorrections {
                editor.isAutomaticSpellingCorrectionEnabled = saved.spelling
                editor.isAutomaticTextReplacementEnabled = saved.replacement
            }
            correctedEditor = nil
            savedCorrections = nil
        }

        /// Every change to the field editor's text (typing, insertText, AutoFill's `setString:`).
        private func watchEditor(of field: NSTextField) {
            guard let editor = field.currentEditor() as? NSTextView, let storage = editor.textStorage else { return }
            if storage === watchedStorage { return }
            stopWatching()
            watchedStorage = storage
            storageObserver = NotificationCenter.default.addObserver(
                forName: NSTextStorage.didProcessEditingNotification, object: storage, queue: nil
            ) { [weak self, weak field] note in
                guard let storage = note.object as? NSTextStorage,
                      storage.editedMask.contains(.editedCharacters) else { return }
                let edited = storage.editedRange, length = storage.length
                MainActor.assumeIsolated {
                    // the field editor is shared: only while it still edits this field
                    guard let self, let field, let editor = field.currentEditor() as? NSTextView,
                          editor.textStorage === storage else { return }
                    self.push(editor.string)
                    if !self.applying, edited.location == 0, edited.length == length, length > 0, !editor.hasMarkedText() {
                        self.noteWholeReplacement()
                    }
                }
            }
        }

        /// The text was replaced whole: unless a text change follows in this turn (typing,
        /// pasting over a selection, undo), it was a write like AutoFill's `setString:`.
        private func noteWholeReplacement() {
            silentWrite = true
            DispatchQueue.main.async { [weak self] in
                guard let self, self.silentWrite else { return }
                self.silentWrite = false
                self.parent.onFilled?()
            }
        }

        func stopWatching() {
            if let storageObserver { NotificationCenter.default.removeObserver(storageObserver) }
            storageObserver = nil
            watchedStorage = nil
        }

        // NSTextFieldDelegate

        func controlTextDidBeginEditing(_ note: Notification) {
            guard let field = note.object as? NSTextField else { return }
            watchEditor(of: field)
            suppressCorrections(in: field)
        }

        func controlTextDidChange(_ note: Notification) {
            guard let field = note.object as? NSTextField else { return }
            silentWrite = false
            push(Self.currentText(of: field))
        }

        func controlTextDidEndEditing(_ note: Notification) {
            guard let field = note.object as? NSTextField else { return }
            push(field.stringValue)
        }

        func control(_ control: NSControl, textView: NSTextView, doCommandBy selector: Selector) -> Bool {
            if selector == #selector(NSResponder.cancelOperation(_:)), let onEscape = parent.onEscape {
                onEscape()
                return true
            }
            guard selector == #selector(NSResponder.insertNewline(_:)), let onReturn = parent.onReturn else { return false }
            if let field = control as? NSTextField { push(Self.currentText(of: field)) }
            onReturn()
            return true
        }
    }
}
#endif
