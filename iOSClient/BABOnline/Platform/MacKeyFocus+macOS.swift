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
        guard let window, window.isKeyWindow, window.attachedSheet == nil else { return false }
        if window.childWindows?.contains(where: { $0.isVisible && $0.canBecomeKey }) == true { return false }
        return !isText(window.firstResponder)
    }
}
#endif
