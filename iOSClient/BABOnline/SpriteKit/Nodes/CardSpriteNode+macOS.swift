#if os(macOS)
import SpriteKit
import AppKit

/// A hand card's mouse (plan §2.14): SpriteKit gives the press to the card under the pointer,
/// and the hand decides (`HandNode.pointerDown` / `pointerUp`, the hover's own hit test, so a
/// raised card's click is that card's): the card the press went down on activates on mouse-up
/// inside it, the Mac idiom and the web's click (iOS: `touchesBegan`, at once). A card outside a
/// hand activates on a release inside its own frame.
extension CardSpriteNode {
    override func mouseDown(with event: NSEvent) {
        // a Control click is a right click: no card has a menu, so it does nothing
        guard !event.modifierFlags.contains(.control), let hand = parent as? HandNode else { return }
        hand.pointerDown(at: event.location(in: hand), fallback: card.id)
    }

    override func mouseUp(with event: NSEvent) {
        guard let parent else { return }
        let point = event.location(in: parent)
        guard let hand = parent as? HandNode else {
            if contains(point) { handleTap() }
            return
        }
        hand.pointerUp(at: point, inside: contains(point) ? card.id : nil)
    }
}
#endif
