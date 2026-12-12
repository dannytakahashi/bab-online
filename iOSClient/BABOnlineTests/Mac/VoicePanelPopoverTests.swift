#if os(macOS)
import XCTest
import AppKit
import SwiftUI
import SpriteKit
@testable import BAB_Online

/// The Mac's voice panel as a popover from my mic (Mac native design audit 2026-12-04, item 3;
/// Views/Game/VoicePanelPopover+macOS.swift): where it opens (the toolbar's mic, a mic in the
/// content, the screen's corner when the mic is folded away or not up), the presenter's state
/// (opened, closed by the host, closed by the system, never on screen), the table's keys while
/// it is up (Esc closes it first, the digits stay the bid panel's, `MacKeyFocus.tableKeysFree`),
/// the compact content, and the real popover presented from an off-screen window.
@MainActor
final class VoicePanelPopoverTests: XCTestCase {
    private func spin(_ seconds: TimeInterval) {
        RunLoop.main.run(until: Date().addingTimeInterval(seconds))
    }

    private func id(_ n: Int) -> UUID { UUID(uuidString: String(format: "00000000-0000-0000-0000-%012d", n))! }

    // MARK: - Where it opens

    func testTheToolbarsMicThenAContentMicThenTheCorner() {
        typealias P = VoicePanelPlacement
        let host = id(99)
        let toolbar = P.Anchor(id: id(5), kind: .toolbar, showing: true)
        let felt = P.Anchor(id: id(1), kind: .content, showing: true)
        XCTAssertEqual(P.place(anchors: [felt, toolbar], host: host, cornerReady: true), .anchor(id(5)), "the toolbar's mic first")
        XCTAssertEqual(P.place(anchors: [felt], host: host, cornerReady: true), .anchor(id(1)), "the felt's mic")
        let folded = P.Anchor(id: id(5), kind: .toolbar, showing: false)
        XCTAssertEqual(P.place(anchors: [folded], host: host, cornerReady: true), .corner(host),
                       "the mic folded into the toolbar's overflow: the screen's corner under the toolbar")
        XCTAssertEqual(P.place(anchors: [], host: host, cornerReady: true), .corner(host), "no mic (a fixture's panel)")
        XCTAssertNil(P.place(anchors: [folded], host: host, cornerReady: false), "nothing on screen yet: wait")
        // two content mics: the same one every time (id order), never a dictionary's order
        let other = P.Anchor(id: id(2), kind: .content, showing: true)
        XCTAssertEqual(P.place(anchors: [other, felt], host: host, cornerReady: false), .anchor(id(1)))
        XCTAssertEqual(P.place(anchors: [felt, other], host: host, cornerReady: false), .anchor(id(1)))
    }

    func testABareEscInThePopoverOrTheWindowBelowClosesIt() {
        typealias P = VoicePanelPlacement
        XCTAssertTrue(P.escCloses(inPopover: true, inWindowBelow: false, modifiers: false, textHasKeys: false, sheetUp: false))
        XCTAssertTrue(P.escCloses(inPopover: false, inWindowBelow: true, modifiers: false, textHasKeys: false, sheetUp: false),
                      "the popover was not made key: Esc in the lobby or table window")
        XCTAssertFalse(P.escCloses(inPopover: false, inWindowBelow: false, modifiers: false, textHasKeys: false, sheetUp: false),
                       "another window (Settings, Stats)")
        XCTAssertFalse(P.escCloses(inPopover: false, inWindowBelow: true, modifiers: false, textHasKeys: true, sheetUp: false),
                       "typing in the chat")
        XCTAssertFalse(P.escCloses(inPopover: false, inWindowBelow: true, modifiers: false, textHasKeys: false, sheetUp: true),
                       "an alert's or sheet's Esc")
        XCTAssertFalse(P.escCloses(inPopover: true, inWindowBelow: false, modifiers: true, textHasKeys: false, sheetUp: false))
    }

