import SpriteKit

/// Bid bubbles from state (`bid.<pos>`): up from the bid until the hand's
/// first card; a new bid pops.
class SKBidManager {
    /// Seats at the table (3 at a Get Your Bid table): which slot a seat is (GameSKScene sets it from the model).
    var seats = 4
    let layer: SKNode
    private(set) var bubbles: [Int: BidBubbleNode] = [:]

    init(layer: SKNode) { self.layer = layer }

    func apply(bubbles wanted: [Int: String], viewPosition: Int, layout: TableLayout) {
        for (pos, node) in bubbles where wanted[pos] == nil {
            node.removeFromParent()
            bubbles[pos] = nil
        }
        for (pos, bid) in wanted {
            let node: BidBubbleNode
            if let existing = bubbles[pos], existing.bid == bid {
                node = existing
            } else {
                bubbles[pos]?.removeFromParent()
                node = BidBubbleNode(bid: bid)
                node.zPosition = 60
                layer.addChild(node)
                bubbles[pos] = node
            }
            node.name = "bid.\(pos)"
            // a pop animates only alpha and scale, so the position is set (unless a fold glide moves it)
            if node.action(forKey: "move") == nil {
                node.position = layout.bubbleAnchor(Positions.getRelative(target: pos, from: viewPosition, seats: seats))
            }
        }
    }

    /// Relayout: every bubble to its seat's new anchor; a pop keeps going.
    func apply(layout: TableLayout, viewPosition: Int, animator: Animator, animated: Bool) {
        for (pos, node) in bubbles {
            let target = layout.bubbleAnchor(Positions.getRelative(target: pos, from: viewPosition, seats: seats))
            if animated {
                animator.move(node, to: target, duration: LayoutConstants.playCardDuration, completion: nil)
            } else {
                node.removeAction(forKey: "move")
                node.position = target
            }
        }
    }

    func pop(position: Int, animator: Animator) {
        guard let node = bubbles[position] else { return }
        animator.pop(node)
    }

    func cleanup() {
        bubbles.values.forEach { $0.removeFromParent() }
        bubbles.removeAll()
    }
}

/// Chat bubbles by the speaker's seat (22.6): transient, one per seat,
/// replaced by a newer message, gone after LayoutConstants.bubbleLifetime.
/// Up to two lines within the layout's chatMaxWidth, placed by
/// TableLayout.chatPosition (above the seat, else below it).
class SKChatBubbleManager {
    /// Seats at the table (3 at a Get Your Bid table): which slot a seat is (GameSKScene sets it from the model).
    var seats = 4
    let layer: SKNode
    private(set) var bubbles: [Int: (node: SKNode, rel: Positions.RelativePosition, size: CGSize)] = [:]

    init(layer: SKNode) { self.layer = layer }

    /// What places the watched player's bubble (a watcher's bottom seat; TableLayout+WatchedChat):
    /// the bidding phase (the read-only sheet's band) and the /help column as drawn (scene
    /// coordinates), which the SwiftUI cards cover the scene with.
    struct WatchedChat: Equatable {
        var bidding = false
        var column: CGRect?
    }
    private(set) var watchedContext = WatchedChat()
    /// The positions whose live bubble is the watched player's (placed by `placeWatched`).
    private(set) var watchedPositions: Set<Int> = []

    /// The widths a watched player's bubble tries at the first tier before the later tiers.
    static let watchedWidths: [CGFloat] = [260, 200, 160, 130]

    /// The spectator bubble ("Name: text" by the badge): one at a time, as a seat's.
    /// `line` / `limit`: what it says, so a relayout redraws it at the width the new table allows.
    private(set) var spectatorBubble: (node: SKNode, size: CGSize, spectating: Bool, watcherBidding: Bool?, line: String, limit: Int)?

    func show(position: Int, message: String, viewPosition: Int, layout: TableLayout, animator: Animator) {
        bubbles[position]?.node.removeFromParent()
        watchedPositions.remove(position)
        watchedLines[position] = nil
        let (bubble, size) = Self.makeBubble(message, maxWidth: layout.chatMaxWidth, name: "chat.\(position)",
                                             fill: Theme.SK.chatFill, text: Theme.SK.chatText)
        let rel = Positions.getRelative(target: position, from: viewPosition, seats: seats)
        bubble.position = layout.chatPosition(rel, bubbleSize: size)
        layer.addChild(bubble)
        bubbles[position] = (bubble, rel, size)
        animator.fadeAndRemove(bubble, after: LayoutConstants.bubbleLifetime)
    }

