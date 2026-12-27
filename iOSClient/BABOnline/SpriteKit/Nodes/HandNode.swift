import SpriteKit

/// The player's hand as a reconciled fan: one CardSpriteNode per card id
/// (`hand.card.<id>`, read by VoiceOver as the card, "Queen of Clubs"), created or removed only when the hand changes,
/// legality toggled in place, the lifted card kept while it is held (22.9)
/// within one play window: a lift from before the window (my bid turn, the
/// other seats' turns, a collect) is dropped when the hand becomes playable,
/// so a card is always played by lift-then-confirm inside the window.
///
/// A pointer (macOS, plan §2.14) adds a hover: `setHovered(_:)` raises a playable card in my play
/// window by the lift distance under its own action key (`hoverKey`, never the lift's), a dimmed
/// card stays down and shows its blocked reason as a small tag after `blockedTagDelay`. The
/// keyboard (§2.15, `press(_:modifiers:)`) moves a `HandKeyboard` focus that raises the same way
/// and rings the card after a navigation key. Neither runs on iOS (no hover, no key presses), so
/// the iOS hand is unchanged.
class HandNode: SKNode {
    /// What a click (a tap) on a legal card does (owner question Q1). `.liftThenConfirm` is the
    /// iOS behaviour: the first tap lifts, a second tap on the lifted card plays. `.clickPlays`
    /// (the web's click) plays at once, the Mac's default (owner 2026-12-02: "click plays on the
    /// Mac", iOS unchanged).
    enum ActivationPolicy: String, CaseIterable {
        case liftThenConfirm
        case clickPlays

        /// The stored preference's UserDefaults key (a launch argument `-cardActivation clickPlays`
        /// sets it too; the Mac's Settings > Table writes it, MacSettings).
        static let defaultsKey = "cardActivation"

        /// The policy with no stored preference: click plays on the Mac, lift then confirm on iOS.
        #if os(macOS)
        static let platformDefault: ActivationPolicy = .clickPlays
        #else
        static let platformDefault: ActivationPolicy = .liftThenConfirm
        #endif

        /// The stored preference, else the platform default.
        static func stored(in defaults: UserDefaults = .standard) -> ActivationPolicy {
            defaults.string(forKey: defaultsKey).flatMap(ActivationPolicy.init(rawValue:)) ?? platformDefault
        }
    }

    /// The hover raise's action key (a lift's is `CardAnimations.liftKey`).
    static let hoverKey = "hover"
    /// The blocked tag's delayed show, an action of this node.
    static let blockedTagKey = "blockedTag"
    /// How long a dimmed card is hovered before its tag shows.
    static let blockedTagDelay: TimeInterval = 0.5
    /// The hover raise: the web's hover lift (CardManager.js `_lift`, the layout's `hand.lift`,
    /// 20 at s 1), the same distance as a lifted card.
    static let hoverLift = LayoutConstants.cardLiftY
    /// Whether the hover raises a playable card (the Mac's Settings > Table, "Raise a card under
    /// the pointer"; default on): UserDefaults key. Off, a hovered card stays down (the cursor,
    /// the blocked tag and the keyboard focus's raise are unchanged).
    nonisolated static let hoverLiftKey = "hoverLift"

    /// The stored hover preference, else on.
    nonisolated static func storedHoverLifts(in defaults: UserDefaults = .standard) -> Bool {
        defaults.object(forKey: hoverLiftKey) as? Bool ?? true
    }

    private(set) var sprites: [String: CardSpriteNode] = [:]
    private(set) var liftedCardId: String?
    private var wasInteractive = false
    var onCardTapped: ((Card) -> Void)?
    /// A tap on a dimmed card: why it cannot be played now.
    var onBlockedTap: ((String) -> Void)?
    /// A tap lifted or swapped the lifted card (no render runs for it).
    var onLiftChanged: (() -> Void)?

    /// Set by a test or a future Settings switch; nil reads the stored preference at each tap.
    var activationPolicyOverride: ActivationPolicy?
    var activationPolicy: ActivationPolicy { activationPolicyOverride ?? .stored() }
    /// Set by a test; nil reads the stored hover preference at each hover.
    var hoverLiftsOverride: Bool?
    var hoverLifts: Bool { hoverLiftsOverride ?? Self.storedHoverLifts() }

