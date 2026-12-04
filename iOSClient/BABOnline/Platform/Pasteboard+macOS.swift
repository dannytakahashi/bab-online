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
        copySecret(text, expiresAt: expiresAt, on: .general)
    }

    /// The nspasteboard.org marker for a secret (a password): clipboard managers and history
    /// apps that honour it neither record nor show the item (the Admin window's reset link,
    /// 2026-12-04). It rides beside the text, as an empty item of its own type.
    static let concealedType = NSPasteboard.PasteboardType("org.nspasteboard.ConcealedType")

    /// `copySecret` on `board` (the tests' named pasteboard; the app's is `.general`).
    static func copySecret(_ text: String, expiresAt: Date?, on board: NSPasteboard) {
        let change = board.prepareForNewContents(with: .currentHostOnly)
        board.setString(text, forType: .string)
        board.setData(Data(), forType: concealedType)
        guard let expires = expiresAt else { return }
        let delay = max(0, expires.timeIntervalSinceNow)
        // the board by its name: an NSPasteboard is not Sendable
        let name = board.name
        DispatchQueue.main.asyncAfter(wallDeadline: .now() + delay) {
            let board = NSPasteboard(name: name)
            // the count prepareForNewContents returned (the writes keep it): nothing copied since
            guard board.changeCount == change else { return }
            board.clearContents()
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
