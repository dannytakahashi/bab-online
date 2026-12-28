#if os(macOS)
import AppKit

/// The rename alert's field on the Mac (TournamentRenameAlert): with Keyboard Navigation on, the
/// alert's focus starts on Cancel, so the name takes it as the alert's window becomes key, and
/// AppKit selects its words. Once per alert: a return from another app leaves the words alone.
@MainActor
final class TournamentRenameFocus {
    static let notification = NSWindow.didBecomeKeyNotification

    var awaited = false

    func take(_ note: Notification) {
        guard awaited, let window = note.object as? NSWindow, window.sheetParent != nil else { return }
        awaited = false
        DispatchQueue.main.async {
            guard let field = Self.editableField(in: window.contentView) else { return }
            window.makeFirstResponder(field)
        }
    }

    /// An input method is composing (pinyin's letters before the characters).
    var isComposing: Bool {
        (NSApp.keyWindow?.firstResponder as? NSTextView)?.hasMarkedText() ?? false
    }

    private static func editableField(in view: NSView?) -> NSTextField? {
        guard let view else { return nil }
        if let field = view as? NSTextField, field.isEditable { return field }
        return view.subviews.lazy.compactMap { editableField(in: $0) }.first
    }
}
#endif
