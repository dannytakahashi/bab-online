import XCTest
@testable import BAB_Online

/// The table's bare keys (Mac, plan §3.4; State/Table/TableKeys.swift): M, hold `, the bid
/// panel's digits (two within 0.8 s for 10 to 13), B, Return and Esc, and the focus guards.
final class TableKeysTests: XCTestCase {
    private let free = TableKeys.Context(keysFree: true, voiceOn: true)

    private func bidding(_ panel: BidKeyEntry.Panel, voice: Bool = true, free: Bool = true, hand: Bool = false) -> TableKeys.Context {
        TableKeys.Context(keysFree: free, voiceOn: voice, bidPanel: panel, handFocused: hand)
    }

    /// Presses `keys` at the given times against a panel whose selection follows the actions.
    private func type(_ keys: [(TableKeys.Key, TimeInterval)], panel start: BidKeyEntry.Panel,
                      router: inout TableKeys) -> (actions: [TableKeys.Action], selected: String?) {
        var panel = start
        var actions: [TableKeys.Action] = []
        for (key, t) in keys {
            let a = router.keyDown(key, at: t, context: bidding(panel))
            actions.append(a)
            switch a {
            case .selectBid(let b): panel.selected = b
            case .clearBid, .submitBid: panel.selected = nil
            default: break
            }
        }
        return (actions, panel.selected)
    }

    // MARK: - Voice keys

    func testMTogglesMuteOnlyWithVoiceOnAndTheKeysFree() {
        var r = TableKeys()
        XCTAssertEqual(r.keyDown(.mute, at: 0, context: free), .toggleMute)
        XCTAssertEqual(r.keyDown(.mute, isRepeat: true, at: 0.1, context: free), .swallow, "a held M toggles once")
        XCTAssertEqual(r.keyDown(.mute, at: 1, context: .init(keysFree: true, voiceOn: false)), .pass, "no voice: M is just a key")
        XCTAssertEqual(r.keyDown(.mute, at: 2, context: .init(keysFree: false, voiceOn: true)), .pass,
                       "a text field, a sheet or a popover keeps its M")
        XCTAssertEqual(r.keyDown(.mute, modifiers: true, at: 3, context: free), .pass, "Shift-Cmd-M is the menu's")
    }

    func testHoldingTheOverlayKeyShowsTheOverlayUntilItIsLetGo() {
        var r = TableKeys()
        XCTAssertEqual(r.keyDown(.overlay, at: 0, context: free), .showVoiceOverlay)
        XCTAssertTrue(r.overlayHeld)
        // its repeats are still ours, even once the overlay (a sheet) has the keys
        XCTAssertEqual(r.keyDown(.overlay, isRepeat: true, at: 0.2, context: .init(keysFree: false, voiceOn: true)), .swallow)
        XCTAssertEqual(r.keyUp(.overlay), .hideVoiceOverlay)
        XCTAssertFalse(r.overlayHeld)
        XCTAssertEqual(r.keyUp(.overlay), .pass, "a second key up closes nothing")
        XCTAssertEqual(r.keyUp(.mute), .pass)
    }

    func testTheOverlayIsNotHoldToTalkAndNeedsTheKeysFree() {
        var r = TableKeys()
        XCTAssertEqual(r.keyDown(.overlay, at: 0, context: .init(keysFree: true, voiceOn: false)), .pass, "no voice: no overlay")
        XCTAssertEqual(r.keyDown(.overlay, at: 0, context: .init(keysFree: false, voiceOn: true)), .pass, "typing ` in chat")
        XCTAssertEqual(r.keyDown(.overlay, modifiers: true, at: 0, context: free), .pass, "Cmd-` cycles the windows")
        XCTAssertEqual(r.keyDown(.overlay, isRepeat: true, at: 0, context: free), .pass, "a repeat we did not start")
        XCTAssertFalse(r.overlayHeld)
    }

    func testLosingTheKeysClosesAHeldOverlay() {
        var r = TableKeys()
        XCTAssertEqual(r.lostFocus(), .pass)
        _ = r.keyDown(.overlay, at: 0, context: free)
        XCTAssertEqual(r.lostFocus(), .hideVoiceOverlay, "a key held into another app never sends its key up here")
        XCTAssertEqual(r.keyUp(.overlay), .pass)
    }

    // MARK: - The bid panel

    func testADigitHighlightsThatBid() {
        var r = TableKeys()
        let panel = BidKeyEntry.Panel(maxBid: 7)
        let out = type([(.digit(4), 0)], panel: panel, router: &r)
        XCTAssertEqual(out.actions, [.selectBid("4")])
        XCTAssertEqual(type([(.digit(0), 5)], panel: panel, router: &r).actions, [.selectBid("0")])
        // more than my hand: nothing (but the key stays the panel's)
        XCTAssertEqual(type([(.digit(9), 10)], panel: panel, router: &r).actions, [.swallow])
    }

