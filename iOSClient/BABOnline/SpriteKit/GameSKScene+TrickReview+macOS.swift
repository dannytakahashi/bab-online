#if os(macOS)
import AppKit
import SpriteKit
import SwiftUI

/// The Mac's trick review (owner 2026-12-05, playtesting the native app against the web's
/// TrickManager hover fan): hovering a won-trick icon the viewer may look at (TrickReview's rule:
/// a seat's own team's pile, a Get Your Bid seat's own pile, every pile for a pure spectator, the
/// watched seat's team's for a watcher over the shoulder) shows that trick's cards in an AppKit
/// popover anchored on the icon, its arrow on it: the system's popover material and arrow, as
/// Xcode's and Calendar's hover popovers, never a web-style fan drawn on the felt.
///
/// - Hover: the scene's tracking area sends the pointer (`hoverTrickReview`); the first open waits
///   a moment (`hoverDelay`, as the system's hover popovers: the pointer crossing the icons on its
///   way to my hand opens nothing); moving along a row then moves the one popover to the next icon
///   at once (the row has no gaps: TrickHistoryNode.icon(at:)), so it never closes and reopens
///   between neighbours; moving off the icons closes it. Opponents' icons stay as they are for a
///   seat.
/// - Keys: Game > Review Won Tricks (Cmd-T) and VoiceOver's action on an icon's element open it on
///   a trick (the latest by default); then Left / Right step through the reviewable tricks and
///   Escape (or Cmd-T again) closes it (`TableKeyboard` hands it those keys first); a click
///   anywhere in the app closes it too (`clicked`), as a native popover closes on a click
///   outside, and the click still does its job.
/// - It closes whenever what it shows may have changed (TrickReview.Signature: a new trick won,
///   a new deal, the game or the table gone, the viewer moved), and when the scene goes; a name
///   changing while it shows (a seat changing hands) updates it in place.
/// - It never takes the keys or a click: the popover's window is never key (the table's window
///   keeps its key status, so the hover keeps arriving) and lets every click through; it opens
///   on the side of the icon where it covers neither my hand nor the cards in play
///   (`TrickReviewPlacement`).
@MainActor
final class TrickReviewPresenter {
    enum Source: Equatable { case hover, keys }

    struct Open: Equatable {
        var key: TrickReview.Key
        var source: Source
        var signature: TrickReview.Signature
    }

    private(set) var open: Open?
    /// The edge of the icon the popover hangs from (NSRectEdge: maxY above, minY below).
    private(set) var edge: NSRectEdge = .maxY
    /// The smaller cards (TrickReviewCard.compact): only where the regular size fits no side.
    private(set) var compact = false
    /// Tests: the screen's visible frame in the view's coordinates (nil: the window's screen).
    var screenOverride: CGRect?
    /// The popover's frame in the SKView's coordinates as placed (probes, tests).
    private(set) var predictedFrame: CGRect = .zero
    private(set) var popover: NSPopover?
    /// How many NSPopovers it has opened (probes: moving along a row opens none).
    private(set) var popoversMade = 0
    private var hosting: NSHostingController<TrickReviewCard>?
    weak var scene: GameSKScene?

    /// Tests without a window on screen: decide and keep the model, never show an NSPopover.
    var showsPopover = true
    /// The model on screen (tests, probes).
    private(set) var model: TrickReviewModel?
    /// The content's size as shown (the placement checks after a relayout).
    private var shownContent: CGSize = .zero

    /// How long the pointer rests on an icon before the first popover opens (tests: 0).
    var hoverDelay: TimeInterval = 0.3
    /// The icon the pointer rests on while that wait runs.
    private(set) var pendingKey: TrickReview.Key?
    private var pendingWork: DispatchWorkItem?
    /// Clicks while a review opened by the keys shows (it closes on one).
    private var clickMonitor: Any?

    var isOpen: Bool { open != nil }

    // MARK: - Hover

