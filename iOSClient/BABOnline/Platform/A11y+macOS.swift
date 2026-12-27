#if os(macOS)
import AppKit
import SpriteKit
import SwiftUI

// The macOS half of A11y.swift: VoiceOver on the Mac through SwiftUI's accessibility
// notifications and SKNode's NSAccessibility properties, under the iOS half's names.

extension A11y {
    /// Says `text` to VoiceOver (an announcement).
    static func announce(_ text: String) {
        AccessibilityNotification.Announcement(text).post()
    }

    /// Says `text` to VoiceOver at high priority (it interrupts: the cut's winner).
    static func announceUrgent(_ text: String) {
        var s = AttributedString(text)
        s.accessibilitySpeechAnnouncementPriority = .high
        AccessibilityNotification.Announcement(s).post()
    }

    /// Is Reduce Motion on (the system's setting)?
    static var reduceMotion: Bool { NSWorkspace.shared.accessibilityDisplayShouldReduceMotion }
}

extension A11yRole {
    /// The NSAccessibility role (a label-only element reads as static text).
    var role: NSAccessibility.Role {
        switch self {
        case .none: return .staticText
        case .button: return .button
        }
    }
}

extension SKNode {
    /// Not an accessibility element; a label gets an empty label too (SpriteKit lists an
    /// SKLabelNode's text when it has none of its own), as on iOS.
    func hideFromAccessibility() {
        assert(!(self is SKLabelNode) || self is DrawnLabelNode, "a hidden label is a DrawnLabelNode (iOS needs it)")
        isAccessibilityElement = false
        if self is SKLabelNode { accessibilityLabel = "" }
    }

    /// An accessibility element reading `label` (see the iOS half for the naming rule).
    func speak(_ label: String, role: A11yRole = .none) {
        isAccessibilityElement = true
        accessibilityLabel = label
        accessibilityRole = role.role.rawValue
    }
}
#endif
