import SpriteKit

/// Loads avatars (stubbed in tests so a render is deterministic): stock numbers
/// (`/assets/profile<N>.png`) and, from the clientHello avatarUrl cap on, the
/// server's custom-picture paths (`/avatar/<name>?v=<version>`, immutable).
protocol AvatarLoading {
    func load(_ picNumber: Int, completion: @escaping (PlatformImage?) -> Void)
    /// An `/avatar/...` path on the game server (default: none, the caller falls back).
    func load(path: String, completion: @escaping (PlatformImage?) -> Void)
}

extension AvatarLoading {
    func load(path: String, completion: @escaping (PlatformImage?) -> Void) { completion(nil) }
}

struct HTTPAvatarLoader: AvatarLoading {
    /// Avatars come from the game server's origin (ServerConfig), through URLSession's
    /// shared cache: a versioned `/avatar` URL is `immutable` for a year, stock art a day.
    func load(_ picNumber: Int, completion: @escaping (PlatformImage?) -> Void) {
        fetch("/assets/profile\(picNumber).png", completion: completion)
    }

    func load(path: String, completion: @escaping (PlatformImage?) -> Void) {
        guard Self.isAvatarPath(path) else { return completion(nil) }
        fetch(path, completion: completion)
    }

    /// Only a same-origin `/avatar/<name>?v=` path ($defs.avatarUrl), never an absolute URL from the wire.
    static func isAvatarPath(_ path: String) -> Bool {
        path.hasPrefix("/avatar/") && !path.contains("//") && !path.contains(" ") && path.count <= 512
    }

    private func fetch(_ path: String, completion: @escaping (PlatformImage?) -> Void) {
        guard let url = URL(string: ServerConfig.baseURL + path) else { return completion(nil) }
        URLSession.shared.dataTask(with: url) { data, response, _ in
            let ok = (response as? HTTPURLResponse).map { (200..<300).contains($0.statusCode) } ?? false
            let image = ok ? data.flatMap { PlatformImage(data: $0) } : nil
            DispatchQueue.main.async { completion(image) }
        }.resume()
    }
}

/// Displays an opponent's name label, turn glow, avatar, and bid bubble.
/// The full-size card-back fans of the first build are gone (eb73520, "Simplified
/// opponents"); since 1.2.2 a seat holds a small fan (`fanNode`) where TableLayout finds
/// room for every seat's (TableLayout+Fans.swift), else it is the lightweight anchor.
class OpponentHandNode: SKNode {
    let relativePosition: Positions.RelativePosition

    private let nameLabel: SKLabelNode
    private var turnGlow: SKShapeNode?
    private var speakingGlow: SKShapeNode?
    private var avatarNode: SKShapeNode?
    private var avatarSprite: SKSpriteNode?
    private let avatarRadius: CGFloat = AvatarTextureCache.diameter / 2
    /// Bumped by every picture change: a load that answers for an older picture is dropped.
    private var avatarGeneration = 0
    private(set) var pic: String?
    /// The untruncated username (the label shows at most TableLayout.nameMaxWidth).
    private(set) var fullName: String
    static var avatarLoader: AvatarLoading = HTTPAvatarLoader()

