#if os(macOS)
#if DEBUG
import AppKit
import SpriteKit

/// The probe "table.review" (MacTrickReviewUITests), in fixture mode: the open review and
/// where things are, every frame in SCREEN points with the origin at the main screen's top left
/// (XCUITest's frames), "x,y,w,h" or "x,y" rounded:
/// "open=<row>.<i>|- src=<hover|keys|-> n=<trick number|-> edge=<above|below|left|right|->
/// size=<regular|compact|->
/// shown=<0|1> key=<table|popover|other|-> mouse=<0|1: the popover's window takes clicks>
/// pop=<the popover window's frame|-> clear=<ok|over:hand,trick|-> icons=<row.i:x,y;…>
/// reviewable=<row.i,…|-> hand=<frame|-> trick=<each seat's slot frame;…> made=<NSPopovers opened>".
@MainActor
enum TrickReviewProbe {
    static func update(_ p: TrickReviewPresenter) {
        guard UIFixture.isActive else { return }
        let text = describe(p)
        if TableDebugProbe.shared.tableReview != text { TableDebugProbe.shared.tableReview = text }
    }

    private static func screenTopLeft(_ r: CGRect) -> CGRect {
        let h = NSScreen.screens.first?.frame.height ?? 0
        return CGRect(x: r.minX, y: h - r.maxY, width: r.width, height: r.height)
    }

    private static func f(_ r: CGRect) -> String {
        String(format: "%.0f,%.0f,%.0f,%.0f", r.minX, r.minY, r.width, r.height)
    }

    /// A rect in the SKView's coordinates on the screen.
    private static func onScreen(_ r: CGRect, _ view: NSView) -> CGRect? {
        guard let window = view.window else { return nil }
        return screenTopLeft(window.convertToScreen(view.convert(r, to: nil)))
    }

    static func describe(_ p: TrickReviewPresenter) -> String {
        guard let scene = p.scene, scene.isSetUp, let view = scene.view, let state = scene.gameState?.state else { return "-" }
        let open = p.open
        let edge: String
        switch (open == nil, p.edge) {
        case (true, _): edge = "-"
        case (false, .maxY): edge = "above"
        case (false, .minY): edge = "below"
        case (false, .minX): edge = "left"
        default: edge = "right"
        }
        let popWindow = p.popover?.isShown == true ? p.popover?.contentViewController?.view.window : nil
        let key: String
        switch NSApp.keyWindow {
        case nil: key = "-"
        case let w? where w === view.window: key = "table"
        case let w? where popWindow != nil && w === popWindow: key = "popover"
        default: key = "other"
        }
        let keep = p.keepOutParts()
        var clear = "-"
        var pop = "-"
        if let w = popWindow {
            let frame = w.frame
            pop = f(screenTopLeft(frame))
            // the keep-out rects on the screen (y up), against the popover window's frame
            var over: [String] = []
            for part in keep {
                guard let win = view.window else { continue }
                let s = win.convertToScreen(view.convert(part.rect, to: nil))
                if s.insetBy(dx: 1, dy: 1).intersects(frame), !over.contains(part.name) { over.append(part.name) }
            }
            clear = over.isEmpty ? "ok" : "over:" + over.joined(separator: ",")
        }
        let node = scene.trickManager.trickHistory
        var icons: [String] = []
        for row in TrickReview.Row.allCases {
            for i in 0..<node.count(row) {
                guard let r = node.iconFrame(row, i) else { continue }
                let c = scene.convertPoint(toView: node.convert(CGPoint(x: r.midX, y: r.midY), to: scene))
                guard let s = onScreen(CGRect(x: c.x, y: c.y, width: 0, height: 0), view) else { continue }
                icons.append(String(format: "%@.%d:%.0f,%.0f", row.rawValue, i, s.minX, s.minY))
            }
        }
        let reviewable = TrickReview.reviewable(state).map { "\($0.key.row.rawValue).\($0.key.index)" }
        let hand = keep.first { $0.name == "hand" }.flatMap { onScreen($0.rect, view) }.map(f) ?? "-"
        let slots = keep.filter { $0.name == "trick" }.compactMap { onScreen($0.rect, view) }.map(f)
        let trick = slots.isEmpty ? "-" : slots.joined(separator: ";")
        let src = open.map { $0.source == .hover ? "hover" : "keys" } ?? "-"
        return "open=\(open.map { "\($0.key.row.rawValue).\($0.key.index)" } ?? "-") src=\(src)"
            + " n=\(p.model.map { String($0.number) } ?? "-") edge=\(edge) size=\(open == nil ? "-" : p.compact ? "compact" : "regular") shown=\(popWindow == nil ? 0 : 1) key=\(key)"
            + " mouse=\(popWindow.map { $0.ignoresMouseEvents ? "0" : "1" } ?? "-") pop=\(pop) clear=\(clear)"
            + " icons=\(icons.isEmpty ? "-" : icons.joined(separator: ";"))"
            + " reviewable=\(reviewable.isEmpty ? "-" : reviewable.joined(separator: ",")) hand=\(hand) trick=\(trick)"
            + " made=\(p.popoversMade)"
    }
}
#endif
#endif