    /// The pointer rests on an icon the viewer may look at: at once when a review already shows
    /// (moving along a row), else after `hoverDelay`.
    func hover(_ key: TrickReview.Key) {
        if open != nil || hoverDelay <= 0 {
            cancelPending()
            show(key, source: .hover)
            return
        }
        pendingKey = key
        guard pendingWork == nil else { return }
        let work = DispatchWorkItem { [weak self] in
            MainActor.assumeIsolated {
                guard let self, let key = self.pendingKey else { return }
                self.pendingWork = nil
                self.pendingKey = nil
                self.show(key, source: .hover)
            }
        }
        pendingWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + hoverDelay, execute: work)
    }

    private func cancelPending() {
        pendingWork?.cancel()
        pendingWork = nil
        pendingKey = nil
    }

    // MARK: - Showing

    /// Shows the trick under `key` (nothing when the viewer may not look at it).
    @discardableResult
    func show(_ key: TrickReview.Key, source: Source) -> Bool {
        guard let scene, scene.isSetUp, let state = scene.gameState?.state,
              let item = TrickReview.item(state, key) else {
            if source == .keys || open?.source == .hover { close() }
            return false
        }
        let model = TrickReviewModel(item, state)
        // a hover over the icon already open in the keys' mode keeps it open by the keys
        let src: Source = open?.key == key && open?.source == .keys && source == .hover ? .keys : source
        let next = Open(key: key, source: src, signature: TrickReview.Signature(state))
        if next == open, model == self.model { return true }
        open = next
        self.model = model
        present(model)
        watchClicks()
        return true
    }

    /// The pointer left the icons (or the scene): a hovered review closes, a keyed one stays.
    func pointerLeft() {
        cancelPending()
        if open?.source == .hover { close() }
    }

    /// A click anywhere in the app while a review opened by the keys shows: it closes, as a
    /// native popover does on a click outside it; on an icon the viewer may look at, it stays as
    /// that icon's hover instead (moving off then closes it). The click itself goes on as usual.
    func clicked(over key: TrickReview.Key?) {
        guard open?.source == .keys else { return }
        if let key, let scene, let state = scene.gameState?.state, TrickReview.item(state, key) != nil {
            open?.source = .hover
            show(key, source: .hover)
            watchClicks()
        } else {
            close()
        }
    }

    /// The click monitor runs only while a review opened by the keys shows.
    private func watchClicks() {
        let wanted = open?.source == .keys
        if wanted, clickMonitor == nil {
            clickMonitor = NSEvent.addLocalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown, .otherMouseDown]) { [weak self] event in
                MainActor.assumeIsolated {
                    self?.clicked(event)
                    return event
                }
            }
        } else if !wanted, let m = clickMonitor {
            NSEvent.removeMonitor(m)
            clickMonitor = nil
        }
    }

    /// A click event: over which icon of the table's scene, if any.
    func clicked(_ event: NSEvent) {
        var key: TrickReview.Key?
        if let scene, let view = scene.view, event.window != nil, event.window === view.window {
            let p = scene.convertPoint(fromView: view.convert(event.locationInWindow, from: nil))
            key = scene.trickHistoryIcon(at: p)
        }
        clicked(over: key)
    }

    func close() {
        cancelPending()
        open = nil
        model = nil
        watchClicks()
        if let popover, popover.isShown { popover.close() }
        popover = nil
        hosting = nil
        #if DEBUG
        TrickReviewProbe.update(self)
        #endif
    }

    /// After every render: what it shows changed (closes), else it follows the icon (a relayout).
    func sync() {
        defer {
            #if DEBUG
            TrickReviewProbe.update(self)
            #endif
        }
        guard let open else { return }
        guard let scene, let state = scene.gameState?.state, TrickReview.Signature(state) == open.signature,
              let item = TrickReview.item(state, open.key) else {
            close()
            return
        }
        // the same trick, its words changed (a seat changed hands, a name changed): in place
        let fresh = TrickReviewModel(item, state)
        if fresh != model {
            model = fresh
            present(fresh)
            return
        }
        guard let model, let view = scene.view, let anchor = iconRectInView() else { return }
        // where it is now after a relayout (a resize, the inspector, full screen): the icon may
        // have moved and my hand and the trick with it
        let now = TrickReviewPlacement.window(icon: anchor, content: shownContent, edge: edge,
                                              screen: screenOverride ?? screenInView(view))
        let wasInside = TrickReviewPlacement.overflow(predictedFrame, view.bounds) == 0
        // over a card or my hand (a card played into a slot under it: it may hang over an empty
        // one), or pushed past the table's edge: placed again
        if TrickReviewPlacement.covered(now, keepOut()) > 0 || (wasInside && TrickReviewPlacement.overflow(now, view.bounds) > 0) {
            present(model, replace: true)
        } else {
            predictedFrame = now
            reposition()
        }
    }

    /// Keys' mode: the next (+1) or previous (-1) reviewable trick (stays at the ends).
    func step(_ delta: Int) {
        guard let scene, let state = scene.gameState?.state, let open else { return }
        let items = TrickReview.reviewable(state)
        guard let i = items.firstIndex(where: { $0.key == open.key }) else { return }
        let j = min(items.count - 1, max(0, i + delta))
        show(items[j].key, source: .keys)
    }

    /// Game > Review Won Tricks / VoiceOver's action: opens on `key`, else the latest
    /// reviewable trick; a second Cmd-T closes it.
    func openByKeys(_ key: TrickReview.Key? = nil, toggles: Bool = false) {
        if toggles, open?.source == .keys, key == nil {
            close()
            return
        }
        guard let scene, let state = scene.gameState?.state else { return }
        guard let target = key ?? TrickReview.reviewable(state).last?.key else { return }
        show(target, source: .keys)
    }

    // MARK: - The popover

    private func iconRectInView() -> CGRect? {
        guard let scene, scene.view != nil, let open,
              let frame = scene.trickManager.trickHistory.iconFrame(open.key.row, open.key.index) else { return nil }
        let node = scene.trickManager.trickHistory
        let a = scene.convertPoint(toView: node.convert(CGPoint(x: frame.minX, y: frame.minY), to: scene))
        let b = scene.convertPoint(toView: node.convert(CGPoint(x: frame.maxX, y: frame.maxY), to: scene))
        return CGRect(x: min(a.x, b.x), y: min(a.y, b.y), width: abs(b.x - a.x), height: abs(b.y - a.y))
    }

    /// What the popover keeps clear of, in the SKView's coordinates, named: the cards in play
    /// ("trick": each occupied seat's slot; an empty slot may be covered, and a card landing
    /// under the popover moves it, `sync`) and my hand with a lifted card's room ("hand").
    func keepOutParts() -> [(name: String, rect: CGRect)] {
        guard let scene, scene.view != nil, let state = scene.gameState?.state else { return [] }
        let L = scene.layout
        func toView(_ r: CGRect) -> CGRect {
            let a = scene.convertPoint(toView: CGPoint(x: r.minX, y: r.minY))
            let b = scene.convertPoint(toView: CGPoint(x: r.maxX, y: r.maxY))
            return CGRect(x: min(a.x, b.x), y: min(a.y, b.y), width: abs(b.x - a.x), height: abs(b.y - a.y))
        }
        let view = state.table.viewer.viewPosition
        let seats = state.table.seats
        var out = state.table.phase.trick.map {
            (name: "trick", rect: toView(L.trickRect(Positions.getRelative(target: $0.position, from: view, seats: seats))))
        }
        if !scene.handNode.sprites.isEmpty {
            var hand = scene.handNode.calculateAccumulatedFrame()
            hand.size.height = max(hand.height, L.liftTop - hand.minY)
            out.append((name: "hand", rect: toView(hand)))
        }
        return out
    }

    func keepOut() -> [CGRect] { keepOutParts().map(\.rect) }

    /// The visible frame of the table window's screen, in the view's coordinates.
    private func screenInView(_ view: NSView) -> CGRect? {
        guard let window = view.window, let screen = window.screen else { return nil }
        return view.convert(window.convertFromScreen(screen.visibleFrame), from: nil)
    }

    /// The content's size at either card size.
    private func contentSize(_ model: TrickReviewModel, compact: Bool) -> CGSize {
        NSHostingView(rootView: TrickReviewCard(model: model, compact: compact)).fittingSize
    }

    private func present(_ model: TrickReviewModel, replace: Bool = false) {
        guard let scene, let view = scene.view, let anchor = iconRectInView() else { return }
        let screen = screenOverride ?? screenInView(view)
        let keep = keepOut()
        let wasShown = popover?.isShown == true
        var keepSide = wasShown && !replace
        if keepSide {
            // moving along a row: the same popover, the same side and size, its arrow on the new
            // icon (another side only if that one would cover my hand or a card in play)
            let kept = TrickReviewPlacement.window(icon: anchor, content: contentSize(model, compact: compact), edge: edge,
                                                   screen: screen)
            if TrickReviewPlacement.covered(kept, keep) == 0 { predictedFrame = kept } else { keepSide = false }
        }
        var newPopover = !keepSide
        if !keepSide {
            let place = TrickReviewPlacement.place(icon: anchor, contents: [contentSize(model, compact: false),
                                                                            contentSize(model, compact: true)],
                                                   keepOut: keep, bounds: view.bounds, screen: screen)
            // the same side and size after all: keep the popover, its arrow on this icon
            newPopover = !(wasShown && place.edge == edge && place.compact == compact)
            edge = place.edge
            compact = place.compact
            predictedFrame = place.frame
        }
        let card = TrickReviewCard(model: model, compact: compact)
        let size = contentSize(model, compact: compact)
        shownContent = size
        let host: NSHostingController<TrickReviewCard>
        if let hosting, !newPopover {
            hosting.rootView = card
            host = hosting
        } else {
            host = NSHostingController(rootView: card)
            host.sizingOptions = [.preferredContentSize]
        }
        if showsPopover, view.window != nil {
            if let popover, !newPopover {
                popover.contentSize = size
                popover.positioningRect = anchor
                Self.leaveKeysAndClicks(popover, table: view.window)
            } else {
                if let old = popover, old.isShown {
                    // another side or size: the old one goes at once, the new one opens there
                    old.animates = false
                    old.close()
                }
                let p = NSPopover()
                popoversMade += 1
                p.behavior = .applicationDefined
                p.animates = !wasShown
                p.contentViewController = host
                p.contentSize = size
                popover = p
                p.show(relativeTo: anchor, of: view, preferredEdge: edge)
                Self.leaveKeysAndClicks(p, table: view.window)
                TrickReviewPlacement.measure(p, content: size)
            }
        }
        hosting = host
        #if DEBUG
        TrickReviewProbe.update(self)
        #endif
    }

    /// The popover never takes the table window's keys (so the hover keeps arriving: the scene's
    /// tracking area is active only in the key window) and lets every click through.
    static func leaveKeysAndClicks(_ p: NSPopover, table: NSWindow?) {
        guard let window = p.contentViewController?.view.window else { return }
        window.ignoresMouseEvents = true
        if window.isKeyWindow, let table, table.canBecomeKey { table.makeKey() }
    }

    private func reposition() {
        guard let popover, popover.isShown, let anchor = iconRectInView() else { return }
        if popover.positioningRect != anchor { popover.positioningRect = anchor }
    }
}

