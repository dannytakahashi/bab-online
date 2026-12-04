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
/// runs `onReturn` (SwiftUI's `onSubmit` never reaches an AppKit view), the screen's focus
/// moves it to this field (a rising `focused`), and becoming first responder reports `onFocus`.
/// VoiceOver and the UI tests name it by `label` (its accessibility label and identifier).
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
            if rising, field.currentEditor() == nil {
                // after this update, once the field is in its window
                DispatchQueue.main.async { [weak field] in
                    guard let field, let window = field.window, field.currentEditor() == nil else { return }
                    window.makeFirstResponder(field)
                }
            }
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
            let report = parent.onFocus
            // not inside AppKit's responder change: SwiftUI state is set after it
            DispatchQueue.main.async { report() }
        }

        func fieldEndedEditing(_ field: NSTextField) {
            stopWatching()
            push(field.stringValue)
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
                MainActor.assumeIsolated {
                    // the field editor is shared: only while it still edits this field
                    guard let self, let field, let editor = field.currentEditor() as? NSTextView,
                          editor.textStorage === storage else { return }
                    self.push(editor.string)
                }
            }
        }

        private func stopWatching() {
            if let storageObserver { NotificationCenter.default.removeObserver(storageObserver) }
            storageObserver = nil
            watchedStorage = nil
        }

        // NSTextFieldDelegate

        func controlTextDidBeginEditing(_ note: Notification) {
            guard let field = note.object as? NSTextField else { return }
            watchEditor(of: field)
        }

        func controlTextDidChange(_ note: Notification) {
            guard let field = note.object as? NSTextField else { return }
            push(Self.currentText(of: field))
        }

        func controlTextDidEndEditing(_ note: Notification) {
            guard let field = note.object as? NSTextField else { return }
            push(field.stringValue)
        }

        func control(_ control: NSControl, textView: NSTextView, doCommandBy selector: Selector) -> Bool {
            guard selector == #selector(NSResponder.insertNewline(_:)), let onReturn = parent.onReturn else { return false }
            if let field = control as? NSTextField { push(Self.currentText(of: field)) }
            onReturn()
            return true
        }
    }
}
#endif