    func testAViewIsShowingOnlyInAVisibleWindowUnhiddenAndInView() {
        typealias P = VoicePanelPlacement
        XCTAssertTrue(P.isShowing(inWindow: true, windowVisible: true, hidden: false, visibleArea: 400))
        XCTAssertFalse(P.isShowing(inWindow: false, windowVisible: false, hidden: false, visibleArea: 400), "folded away: no window")
        XCTAssertFalse(P.isShowing(inWindow: true, windowVisible: false, hidden: false, visibleArea: 400), "the window is hidden")
        XCTAssertFalse(P.isShowing(inWindow: true, windowVisible: true, hidden: true, visibleArea: 400))
        XCTAssertFalse(P.isShowing(inWindow: true, windowVisible: true, hidden: false, visibleArea: 0), "clipped out of view")
    }

    // MARK: - The presenter

    func testThePresenterOpensFromTheMicAndClosesBothWays() {
        let p = VoicePanelPresenter()
        p.installsKeyMonitor = false
        let host = UUID(), mic = UUID()
        var closes = 0
        p.registerAnchor(mic, kind: .toolbar) { true }
        p.registerCorner(host) { true }
        p.show(host: host, watching: ["lou"], forceListenOnly: true) { closes += 1 }
        XCTAssertEqual(p.place, .anchor(mic))
        XCTAssertTrue(p.isOpen)
        XCTAssertEqual(p.watching, ["lou"])
        XCTAssertTrue(p.forceListenOnly)
        XCTAssertTrue(p.binding(for: .anchor(mic)).wrappedValue)
        XCTAssertFalse(p.binding(for: .corner(host)).wrappedValue)
        // the host's own state turned false (the ` key's release): closed, the host not told again
        p.hide(host: host)
        XCTAssertNil(p.place)
        XCTAssertFalse(p.isOpen)
        XCTAssertEqual(closes, 0)
        // the system closed it (Esc, a click outside): the host's state follows
        p.show(host: host, watching: [], forceListenOnly: false) { closes += 1 }
        p.binding(for: .anchor(mic)).wrappedValue = false
        XCTAssertNil(p.place)
        XCTAssertEqual(closes, 1)
        // a stale binding's close (another place) changes nothing
        p.show(host: host, watching: [], forceListenOnly: false) { closes += 1 }
        p.binding(for: .corner(host)).wrappedValue = false
        XCTAssertEqual(p.place, .anchor(mic))
        XCTAssertEqual(closes, 1)
        // another host's hide leaves it open
        p.hide(host: UUID())
        XCTAssertTrue(p.isOpen)
    }

    func testTheMicFoldedAwayOpensItFromTheCorner() {
        let p = VoicePanelPresenter()
        p.installsKeyMonitor = false
        let host = UUID(), mic = UUID()
        p.registerAnchor(mic, kind: .toolbar) { false }
        p.registerCorner(host) { true }
        p.show(host: host, watching: [], forceListenOnly: false) {}
        XCTAssertEqual(p.place, .corner(host))
        p.hide(host: host)
        p.unregisterAnchor(mic)
        p.show(host: host, watching: [], forceListenOnly: false) {}
        XCTAssertEqual(p.place, .corner(host))
    }

    /// Review 2026-12-04: a mic or corner stays registered for its probe view's whole life, and a
    /// dismantled probe never removes the registration of the probe that replaced it.
    func testARegistrationBelongsToItsProbe() {
        let p = VoicePanelPresenter()
        p.installsKeyMonitor = false
        let host = UUID(), mic = UUID()
        let old = NSView(), new = NSView()
        p.registerAnchor(mic, kind: .toolbar, owner: old) { true }
        p.registerCorner(host, owner: old) { true }
        p.registerAnchor(mic, kind: .toolbar, owner: new) { true }
        p.registerCorner(host, owner: new) { true }
        p.unregisterAnchor(mic, owner: old)
        p.unregisterCorner(host, owner: old)
        XCTAssertTrue(p.hasAnchor(mic), "the old probe's end leaves the new probe's mic")
        XCTAssertTrue(p.hasCorner(host))
        p.show(host: host, watching: [], forceListenOnly: false) {}
        XCTAssertEqual(p.place, .anchor(mic))
        p.hide(host: host)
        p.unregisterAnchor(mic, owner: new)
        p.unregisterCorner(host, owner: new)
        XCTAssertFalse(p.hasAnchor(mic))
        XCTAssertFalse(p.hasCorner(host))
    }

