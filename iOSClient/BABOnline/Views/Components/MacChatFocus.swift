import SwiftUI

/// The Mac's chat field takes the cursor when the player opens the chat (Mac native-design audit
/// item 6, 2026-12-04: "put the cursor in the message field when chat opens. Today, typing at the
/// table before clicking the field sends bare keys to the game, so a typed "m" mutes your mic").
///
/// Only an open the player asked for: View > Show Chat, its Opt-Cmd-I, or the toolbar's chat
/// toggle (the table's, the main room's, the lobbies'). An inspector that shows by itself (the
/// remembered choice at launch or on arriving at a screen, a window grown back to room for the
/// table's) never takes the keys: the bare keys stay the table's. The toggle asks
/// (`toggled(open:at:)`), and the chat field that appears within `window` takes it (`take(at:)`),
/// once. A request nobody takes (a chat that never showed) lapses.
///
/// Pure; shared so it compiles everywhere (iOS never asks: `macChatField()` is the identity there).
struct MacChatFocusRequest: Equatable {
    /// How long a request waits for its field (the inspector's open takes a frame or two).
    static let window: TimeInterval = 1.5

    /// When the player last opened a chat; nil: no request.
    private(set) var requestedAt: TimeInterval?

    /// The player toggled a chat: opening asks for the field; closing drops any request.
    mutating func toggled(open: Bool, at now: TimeInterval) {
        requestedAt = open ? now : nil
    }

    /// A chat field appeared (or the request changed while one shows): whether it takes the
    /// cursor. A request is taken once; a stale one lapses.
    mutating func take(at now: TimeInterval) -> Bool {
        guard let at = requestedAt else { return false }
        requestedAt = nil
        let age = now - at
        return age >= 0 && age <= Self.window
    }
}

extension View {
    /// The Mac: this chat field takes the cursor when the player opens its chat
    /// (`MacChatFocusRequest`), and Esc in it gives the keys back to the window (the table's bare
    /// keys, keyboard-only play). iOS: nothing.
    @ViewBuilder
    func macChatField() -> some View {
        #if os(macOS)
        modifier(MacChatFieldFocus())
        #else
        self
        #endif
    }
}

#if os(macOS)
/// The app's one chat focus request (one main window, one chat inspector at a time).
@MainActor
final class MacChatFocus: ObservableObject {
    static let shared = MacChatFocus()

    private(set) var request = MacChatFocusRequest()
    /// Bumped by every request, so a chat field already on screen hears it too.
    @Published private(set) var generation = 0

    /// A chat toggle (the menu's, its key's or a toolbar's) opened (`open`) or closed its chat.
    func toggled(open: Bool, now: TimeInterval = ProcessInfo.processInfo.systemUptime) {
        request.toggled(open: open, at: now)
        generation &+= 1
    }

    /// A chat field asks whether it takes the cursor now.
    func take(now: TimeInterval = ProcessInfo.processInfo.systemUptime) -> Bool {
        request.take(at: now)
    }
}

/// A chat field's focus on the Mac (`macChatField()`).
private struct MacChatFieldFocus: ViewModifier {
    @FocusState private var focused: Bool
    @ObservedObject private var focus = MacChatFocus.shared
    /// Where the field is (`MacChatFieldCaret`): the open's cursor goes to the end of its draft.
    @State private var host = MacChatFieldCaret.Host()

    func body(content: Content) -> some View {
        content
            .focused($focused)
            .background(MacChatFieldCaret(host: host))
            .onAppear(perform: claim)
            .onChange(of: focus.generation) { claim() }
            // Esc leaves the field: the keys go back to the window (the table's bare keys)
            .onExitCommand { focused = false }
    }

    private func claim() {
        guard focus.take() else { return }
        // the next turn: an inspector's field is in its window only once the open is laid out
        DispatchQueue.main.async {
            focused = true
            MacChatFieldCaret.toEnd(of: host.view)
        }
    }
}

/// The open's cursor at the end of the draft. AppKit selects a field's whole text when it is
/// made first responder from code (as Tab does), so the first key typed after an open replaced a
/// draft kept from before the chat was hidden (VM run chatcmd3, LobbyControlsTests: "gl", then
/// "!" read "!"). Only this field's whole-text selection is collapsed, so a click that already
/// placed the cursor keeps it. A view behind the field (its frame) tells its editor from another.
private struct MacChatFieldCaret: NSViewRepresentable {
    final class Host {
        weak var view: NSView?
    }

    let host: Host

    func makeNSView(context: Context) -> NSView {
        let view = NSView()
        host.view = view
        return view
    }

    func updateNSView(_ nsView: NSView, context: Context) {
        host.view = nsView
    }

    /// The focus lands as SwiftUI next updates: look a few times, a frame or two apart.
    @MainActor
    static func toEnd(of view: NSView?, tries: Int = 8) {
        guard let view, let window = view.window, tries > 0 else { return }
        if collapse(window.firstResponder, behind: view) { return }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.03) {
            toEnd(of: view, tries: tries - 1)
        }
    }

    /// When `responder` is the field editor of the field over `view`: a whole-text selection
    /// becomes the insertion point at its end, and true (done, whether it moved or not).
    @MainActor
    @discardableResult
    static func collapse(_ responder: NSResponder?, behind view: NSView) -> Bool {
        guard let editor = responder as? NSTextView, editor.isFieldEditor,
              let field = editor.delegate as? NSView, field.window === view.window,
              field.convert(field.bounds, to: nil).intersects(view.convert(view.bounds, to: nil)) else { return false }
        let length = (editor.string as NSString).length
        let selected = editor.selectedRange()
        if length > 0, selected.location == 0, selected.length == length {
            editor.setSelectedRange(NSRange(location: length, length: 0))
        }
        return true
    }
}
#endif