    /// The card under the pointer (macOS hover), raised when playable.
    private(set) var hoveredCardId: String?
    /// The cards raised by the hover or the keyboard focus (never a lifted card).
    private(set) var raisedIds: Set<String> = []
    /// Each card's resting y in its slot (this node's units), from the latest layout.
    private var slotY: [String: CGFloat] = [:]
    /// The dimmed hovered card's tag (its blocked reason), while shown.
    private(set) var blockedTag: SKNode?
    /// The card a pointer went down on (macOS), until it lifts.
    private(set) var pressedCardId: String?
    /// Keyboard card play's focus (macOS; HandKeyboard).
    private(set) var keyboard = HandKeyboard()
    /// The keyboard focus ring (`glow.focus`), on the focused card after a navigation key.
    private(set) var focusRing: SKShapeNode?
    /// Where the keyboard focus is when my play window opens (macOS: the window's first
    /// responder); nil (iOS) never offers the turn's focus.
    var turnFocusOwner: (() -> HandKeyboard.FocusOwner)?
    /// The turn's focus moved into the hand from nowhere: the platform gives the table the keys.
    var onTurnFocus: (() -> Void)?
    /// The focused card was my last and it went (plan §3.5: focus goes to the announcer): the
    /// platform moves the keys and VoiceOver off the removed card (macOS; nil on iOS).
    var onAnnouncerFocus: (() -> Void)?

    override init() {
        super.init()
        role = "hand"  // not a name: SpriteKit reads a named node by its name
    }