    func testTwoDigitsWithinTheWindowAreTenToThirteen() {
        let panel = BidKeyEntry.Panel(maxBid: 13)
        for (second, bid) in [(0, "10"), (1, "11"), (2, "12"), (3, "13")] {
            var r = TableKeys()
            let out = type([(.digit(1), 100), (.digit(second), 100.5)], panel: panel, router: &r)
            XCTAssertEqual(out.actions, [.selectBid("1"), .selectBid(bid)])
            XCTAssertEqual(out.selected, bid)
        }
        // at the window's edge still one bid; past it, a new one
        var r = TableKeys()
        XCTAssertEqual(type([(.digit(1), 0), (.digit(2), BidKeyEntry.window)], panel: panel, router: &r).selected, "12")
        r = TableKeys()
        XCTAssertEqual(type([(.digit(1), 0), (.digit(2), BidKeyEntry.window + 0.01)], panel: panel, router: &r).selected, "2")
        // a third digit starts over: 1, 2 -> 12, then 3 -> 3
        r = TableKeys()
        XCTAssertEqual(type([(.digit(1), 0), (.digit(2), 0.3), (.digit(3), 0.5)], panel: panel, router: &r).selected, "3")
        // 1 then 4 (14 is no bid): 4
        r = TableKeys()
        XCTAssertEqual(type([(.digit(1), 0), (.digit(4), 0.2)], panel: panel, router: &r).selected, "4")
        // 1, 1 -> 11, then 1 again at once -> 1 (and it may start another)
        r = TableKeys()
        XCTAssertEqual(type([(.digit(1), 0), (.digit(1), 0.2), (.digit(1), 0.4)], panel: panel, router: &r).selected, "1")
    }

    func testTwoDigitBidsOnlyWhereTheHandAllowsThem() {
        // a 10-card hand: 10 yes, 11 no (then the second digit alone)
        var r = TableKeys()
        let ten = BidKeyEntry.Panel(maxBid: 10)
        XCTAssertEqual(type([(.digit(1), 0), (.digit(0), 0.2)], panel: ten, router: &r).selected, "10")
        r = TableKeys()
        XCTAssertEqual(type([(.digit(1), 0), (.digit(1), 0.2)], panel: ten, router: &r).selected, "1")
        // a 9-card hand: a 1 never waits for a second digit
        r = TableKeys()
        let nine = BidKeyEntry.Panel(maxBid: 9)
        XCTAssertEqual(type([(.digit(1), 0), (.digit(0), 0.2)], panel: nine, router: &r).selected, "0")
    }

    func testTheForbiddenBidIsNeverHighlighted() {
        var r = TableKeys()
        let panel = BidKeyEntry.Panel(maxBid: 13, forbidden: 3)
        XCTAssertEqual(type([(.digit(3), 0)], panel: panel, router: &r).actions, [.swallow])
        r = TableKeys()
        let gyb = BidKeyEntry.Panel(maxBid: 13, forbidden: 12)
        XCTAssertEqual(type([(.digit(1), 0), (.digit(2), 0.2)], panel: gyb, router: &r).selected, "2", "12 is forbidden: the 2 alone")
    }

    func testBHighlightsTheBoreOnOffer() {
        var r = TableKeys()
        XCTAssertEqual(type([(.bore, 0)], panel: .init(maxBid: 6, bores: ["B"]), router: &r).selected, "B")
        XCTAssertEqual(type([(.bore, 0)], panel: .init(maxBid: 6, bores: ["2B"]), router: &r).selected, "2B")
        XCTAssertEqual(type([(.bore, 0)], panel: .init(maxBid: 6, bores: []), router: &r).actions, [.swallow], "no bore on offer (Get Your Bid)")
        // more than one on offer: B moves to the next
        XCTAssertEqual(type([(.bore, 0), (.bore, 0.1), (.bore, 0.2)], panel: .init(maxBid: 6, bores: ["B", "2B"]), router: &r).actions,
                       [.selectBid("B"), .selectBid("2B"), .selectBid("B")])
        // a digit after B: the digit
        XCTAssertEqual(type([(.bore, 0), (.digit(2), 0.1)], panel: .init(maxBid: 6, bores: ["B"]), router: &r).selected, "2")
        // B between two digits breaks the pair
        r = TableKeys()
        XCTAssertEqual(type([(.digit(1), 0), (.bore, 0.1), (.digit(2), 0.2)], panel: .init(maxBid: 13, bores: ["B"]), router: &r).selected, "2")
    }

    func testReturnSubmitsAndEscClearsTheHighlightedBid() {
        var r = TableKeys()
        let panel = BidKeyEntry.Panel(maxBid: 5)
        XCTAssertEqual(type([(.digit(3), 0), (.enter, 0.5)], panel: panel, router: &r).actions, [.selectBid("3"), .submitBid])
        XCTAssertEqual(type([(.digit(3), 0), (.escape, 0.5)], panel: panel, router: &r).actions, [.selectBid("3"), .clearBid])
        // nothing highlighted: Return and Esc are the hand's
        XCTAssertEqual(r.keyDown(.enter, at: 1, context: bidding(panel)), .pass)
        XCTAssertEqual(r.keyDown(.escape, at: 1, context: bidding(panel)), .pass)
        XCTAssertEqual(r.keyDown(.escape, at: 1, context: bidding(panel, hand: true)), .clearHandFocus)
    }

