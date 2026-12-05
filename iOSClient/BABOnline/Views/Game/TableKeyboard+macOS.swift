#if os(macOS)
import SwiftUI
import AppKit

/// The table's bare keys on the Mac (plan §3.4; the decisions are TableKeys'): a local key-event
/// monitor while the table is up, ahead of the window, so the keys work whether the table's
/// SKView (after a click on the felt, PR3's hand keys) or nothing has the keys. It reads only
/// while the table's window is key and no text field, sheet or popover has the keys
/// (`MacKeyFocus.keysFree`), or while the voice panel's popover has them (it never freezes the
/// table: `MacKeyFocus.tableKeysFree`; Esc closes it first), with no Command, Control or Option
/// (the menus' keys), and lets
/// every other key go on: the hand's arrows, Home, End, Space and Return (with no bid
/// highlighted) still reach the scene's `keyDown` (HandKeyboard).
@MainActor
final class TableKeyboard {
    static let shared = TableKeyboard()

    /// The table's scene (its window is the table's; Esc clears its hand's focus).
    private(set) weak var scene: GameSKScene?
    private var owner: ObjectIdentifier?
    /// Voice is on at the table (the mic shows): M and `` ` ``.
    var voiceOn = false
    /// Shows or hides the voice overlay (the table's voice panel).
    var setVoiceOverlay: (Bool) -> Void = { _ in }
    /// The mic's own toggle (VoiceBarButton's tap).
    var toggleMute: () -> Void = { VoiceChatManager.shared.toggleSelfMute() }
    /// My bid panel while it is up.
    private(set) var bidPanel: BidPanelKeyHandle?
    private var bidOwner: UUID?
    /// The decisions (the overlay held, the first digit typed).
    private(set) var router = TableKeys()
    /// Tests: whether the keys are free for an event (default: the table's window is key and no
    /// text field, sheet or popover has the keys).
    var keysFreeOverride: ((NSEvent) -> Bool)?
    /// The voice panel's popover window while it is up (VoicePanelPresenter; tests replace it).
    var voicePanelWindow: () -> NSWindow? = { VoicePanelPresenter.shared.openPopoverWindow }
    /// The voice panel is up (tests replace it).
    var voicePanelOpen: () -> Bool = { VoicePanelPresenter.shared.isOpen }

    private var monitor: Any?
    private var resignObserver: NSObjectProtocol?

    // MARK: - The table

    /// The table appeared: its keys are read from now on.
    func attach(scene: GameSKScene, voiceOn: Bool, overlay: @escaping (Bool) -> Void) {
        self.scene = scene
        owner = ObjectIdentifier(scene)
        self.voiceOn = voiceOn
        setVoiceOverlay = overlay
        installMonitor()
    }

    /// The table went away (only the table that attached detaches).
    func detach(scene: GameSKScene) {
        guard owner == ObjectIdentifier(scene) else { return }
        if router.lostFocus() == .hideVoiceOverlay { setVoiceOverlay(false) }
        owner = nil
        self.scene = nil
        voiceOn = false
        setVoiceOverlay = { _ in }
        bidPanel = nil
        bidOwner = nil
        router = TableKeys()
        removeMonitor()
    }

    /// A key monitor is installed (the table is up).
    var isInstalled: Bool { monitor != nil }

    private func installMonitor() {
        guard monitor == nil else { return }
        monitor = NSEvent.addLocalMonitorForEvents(matching: [.keyDown, .keyUp]) { event in
            // a local monitor runs on the main thread, before the event is dispatched
            let used = MainActor.assumeIsolated { TableKeyboard.shared.handle(event) == nil }
            return used ? nil : event
        }
        // a held `` ` `` never sends its key up to an app that lost the keys
        resignObserver = NotificationCenter.default.addObserver(forName: NSApplication.didResignActiveNotification,
                                                                object: nil, queue: .main) { _ in
            MainActor.assumeIsolated { TableKeyboard.shared.appLostFocus() }
        }
    }