    required init?(coder aDecoder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    func sprite(for id: String) -> CardSpriteNode? { sprites[id] }

    /// `arriving`: ids just adopted from elsewhere, animated into their slot.
    /// `interactive`: taps may play now (my play turn, no collect in flight).
    func apply(cards: [Card], legalIds: Set<String>, blocked: [String: String] = [:], layout: TableLayout, interactive: Bool = false,
               arriving: Set<String> = [], suggestedId: String? = nil, readOnly: Bool = false, animator: Animator = InstantAnimator()) {
        let ids = Set(cards.map(\.id))
        // a watched seat's hand (the over-the-shoulder view) is never lifted
        if readOnly, let lifted = liftedCardId {
            liftedCardId = nil
            sprites[lifted]?.removeAction(forKey: CardAnimations.liftKey)
        }
        for (id, s) in sprites where !ids.contains(id) {
            s.removeFromParent()
            sprites[id] = nil
        }
        if let lifted = liftedCardId, !ids.contains(lifted) { liftedCardId = nil }
        raisedIds.formIntersection(ids)
        slotY = slotY.filter { ids.contains($0.key) }
        let opensWindow = interactive && !wasInteractive
        // A new play window starts unlifted; an illegal card never stays lifted in it
        if let lifted = liftedCardId, interactive && (!wasInteractive || !legalIds.contains(lifted)) {
            liftedCardId = nil
            sprites[lifted]?.removeAction(forKey: CardAnimations.liftKey)
        }
        wasInteractive = interactive
        // local (unscaled) units: the node itself carries the hand scale
        let slots = layout.handSlots(count: cards.count)
        for (i, card) in cards.enumerated() {
            let s: CardSpriteNode
            if let existing = sprites[card.id] {
                s = existing
            } else {
                s = CardSpriteNode(card: card)
                s.onTap = { [weak self] c in self?.handleCardTap(c) }
                s.onBlockedTap = { [weak self] _, why in self?.onBlockedTap?(why) }
                addChild(s)
                sprites[card.id] = s
            }
            s.name = "hand.card.\(card.id)"
            s.zPosition = CGFloat(i)
            s.isLegal = legalIds.contains(card.id)
            s.blockedReason = s.isLegal ? nil : blocked[card.id]
            s.isSuggested = card.id == suggestedId
            // read-only: no touch, no VoiceOver activation (CardSpriteNode reads just the card)
            s.isUserInteractionEnabled = !readOnly
            s.isLifted = card.id == liftedCardId
            slotY[card.id] = slots[i].y
            let target = CGPoint(x: slots[i].x, y: slots[i].y + (s.isLifted || raisedIds.contains(card.id) ? LayoutConstants.cardLiftY : 0))
            if arriving.contains(card.id) {
                animator.move(s, to: target, duration: LayoutConstants.playCardDuration, completion: nil)
            } else if let deal = s.deal {
                deal.retarget(s, to: target)  // a card being dealt lands in its current slot
            } else if !s.hasActions() {
                s.position = target
            }
        }
        let focusedBefore = keyboard.focusedId
        keyboard.sync(cards.map { HandKeyboard.Card(id: $0.id, playable: legalIds.contains($0.id)) })
        if focusedBefore != nil, keyboard.focus == .announcer { onAnnouncerFocus?() }
        if opensWindow, let owner = turnFocusOwner?(), keyboard.offerTurnFocus(from: owner) {
            if owner == .nowhere { onTurnFocus?() }
        }
        refreshPointerAndFocus()
    }

    /// Relayout: each card to its slot in the new layout (lifted cards stay
    /// lifted); a running move is re-aimed, a lift / lower in flight is cut short.
    func apply(layout: TableLayout, animator: Animator) {
        let ordered = sprites.values.sorted { $0.zPosition < $1.zPosition }
        let slots = layout.handSlots(count: ordered.count)
        for (i, s) in ordered.enumerated() {
            slotY[s.card.id] = slots[i].y
            let raised = s.isLifted || raisedIds.contains(s.card.id)
            let target = CGPoint(x: slots[i].x, y: slots[i].y + (raised ? LayoutConstants.cardLiftY : 0))
            if let deal = s.deal {
                deal.retarget(s, to: target)
            } else if s.action(forKey: "move") != nil {
                animator.retarget(s, to: target)
            } else {
                s.removeAction(forKey: CardAnimations.liftKey)
                s.removeAction(forKey: Self.hoverKey)
                s.position = target
            }
        }
        placeBlockedTag()
    }

    private func handleCardTap(_ card: Card) {
        guard let sprite = sprites[card.id] else { return }
        // a card still flying in from the deal lands now, so its lift starts from its slot
        sprite.finishDeal()
        if liftedCardId == card.id || activationPolicy == .clickPlays {
            // Second tap on the lifted card (or a click under `.clickPlays`): play it
            onCardTapped?(card)
        } else {
            if let prev = liftedCardId.flatMap({ sprites[$0] }) {
                prev.isLifted = false
                prev.run(CardAnimations.lower(), withKey: CardAnimations.liftKey)
            }
            liftedCardId = card.id
            sprite.isLifted = true
            if raisedIds.remove(card.id) != nil, let base = slotY[card.id] {
                // already up from the hover or the focus: it stays at the lift's height
                sprite.removeAction(forKey: Self.hoverKey)
                sprite.run(Self.raise(to: base + LayoutConstants.cardLiftY), withKey: CardAnimations.liftKey)
            } else {
                sprite.run(CardAnimations.lift(), withKey: CardAnimations.liftKey)
            }
            HapticManager.selection()
            onLiftChanged?()
        }
    }

    /// Hand a card's sprite over to another container (my card going to the trick).
    func detach(_ id: String) -> CardSpriteNode? {
        guard let s = sprites.removeValue(forKey: id) else { return nil }
        s.finishDeal()  // its deal flight is in this node's units: land it before it changes parent
        s.isSuggested = false  // the ring is the hand's: never on the table
        if liftedCardId == id { liftedCardId = nil }
        s.isLifted = false
        s.removeAction(forKey: Self.hoverKey)
        raisedIds.remove(id)
        slotY[id] = nil
        if hoveredCardId == id { hideBlockedTag() }
        if focusRing?.parent === s { focusRing?.removeFromParent() }
        return s
    }

    /// Take a sprite back (a rolled-back play), keeping its world position.
    func adopt(_ s: CardSpriteNode) {
        let world = s.parent.map { $0.convert(s.position, to: self) } ?? s.position
        s.removeAllActions()
        s.removeFromParent()
        s.position = world
        s.setScale(1)
        s.onTap = { [weak self] c in self?.handleCardTap(c) }
        addChild(s)
        sprites[s.card.id] = s
    }

    func cleanup() {
        sprites.values.forEach { $0.removeFromParent() }
        sprites = [:]
        liftedCardId = nil
        wasInteractive = false
        raisedIds = []
        slotY = [:]
        pressedCardId = nil
        // card ids come back in the next deal: a hover kept here would raise that card there
        hoveredCardId = nil
        hideBlockedTag()
        focusRing?.removeFromParent()
        keyboard.sync([])
    }

    // MARK: - Pointer (macOS): hover, press and release

    /// The card a pointer at `point` (this node's units) is on: the topmost hand card whose
    /// resting slot or raised place holds it, so a raised card keeps the pointer over the strip
    /// its raise uncovered (no flicker), and a click there is that card's. A card still being
    /// dealt, or one that takes no input (a watched hand), is none.
    func cardId(at point: CGPoint) -> String? {
        var best: CardSpriteNode?
        for s in sprites.values where s.parent === self && s.isUserInteractionEnabled && s.deal == nil {
            let now = s.frame
            let rest = slotY[s.card.id].map { now.offsetBy(dx: 0, dy: $0 - s.position.y) } ?? now
            guard now.union(rest).contains(point) else { continue }
            if best.map({ s.zPosition > $0.zPosition }) ?? true { best = s }
        }
        return best?.card.id
    }

    /// Whether a pointer on card `id` would play or lift it now (my play window, a legal card):
    /// the cards the hover raises and the pointing-hand cursor shows on.
    func isPlayable(_ id: String) -> Bool {
        guard let s = sprites[id], s.parent === self else { return false }
        return wasInteractive && s.isUserInteractionEnabled && s.isLegal
    }

    /// The pointer hovers card `id` (nil: no card). A playable card rises; a dimmed one stays
    /// down and shows its blocked reason after `blockedTagDelay`.
    func setHovered(_ id: String?) {
        guard id != hoveredCardId else { return }
        hoveredCardId = id
        hideBlockedTag()
        if let id, let s = sprites[id], s.isUserInteractionEnabled, !s.isLegal, s.blockedReason != nil {
            run(.sequence([.wait(forDuration: Self.blockedTagDelay), .run { [weak self] in self?.showBlockedTag(for: id) }]),
                withKey: Self.blockedTagKey)
        }
        updateRaise()
    }

    /// A pointer went down on the hand at `point` (this node's units); `fallback`: the card
    /// SpriteKit hit, if no card's slot holds the point (one in flight from the deal).
    func pointerDown(at point: CGPoint, fallback: String? = nil) {
        pressedCardId = cardId(at: point) ?? fallback
        keyboard.pointerDown()
        updateFocusRing()
    }

    /// The pointer lifted at `point`: the card it went down on activates (what a tap does) if
    /// the pointer is still on it (the Mac's activation on mouse-up inside). `inside`: the
    /// point is inside the card SpriteKit gave the release to.
    func pointerUp(at point: CGPoint, inside: String? = nil) {
        guard let id = pressedCardId else { return }
        pressedCardId = nil
        guard (cardId(at: point) ?? inside) == id, let s = sprites[id] else { return }
        s.handleTap()
    }

    /// The release went nowhere (the press was cancelled).
    func pointerCancelled() {
        pressedCardId = nil
    }

    private func canRaise(_ id: String) -> Bool {
        guard isPlayable(id), let s = sprites[id] else { return false }
        return !s.isLifted && s.deal == nil && slotY[id] != nil
    }

    /// Raises the hovered card and the keyboard's focused card (when playable) and lowers the
    /// rest of the raised ones, each under `hoverKey`.
    private func updateRaise() {
        var want = Set<String>()
        if let id = hoveredCardId, hoverLifts, canRaise(id) { want.insert(id) }
        if keyboard.showsRing, let id = keyboard.focusedId, canRaise(id) { want.insert(id) }
        for id in raisedIds.subtracting(want) {
            raisedIds.remove(id)
            guard let s = sprites[id], !s.isLifted, let base = slotY[id] else { continue }
            s.run(Self.raise(to: base), withKey: Self.hoverKey)
        }
        for id in want.subtracting(raisedIds) {
            raisedIds.insert(id)
            guard let s = sprites[id], let base = slotY[id] else { continue }
            s.run(Self.raise(to: base + Self.hoverLift), withKey: Self.hoverKey)
        }
    }

    /// A card's move to the height `y` (0.15 s, as the lift; absolute, so a quick in and out never
    /// leaves a card part way up).
    private static func raise(to y: CGFloat) -> SKAction {
        let a = SKAction.moveTo(y: y, duration: 0.15)
        a.timingMode = .easeOut
        return a
    }

    /// The hover, the focus and the tag after a render (legality, the play window, the cards).
    private func refreshPointerAndFocus() {
        if let id = hoveredCardId, sprites[id] == nil { hoveredCardId = nil }
        if let tag = blockedTag, let id = tag.userData?["card"] as? String,
           sprites[id]?.isLegal != false || sprites[id]?.blockedReason == nil {
            hideBlockedTag()
        }
        updateRaise()
        updateFocusRing()
        placeBlockedTag()
    }

    // MARK: - The blocked tag

    /// Shows card `id`'s blocked reason as a small tag above it (the hover's, after the delay).
    func showBlockedTag(for id: String) {
        hideBlockedTag()
        guard hoveredCardId == id, let s = sprites[id], !s.isLegal, let why = s.blockedReason else { return }
        let tag = SKNode()
        tag.userData = ["card": id, "text": why]  // before the role, which userData holds too
        tag.role = "hand.blockedTag"
        tag.zPosition = 200
        tag.hideFromAccessibility()
        let label = DrawnLabelNode(text: why)
        label.role = "hand.blockedTag.text"
        label.fontName = Theme.SK.fontName(.medium)
        label.fontSize = 12
        label.drawForTableZoom()
        label.fontColor = Theme.SK.label
        label.verticalAlignmentMode = .center
        label.horizontalAlignmentMode = .center
        label.zPosition = 1
        label.hideFromAccessibility()
        let w = label.frame.width + 16, h: CGFloat = 22
        let pill = SKShapeNode(rect: CGRect(x: -w / 2, y: -h / 2, width: w, height: h), cornerRadius: h / 2)
        pill.role = "hand.blockedTag.pill"
        pill.fillColor = Theme.SK.badgeFill
        pill.strokeColor = Theme.SK.badgeEdge
        pill.lineWidth = 1
        pill.hideFromAccessibility()
        tag.addChild(pill)
        tag.addChild(label)
        addChild(tag)
        blockedTag = tag
        placeBlockedTag()
    }

    private func hideBlockedTag() {
        removeAction(forKey: Self.blockedTagKey)
        blockedTag?.removeFromParent()
        blockedTag = nil
    }

    /// Over its card's top edge, kept inside the scene's width.
    private func placeBlockedTag() {
        guard let tag = blockedTag, let id = tag.userData?["card"] as? String, let s = sprites[id] else { return }
        let top = (slotY[id] ?? s.position.y) + s.size.height / 2 + 16
        var p = CGPoint(x: s.position.x, y: top)
        if let scene, let pill = tag.children.first(where: { $0.role == "hand.blockedTag.pill" }) {
            let half = pill.frame.width / 2 * xScale
            let inScene = convert(p, to: scene)
            let limit = scene.size.width / 2 - 8 - half
            if limit > 0, abs(inScene.x) > limit {
                p = scene.convert(CGPoint(x: inScene.x > 0 ? limit : -limit, y: inScene.y), to: self)
            }
        }
        tag.position = p
    }

    // MARK: - Keyboard card play (macOS)

    /// A key press for the hand (HandKeyboard): true when the hand used it. The first
    /// navigation key with nothing focused reaches the hand's one stop; Return and Space do
    /// exactly what a click does (a dimmed card gives its blocked reason).
    @discardableResult
    func press(_ key: HandKeyboard.Key, modifiers: Bool = false) -> Bool {
        if keyboard.focusedId == nil, !modifiers, key != .tab, HandKeyboard.navigationKeys.contains(key), let stop = keyboard.stop {
            _ = keyboard.press(key)  // the keyboard is the last input now
            keyboard.focusCard(stop)
            updateRaise()
            updateFocusRing()
            return true
        }
        let outcome = keyboard.press(key, modifiers: modifiers)
        defer {
            updateRaise()
            updateFocusRing()
        }
        switch outcome {
        case .ignored:
            return false
        case .moved:
            return true
        case .activate(let id), .refuse(let id):
            sprites[id]?.handleTap()
            return true
        }
    }

    /// Focus left the hand (Esc, another control took the keys).
    func clearKeyboardFocus() {
        keyboard.focusLeft()
        updateRaise()
        updateFocusRing()
    }

    /// The ring (`glow.focus`) round the focused card, after a navigation key only.
    private func updateFocusRing() {
        guard keyboard.showsRing, let id = keyboard.focusedId, let s = sprites[id], s.parent === self else {
            focusRing?.removeFromParent()
            return
        }
        let ring: SKShapeNode
        if let r = focusRing {
            ring = r
        } else {
            let pad: CGFloat = 3
            let size = s.size
            ring = SKShapeNode(rect: CGRect(x: -size.width / 2 - pad, y: -size.height / 2 - pad,
                                            width: size.width + 2 * pad, height: size.height + 2 * pad), cornerRadius: 8)
            ring.role = "glow.focus"
            ring.hideFromAccessibility()
            ring.fillColor = .clear
            // the focus ring's colour (team.a, the screens' focused input and the web's ring)
            ring.strokeColor = Theme.SK.teamA
            ring.lineWidth = 3
            ring.isUserInteractionEnabled = false
            // over every card of the hand (a child's z adds to its card's)
            ring.zPosition = 100
            focusRing = ring
        }
        if ring.parent !== s {
            ring.removeFromParent()
            s.addChild(ring)
        }
    }
}