/// Where the popover goes (pure): the first side of the icon (above, then left, right, below)
/// where it stays inside the table's view and clear of my hand and the cards in play; else
/// (a small table, where no side fits beside the icon) the first clear side AppKit can show on
/// the screen (a popover may hang past its window, and AppKit slides it along the screen's edge
/// with its arrow kept on the icon); else the side covering the least. Frames are the popover's
/// window (content, border and arrow) in the SKView's coordinates (y up).
enum TrickReviewPlacement {
    static let order: [NSRectEdge] = [.maxY, .minX, .maxX, .minY]

    /// The popover window's size beyond its content (border, margins and arrow), measured from
    /// the first one shown (`measure`); this estimate before that (macOS 27: 26 x 30 beside an
    /// icon).
    private(set) static var chrome = CGSize(width: 30, height: 30)

    static func measure(_ p: NSPopover, content: CGSize) {
        guard let frame = p.contentViewController?.view.window?.frame, frame.width > content.width,
              frame.height > content.height else { return }
        chrome = CGSize(width: max(chrome.width, frame.width - content.width), height: max(chrome.height, frame.height - content.height))
    }

    /// The window beside the icon on `edge`, the arrow's tip on the icon's edge.
    static func frame(icon: CGRect, content: CGSize, edge: NSRectEdge) -> CGRect {
        let w = content.width + chrome.width, h = content.height + chrome.height
        switch edge {
        case .maxY: return CGRect(x: icon.midX - w / 2, y: icon.maxY, width: w, height: h)
        case .minY: return CGRect(x: icon.midX - w / 2, y: icon.minY - h, width: w, height: h)
        case .minX: return CGRect(x: icon.minX - w, y: icon.midY - h / 2, width: w, height: h)
        default: return CGRect(x: icon.maxX, y: icon.midY - h / 2, width: w, height: h)
        }
    }