    private func removeMonitor() {
        if let monitor { NSEvent.removeMonitor(monitor) }
        monitor = nil
        if let resignObserver { NotificationCenter.default.removeObserver(resignObserver) }
        resignObserver = nil
    }

    func appLostFocus() {
        if router.lostFocus() == .hideVoiceOverlay { setVoiceOverlay(false) }
    }

    // MARK: - The bid panel

    /// My bid panel is up (or changed): `id` names that panel.
    func setBidPanel(_ handle: BidPanelKeyHandle, id: UUID) {
        bidPanel = handle
        bidOwner = id
    }

    /// That bid panel went away.
    func clearBidPanel(id: UUID) {
        guard bidOwner == id else { return }
        bidPanel = nil
        bidOwner = nil
        router.bidPanelGone()
    }

    // MARK: - Events

    /// One key event: nil when the table used it (it goes no further), else the event.
    func handle(_ event: NSEvent) -> NSEvent? {
        guard owner != nil else { return event }
        // the trick review opened by the keys (Game > Review Won Tricks): Left / Right step, Esc
        // closes, ahead of the hand's keys (while no text field, sheet or popover has the keys)
        if event.type == .keyDown, let scene, scene.isSetUp, scene.trickReview.open?.source == .keys,
           context(for: event).keysFree, scene.handleTrickReviewKey(event) { return nil }
        if let used = routeHandKey(event) { return used ? nil : event }
        let key = Self.key(for: event)
        guard key != .other else { return event }
        let action: TableKeys.Action
        switch event.type {
        case .keyDown:
            let modifiers = !event.modifierFlags.intersection([.command, .control, .option]).isEmpty
            action = router.keyDown(key, modifiers: modifiers, isRepeat: event.isARepeat, at: event.timestamp,
                                    context: context(for: event))
        case .keyUp:
            action = router.keyUp(key)
        default:
            return event
        }
        perform(action)
        return action == .pass ? event : nil
    }

    // MARK: - The hand's keys from nowhere

    /// The hand's keys while nothing has the keys (keyboard-only play, 2026-12-04): a fixture or
    /// a live table opens with the window itself as the first responder (seen in the VM:
    /// `AppKitWindow`), and the scene reads its keys (HandKeyboard) only as the first responder,
    /// so with no click on the felt the arrows went nowhere. A hand key (`routesToHand`) whose
    /// window's keys are free and held by no control (`leavesKeysToTable`: the window, nothing,
    /// or a view the table's SKView sits in, e.g. SwiftUI's hosting view) makes the SKView the
    /// first responder and goes to the scene, as a click on the felt would have done first.
    /// nil: not routed (the event goes on as before); true: the hand used it.
    ///
    /// A hand key typed while the voice panel's popover has the keys (and no control of it has
    /// them: a focused slider keeps its arrows) always goes to the scene: AppKit sends it to the
    /// popover's window, never to the table's SKView, whoever the table window's first responder
    /// is (review 2026-12-04: with the SKView already first responder there, after a click on the
    /// felt or the first routed arrow, every arrow but the first went nowhere). The SKView takes
    /// the table window's keys too, unless a control there holds them.
    func routeHandKey(_ event: NSEvent) -> Bool? {
        guard event.type == .keyDown, let scene, scene.isSetUp, let view = scene.view, let window = view.window,
              event.modifierFlags.intersection([.command, .control, .option]).isEmpty else { return nil }
        let key = GameSKScene.handKey(event.keyCode)
        var fromPanel = false
        if let panel = voicePanelWindow(),
           let held = Self.panelHeldResponder(eventWindow: event.window, table: window, panel: panel) {
            guard Self.voicePanelLeavesKeys(held, panel: panel, key: key) else { return nil }
            fromPanel = true
        }
        // in the table's window the SKView's own keyDown has the key when it is first responder
        if !fromPanel {
            guard window.firstResponder !== view,
                  Self.leavesKeysToTable(window.firstResponder, window: window, view: view) else { return nil }
        }
        guard Self.routesToHand(key, handFocused: scene.handNode.keyboard.focusedId != nil,
                                bidHighlighted: bidPanel?.current.selected != nil),
              context(for: event).keysFree else { return nil }
        if window.firstResponder !== view, Self.leavesKeysToTable(window.firstResponder, window: window, view: view) {
            window.makeFirstResponder(view)
        }
        return scene.handleTableKey(event)
    }