    /// The probe hands itself over when SwiftUI makes it and again when SwiftUI dismantles it
    /// (the registrations' ends), not on an onDisappear that can come with the view kept.
    func testTheProbeReportsItsMakeAndItsDismantle() {
        let model = PresentModel()
        var made: [ObjectIdentifier] = [], gone: [ObjectIdentifier] = []
        let w = TestWindow(size: CGSize(width: 200, height: 200))
        w.host(ProbeHarness(model: model, made: { made.append(ObjectIdentifier($0)) },
                            gone: { gone.append(ObjectIdentifier($0)) }))
        w.show()
        defer { w.hide() }
        spin(0.2)
        XCTAssertTrue(made.isEmpty)
        model.open = true
        spin(0.3)
        XCTAssertEqual(made.count, 1, "made once")
        XCTAssertTrue(gone.isEmpty)
        model.open = false
        spin(0.3)
        XCTAssertEqual(gone, made, "the same probe, dismantled")
        model.open = true
        spin(0.3)
        XCTAssertEqual(made.count, 2, "a new probe registers again")
    }

    func testItWaitsForAWindowThenGivesUp() {
        let p = VoicePanelPresenter()
        p.installsKeyMonitor = false
        var pending: [@MainActor () -> Void] = []
        p.retry = { _, work in pending.append(work) }
        let host = UUID()
        var ready = false, closes = 0
        p.registerCorner(host) { ready }
        p.show(host: host, watching: [], forceListenOnly: false) { closes += 1 }
        XCTAssertNil(p.place, "no window yet")
        XCTAssertTrue(p.isOpen, "still on its way")
        ready = true
        pending.removeFirst()()
        XCTAssertEqual(p.place, .corner(host), "placed once the screen is in a window")
        p.hide(host: host)

        // never on screen: closed after the limit, and the host's state follows
        ready = false
        pending = []
        p.show(host: host, watching: [], forceListenOnly: false) { closes += 1 }
        var runs = 0
        while !pending.isEmpty && runs < 100 { pending.removeFirst()(); runs += 1 }
        XCTAssertEqual(runs, VoicePanelPresenter.retryLimit)
        XCTAssertFalse(p.isOpen)
        XCTAssertEqual(closes, 1)
        // a retry for an earlier ask does nothing to a later one
        p.show(host: host, watching: [], forceListenOnly: false) {}
        let stale = pending.removeFirst()
        p.hide(host: host)
        ready = true
        p.show(host: host, watching: [], forceListenOnly: false) {}
        let placed = p.place
        stale()
        XCTAssertEqual(p.place, placed)
    }

    // MARK: - The table's keys while it is up

    func testEscClosesThePanelFirstAndTheBidStays() {
        var keys = TableKeys()
        let panel = BidKeyEntry.Panel(maxBid: 13, selected: "3")
        let open = TableKeys.Context(keysFree: true, voiceOn: true, bidPanel: panel, handFocused: true, voicePanelOpen: true)
        XCTAssertEqual(keys.keyDown(.escape, at: 0, context: open), .hideVoiceOverlay, "the panel first")
        let closed = TableKeys.Context(keysFree: true, voiceOn: true, bidPanel: panel, handFocused: true)
        XCTAssertEqual(keys.keyDown(.escape, at: 1, context: closed), .clearBid, "then the bid, as before")
        XCTAssertEqual(keys.keyDown(.escape, at: 2, context: .init(keysFree: true, voiceOn: false, handFocused: true)),
                       .clearHandFocus, "then the hand, as before")
        // a digit with the panel up is still the bid panel's
        let digits = TableKeys.Context(keysFree: true, voiceOn: true, bidPanel: .init(maxBid: 13), voicePanelOpen: true)
        XCTAssertEqual(keys.keyDown(.digit(4), at: 3, context: digits), .selectBid("4"))
        XCTAssertEqual(keys.keyDown(.mute, at: 4, context: digits), .toggleMute)
        // Esc typed into chat with the panel up: not ours
        XCTAssertEqual(keys.keyDown(.escape, at: 5, context: .init(keysFree: false, voiceOn: true, voicePanelOpen: true)), .pass)
    }

