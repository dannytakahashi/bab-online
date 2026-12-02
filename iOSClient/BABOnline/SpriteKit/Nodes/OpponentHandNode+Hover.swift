import SpriteKit

/// The ring round a seat's avatar while the pointer is over it (macOS, plan §3.3: "a seat avatar
/// gets a ring and the hand cursor"). The scene's hover sets it (`GameSKScene.setSeatHover`);
/// iOS sends no hover, so the node is never made there and every iOS scene is unchanged.
extension OpponentHandNode {
    /// The ring's role (SceneDump, tests).
    static let hoverRingRole = "ring.hover"

    /// The ring while it shows.
    var hoverRing: SKShapeNode? {
        children.first { $0.role == Self.hoverRingRole } as? SKShapeNode
    }

    /// Shows or hides the ring (idempotent).
    func setHoverRing(_ on: Bool) {
        if !on {
            hoverRing?.removeFromParent()
            return
        }
        guard hoverRing == nil else { return }
        // just outside the avatar's own 1.5 pt edge, inside the turn glow's 30 pt disc
        let ring = SKShapeNode(circleOfRadius: AvatarTextureCache.diameter / 2 + 3)
        ring.role = Self.hoverRingRole
        ring.hideFromAccessibility()
        ring.fillColor = .clear
        // the keyboard focus ring's colour (HandNode's `glow.focus`): one look for "this is what a click takes"
        ring.strokeColor = Theme.SK.teamA
        ring.lineWidth = 2
        ring.isUserInteractionEnabled = false
        // over the avatar and its picture, under the badges and pips drawn above them
        ring.zPosition = 1
        addChild(ring)
    }
}
