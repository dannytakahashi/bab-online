import Foundation

/// The table's bare keys (Mac, plan §3.4; the web's voice keys, client/src/voice/voiceHotkeys.js):
/// keys with no modifier, read only while no text field, sheet or popover has the keys, and
/// beside the hand's own keys (HandKeyboard: the arrows, Home, End, Return, Space, Esc), which
/// the scene reads while its SKView is the first responder.
///
/// - M mutes or unmutes my mic (the mic button's own toggle), while voice is on.
/// - Holding `` ` `` shows the voice overlay (the voice panel) until it is let go (not
///   hold-to-talk); a key repeat while held is still ours.
/// - In my bid panel: a digit highlights that bid, and two digits within `BidKeyEntry.window`
///   (0.8 s) a bid of 10 to 13; B highlights the bore the panel offers (the next one again,
///   where it offers more than one); Return submits the highlighted bid; Esc clears it.
/// - Esc with no bid highlighted is the hand's (it clears the hand's focus).
/// - Esc while the Mac's voice panel popover is up closes it first (`voicePanelOpen`), from the
///   table or from the popover, as a transient popover closes on Esc.
///
/// Pure and platform-neutral: the macOS table (Views/Game/TableKeyboard+macOS.swift) maps its
/// key events to `Key`s, says where the keys are (`Context`) and carries out the `Action`s.
struct TableKeys: Equatable {
    /// A key this router reads; anything else is `.other` (and passes on).
    enum Key: Equatable {
        case digit(Int)
        /// B (either case).
        case bore
        /// M (either case).
        case mute
        /// `` ` `` (the overlay key).
        case overlay
        /// Return or keypad Enter.
        case enter
        case escape
        case other
    }

    /// Where the keys are and what the table shows, at the key press.
    struct Context: Equatable {
        /// The table's window has the keys and no text field, sheet or popover does.
        var keysFree: Bool
        /// Voice is on (the mic shows): M and `` ` `` work.
        var voiceOn: Bool
        /// My own bid panel (never the watched seat's read-only one), nil when not up.
        var bidPanel: BidKeyEntry.Panel?
        /// A card of my hand has the keyboard focus (Esc is the hand's).
        var handFocused: Bool = false
        /// The voice panel's popover is up (the Mac): Esc closes it before anything else.
        var voicePanelOpen: Bool = false

        init(keysFree: Bool, voiceOn: Bool, bidPanel: BidKeyEntry.Panel? = nil, handFocused: Bool = false,
             voicePanelOpen: Bool = false) {
            self.keysFree = keysFree
            self.voiceOn = voiceOn
            self.bidPanel = bidPanel
            self.handFocused = handFocused
            self.voicePanelOpen = voicePanelOpen
        }
    }

    /// What a key press does.
    enum Action: Equatable {
        /// Not ours: the event goes on (to the hand, a text field, the menus).
        case pass
        /// Ours, and nothing to do (a key repeat, an invalid digit in the bid panel).
        case swallow
        case toggleMute
        case showVoiceOverlay
        case hideVoiceOverlay
        /// Highlight this bid in my panel ("0" ... "13", "B", "2B", ...).
        case selectBid(String)
        /// Submit the highlighted bid.
        case submitBid
        /// Clear the highlighted bid.
        case clearBid
        /// Clear the hand's keyboard focus (Esc with no bid highlighted).
        case clearHandFocus
    }

    /// The overlay is up from a press of ours (its release, or the app losing focus, closes it).
    private(set) var overlayHeld = false
    /// The bid panel's digit entry.
    private(set) var bids = BidKeyEntry()

