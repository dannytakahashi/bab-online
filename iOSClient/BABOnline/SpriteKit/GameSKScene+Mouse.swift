#if os(macOS)
import SpriteKit
import AppKit

/// The Mac's pointer and keys as `TableInput` and hand input (plan §2.14, §2.15 / §3.5, §3.3):
///
/// - A click on the scene (no node took it) is a `.down` / `.up` pair under one id, with the
///   click count as the tap count: a seat's avatar opens its player's profile (or watches it,
///   `seatTapped`) exactly as an iOS tap does. A double click is one tap.
/// - A click on a hand card activates it on mouse-up inside (the Mac idiom and the web's click),
///   through `HandNode.pointerDown` / `pointerUp`, whichever node SpriteKit gave the press
///   (CardSpriteNode+macOS forwards its own). Lift-then-confirm or click-plays is the hand's
///   `ActivationPolicy`.
/// - The hover: an NSTrackingArea on the SKView (installed from `didMove(to:)`, owned by the
///   scene) sends `.hover`, so a playable card rises, a dimmed one shows its reason, and the
///   cursor is the pointing hand over a playable card or a seat's avatar.
/// - A right click (or a Control click) on a seat's avatar opens its menu: View Profile, Watch
///   Hand for a pure spectator (`ShoulderRules`), then Report and Block / Unblock for another
///   person's seat (SeatSafetyHost asks for the reason and confirms). Right-clicking elsewhere
///   does nothing. Hovering a seat's avatar rings it (`setSeatHover`) with the pointing hand.
/// - The keys (HandKeyboard): the arrows, Home and End move the hand's focus, Return and Space
///   do what a click does, Esc clears the focus. The scene gets them only while its SKView is the
///   first responder (after a click on the table, or my turn taking the keys from nowhere), so a
///   text field, a sheet or a popover keeps its own keys.
extension GameSKScene {
    /// The mouse's pointer id (one pointer: a down and its up always match).
    static let mousePointer: AnyHashable = "mouse"

    /// Shows a seat's context menu (a test replaces it: a real one runs a modal tracking loop).
    static var presentSeatMenu: (NSMenu, NSEvent, NSView) -> Void = { menu, event, view in
        NSMenu.popUpContextMenu(menu, with: event, for: view)
    }

    // MARK: - Setup

    /// The hover's tracking area on `view` (one per scene) and the hand's turn focus.
    func installPointerInput(in view: SKView) {
        removePointerTracking(from: view)
        let area = NSTrackingArea(rect: .zero,
                                  options: [.mouseMoved, .mouseEnteredAndExited, .cursorUpdate, .activeInKeyWindow, .inVisibleRect],
                                  owner: self, userInfo: nil)
        view.addTrackingArea(area)
        handNode.turnFocusOwner = { [weak self] in self?.keyFocusOwner() ?? .elsewhere }
        handNode.onTurnFocus = { [weak self] in
            guard let view = self?.view, let window = view.window else { return }
            window.makeFirstResponder(view)
        }
        handNode.onAnnouncerFocus = { [weak self] in self?.focusAnnouncer() }
    }

    /// What VoiceOver hears when the keyboard's last card went (the web's announcer).
    static let lastCardAnnouncement = "Your last card is played."

    /// My last card went while it had the keyboard focus (plan §3.5): the table keeps the keys
    /// (the SKView stays the first responder, so the next hand's arrows work at once), VoiceOver's
    /// cursor leaves the removed card's node for the table, and the announcer says so.
    func focusAnnouncer() {
        guard let view else { return }
        if let window = view.window, window.firstResponder !== view, keyFocusOwner() != .elsewhere {
            window.makeFirstResponder(view)
        }
        NSAccessibility.post(element: view, notification: .layoutChanged)
        A11y.announce(Self.lastCardAnnouncement)
    }

    /// The tracking areas this scene owns on `view`.
    func pointerTrackingAreas(in view: SKView) -> [NSTrackingArea] {
        view.trackingAreas.filter { $0.owner === self }
    }

    private func removePointerTracking(from view: SKView) {
        for area in pointerTrackingAreas(in: view) { view.removeTrackingArea(area) }
    }

    override func willMove(from view: SKView) {
        super.willMove(from: view)
        // the area does not retain its owner: it goes with the scene
        removePointerTracking(from: view)
        if isSetUp { handle(.hover(nil)) }
        trickReview.close()
    }

    // MARK: - Clicks

    override func mouseDown(with event: NSEvent) {
        if event.modifierFlags.contains(.control) {
            openSeatMenu(for: event)
            return
        }
        let point = event.location(in: self)
        guard isSetUp else { return }
        let inHand = handNode.convert(point, from: self)
        handNode.pointerDown(at: inHand)
        if handNode.pressedCardId != nil {
            handle(.cancel)
        } else {
            handle(.down(point, id: Self.mousePointer))
        }
    }