    /// The watched player's line (the over-the-shoulder view's bottom seat), never on the hand:
    /// clear of everything where a spot is (narrower if it must), else clear of the hand, the
    /// watched seat's row, the watcher's mic and eye, the bid sheet and the /help column.
    func showWatched(position: Int, message: String, context: WatchedChat, layout: TableLayout, animator: Animator) {
        bubbles[position]?.node.removeFromParent()
        watchedContext = context
        let c = Self.chooseWatched(position: position, message: message, context: context, layout: layout)
        c.node.position = CGPoint(x: c.rect.midX, y: c.rect.midY)
        layer.addChild(c.node)
        bubbles[position] = (c.node, .bottom, c.size)
        watchedLines[position] = (message, CACurrentMediaTime())
        watchedPositions.insert(position)
        animator.fadeAndRemove(c.node, after: LayoutConstants.bubbleLifetime)
    }

    /// The live watched lines (their words and when they showed), for a re-placement.
    private var watchedLines: [Int: (message: String, shownAt: CFTimeInterval)] = [:]

    /// The bubble for `message` and its spot: the best tier first, at the widest width that has
    /// a spot there (TableLayout+WatchedChat), else the fallback just above the hand.
    static func chooseWatched(position: Int, message: String, context: WatchedChat, layout: TableLayout) -> (node: SKNode, size: CGSize, rect: CGRect) {
        var widths: [CGFloat] = []
        for w in watchedWidths.map({ min($0, layout.chatMaxWidth) }) where !widths.contains(w) { widths.append(w) }
        var made: [CGFloat: (SKNode, CGSize)] = [:]
        func make(_ w: CGFloat) -> (SKNode, CGSize) {
            if let b = made[w] { return b }
            let b = makeBubble(message, maxWidth: w, name: "chat.\(position)", fill: Theme.SK.chatFill, text: Theme.SK.chatText)
            made[w] = b
            return b
        }
        for tier in TableLayout.WatchedChatTier.allCases {
            for w in widths {
                let (node, size) = make(w)
                if let r = layout.watchedChatRect(bubbleSize: size, bidding: context.bidding, column: context.column, tier: tier) {
                    return (node, size, r)
                }
            }
        }
        let (node, size) = make(widths[0])
        return (node, size, layout.watchedChatFallback(bubbleSize: size))
    }

    /// A `size` bubble's spot: the first tier that has one, else the fallback (tests sweep it).
    static func watchedRect(_ layout: TableLayout, size: CGSize, context: WatchedChat) -> CGRect {
        for tier in TableLayout.WatchedChatTier.allCases {
            if let r = layout.watchedChatRect(bubbleSize: size, bidding: context.bidding, column: context.column, tier: tier) { return r }
        }
        return layout.watchedChatFallback(bubbleSize: size)
    }

    /// The bidding phase or the /help column changed: a live watched bubble moves clear again.
    func setWatchedContext(_ context: WatchedChat, layout: TableLayout) {
        guard context != watchedContext else { return }
        watchedContext = context
        placeWatched(layout: layout)
    }

    /// Each live watched bubble chosen again for the context and layout now: moved where its
    /// size still fits best, else replaced by one of the new width (its fade keeps its time left;
    /// a held bubble, e.g. a fixture's frozen one, stays held).
    private func placeWatched(layout: TableLayout) {
        for pos in watchedPositions {
            guard let b = bubbles[pos], b.node.parent != nil, let line = watchedLines[pos] else {
                watchedPositions.remove(pos)
                watchedLines[pos] = nil
                continue
            }
            let c = Self.chooseWatched(position: pos, message: line.message, context: watchedContext, layout: layout)
            if c.size == b.size {
                b.node.position = CGPoint(x: c.rect.midX, y: c.rect.midY)
                continue
            }
            let fading = b.node.hasActions()
            b.node.removeFromParent()
            c.node.position = CGPoint(x: c.rect.midX, y: c.rect.midY)
            layer.addChild(c.node)
            bubbles[pos] = (c.node, .bottom, c.size)
            if fading {
                let left = max(0, LayoutConstants.bubbleLifetime - (CACurrentMediaTime() - line.shownAt))
                c.node.run(SKAction.sequence([SKAction.wait(forDuration: left), SKAction.fadeOut(withDuration: 0.3), SKAction.removeFromParent()]))
            }
        }
    }