    func testHoldingTheGraveKeyShowsThePanelAndEscEndsTheHold() {
        var keys = TableKeys()
        let free = TableKeys.Context(keysFree: true, voiceOn: true)
        XCTAssertEqual(keys.keyDown(.overlay, at: 0, context: free), .showVoiceOverlay)
        XCTAssertEqual(keys.keyDown(.escape, at: 0.1, context: .init(keysFree: true, voiceOn: true, voicePanelOpen: true)),
                       .hideVoiceOverlay)
        XCTAssertFalse(keys.overlayHeld)
        XCTAssertEqual(keys.keyUp(.overlay), .pass, "the release after Esc closes nothing again")
    }

    func testTheVoicePanelNeverFreezesTheTablesKeys() {
        typealias S = MacKeyFocus.TableKeysState
        let table = S(eventInPanel: false, tableIsKey: true, panelIsKey: false, tableHasSheet: false,
                      otherChildWindowUp: false, textHasKeys: false)
        XCTAssertTrue(table.free, "the table's window has the keys, the panel up beside it")
        var panel = table
        panel.eventInPanel = true
        panel.tableIsKey = false
        panel.panelIsKey = true
        XCTAssertTrue(panel.free, "the popover has the keys: still the table's")
        var s = panel
        s.textHasKeys = true
        XCTAssertFalse(s.free, "a text field has them")
        s = panel
        s.otherChildWindowUp = true
        XCTAssertFalse(s.free, "another popover (a profile) still blocks, as before")
        s = panel
        s.tableHasSheet = true
        XCTAssertFalse(s.free, "a sheet still blocks")
        s = table
        s.tableIsKey = false
        XCTAssertFalse(s.free, "another window has the keys")
        s = panel
        s.panelIsKey = false
        XCTAssertFalse(s.free)
        // windows: an event from no window, or from a window that is neither, is never the table's
        let w = NSWindow(contentRect: .init(x: 0, y: 0, width: 10, height: 10), styleMask: [.borderless], backing: .buffered, defer: true)
        w.isReleasedWhenClosed = false
        XCTAssertFalse(MacKeyFocus.tableKeysFree(table: w, eventWindow: nil, voicePanel: nil))
        XCTAssertFalse(MacKeyFocus.tableKeysFree(table: nil, eventWindow: w, voicePanel: nil))
        let elsewhere = NSWindow(contentRect: .init(x: 0, y: 0, width: 10, height: 10), styleMask: [.borderless], backing: .buffered, defer: true)
        elsewhere.isReleasedWhenClosed = false
        XCTAssertFalse(MacKeyFocus.tableKeysFree(table: w, eventWindow: elsewhere, voicePanel: nil))
    }

    func testThePanelsControlsKeepTheHandsKeys() {
        let panel = NSWindow(contentRect: .init(x: 0, y: 0, width: 10, height: 10), styleMask: [.borderless], backing: .buffered, defer: true)
        panel.isReleasedWhenClosed = false
        let handKeys: [HandKeyboard.Key] = [.left, .right, .up, .down, .home, .end, .enter, .space]
        for key in handKeys {
            XCTAssertTrue(TableKeyboard.voicePanelLeavesKeys(nil, panel: panel, key: key), "\(key)")
            XCTAssertTrue(TableKeyboard.voicePanelLeavesKeys(panel, panel: panel, key: key), "\(key)")
            XCTAssertTrue(TableKeyboard.voicePanelLeavesKeys(NSView(), panel: panel, key: key), "its hosting view: \(key)")
            XCTAssertFalse(TableKeyboard.voicePanelLeavesKeys(NSSlider(), panel: panel, key: key), "a focused slider keeps \(key)")
            XCTAssertFalse(TableKeyboard.voicePanelLeavesKeys(NSTextView(), panel: panel, key: key), "\(key)")
            XCTAssertFalse(TableKeyboard.voicePanelLeavesKeys(NSPopUpButton(), panel: panel, key: key), "a pop-up keeps \(key)")
        }
        // a focused button (my row's mic, focused by AppKit as the popover opens under Full
        // Keyboard Access) has no use for the arrows, Home and End; Space and Return stay its own
        let mic = NSButton(title: "", target: nil, action: nil)
        for key in [HandKeyboard.Key.left, .right, .up, .down, .home, .end] {
            XCTAssertTrue(TableKeyboard.voicePanelLeavesKeys(mic, panel: panel, key: key), "a button leaves \(key)")
        }
        for key in [HandKeyboard.Key.enter, .space, .tab, .other] {
            XCTAssertFalse(TableKeyboard.voicePanelLeavesKeys(mic, panel: panel, key: key), "a button keeps \(key)")
        }
    }

