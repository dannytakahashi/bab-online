import SwiftUI

extension View {
    /// Keeps a chat's message list on its newest message: when it appears,
    /// when a message arrives (animated), and when the list gets shorter (the
    /// keyboard opening, a layout change), so typing never hides the latest
    /// messages. Apply to the messages' ScrollView inside its ScrollViewReader.
    func followsNewestMessage<ID: Hashable>(_ proxy: ScrollViewProxy, lastID: ID?, count: Int) -> some View {
        modifier(FollowsNewestMessage(proxy: proxy, lastID: lastID, count: count))
    }
}

private struct FollowsNewestMessage<ID: Hashable>: ViewModifier {
    let proxy: ScrollViewProxy
    let lastID: ID?
    let count: Int
    @State private var height: CGFloat = 0

    func body(content: Content) -> some View {
        content
            .onAppear { scrollToNewest(animated: false) }
            .onChange(of: count) { scrollToNewest(animated: true) }
            .onGeometryChange(for: CGFloat.self, of: { $0.size.height }) { newHeight in
                let shrank = height > 0 && newHeight < height - 0.5
                height = newHeight
                if shrank { scrollToNewest(animated: false) }
            }
    }

    private func scrollToNewest(animated: Bool) {
        guard let lastID else { return }
        if animated {
            // marked as the chat's own scroll, the one animation a Mac chat inspector lets through
            // (`chatLaidOutInPlace`)
            var t = Transaction(animation: .easeOut(duration: 0.2))
            t[ChatScrollAnimation.self] = true
            withTransaction(t) { proxy.scrollTo(lastID, anchor: .bottom) }
        } else {
            proxy.scrollTo(lastID, anchor: .bottom)
        }
    }
}

/// A transaction that is a chat's own scroll to its newest message (`FollowsNewestMessage`).
struct ChatScrollAnimation: TransactionKey {
    static let defaultValue = false
}

extension View {
    /// The Mac: a chat in the window's inspector is laid out where it ends from its first frame,
    /// never carried by an animation from outside it; only its own scroll to the newest message
    /// (`ChatScrollAnimation`) animates. The main room's chat comes in with the room inside
    /// ContentView's 0.3 s screen change (a sign-in, the splash's hand-off, leaving a game), and
    /// its input row was laid out near the panel's top and slid down to the bottom in it (owner
    /// 2026-12-06, "the chat's input field zooms from the top of the panel down to the bottom"). The inspector column's own slide and the screen's
    /// crossfade are their containers' and stay. iOS: unchanged (the chat there is part of the
    /// room's layout and was never seen to move). `MacMainRoomChatOpenTests`.
    func chatLaidOutInPlace() -> some View {
        #if os(macOS)
        transaction { t in
            if !t[ChatScrollAnimation.self] { t.animation = nil }
        }
        #else
        self
        #endif
    }
}