    /// The hand keys routed from nowhere: the arrows, Home and End always (the first one reaches
    /// the hand's stop); Return and Space only while a card has the focus (else Return is the
    /// bid panel's or nobody's, and Space a focused control's). Return never while my bid panel
    /// has a bid highlighted: that Return submits the bid (TableKeys' order), even with a card
    /// still focused from before (review 2026-12-04: it went to the card, a refusal toast).
    static func routesToHand(_ key: HandKeyboard.Key, handFocused: Bool, bidHighlighted: Bool = false) -> Bool {
        switch key {
        case .left, .right, .up, .down, .home, .end: return true
        case .enter: return handFocused && !bidHighlighted
        case .space: return handFocused
        case .tab, .other: return false
        }
    }

    /// No control has the keys: the window, nothing, or a view that holds the table's `view`
    /// (never a control, a text field, a list, the table's own SKView or another view).
    static func leavesKeysToTable(_ responder: NSResponder?, window: NSWindow, view: NSView) -> Bool {
        guard let responder, responder !== window else { return true }
        guard let holder = responder as? NSView, holder !== view, !(holder is NSControl), !(holder is NSText) else { return false }
        return view.isDescendant(of: holder)
    }

    /// The voice panel's popover has this key event's keys: what has them there (the popover's
    /// first responder, or the popover itself), nil when the popover has no part in it.
    ///
    /// Either the event is the popover's (AppKit made it key), or it is the table window's and
    /// that window's first responder is a view of the popover: opened from the toolbar mic's
    /// "Voice Panel…" under Full Keyboard Access, the popover's first key view (my row's mic)
    /// became the TABLE window's first responder while the table window stayed key (VM
    /// 2026-12-04, `MacVoicePopoverUITests`: the probe read `key=table` and the table window's
    /// first responder a SwiftUIAppKitButton in the popover's window), so every arrow went to
    /// that button and nowhere.
    static func panelHeldResponder(eventWindow: NSWindow?, table: NSWindow, panel: NSWindow) -> NSResponder? {
        if eventWindow === panel { return panel.firstResponder ?? panel }
        guard eventWindow === table, let held = table.firstResponder as? NSView, held.window === panel else { return nil }
        return held
    }

    /// The voice panel's popover leaves the hand's `key` to the table: nothing, the popover's
    /// window or a plain view has its keys (its hosting view), or a button that has no use for
    /// the key; never another control (a slider focused with Full Keyboard Access keeps its
    /// arrows) or a text view.
    ///
    /// A button (my row's mic, a player's speaker: `SwiftUIAppKitButton`, an NSButton) does
    /// nothing with the arrows, Home or End, so it leaves them to the hand; Space and Return stay
    /// its own (Space presses it). Under Full Keyboard Access the popover's first key view, my
    /// row's mic, takes the keys as it opens (`panelHeldResponder`). A pop-up button keeps every
    /// key (its arrows open its menu).
    static func voicePanelLeavesKeys(_ responder: NSResponder?, panel: NSWindow, key: HandKeyboard.Key) -> Bool {
        guard let responder, responder !== panel else { return true }
        if responder is NSButton, !(responder is NSPopUpButton) { return buttonLeaves(key) }
        return !(responder is NSControl) && !(responder is NSText)
    }

    /// The keys a focused push button, checkbox or symbol button has no use for.
    static func buttonLeaves(_ key: HandKeyboard.Key) -> Bool {
        switch key {
        case .left, .right, .up, .down, .home, .end: return true
        case .enter, .space, .tab, .other: return false
        }
    }

