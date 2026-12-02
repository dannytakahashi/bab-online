#if os(macOS)
import AppKit

// The macOS half of Pasteboard.swift: the same names and signatures as the iOS half.

extension Pasteboard {
    /// `text` as plain text on this Mac only (never Universal Clipboard: `.currentHostOnly`),
    /// cleared at `expiresAt` if nothing else was copied since (nil: kept). NSPasteboard has no
    /// expiry of its own, so the clear is a timer on the wall clock (DispatchWallTime keeps
    /// counting while the Mac sleeps; DispatchTime would clear late by the whole sleep); a quit
    /// before it leaves the text there.
    static func copySecret(_ text: String, expiresAt: Date?) {
        let board = NSPasteboard.general
        let change = board.prepareForNewContents(with: .currentHostOnly)
        board.setString(text, forType: .string)
        guard let expires = expiresAt else { return }
        let delay = max(0, expires.timeIntervalSinceNow)
        DispatchQueue.main.asyncAfter(wallDeadline: .now() + delay) {
            // the count prepareForNewContents returned (setString keeps it): nothing copied since
            guard NSPasteboard.general.changeCount == change else { return }
            NSPasteboard.general.clearContents()
        }
    }
}

extension Keyboard {
    /// Ends text editing wherever it is (the key window's first responder resigns).
    static func dismiss() {
        _ = NSApp.keyWindow?.makeFirstResponder(nil)
    }
}
#endif
