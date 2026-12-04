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

    func body(content: Content) -> some View {
        content
            .focused($focused)
            .onAppear(perform: claim)
            .onChange(of: focus.generation) { claim() }
            // Esc leaves the field: the keys go back to the window (the table's bare keys)
            .onExitCommand { focused = false }
    }

    private func claim() {
        guard focus.take() else { return }
        // the next turn: an inspector's field is in its window only once the open is laid out
        DispatchQueue.main.async { focused = true }
    }
}
#endif
