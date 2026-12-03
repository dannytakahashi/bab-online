import SpriteKit
@testable import BAB_Online

// Scene fakes shared by the scene suites (moved from SceneRenderTests).

struct StubAvatarLoader: AvatarLoading {
    func load(_ picNumber: Int, completion: @escaping (PlatformImage?) -> Void) {}
}

/// Holds collect completions until released (the #187 collect gate).
final class HoldingAnimator: Animator {
    private let instant = InstantAnimator()
    var heldCollects: [() -> Void] = []
    var heldFades: [SKNode] = []
    func move(_ node: SKNode, to point: CGPoint, duration: TimeInterval, completion: (() -> Void)?) { instant.move(node, to: point, duration: duration, completion: completion) }
    func collect(_ nodes: [SKNode], to point: CGPoint, completion: @escaping () -> Void) { heldCollects.append { nodes.forEach { $0.removeFromParent() }; completion() } }
    func pop(_ node: SKNode) { instant.pop(node) }
    func fadeAndRemove(_ node: SKNode, after delay: TimeInterval) { heldFades.append(node) }
    func run(_ node: SKNode, _ action: SKAction, final: (SKNode) -> Void) { instant.run(node, action, final: final) }
}