    override func mouseUp(with event: NSEvent) {
        let point = event.location(in: self)
        guard isSetUp else { return }
        if handNode.pressedCardId != nil {
            handNode.pointerUp(at: handNode.convert(point, from: self))
            return
        }
        handle(.up(point, id: Self.mousePointer, clicks: event.clickCount))
    }

    override func rightMouseDown(with event: NSEvent) {
        openSeatMenu(for: event)
    }

    // MARK: - Hover and cursor

    override func mouseEntered(with event: NSEvent) { hover(event) }

    override func mouseMoved(with event: NSEvent) { hover(event) }

    override func mouseExited(with event: NSEvent) {
        handle(.hover(nil))
        setCursor(hand: false)
    }

    override func cursorUpdate(with event: NSEvent) {
        setCursor(hand: pointsWithHand(at: event.location(in: self)))
    }

    private func hover(_ event: NSEvent) {
        let point = event.location(in: self)
        handle(.hover(point))
        setCursor(hand: pointsWithHand(at: point))
    }

    /// The cursor, only while the table's window is key (never a background window's, nor a
    /// test's offscreen one).
    private func setCursor(hand: Bool) {
        guard view?.window?.isKeyWindow == true else { return }
        (hand ? NSCursor.pointingHand : NSCursor.arrow).set()
    }

    // MARK: - The seat menu

    /// The context menu of the seat at a scene point (nil off every seat): its entries
    /// (`seatMenuEntries`, the shared decision) as menu items.
    func seatMenu(at point: CGPoint) -> NSMenu? {
        guard let (seat, entries) = seatMenuEntries(at: point) else { return nil }
        let menu = NSMenu(title: seat.name)
        menu.autoenablesItems = false
        var separated = false
        for entry in entries {
            // Report and Block / Unblock below a separator, set apart from looking and watching
            if entry.action.isSafety, !separated, !menu.items.isEmpty {
                menu.addItem(.separator())
                separated = true
            }
            let item = SeatMenuItem(title: entry.action.title, id: entry.action.id) { [weak self] in
                self?.perform(entry.action, position: seat.position, name: seat.name)
            }
            item.isEnabled = entry.enabled
            menu.addItem(item)
        }
        return menu
    }

    private func openSeatMenu(for event: NSEvent) {
        guard isSetUp, let view, let menu = seatMenu(at: event.location(in: self)) else { return }
        handle(.cancel)
        Self.presentSeatMenu(menu, event, view)
    }

    // MARK: - Keys

    override func keyDown(with event: NSEvent) {
        if !handleTableKey(event) { super.keyDown(with: event) }
    }

    /// A key press for the table (`handleHandKey`): true when the hand used it.
    func handleTableKey(_ event: NSEvent) -> Bool {
        let modifiers = !event.modifierFlags.intersection([.command, .control, .option]).isEmpty
        return handleHandKey(Self.handKey(event.keyCode), escape: event.keyCode == KeyCode.escape, modifiers: modifiers)
    }

    /// The hand key of a virtual key code (the ANSI layout's; the same on every layout for these).
    static func handKey(_ code: UInt16) -> HandKeyboard.Key {
        switch code {
        case KeyCode.left: return .left
        case KeyCode.right: return .right
        case KeyCode.up: return .up
        case KeyCode.down: return .down
        case KeyCode.home: return .home
        case KeyCode.end: return .end
        case KeyCode.returnKey, KeyCode.keypadEnter: return .enter
        case KeyCode.space: return .space
        case KeyCode.tab: return .tab
        default: return .other
        }
    }

    /// The virtual key codes the table reads (HIToolbox's kVK_ values).
    enum KeyCode {
        static let returnKey: UInt16 = 36
        static let tab: UInt16 = 48
        static let space: UInt16 = 49
        static let escape: UInt16 = 53
        static let keypadEnter: UInt16 = 76
        static let home: UInt16 = 115
        static let end: UInt16 = 119
        static let left: UInt16 = 123
        static let right: UInt16 = 124
        static let down: UInt16 = 125
        static let up: UInt16 = 126
    }

    /// Where the keys are when my play window opens: the table (its SKView), nowhere (the window
    /// itself, or no first responder), or elsewhere (a text field, or another window: a sheet, a
    /// popover, another app).
    func keyFocusOwner() -> HandKeyboard.FocusOwner {
        guard let view, let window = view.window, window.isKeyWindow else { return .elsewhere }
        guard let responder = window.firstResponder else { return .nowhere }
        if responder === view { return .table }
        if responder === window { return .nowhere }
        return .elsewhere
    }
}

/// A seat menu item that runs a closure (its own target: the menu keeps the item, so the item
/// keeps the closure).
final class SeatMenuItem: NSMenuItem {
    private let run: () -> Void

    init(title: String, id: String, run: @escaping () -> Void) {
        self.run = run
        super.init(title: title, action: #selector(runChoice(_:)), keyEquivalent: "")
        target = self
        identifier = NSUserInterfaceItemIdentifier(id)
        setAccessibilityIdentifier(id)
    }

    required init(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    @objc private func runChoice(_ sender: Any?) { run() }
}
#endif