    /// Whether the popover has a key event's keys: its own event, or the table window's while
    /// that window's first responder is a view of the popover (VM 2026-12-04: Full Keyboard
    /// Access made the popover's mic the table window's first responder).
    func testThePopoverHoldsTheKeysFromEitherWindow() {
        func window() -> NSWindow {
            let w = NSWindow(contentRect: .init(x: 0, y: 0, width: 40, height: 40), styleMask: [.borderless], backing: .buffered, defer: true)
            w.isReleasedWhenClosed = false
            return w
        }
        let table = window(), panel = window()
        XCTAssertTrue(TableKeyboard.panelHeldResponder(eventWindow: panel, table: table, panel: panel) === panel, "nothing focused there")
        XCTAssertNil(TableKeyboard.panelHeldResponder(eventWindow: table, table: table, panel: panel), "the table's own keys")
        let mic = NSButton(frame: .init(x: 0, y: 0, width: 20, height: 20))
        panel.contentView?.addSubview(mic)
        let bid = NSButton(frame: .init(x: 0, y: 0, width: 20, height: 20))
        table.contentView?.addSubview(bid)
        XCTAssertNil(TableKeyboard.panelHeldResponder(eventWindow: nil, table: table, panel: panel))
        let other = window()
        XCTAssertNil(TableKeyboard.panelHeldResponder(eventWindow: other, table: table, panel: panel))
        // the table window's first responder decides; a stand-in table window reports it
        final class Table: NSWindow { var held: NSResponder?; override var firstResponder: NSResponder? { held } }
        let t = Table(contentRect: .init(x: 0, y: 0, width: 40, height: 40), styleMask: [.borderless], backing: .buffered, defer: true)
        t.isReleasedWhenClosed = false
        t.held = mic
        XCTAssertTrue(TableKeyboard.panelHeldResponder(eventWindow: t, table: t, panel: panel) === mic, "the popover's mic")
        t.contentView?.addSubview(bid)
        t.held = bid
        XCTAssertNil(TableKeyboard.panelHeldResponder(eventWindow: t, table: t, panel: panel), "a button of the table's own")
    }

