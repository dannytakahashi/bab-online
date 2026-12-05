#if os(macOS)
import AppKit
import Combine

/// Where the keys are on the Mac (plan §3.4): whether a text field has them, for the menus
/// (Exit Game… and the lobbies' Leave give Cmd-Delete back to a text field, where it deletes to the line's start) and
/// the table's bare keys (never while a text field, a sheet or a popover has the keys).
///
/// `isEditingText` follows the key window's first responder (NSWindow's `firstResponder` is
/// KVO-observable), so a menu item's enabled state is right before the key press that needs it.
@MainActor
final class MacKeyFocus: ObservableObject {
    static let shared = MacKeyFocus()

    /// The key window's first responder is a text view (a text field's field editor, a text editor).
    @Published private(set) var isEditingText = false

    private var observation: NSKeyValueObservation?
    private weak var observed: NSWindow?
    private var subs: [AnyCancellable] = []

    /// `follow`: track the app's key window (the app's shared instance); a test tracks one window.
    init(follow: Bool = true) {
        guard follow else { return }
        let center = NotificationCenter.default
        center.publisher(for: NSWindow.didBecomeKeyNotification)
            .sink { [weak self] note in
                MainActor.assumeIsolated { self?.observe(note.object as? NSWindow) }
            }
            .store(in: &subs)
        center.publisher(for: NSWindow.didResignKeyNotification)
            .sink { [weak self] note in
                MainActor.assumeIsolated {
                    guard let self, (note.object as? NSWindow) === self.observed else { return }
                    self.observe(NSApp.keyWindow)
                }
            }
            .store(in: &subs)
        observe(NSApp.keyWindow)
    }

    /// Follows `window`'s first responder (nil: none, not editing).
    func observe(_ window: NSWindow?) {
        observation = nil
        observed = window
        guard let window else { return update(nil) }
        observation = window.observe(\.firstResponder, options: [.initial, .new]) { [weak self] window, _ in
            MainActor.assumeIsolated { self?.update(window.firstResponder) }
        }
    }

    private func update(_ responder: NSResponder?) {
        let editing = Self.isText(responder)
        if editing != isEditingText { isEditingText = editing }
    }

    /// A responder that takes typed text: an NSText (the field editor of an NSTextField or a
    /// SwiftUI TextField, an NSTextView), or a text field before its editor is up.
    static func isText(_ responder: NSResponder?) -> Bool {
        guard let responder else { return false }
        if let text = responder as? NSTextView { return text.isEditable }
        if responder is NSText { return true }
        if let field = responder as? NSTextField { return field.isEditable }
        return false
    }

    /// The bare keys are free in `window`: it is the key window, and no text field, sheet or
    /// popover (a child window, or another key window) has the keys.
    static func keysFree(in window: NSWindow?) -> Bool {
        tableKeysFree(table: window, eventWindow: window, voicePanel: nil)
    }

    /// The table's bare keys are free for a key event in `eventWindow`, with the voice panel's
    /// popover window `voicePanel` up (nil: none). The Mac's voice panel never freezes the table
    /// (audit 2026-12-04, item 3): its popover is no blocking child window of the table's, and
    /// a key typed while the popover has the keys is the table's too, unless a text field there
    /// has them. Any other sheet or popover still blocks, as before.
    static func tableKeysFree(table: NSWindow?, eventWindow: NSWindow?, voicePanel: NSWindow?) -> Bool {
        guard let table, let eventWindow else { return false }
        let voicePanel = voicePanel.flatMap { $0.isVisible ? $0 : nil }
        let otherChild = table.childWindows?.contains { $0 !== voicePanel && blocksTableKeys($0) } == true
        let fromPanel = voicePanel != nil && eventWindow === voicePanel
        guard eventWindow === table || fromPanel else { return false }
        let state = TableKeysState(eventInPanel: fromPanel,
                                   tableIsKey: table.isKeyWindow,
                                   panelIsKey: voicePanel?.isKeyWindow == true,
                                   tableHasSheet: table.attachedSheet != nil,
                                   otherChildWindowUp: otherChild,
                                   textHasKeys: isText((fromPanel ? voicePanel : table)?.firstResponder))
        return state.free
    }

    /// A child window of the table's that holds its keys while up (a profile popover): visible
    /// and able to take the keys. A click-through one (the trick review's hover popover, its
    /// window `ignoresMouseEvents`: GameSKScene+TrickReview+macOS.swift) is only something to
    /// look at and never blocks the table's keys.
    static func blocksTableKeys(_ child: NSWindow) -> Bool {
        child.isVisible && child.canBecomeKey && !child.ignoresMouseEvents
    }

    /// Where the keys are for one key event (pure: `tableKeysFree`'s decision, MacKeyFocusTests).
    struct TableKeysState: Equatable {
        /// The event came to the voice panel's popover (else to the table's window).
        var eventInPanel: Bool
        var tableIsKey: Bool
        var panelIsKey: Bool
        var tableHasSheet: Bool
        /// A sheet-like child window of the table's other than the voice panel (a profile popover).
        var otherChildWindowUp: Bool
        /// The event's window's first responder takes typed text.
        var textHasKeys: Bool

        var free: Bool {
            guard !tableHasSheet, !otherChildWindowUp, !textHasKeys else { return false }
            return eventInPanel ? panelIsKey : tableIsKey
        }
    }
}
#endif
