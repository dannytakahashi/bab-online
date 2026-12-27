import SpriteKit
#if os(iOS)
import UIKit
#endif

/// The platform's accessibility calls (VoiceOver on iOS, NSAccessibility on macOS). Shared code
/// says `A11y.announce`, `A11y.reduceMotion`, `node.speak(_:)` and `hideFromAccessibility()`,
/// never UIAccessibility.
enum A11y {}

/// What a SpriteKit element is to VoiceOver (iOS: UIAccessibilityTraits).
enum A11yRole: Equatable {
    case none, button
}

#if os(iOS)
extension A11y {
    /// Says `text` to VoiceOver (an announcement).
    static func announce(_ text: String) {
        UIAccessibility.post(notification: .announcement, argument: text)
    }

    /// Says `text` to VoiceOver at high priority (it interrupts: the cut's winner).
    static func announceUrgent(_ text: String) {
        let s = NSAttributedString(string: text, attributes: [.accessibilitySpeechAnnouncementPriority: UIAccessibilityPriority.high])
        UIAccessibility.post(notification: .announcement, argument: s)
    }

    /// Is Reduce Motion on (the system's setting)?
    static var reduceMotion: Bool { UIAccessibility.isReduceMotionEnabled }
}

extension A11yRole {
    var traits: UIAccessibilityTraits {
        switch self {
        case .none: return .none
        case .button: return .button
        }
    }
}

extension SKNode {
    /// Not an accessibility element (also no `name`: see `role`). A label must be a
    /// `DrawnLabelNode` (a plain SKLabelNode stays an element while VoiceOver is on); its text is
    /// listed even so (SpriteKit reads an SKLabelNode's text when it has no label of its own), so
    /// it is given an empty one. This hides the node, not its children: SpriteKit ignores
    /// `accessibilityElementsHidden` (VoiceOver on, it answers only for alpha 0 and `isHidden`).
    func hideFromAccessibility() {
        assert(!(self is SKLabelNode) || self is DrawnLabelNode, "a hidden label is a DrawnLabelNode")
        isAccessibilityElement = false
        if self is SKLabelNode { accessibilityLabel = "" }
    }

    /// An accessibility element reading `label` (a card, a seat's name, a chat line, a bid). A named
    /// node may keep its `name` for lookups only with a label: SpriteKit reads a node without one by
    /// its name ("hand.card.Q_clubs", "seat.left"). Containers and drawing nodes take a `role` instead.
    func speak(_ label: String, role: A11yRole = .none) {
        isAccessibilityElement = true
        accessibilityLabel = label
        accessibilityTraits = role.traits
    }
}
#endif
