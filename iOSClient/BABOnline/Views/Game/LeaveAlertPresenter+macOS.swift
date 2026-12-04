#if os(macOS)
import AppKit

/// The macOS half of LeaveAlertPresenter.swift, with the same API: the in-game Leave ("Exit
/// game?") and the tournament lobby's Leave / End Tournament / Stop Watching as an NSAlert,
/// shown as a sheet on the window (on top of a sheet that is already up, as the iOS half
/// presents on top of whatever the host presents).
///
/// Each presentation is its own NSAlert, and its completion answers for that alert only, so a
/// closed or reopened alert never answers (the iOS half's `alert === current` guard). The
/// confirm button is destructive and is never the Return key (Cmd-Delete is its key, the HIG's
/// for a dialog's destructive button); the keep button is Escape.
@MainActor
final class LeaveAlertPresenter {
    /// `confirm`: the destructive button; `keep`: the cancel button.
    enum Answer: Equatable { case confirm, keep }

    /// The alert's words, and the identifiers of its two buttons (the buttons' accessibility
    /// identifiers; nil: none, as the in-game alert, found by its titles). The same as the iOS
    /// half's, which the shared callers build.
    struct Words: Equatable {
        var title: String
        var message: String
        var confirm: String
        var keep: String
        var confirmIdentifier: String?
        var keepIdentifier: String?

        /// The in-game Leave ("Exit game?", #235).
        static func exitGame(message: String) -> Words {
            Words(title: LeaveAlertPresenter.title, message: message, confirm: "Exit Game", keep: "Cancel")
        }
    }

    nonisolated static let title = "Exit game?"
    /// The destructive button's key with Command: Cmd-Delete, the macOS HIG's key for a dialog's
    /// destructive button (owner 2026-12-04, "I'd rather match the guidelines"). The Delete key's
    /// character (what `charactersIgnoringModifiers` reads for it).
    nonisolated static let confirmKey = "\u{7f}"
    /// The Delete key's virtual key code.
    nonisolated static let deleteKeyCode: UInt16 = 51
    /// Cmd-Delete is also Leave Game…'s key, so the alert takes a Cmd-Delete only as its own,
    /// fresh press: never an auto-repeat of a held key, and never one within this long of the
    /// alert opening (a doubled press). `holdsBack`.
    nonisolated static let armDelay: TimeInterval = 0.35

    /// Whether a key-down reaching the open alert is held back from it: a Cmd-Delete that is an
    /// auto-repeat, or that comes within `armDelay` of `presentedAt` (both on the system uptime
    /// clock, NSEvent.timestamp's). Any other key goes on.
    nonisolated static func holdsBack(_ event: NSEvent, presentedAt: TimeInterval) -> Bool {
        guard event.type == .keyDown, event.keyCode == deleteKeyCode,
              event.modifierFlags.contains(.command) else { return false }
        return event.isARepeat || event.timestamp - presentedAt < armDelay
    }

    /// The open alert (nil: none, or closing).
    private var alert: NSAlert?
    /// The open alert's key monitor (`holdsBack`); nil while none is open.
    private var keyGuard: Any?
    /// When the open alert was presented (system uptime).
    private(set) var presentedAt: TimeInterval = 0
    /// `close(done:)`'s callbacks, run when that alert's sheet has ended.
    private var doneAfterEnd: [ObjectIdentifier: () -> Void] = [:]

    /// The window an alert goes on (nil: the main window, or the sheet on top of it).
    /// LeaveAlertPresenterMacTests pass a hidden window of their own.
    private let host: (() -> NSWindow?)?

    init(host: (() -> NSWindow?)? = nil) {
        self.host = host
    }

    var isUp: Bool { alert != nil }

    /// For tests: the open alert (nil: none, or closing).
    var openAlert: NSAlert? { alert }

    /// For tests: the held-press guard is installed (an alert is open).
    var guardsKeys: Bool { keyGuard != nil }

    /// The open alert is on screen as a sheet: false for one AppKit never attached, so the
    /// tournament lobby discards it and it never locks its entry point.
    var isPresented: Bool {
        guard let a = alert else { return false }
        return a.window.sheetParent != nil || a.window.isVisible
    }

    /// The open alert's message (nil: none open).
    var message: String? { alert?.informativeText }

    /// The in-game Leave: "Exit game?" showing `message` (`Words.exitGame`).
    @discardableResult
    func present(message: String, answered: @escaping (Answer) -> Void) -> Bool {
        present(.exitGame(message: message), answered: answered)
    }