    /// Where AppKit shows it: slid along the screen's edge (across the arrow's direction) to
    /// stay on it.
    static func slid(_ f: CGRect, edge: NSRectEdge, screen: CGRect?) -> CGRect {
        guard let screen else { return f }
        var r = f
        if edge == .maxY || edge == .minY {
            r.origin.x = min(max(r.minX, screen.minX), screen.maxX - r.width)
        } else {
            r.origin.y = min(max(r.minY, screen.minY), screen.maxY - r.height)
        }
        return r
    }

    /// The window as AppKit shows it on `edge`.
    static func window(icon: CGRect, content: CGSize, edge: NSRectEdge, screen: CGRect?) -> CGRect {
        slid(frame(icon: icon, content: content, edge: edge), edge: edge, screen: screen)
    }

    static func covered(_ f: CGRect, _ keepOut: [CGRect]) -> CGFloat {
        keepOut.reduce(0) { sum, r in
            let i = f.intersection(r)
            return i.isNull ? sum : sum + i.width * i.height
        }
    }

    /// How much of `f` lies outside `bounds`.
    static func overflow(_ f: CGRect, _ bounds: CGRect) -> CGFloat {
        let i = f.intersection(bounds)
        return f.width * f.height - (i.isNull ? 0 : i.width * i.height)
    }