    /// A spectator's line by the spectator badge (V1_REMOVALS "iOS spectator badge" 7): tinted
    /// like the log's spectator lines, the seats' two lines and lifetime, the newest replaces it.
    /// `watcherBidding`: a watcher's (bidding or not): its eye and own voice button are one
    /// cluster (TableLayout.watcherCluster), both kept clear.
    func showSpectator(username: String, message: String, spectating: Bool, watcherBidding: Bool? = nil, layout: TableLayout, animator: Animator) {
        spectatorBubble?.node.removeFromParent()
        let prefix = username.isEmpty ? "" : "\(username): "
        let (bubble, size) = Self.spectatorBubble(prefix + message, limit: prefix.count + 40, spectating: spectating,
                                                  watcherBidding: watcherBidding, layout: layout)
        bubble.position = Self.spectatorCenter(layout, size: size, spectating: spectating, watcherBidding: watcherBidding)
        layer.addChild(bubble)
        spectatorBubble = (bubble, size, spectating, watcherBidding, prefix + message, prefix.count + 40)
        animator.fadeAndRemove(bubble, after: LayoutConstants.bubbleLifetime)
    }

    /// The spectator's bubble for `line` ("name: text"): as wide as a seat's (`chatMaxWidth`) where
    /// that bubble has a clear spot by the eye (a tier of `TableLayout.spectatorBubblePlacement`
    /// that keeps it off the trick cards, the seats, the card backs, my hand and seat row, ...),
    /// else the narrow one (`spectatorMaxWidth`, which fits beside the trick cards on a phone), at
    /// the spot it always had. Owner 2026-12-07, macOS: "the spectator bubble above [the eye]
    /// seems to truncate line length more aggressively": always 200 pt with the "name: " prefix
    /// sharing its two lines, a 40-character line that a seat's 260 pt bubble shows on one line
    /// took two, and with a long name it was cut ("…"). On iOS the one clear tier is the narrow
    /// bubble's best too; on the Mac a seat-wide bubble may take the eye's clear spot over a
    /// seat's bid bubble where the narrow one slid past it (as any Mac spectator bubble may).
    static func spectatorBubble(_ line: String, limit: Int, spectating: Bool, watcherBidding: Bool?, layout: TableLayout) -> (SKNode, CGSize) {
        func make(_ width: CGFloat) -> (SKNode, CGSize) {
            makeBubble(line, maxWidth: width, name: "chat.spectator", fill: spectatorFill, text: Theme.SK.spectatorChatText, limit: limit)
        }
        let narrow = make(min(layout.chatMaxWidth, spectatorMaxWidth))
        guard layout.chatMaxWidth > spectatorMaxWidth else { return narrow }
        let wide = make(layout.chatMaxWidth)
        // a short line is the same bubble at either width
        guard wide.1 != narrow.1 else { return narrow }
        return spectatorPlacement(layout, size: wide.1, spectating: spectating, watcherBidding: watcherBidding).clear ? wide : narrow
    }

    private static func spectatorCenter(_ layout: TableLayout, size: CGSize, spectating: Bool, watcherBidding: Bool?) -> CGPoint {
        spectatorPlacement(layout, size: size, spectating: spectating, watcherBidding: watcherBidding).center
    }

    private static func spectatorPlacement(_ layout: TableLayout, size: CGSize, spectating: Bool, watcherBidding: Bool?) -> (center: CGPoint, rank: Int, clear: Bool) {
        if let bidding = watcherBidding, !spectating {
            let c = layout.watcherCluster(bidding: bidding)
            return layout.spectatorBubblePlacement(badge: c.badge, bubbleSize: size, spectating: false, voice: c.voice)
        }
        return layout.spectatorBubblePlacement(badge: layout.spectatorBadge(spectating: spectating), bubbleSize: size, spectating: spectating)
    }

    /// The narrow spectator bubble's width: beside the trick cards by the eye on a phone. A line
    /// gets a seat's width where that has a clear spot (`spectatorBubble`).
    static let spectatorMaxWidth: CGFloat = 200

    /// The spectator tint (the lit felt), dark enough for text.primary 13 pt text (a tokens.json AA pair).
    static let spectatorFill = Theme.SK.spectatorChatFill

    /// SKLabelNode wraps past `numberOfLines` (a long spectator line took three): drop words
    /// (or, for one long word, characters) from the end until the text fits two lines, ending in "…".
    static func fitTwoLines(_ label: SKLabelNode) {
        guard let text = label.text, !text.isEmpty else { return }
        let twoLines = twoLineHeight(text, like: label) + 0.5
        guard label.frame.height > twoLines else { return }
        var body = text.hasSuffix("\u{2026}") ? String(text.dropLast()) : text
        while !body.isEmpty {
            if let space = body.lastIndex(of: " "), body[..<space].trimmingCharacters(in: .whitespaces).count > 0 {
                body = String(body[..<space])
            } else {
                body.removeLast()
            }
            label.text = body.trimmingCharacters(in: .whitespaces) + "\u{2026}"
            if label.frame.height <= twoLines { return }
        }
    }