    /// Opens the alert with `words`; `answered` runs once, after the player clicks a button
    /// (not after `close` or `discard`). false: there was no window to present on.
    @discardableResult
    func present(_ words: Words, answered: @escaping (Answer) -> Void) -> Bool {
        guard alert == nil, let host = hostWindow() else { return false }
        let a = NSAlert()
        a.alertStyle = .warning
        a.messageText = words.title
        a.informativeText = words.message
        let confirm = a.addButton(withTitle: words.confirm)
        let keep = a.addButton(withTitle: words.keep)
        confirm.hasDestructiveAction = true
        // a destructive choice is never the Return key, but the keyboard reaches it, so a player
        // with no mouse and Full Keyboard Access off can leave (keyboard-only play, 2026-12-04):
        // Cmd-Delete, the HIG's key for a dialog's destructive button. Cmd-Delete is also Leave
        // Game…'s key, so the guard below keeps a held or doubled press from opening this alert
        // and confirming it in one move.
        confirm.keyEquivalent = Self.confirmKey
        confirm.keyEquivalentModifierMask = .command
        keep.keyEquivalent = "\u{1b}"       // Escape keeps
        if let id = words.confirmIdentifier { confirm.setAccessibilityIdentifier(id) }
        if let id = words.keepIdentifier { keep.setAccessibilityIdentifier(id) }
        alert = a
        installKeyGuard()
        a.beginSheetModal(for: host) { [weak self] response in
            self?.ended(a, response, answered)
        }
        return true
    }

    /// The open alert's message changes where it stands (the same alert and buttons; the
    /// sheet grows or shrinks to the new text). Nothing open: nothing changes.
    func update(message: String) {
        guard let a = alert, a.informativeText != message else { return }
        a.informativeText = message
        a.layout()
    }

    /// Whether the open alert's destructive button can be clicked (nil: none open).
    var confirmEnabled: Bool? { alert?.buttons.first?.isEnabled }

    /// Enables or disables the open alert's destructive button where it stands (the tournament
    /// lobby's Cancel waits for the session). Nothing open: nothing changes.
    func setConfirmEnabled(_ on: Bool) {
        guard let button = alert?.buttons.first, button.isEnabled != on else { return }
        button.isEnabled = on
    }

    /// The sheet of `a` ended: a button answers for the open alert only; `close` runs its
    /// `done`; a discarded alert, or one that ended some other way, answers nothing. The
    /// callbacks run on the next main-actor turn, once AppKit has detached the sheet, so an
    /// alert they present again goes on the window, never on the closing sheet.
    private func ended(_ a: NSAlert, _ response: NSApplication.ModalResponse, _ answered: @escaping (Answer) -> Void) {
        if let done = doneAfterEnd.removeValue(forKey: ObjectIdentifier(a)) {
            DispatchQueue.main.async { done() }
            return
        }
        guard alert === a else { return }
        alert = nil
        removeKeyGuard()
        let answer: Answer
        switch response {
        case .alertFirstButtonReturn: answer = .confirm
        case .alertSecondButtonReturn: answer = .keep
        default: return
        }
        DispatchQueue.main.async { answered(answer) }
    }

    /// Ends the open alert's sheet; `done` runs once it is gone, so the next alert can be
    /// presented then. Nothing is open: nothing runs.
    func close(done: @escaping () -> Void) {
        guard let a = alert else { return }
        alert = nil  // from here its buttons do nothing (`ended`)
        removeKeyGuard()
        guard let parent = a.window.sheetParent else { done(); return }
        doneAfterEnd[ObjectIdentifier(a)] = done
        parent.endSheet(a.window, returnCode: .abort)
    }

    /// The table (or the lobby, or the choice) went away: drop the alert without a callback.
    func discard() {
        guard let a = alert else { return }
        alert = nil
        removeKeyGuard()
        a.window.sheetParent?.endSheet(a.window, returnCode: .abort)
    }

    /// A local key monitor while the alert is open: a Cmd-Delete that `holdsBack` never reaches
    /// the sheet (the button's key equivalent), every other event goes on.
    private func installKeyGuard() {
        removeKeyGuard()
        let at = ProcessInfo.processInfo.systemUptime
        presentedAt = at
        keyGuard = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { event in
            Self.holdsBack(event, presentedAt: at) ? nil : event
        }
    }

    private func removeKeyGuard() {
        if let keyGuard { NSEvent.removeMonitor(keyGuard) }
        keyGuard = nil
    }

    /// The window to present on: the main window (or the injected one), or the sheet on top of it.
    private func hostWindow() -> NSWindow? {
        var host = self.host.map { $0() } ?? NSApp.mainWindow ?? NSApp.keyWindow
            ?? NSApp.windows.first { $0.isVisible && $0.canBecomeMain }
        while let sheet = host?.attachedSheet, sheet.isVisible { host = sheet }
        return host
    }
}
#endif