    /// A key went down. `modifiers`: Command, Control or Option held (the menus' keys); `repeat`:
    /// the key's auto-repeat; `at`: seconds on a monotonic clock.
    mutating func keyDown(_ key: Key, modifiers: Bool = false, isRepeat: Bool = false, at time: TimeInterval,
                          context: Context) -> Action {
        if key == .overlay {
            // held: the repeats stay ours (focus may have moved into the overlay by now)
            if overlayHeld { return .swallow }
            guard !isRepeat, !modifiers, context.keysFree, context.voiceOn else { return .pass }
            overlayHeld = true
            return .showVoiceOverlay
        }
        guard !modifiers, context.keysFree else { return .pass }
        switch key {
        case .mute:
            guard context.voiceOn, !isRepeat else { return isRepeat && context.voiceOn ? .swallow : .pass }
            return .toggleMute
        case .digit, .bore, .enter:
            guard let panel = context.bidPanel else { return .pass }
            // a held key is one press: its auto-repeat (inside the two-digit window) would turn
            // a held 1 into 11, cycle a held B through every bore, or send Return twice
            // (Return with nothing highlighted is still the hand's, as a first press)
            if isRepeat { return key == .enter && panel.selected == nil ? .pass : .swallow }
            return bids.press(key, at: time, panel: panel)
        case .escape:
            // the voice panel first: one Esc closes the topmost thing (the bid stays highlighted)
            if context.voicePanelOpen {
                overlayHeld = false
                return .hideVoiceOverlay
            }
            if let panel = context.bidPanel, panel.selected != nil {
                return bids.press(.escape, at: time, panel: panel)
            }
            return context.handFocused ? .clearHandFocus : .pass
        case .overlay, .other:
            return .pass
        }
    }

    /// A key went up: the overlay key closes the overlay it opened.
    mutating func keyUp(_ key: Key) -> Action {
        guard key == .overlay, overlayHeld else { return .pass }
        overlayHeld = false
        return .hideVoiceOverlay
    }

    /// The app or the table's window lost the keys (a key held then never sends its key up).
    mutating func lostFocus() -> Action {
        guard overlayHeld else { return .pass }
        overlayHeld = false
        return .hideVoiceOverlay
    }

    /// The bid panel went away: a pending first digit is forgotten.
    mutating func bidPanelGone() {
        bids = BidKeyEntry()
    }
}

/// Typing a bid into my bid panel (TableKeys): digits, the bore key, Return and Esc.
struct BidKeyEntry: Equatable {
    /// Two digits within this many seconds are one bid (10 to 13).
    static let window: TimeInterval = 0.8

    /// My bid panel as the keys see it.
    struct Panel: Equatable {
        /// The largest bid (my hand's size).
        var maxBid: Int
        /// The Forbidden Bid (Get Your Bid), never highlighted.
        var forbidden: Int?
        /// The bores the panel offers ("B", "2B", ...), in its order.
        var bores: [String]
        /// The bid highlighted now.
        var selected: String?
        /// Sent and waiting for the server (or the clock ran out): nothing more is chosen.
        var locked: Bool = false

        init(maxBid: Int, forbidden: Int? = nil, bores: [String] = [], selected: String? = nil, locked: Bool = false) {
            self.maxBid = maxBid
            self.forbidden = forbidden
            self.bores = bores
            self.selected = selected
            self.locked = locked
        }

        /// A number bid the panel offers.
        func offers(_ bid: Int) -> Bool { bid >= 0 && bid <= maxBid && bid != forbidden }
    }

    /// The first digit typed and when, while a second may still join it.
    private(set) var pending: (digit: Int, at: TimeInterval)?

    static func == (a: Self, b: Self) -> Bool {
        a.pending?.digit == b.pending?.digit && a.pending?.at == b.pending?.at
    }

    /// One key in the bid panel (digits, `.bore`, `.enter`, `.escape`; anything else passes).
    mutating func press(_ key: TableKeys.Key, at time: TimeInterval, panel: Panel) -> TableKeys.Action {
        switch key {
        case .digit(let d):
            let first = pending
            pending = nil
            guard !panel.locked else { return .swallow }
            // a second digit in time: 10 to 13 (only "1" starts one, and only where offered)
            if let first, time - first.at <= Self.window, time >= first.at {
                let two = first.digit * 10 + d
                if panel.offers(two) { return .selectBid(String(two)) }
            }
            // "1" may start 10 to 13 where the hand has 10 or more cards
            if d == 1 && panel.maxBid >= 10 { pending = (d, time) }
            return panel.offers(d) ? .selectBid(String(d)) : .swallow
        case .bore:
            pending = nil
            guard !panel.locked else { return .swallow }
            guard !panel.bores.isEmpty else { return .swallow }
            // the first bore, or the next after the one highlighted
            if let s = panel.selected, let i = panel.bores.firstIndex(of: s) {
                return .selectBid(panel.bores[(i + 1) % panel.bores.count])
            }
            return .selectBid(panel.bores[0])
        case .enter:
            pending = nil
            guard panel.selected != nil else { return .pass }
            return panel.locked ? .swallow : .submitBid
        case .escape:
            pending = nil
            return panel.selected != nil ? .clearBid : .pass
        case .mute, .overlay, .other:
            return .pass
        }
    }
}