    /// The tallest two lines `text` can wrap to in `label`'s font: two unwrapped lines that each hold
    /// every glyph of it (and "Ag"). A line with an emoji is taller than a text line (13 pt: two text
    /// lines 32 pt, two emoji lines 45 pt), so a fixed "Ag\nAg" probe took an emoji message on two lines
    /// for three and cut it to one; any three lines are still taller (three text lines 47 pt, with an
    /// emoji 53 pt).
    static func twoLineHeight(_ text: String, like label: SKLabelNode) -> CGFloat {
        let line = "Ag" + text.replacingOccurrences(of: "\n", with: " ")
        let probe = SKLabelNode(text: line + "\n" + line)
        probe.fontName = label.fontName
        probe.fontSize = label.fontSize
        probe.numberOfLines = 0
        probe.preferredMaxLayoutWidth = 0  // no wrapping: exactly two lines
        // in `label`'s units: a label drawn for the table's zoom is scaled back (drawForTableZoom)
        return probe.frame.height * label.yScale
    }

    /// One bubble node: the text (at most `limit` characters, two lines) on a rounded background.
    static func makeBubble(_ message: String, maxWidth: CGFloat, name: String, fill: PlatformColor, text: PlatformColor, limit: Int = 40) -> (SKNode, CGSize) {
        let label = DrawnLabelNode(text: message.count > limit ? String(message.prefix(limit - 1)) + "\u{2026}" : message)
        label.fontName = Theme.SK.fontName(.regular)
        label.fontSize = 13
        label.fontColor = text
        label.numberOfLines = 2
        label.lineBreakMode = .byWordWrapping
        label.preferredMaxLayoutWidth = maxWidth - 16
        label.drawForTableZoom()
        label.verticalAlignmentMode = .center
        label.horizontalAlignmentMode = .center
        Self.fitTwoLines(label)
        let size = CGSize(width: max(40, label.frame.width + 16), height: label.frame.height + 10)
        let bg = SKShapeNode(rectOf: size, cornerRadius: Theme.Radius.md)
        bg.fillColor = fill
        bg.strokeColor = .clear
        // the label's block may sit off the node's origin: center it in the background
        label.position = CGPoint(x: -label.frame.midX, y: -label.frame.midY)
        let bubble = SpokenGroupNode()  // VoiceOver's frame is the bubble's (a plain SKNode's is empty)
        bubble.name = name
        bubble.speak(message)  // the whole line, not "chat.2" (SpriteKit reads a named node by its name)
        label.hideFromAccessibility()
        bubble.addChild(bg)
        bubble.addChild(label)
        bubble.zPosition = 80
        return (bubble, size)
    }

    #if DEBUG
    /// Fixture screenshots (`-uiChat`): the live bubbles stay up.
    func freeze() {
        for n in bubbles.values.map(\.node) + [spectatorBubble?.node].compactMap({ $0 }) {
            n.removeAllActions()
            n.alpha = 1
        }
    }
    #endif

    /// Relayout: live bubbles to their new place; gone ones are forgotten.
    func apply(layout: TableLayout) {
        for (pos, b) in bubbles {
            guard b.node.parent != nil else { bubbles[pos] = nil; watchedPositions.remove(pos); watchedLines[pos] = nil; continue }
            if !watchedPositions.contains(pos) { b.node.position = layout.chatPosition(b.rel, bubbleSize: b.size) }
        }
        placeWatched(layout: layout)
        if let b = spectatorBubble {
            if b.node.parent == nil {
                spectatorBubble = nil
            } else {
                // the width the new table allows (a wider or narrower pane: the window resized, the
                // inspector or a fold): redrawn in the same node, so its fade keeps its time
                let (fresh, size) = Self.spectatorBubble(b.line, limit: b.limit, spectating: b.spectating,
                                                         watcherBidding: b.watcherBidding, layout: layout)
                if size != b.size {
                    b.node.removeAllChildren()
                    for child in fresh.children {
                        child.removeFromParent()
                        b.node.addChild(child)
                    }
                    spectatorBubble?.size = size
                }
                b.node.position = Self.spectatorCenter(layout, size: size, spectating: b.spectating, watcherBidding: b.watcherBidding)
            }
        }
    }
}