    func testASentBidTakesNoMoreChoices() {
        var r = TableKeys()
        let sent = BidKeyEntry.Panel(maxBid: 5, bores: ["B"], selected: "3", locked: true)
        XCTAssertEqual(r.keyDown(.digit(2), at: 0, context: bidding(sent)), .swallow)
        XCTAssertEqual(r.keyDown(.bore, at: 0, context: bidding(sent)), .swallow)
        XCTAssertEqual(r.keyDown(.enter, at: 0, context: bidding(sent)), .swallow, "no second submit")
    }

    func testTheBidKeysNeedThePanelAndTheKeysFree() {
        var r = TableKeys()
        // no panel (my play turn, a spectator's mirror): digits, B and Return pass
        for key in [TableKeys.Key.digit(3), .bore, .enter] {
            XCTAssertEqual(r.keyDown(key, at: 0, context: free), .pass, "\(key)")
        }
        // chat has the keys: the digits are typed there
        let panel = BidKeyEntry.Panel(maxBid: 5, selected: "2")
        for key in [TableKeys.Key.digit(3), .bore, .enter, .escape] {
            XCTAssertEqual(r.keyDown(key, at: 0, context: bidding(panel, free: false)), .pass, "\(key)")
        }
        // a modifier: the menus' (Cmd-1 ...)
        XCTAssertEqual(r.keyDown(.digit(3), modifiers: true, at: 0, context: bidding(panel)), .pass)
        XCTAssertEqual(r.keyDown(.other, at: 0, context: bidding(panel)), .pass)
    }

    func testEscClearsTheHandsFocusWithNoBidHighlighted() {
        var r = TableKeys()
        XCTAssertEqual(r.keyDown(.escape, at: 0, context: .init(keysFree: true, voiceOn: false, handFocused: true)), .clearHandFocus)
        XCTAssertEqual(r.keyDown(.escape, at: 0, context: .init(keysFree: true, voiceOn: false, handFocused: false)), .pass)
        XCTAssertEqual(r.keyDown(.escape, at: 0, context: .init(keysFree: false, voiceOn: false, handFocused: true)), .pass,
                       "a sheet's Esc is the sheet's")
    }

    /// A held key's auto-repeat (the first repeat comes 0.25 to 0.45 s in, inside the 0.8 s
    /// two-digit window) is not a second press: a held 1 stays 1, never 11.
    func testAHeldDigitIsOnePressNotTwo() {
        var r = TableKeys()
        var panel = BidKeyEntry.Panel(maxBid: 13)
        XCTAssertEqual(r.keyDown(.digit(1), at: 0, context: bidding(panel)), .selectBid("1"))
        panel.selected = "1"
        for t in [0.3, 0.35, 0.4, 0.45, 0.5] {
            XCTAssertEqual(r.keyDown(.digit(1), isRepeat: true, at: t, context: bidding(panel)), .swallow, "repeat at \(t)")
        }
        XCTAssertEqual(r.keyDown(.enter, at: 0.9, context: bidding(panel)), .submitBid, "Return sends the 1 held")
        // a fresh 1 after letting go still makes 11 inside the window
        r = TableKeys()
        let out = type([(.digit(1), 10), (.digit(1), 10.3)], panel: .init(maxBid: 13), router: &r)
        XCTAssertEqual(out.selected, "11")
    }

    func testAHeldBPicksOneBoreAndAHeldReturnSubmitsOnce() {
        var r = TableKeys()
        var panel = BidKeyEntry.Panel(maxBid: 6, bores: ["B", "2B", "3B", "4B"])
        XCTAssertEqual(r.keyDown(.bore, at: 0, context: bidding(panel)), .selectBid("B"))
        panel.selected = "B"
        for t in [0.3, 0.35, 0.4] {
            XCTAssertEqual(r.keyDown(.bore, isRepeat: true, at: t, context: bidding(panel)), .swallow, "repeat at \(t)")
        }
        XCTAssertEqual(r.keyDown(.enter, at: 1, context: bidding(panel)), .submitBid)
        XCTAssertEqual(r.keyDown(.enter, isRepeat: true, at: 1.3, context: bidding(panel)), .swallow, "no second submit")
        // nothing highlighted: a held Return is the hand's, as its first press
        XCTAssertEqual(r.keyDown(.enter, isRepeat: true, at: 2, context: bidding(.init(maxBid: 6))), .pass)
    }

    func testThePanelGoingAwayForgetsTheFirstDigit() {
        var r = TableKeys()
        let panel = BidKeyEntry.Panel(maxBid: 13)
        _ = type([(.digit(1), 0)], panel: panel, router: &r)
        XCTAssertNotNil(r.bids.pending)
        r.bidPanelGone()
        XCTAssertNil(r.bids.pending)
        XCTAssertEqual(type([(.digit(2), 0.1)], panel: panel, router: &r).selected, "2")
    }
}