    init(position: Positions.RelativePosition, username: String, pic: String? = nil, fallback: String? = nil) {
        self.relativePosition = position

        nameLabel = SKLabelNode(text: username)
        nameLabel.fontName = Theme.SK.fontName(.bold)
        nameLabel.fontSize = Theme.TypeScale.sm
        nameLabel.drawForTableZoom()
        nameLabel.fontColor = Theme.SK.label
        fullName = username

        super.init()
        Self.fit(nameLabel, username)
        nameLabel.speak(username)

        // a role, not a name (SpriteKit read "seat.left"); the name label reads the full name
        role = "seat.\(position.rawValue)"
        self.pic = pic
        self.fallbackPic = fallback

        // Avatar circle
        let circle = SKShapeNode(circleOfRadius: avatarRadius)
        circle.fillColor = Theme.SK.avatarFill
        circle.strokeColor = Theme.SK.avatarStroke
        circle.lineWidth = 1.5
        circle.position = .zero
        circle.hideFromAccessibility()  // the avatar's drawing (the initial, the picture)
        addChild(circle)
        avatarNode = circle

        // Initial letter fallback
        let initial = DrawnLabelNode(text: String(username.prefix(1)).uppercased())
        initial.fontName = Theme.SK.fontName(.bold)
        initial.fontSize = avatarRadius * 0.9
        initial.drawForTableZoom()
        initial.fontColor = Theme.SK.label
        initial.verticalAlignmentMode = .center
        initial.horizontalAlignmentMode = .center
        initial.name = "avatar_initial"
        initial.hideFromAccessibility()  // the name label reads the name
        circle.addChild(initial)

        // Position name label below avatar
        nameLabel.position = CGPoint(x: 0, y: -(avatarRadius + 16))
        addChild(nameLabel)

        // Trick pips on the avatar's ring (inside the glow rect)
        addChild(pipsNode)
        // Card backs and the dealer marker (1.2.2; SeatExtrasNode.swift, placed by SKOpponentManager)
        addChild(fanNode)
        addChild(dealerNode)

        // Load profile pic async
        if let pic = pic {
            loadProfilePic(pic)
        }
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) not implemented")
    }

    func updateUsername(_ name: String) {
        guard fullName != name else { return }
        fullName = name
        Self.fit(nameLabel, name)
        nameLabel.speak(spokenName)
        (avatarNode?.childNode(withName: "avatar_initial") as? SKLabelNode)?.text = String(name.prefix(1)).uppercased()
    }

    /// The name, truncated with "…" to TableLayout.nameMaxWidth (the layout reserves that width).
    static func fit(_ label: SKLabelNode, _ name: String) {
        label.text = name
        guard label.frame.width > TableLayout.nameMaxWidth else { return }
        var chars = Array(name)
        while !chars.isEmpty {
            chars.removeLast()
            label.text = String(chars).trimmingCharacters(in: .whitespaces) + "\u{2026}"
            if label.frame.width <= TableLayout.nameMaxWidth { return }
        }
    }

    /// What the avatar shows when `pic` (an `/avatar` URL) cannot be loaded: the inline / stock picture.
    private(set) var fallbackPic: String?

    /// In-place update from the model (22.8): the avatar reloads only when the picture changes.
    func update(name: String, pic newPic: String?, fallback: String? = nil, isTurn: Bool) {
        updateUsername(name)
        fallbackPic = fallback
        if newPic != pic {
            pic = newPic
            if let p = newPic { updatePic(p) } else { clearPic(initial: name) }
        }
        if isTurn { showTurnGlow() } else { hideTurnGlow() }
    }

    private func clearPic(initial name: String) {
        avatarGeneration += 1
        guard let circle = avatarNode else { return }
        removeAvatarImage(from: circle)
        if circle.childNode(withName: "avatar_initial") == nil {
            let initial = DrawnLabelNode(text: String(name.prefix(1)).uppercased())
            initial.fontName = Theme.SK.fontName(.bold)
            initial.fontSize = avatarRadius * 0.9
            initial.drawForTableZoom()
            initial.fontColor = Theme.SK.label
            initial.verticalAlignmentMode = .center
            initial.horizontalAlignmentMode = .center
            initial.name = "avatar_initial"
            initial.hideFromAccessibility()
            circle.addChild(initial)
        }
    }

    var hasTurnGlow: Bool { turnGlow != nil }

    /// The seat's trick pips around the avatar (SeatPips; nil: none).
    let pipsNode = SeatPipsNode(style: .ring)

    func setPips(_ pips: SeatPips?, team: Int) { pipsNode.update(pips, team: team) }

    /// The avatar's badge as VoiceOver hears it on the name element ("kim, tutorial on";
    /// SeatBadgeNode.swift draws it).
    var spokenBadge: SeatBadge? {
        didSet { if spokenBadge != oldValue { nameLabel.speak(spokenName) } }
    }

    /// The name element's words: the full name, and the badge's.
    var spokenName: String { fullName + (spokenBadge?.spokenSuffix ?? "") }

    #if DEBUG
    /// Tests: what VoiceOver reads for the seat's name.
    var nameAccessibilityLabel: String? { nameLabel.accessibilityLabel }
    #endif

    /// The seat's remaining cards as card backs, and its dealer marker (SeatExtrasNode.swift).
    let fanNode = CardFanNode()
    let dealerNode = DealerChipNode()

    // MARK: - Turn Glow

    func showTurnGlow() {
        guard turnGlow == nil else { return }
        let glow = SKShapeNode(circleOfRadius: 30)
        glow.role = "glow.turn"
        glow.hideFromAccessibility()
        glow.fillColor = Theme.SK.turnGlow
        glow.strokeColor = .clear
        glow.zPosition = -1
        CardAnimations.startPulseGlow(on: glow)
        addChild(glow)
        turnGlow = glow
    }

    func hideTurnGlow() {
        turnGlow?.removeFromParent()
        turnGlow = nil
    }

    // MARK: - Speaking Glow

    func showSpeakingGlow() {
        guard speakingGlow == nil else { return }
        let glow = SKShapeNode(circleOfRadius: 28)
        glow.role = "glow.speaking"
        glow.hideFromAccessibility()
        glow.fillColor = Theme.SK.speakingFill
        glow.strokeColor = Theme.SK.speakingStroke
        glow.lineWidth = 1.5
        glow.zPosition = -2
        CardAnimations.startPulseGlow(on: glow)
        addChild(glow)
        speakingGlow = glow
    }

    func hideSpeakingGlow() {
        speakingGlow?.removeFromParent()
        speakingGlow = nil
    }

    func updatePic(_ pic: String) {
        // Back to the initial letter (as a new node starts) until the new picture loads
        clearPic(initial: fullName)
        loadProfilePic(pic)
    }

    func cleanup() {
        turnGlow?.removeFromParent()
        turnGlow = nil
        speakingGlow?.removeFromParent()
        speakingGlow = nil
    }

    // MARK: - Profile Pic

    /// Shows `pic` from AvatarTextureCache: at once when it is cached (or a data URL),
    /// else when its load answers, unless the seat's picture changed meanwhile.
    private func loadProfilePic(_ pic: String) {
        avatarGeneration += 1
        let generation = avatarGeneration
        AvatarTextureCache.texture(for: pic, loader: Self.avatarLoader) { [weak self] texture in
            guard let self, self.avatarGeneration == generation, self.pic == pic else { return }
            if let texture { return self.applyAvatar(texture) }
            // an /avatar URL that failed (429, 503, a 404 after a picture change): the inline copy
            guard let fallback = self.fallbackPic, fallback != pic else { return }
            AvatarTextureCache.texture(for: fallback, loader: Self.avatarLoader) { [weak self] texture in
                guard let self, let texture, self.avatarGeneration == generation, self.pic == pic else { return }
                self.applyAvatar(texture)
            }
        }
    }

    /// The avatar sprite off the circle.
    private func removeAvatarImage(from circle: SKShapeNode) {
        circle.children.filter { $0.role == Self.avatarImageName }.forEach { $0.removeFromParent() }
        avatarSprite = nil
    }

    static let avatarImageName = "avatar.image"

    /// One pre-cut circular sprite per seat: any earlier one is replaced.
    private func applyAvatar(_ texture: SKTexture) {
        guard let circle = avatarNode else { return }
        removeAvatarImage(from: circle)
        circle.childNode(withName: "avatar_initial")?.removeFromParent()
        let sprite = SKSpriteNode(texture: texture, size: CGSize(width: avatarRadius * 2, height: avatarRadius * 2))
        sprite.role = Self.avatarImageName
        sprite.hideFromAccessibility()
        sprite.position = .zero
        circle.addChild(sprite)
        avatarSprite = sprite
    }

    #if DEBUG
    /// Tests: avatar images and crop nodes on this seat (never more than one image, no crop node).
    var avatarImageCount: Int { avatarNode?.children.filter { $0.role == Self.avatarImageName }.count ?? 0 }
    var avatarCropNodeCount: Int { avatarNode?.children.filter { $0 is SKCropNode }.count ?? 0 }
    var avatarTexture: SKTexture? { avatarSprite?.texture }
    #endif
}