    /// Where the keys are and what the table shows, for this event.
    func context(for event: NSEvent) -> TableKeys.Context {
        let free: Bool
        if let keysFreeOverride {
            free = keysFreeOverride(event)
        } else {
            free = MacKeyFocus.tableKeysFree(table: scene?.view?.window, eventWindow: event.window,
                                             voicePanel: voicePanelWindow())
        }
        let handFocused = scene.map { $0.isSetUp && $0.handNode.keyboard.focusedId != nil } ?? false
        return TableKeys.Context(keysFree: free, voiceOn: voiceOn, bidPanel: bidPanel?.current, handFocused: handFocused,
                                 voicePanelOpen: voicePanelOpen())
    }

    private func perform(_ action: TableKeys.Action) {
        switch action {
        case .pass, .swallow:
            break
        case .toggleMute:
            toggleMute()
        case .showVoiceOverlay:
            setVoiceOverlay(true)
        case .hideVoiceOverlay:
            setVoiceOverlay(false)
        case .selectBid(let bid):
            bidPanel?.selection.wrappedValue = bid
        case .clearBid:
            bidPanel?.selection.wrappedValue = nil
        case .submitBid:
            bidPanel?.submit()
        case .clearHandFocus:
            _ = scene?.handleHandKey(nil, escape: true)
        }
    }

    // MARK: - Keys

    /// The table key of an event: by the character typed (any layout), else by the ANSI key's
    /// position for the digits and the overlay key (a layout that types a digit with Shift).
    static func key(for event: NSEvent) -> TableKeys.Key {
        switch event.keyCode {
        case KeyCode.returnKey, KeyCode.keypadEnter: return .enter
        case KeyCode.escape: return .escape
        default: break
        }
        let typed = (event.charactersIgnoringModifiers ?? "").lowercased()
        switch typed {
        case "m": return .mute
        case "b": return .bore
        case "`": return .overlay
        default: break
        }
        if typed.count == 1, let d = Int(typed), (0...9).contains(d) { return .digit(d) }
        if event.keyCode == KeyCode.grave { return .overlay }
        if let d = KeyCode.digits[event.keyCode] { return .digit(d) }
        return .other
    }

    /// The virtual key codes read here (HIToolbox's kVK_ values).
    enum KeyCode {
        static let returnKey: UInt16 = 36
        static let keypadEnter: UInt16 = 76
        static let escape: UInt16 = 53
        /// kVK_ANSI_Grave: the key left of 1 on an ANSI keyboard.
        static let grave: UInt16 = 50
        /// The digit row and the keypad.
        static let digits: [UInt16: Int] = [
            29: 0, 18: 1, 19: 2, 20: 3, 21: 4, 23: 5, 22: 6, 26: 7, 28: 8, 25: 9,
            82: 0, 83: 1, 84: 2, 85: 3, 86: 4, 87: 5, 88: 6, 89: 7, 91: 8, 92: 9,
        ]
    }
}

/// The table's keys while the table is on screen (GameContainerView).
struct TableKeysModifier: ViewModifier {
    let scene: GameSKScene
    let voiceOn: Bool
    let voiceOverlay: Binding<Bool>

    func body(content: Content) -> some View {
        content
            .onAppear {
                TableKeyboard.shared.attach(scene: scene, voiceOn: voiceOn) { voiceOverlay.wrappedValue = $0 }
            }
            .onChange(of: voiceOn) { _, on in TableKeyboard.shared.voiceOn = on }
            .onDisappear { TableKeyboard.shared.detach(scene: scene) }
    }
}

/// My bid panel's keys while it is up (BidOverlayView).
struct BidPanelKeysModifier: ViewModifier {
    let enabled: Bool
    let panel: BidKeyEntry.Panel
    let selection: Binding<String?>
    let submit: () -> Void
    @State private var id = UUID()

    func body(content: Content) -> some View {
        content
            .onAppear(perform: publish)
            .onChange(of: panel) { _, _ in publish() }
            .onChange(of: enabled) { _, _ in publish() }
            .onDisappear { TableKeyboard.shared.clearBidPanel(id: id) }
    }

    private func publish() {
        if enabled {
            TableKeyboard.shared.setBidPanel(BidPanelKeyHandle(panel: panel, selection: selection, submit: submit), id: id)
        } else {
            TableKeyboard.shared.clearBidPanel(id: id)
        }
    }
}
#endif