    /// The side and size: the first clear frame inside the table's view (the regular size, then
    /// the compact one), else the first clear one AppKit can show on the screen (the same order),
    /// else the one covering the least. `contents`: the regular content size, then the compact.
    static func place(icon: CGRect, contents: [CGSize], keepOut: [CGRect], bounds: CGRect,
                      screen: CGRect? = nil) -> (edge: NSRectEdge, compact: Bool, frame: CGRect) {
        typealias Option = (edge: NSRectEdge, compact: Bool, frame: CGRect)
        let sizes = Array(contents.prefix(2).enumerated())
        for (i, content) in sizes {
            for edge in order {
                let f = frame(icon: icon, content: content, edge: edge)
                if overflow(f, bounds) == 0 && covered(f, keepOut) == 0 { return (edge, i == 1, f) }
            }
        }
        let outer = screen ?? bounds
        var all: [Option] = []
        for (i, content) in sizes {
            for edge in order {
                let f = window(icon: icon, content: content, edge: edge, screen: screen)
                if overflow(f, outer) == 0 && covered(f, keepOut) == 0 { return (edge, i == 1, f) }
                all.append((edge, i == 1, f))
            }
        }
        let onScreen = all.filter { overflow($0.frame, outer) == 0 }
        let pool = onScreen.isEmpty ? all : onScreen
        return pool.min { covered($0.frame, keepOut) < covered($1.frame, keepOut) } ?? all[0]
    }
}

// MARK: - The scene's part

extension GameSKScene {
    /// The pointer at `point` (nil: it left the scene): over an icon the viewer may look at, its
    /// trick shows (after the first open's wait: TrickReviewPresenter.hover) (true); anywhere else
    /// a hovered review closes (false).
    func hoverTrickReview(_ point: CGPoint?) -> Bool {
        trickReview.scene = self
        guard let point, let key = trickHistoryIcon(at: point),
              let state = gameState?.state, TrickReview.item(state, key) != nil else {
            trickReview.pointerLeft()
            return false
        }
        trickReview.hover(key)
        return true
    }

    /// The won-trick icon under a scene point.
    func trickHistoryIcon(at point: CGPoint) -> TrickReview.Key? {
        let node = trickManager.trickHistory
        return node.icon(at: node.convert(point, from: self))
    }

    /// Game > Review Won Tricks (Cmd-T) / an icon's VoiceOver action.
    func openTrickReview(_ key: TrickReview.Key? = nil, toggles: Bool = false) {
        trickReview.scene = self
        trickReview.openByKeys(key, toggles: toggles)
    }

    /// The review's keys while it is open by the keys: Left / Right step, Escape closes. True
    /// when it used the key.
    func handleTrickReviewKey(_ event: NSEvent) -> Bool {
        guard event.type == .keyDown, trickReview.open?.source == .keys,
              event.modifierFlags.intersection([.command, .control, .option]).isEmpty else { return false }
        switch event.keyCode {
        case KeyCode.left, KeyCode.up: trickReview.step(-1)
        case KeyCode.right, KeyCode.down: trickReview.step(1)
        case KeyCode.escape: trickReview.close()
        default: return false
        }
        return true
    }
}
#endif
