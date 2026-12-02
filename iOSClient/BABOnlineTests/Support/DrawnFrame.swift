import SpriteKit

extension SKNode {
    /// What the node and its children draw, in the parent's space (as `calculateAccumulatedFrame`).
    /// iOS: exactly `calculateAccumulatedFrame()`. macOS: SpriteKit pads a stroked SKShapeNode's
    /// frame 1.2 pt past half its line width (measured: a 40 x 20 rect with a 1 pt line reads
    /// 43.4 x 23.4), so there each shape counts as its path plus half its line, the ink it draws,
    /// and every other node as its frame.
    func drawnFrame() -> CGRect {
        #if os(iOS)
        return calculateAccumulatedFrame()
        #else
        guard let parent else { return calculateAccumulatedFrame() }
        var box = CGRect.null
        func add(_ r: CGRect, from space: SKNode) {
            let points = [CGPoint(x: r.minX, y: r.minY), CGPoint(x: r.maxX, y: r.maxY),
                          CGPoint(x: r.minX, y: r.maxY), CGPoint(x: r.maxX, y: r.minY)].map { space.convert($0, to: parent) }
            let xs = points.map(\.x), ys = points.map(\.y)
            box = box.union(CGRect(x: xs.min()!, y: ys.min()!, width: xs.max()! - xs.min()!, height: ys.max()! - ys.min()!))
        }
        func visit(_ n: SKNode) {
            if let shape = n as? SKShapeNode {
                if let path = shape.path {
                    let line = shape.lineWidth / 2
                    add(path.boundingBoxOfPath.insetBy(dx: -line, dy: -line), from: shape)
                }
            } else if let p = n.parent, n.frame.width > 0 || n.frame.height > 0 {
                add(n.frame, from: p)
            }
            n.children.forEach(visit)
        }
        visit(self)
        return box
        #endif
    }
}