    /// The popover going gives a window whose first responder is a view of it, or a view out of
    /// every window (a click outside already took the popover down), its keys back; a window's
    /// own first responder stays.
    func testClosingThePopoverGivesTheKeysBack() {
        final class Table: NSWindow {
            var held: NSResponder?
            var made: [NSResponder?] = []
            override var firstResponder: NSResponder? { held }
            override func makeFirstResponder(_ responder: NSResponder?) -> Bool {
                made.append(responder)
                held = responder ?? self
                return true
            }
        }
        func table() -> Table {
            let t = Table(contentRect: .init(x: 0, y: 0, width: 40, height: 40), styleMask: [.borderless], backing: .buffered, defer: true)
            t.isReleasedWhenClosed = false
            return t
        }
        let panel = NSWindow(contentRect: .init(x: 0, y: 0, width: 40, height: 40), styleMask: [.borderless], backing: .buffered, defer: true)
        panel.isReleasedWhenClosed = false
        let presenter = VoicePanelPresenter.shared
        presenter.popoverAppeared(in: panel)
        defer { presenter.popoverAppeared(in: nil) }
        let mic = NSButton(frame: .init(x: 0, y: 0, width: 20, height: 20))
        panel.contentView?.addSubview(mic)
        let heldByPanel = table(), heldByNothing = table(), ownKeys = table(), nobody = table()
        heldByPanel.held = mic
        heldByNothing.held = NSButton()
        let own = NSButton()
        ownKeys.contentView?.addSubview(own)
        ownKeys.held = own
        nobody.held = nobody
        presenter.releaseKeys(in: [heldByPanel, heldByNothing, ownKeys, nobody, panel])
        XCTAssertEqual(heldByPanel.made.count, 1, "the popover's mic gives the table window its keys back")
        XCTAssertTrue(heldByPanel.made.first! == nil)
        XCTAssertTrue(heldByPanel.firstResponder === heldByPanel)
        XCTAssertEqual(heldByNothing.made.count, 1, "a view out of every window too")
        XCTAssertTrue(ownKeys.made.isEmpty, "a window's own button keeps its keys")
        XCTAssertTrue(nobody.made.isEmpty)
    }

    func testTheTableKeyboardClosesThePanelOnEscAndKeepsTheBidKeys() throws {
        let scene = GameSKScene(size: CGSize(width: 400, height: 600))
        let keys = TableKeyboard.shared
        var overlay: [Bool] = []
        var selected: String?
        var open = true
        keys.attach(scene: scene, voiceOn: true) { overlay.append($0) }
        keys.keysFreeOverride = { _ in true }
        keys.voicePanelOpen = { open }
        defer {
            keys.detach(scene: scene)
            keys.keysFreeOverride = nil
            keys.voicePanelOpen = { VoicePanelPresenter.shared.isOpen }
        }
        keys.setBidPanel(BidPanelKeyHandle(panel: .init(maxBid: 13), selection: Binding(get: { selected }, set: { selected = $0 }),
                                           submit: {}), id: UUID())
        func event(_ chars: String, _ code: UInt16) throws -> NSEvent {
            try XCTUnwrap(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [], timestamp: 1, windowNumber: 0,
                                           context: nil, characters: chars, charactersIgnoringModifiers: chars,
                                           isARepeat: false, keyCode: code))
        }
        XCTAssertNil(keys.handle(try event("4", 21)), "the bid panel took the 4 with the voice panel up")
        XCTAssertEqual(selected, "4")
        XCTAssertNil(keys.handle(try event("\u{1b}", 53)), "Esc closes the voice panel")
        XCTAssertEqual(overlay, [false])
        XCTAssertEqual(selected, "4", "the bid stays highlighted")
        open = false
        XCTAssertNil(keys.handle(try event("\u{1b}", 53)))
        XCTAssertNil(selected, "the next Esc clears the bid, as before")
    }

    // MARK: - The content

    /// One name on the Mac for opening the panel (review 2026-12-04): the mic's pull-down item and
    /// the Voice menu say "Voice Panel…", the mic's VoiceOver action "Voice Panel".
    func testTheMicsActionHasTheMenusName() {
        XCTAssertEqual(VoiceBarButton.panelItem, "Voice Panel\u{2026}")
        XCTAssertEqual(VoiceBarButton.panelAction, "Voice Panel")
        XCTAssertEqual(VoiceBarButton.panelItem, VoiceBarButton.panelAction + "\u{2026}")
    }

    func testTheContentIsCompact() {
        let manager = VoiceChatManager.shared
        let saved = manager.peerInfos
        defer { manager.peerInfos = saved }
        manager.peerInfos = [
            "sid-kim": VoiceChatManager.PeerInfo(username: "kim"),
            "sid-hal": VoiceChatManager.PeerInfo(username: "hal", isMuted: true, volume: 1.5),
            "sid-lou": VoiceChatManager.PeerInfo(username: "lou"),
        ]
        let view = NSHostingView(rootView: VoicePanelPopoverContent(watching: ["lou"], forceListenOnly: true))
        view.layoutSubtreeIfNeeded()
        let size = view.fittingSize
        XCTAssertEqual(size.width, VoicePanelPopoverContent.width, accuracy: 0.5, "Control Center's module width")
        // the heading, my row, the refused-mic note (3 lines at most), two players, "Watching" and a
        // watcher: a sheet's grouped List with its title bar and Done took about 470 x 400
        XCTAssertLessThan(size.height, 340, "compact rows: \(size)")
        XCTAssertGreaterThan(size.height, 120, "every row is there: \(size)")
    }

    /// Same room's house, "Same room" caption and old-app line keep the popover at Control
    /// Center's width (MacVoicePopoverUITests: at most 360, every row hittable), names of the
    /// username limit included.
    func testSameRoomKeepsTheContentCompact() {
        let manager = VoiceChatManager.shared
        let saved = manager.peerInfos
        defer { manager.peerInfos = saved }
        let long = String(repeating: "w", count: 20)
        manager.peerInfos = [
            "sid-kim": VoiceChatManager.PeerInfo(username: "kim"),
            "sid-hal": VoiceChatManager.PeerInfo(username: "hal", isMuted: true, volume: 1.5),
            "sid-long": VoiceChatManager.PeerInfo(username: long),
        ]
        let sync = SameRoomSync(hooks: .init(ask: {}, set: { _ in }, canAsk: { false }, socketId: { nil }, play: { _ in },
                                             voiceRunning: { false }, info: { _ in }, warning: { _ in }),
                                notices: SameRoomNotices())
        sync.seedFixture(group: ["kim", long], capable: ["kim": true, "hal": true, long: false])
        let view = NSHostingView(rootView: VoicePanelPopoverContent(sameRoom: sync, forceListenOnly: true))
        view.layoutSubtreeIfNeeded()
        let size = view.fittingSize
        XCTAssertEqual(size.width, VoicePanelPopoverContent.width, accuracy: 0.5, "Control Center's module width")
        XCTAssertLessThan(size.height, 420, "compact rows with the old-app line: \(size)")
    }

    func testManyRowsScrollInsideAFixedHeight() {
        let manager = VoiceChatManager.shared
        let saved = manager.peerInfos
        defer { manager.peerInfos = saved }
        var many: [String: VoiceChatManager.PeerInfo] = [:]
        for i in 0..<20 { many["sid-\(i)"] = VoiceChatManager.PeerInfo(username: "player\(i)") }
        manager.peerInfos = many
        let view = NSHostingView(rootView: VoicePanelPopoverContent(forceListenOnly: true))
        view.layoutSubtreeIfNeeded()
        XCTAssertLessThan(view.fittingSize.height, VoicePanelPopoverContent.scrollHeight + 200, "\(view.fittingSize)")
    }

    // MARK: - The real popover

    /// A screen with the host and a mic that carries the panel, in an off-screen window: the panel
    /// opens as a popover window (never a sheet) from the mic, the presenter knows that window,
    /// Esc in it closes it and the host's state follows (a transient popover), and opening it
    /// again then turning the host's state off closes it too. AppKit keeps a popover on a screen
    /// even beside an off-screen window, so each is made transparent and click-through the moment
    /// it appears (as MacProfilePopoverTests) and closed after.
    func testItOpensAsAPopoverAtTheMicAndEscClosesIt() throws {
        let model = PresentModel()
        let w = TestWindow(size: CGSize(width: 900, height: 600))
        w.host(PopoverHarness(model: model, withMic: true))
        w.show()
        defer { closeLeftovers(w) }
        spin(0.3)
        model.open = true
        let popover = try XCTUnwrap(waitForPopover(), "a popover window")
        spin(0.4)
        XCTAssertNil(w.window.attachedSheet, "never a sheet")
        guard case .anchor = VoicePanelPresenter.shared.place else {
            return XCTFail("from the mic: \(String(describing: VoicePanelPresenter.shared.place))")
        }
        XCTAssertTrue(VoicePanelPresenter.shared.popoverWindow === popover, "the presenter knows its window")
        XCTAssertTrue(VoicePanelPresenter.shared.openPopoverWindow === popover, "while it is up")

        // Esc in the popover: closed by the system, the host's state follows
        let esc = try XCTUnwrap(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0,
                                                 windowNumber: popover.windowNumber, context: nil, characters: "\u{1b}",
                                                 charactersIgnoringModifiers: "\u{1b}", isARepeat: false, keyCode: 53))
        XCTAssertNil(VoicePanelPresenter.shared.handleKey(esc), "the presenter's key monitor takes the Esc")
        let deadline = Date().addingTimeInterval(3)
        while model.open && Date() < deadline { spin(0.05) }
        XCTAssertFalse(model.open, "Esc closed it and the host's state followed")
        XCTAssertFalse(VoicePanelPresenter.shared.isOpen)

        let gone = Date().addingTimeInterval(3)
        while !popoverWindows().isEmpty && Date() < gone { spin(0.05) }
        XCTAssertTrue(popoverWindows().isEmpty, "the popover went")

        // again, then the host's state turned off (the held ` key let go)
        model.open = true
        _ = try XCTUnwrap(waitForPopover(), "opens again")
        XCTAssertTrue(VoicePanelPresenter.shared.isOpen, "open again")
        model.open = false
        spin(0.6)
        XCTAssertFalse(VoicePanelPresenter.shared.isOpen)
        XCTAssertTrue(popoverWindows().isEmpty, "closed with the host's state")
    }

    /// No mic on screen (a fixture's `-uiVoicePanel`, or the toolbar's mic folded away): the panel
    /// opens from the screen's top trailing corner.
    func testWithoutAMicItOpensFromTheCorner() throws {
        let model = PresentModel()
        let w = TestWindow(size: CGSize(width: 900, height: 600))
        w.host(PopoverHarness(model: model, withMic: false))
        w.show()
        defer { closeLeftovers(w) }
        spin(0.3)
        model.open = true
        _ = try XCTUnwrap(waitForPopover(), "a popover window")
        guard case .corner = VoicePanelPresenter.shared.place else {
            return XCTFail("from the corner: \(String(describing: VoicePanelPresenter.shared.place))")
        }
        model.open = false
        spin(0.6)
        XCTAssertFalse(VoicePanelPresenter.shared.isOpen)
    }

    /// The visible popover windows, made transparent and click-through.
    private func popoverWindows() -> [NSWindow] {
        let found = NSApp.windows.filter { $0.isVisible && String(describing: type(of: $0)).contains("Popover") }
        for p in found {
            p.alphaValue = 0
            p.ignoresMouseEvents = true
        }
        return found
    }

    private func waitForPopover(_ timeout: TimeInterval = 5) -> NSWindow? {
        let deadline = Date().addingTimeInterval(timeout)
        while Date() < deadline {
            if let p = popoverWindows().first { return p }
            RunLoop.main.run(until: Date().addingTimeInterval(0.02))
        }
        return nil
    }

    private func closeLeftovers(_ w: TestWindow) {
        w.hide()
        for p in NSApp.windows where String(describing: type(of: p)).contains("Popover") { p.orderOut(nil) }
    }
}

@MainActor
private final class PresentModel: ObservableObject {
    @Published var open = false
}

private struct ProbeHarness: View {
    @ObservedObject var model: PresentModel
    let made: (NSView) -> Void
    let gone: (NSView) -> Void

    var body: some View {
        ZStack {
            Color.clear
            if model.open {
                ViewWindowProbe(made: made, gone: gone).frame(width: 10, height: 10)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

private struct PopoverHarness: View {
    @ObservedObject var model: PresentModel
    let withMic: Bool

    var body: some View {
        ZStack(alignment: .topLeading) {
            Color.clear
            if withMic {
                Color.gray
                    .frame(width: 40, height: 40)
                    .voicePanelAnchor(.content)
                    .padding(.leading, 400)
                    .padding(.top, 20)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .voicePanelPopoverHost(isPresented: $model.open)
    }
}
#endif
