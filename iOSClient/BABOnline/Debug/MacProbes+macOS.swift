#if os(macOS)
#if DEBUG
import AppKit
import SpriteKit
import SwiftUI

/// DEBUG probes for agents' checks on the Mac without the cursor or the screen (plan §2.20),
/// read through UserDefaults' argument domain like the `-ui*` fixture flags:
/// - `-uiWindowSize <w>x<h>` (MacWindow.defaultSize) also places the window at a fixed origin,
///   40 pt in from the top left of the main screen's visible frame;
/// - `-uiProbeDump <file>` writes the app's screen, its connection, MacPresence and
///   TableDebugProbe's values as JSON every second (atomically, so a reader never sees half);
/// - `-uiSnapshotTo <dir>` writes `window.png` (the content view's cached display, with each
///   SKView's scene from `texture(from:)` composited under it, since the cached display leaves
///   the Metal content out), `frame.png` (the window's frame view, its toolbar included) and,
///   when a table is showing, `scene.png`, `-uiSnapshotDelay <s>` seconds after the window
///   appears (default 3), then quits;
/// - `-uiMenuDump <file>` writes the main menu (titles, shortcuts, enabled) after the same delay,
///   then quits unless a snapshot is also asked for;
/// - `-uiOpenSettings <pane>` (account, sound, voice, table, advanced) opens Settings on that pane
///   and `-uiOpenWindow <id>` (gameHistory, stats, admin) that window, 1.5 s after the main window
///   appears (`MacProbeWindows`); the snapshot then also writes each other window shown, as
///   `<name>-window.png` / `<name>-frame.png` (`settings` for the Settings window, else the
///   window's id), and a sheet on it as `<name>-sheet.png` (`-uiAccountSheet changePassword |
///   blockedUsers | deleteAccount` opens one on Settings > Account, `-uiHistoryOpen <gameId>[:<hand>]`
///   a game and hand in Game History;
///   `-uiSettingsHeight <h>` makes every Settings pane that tall, so a snapshot shows a whole pane).
/// With `open -g` the app never takes focus, so none of this needs Screen Recording.
@MainActor
enum MacProbes {
    private static var started = false
    private static weak var appState: AppState?
    private static var timer: Timer?

    /// From the main window's first appearance (BABOnlineApp); later calls change nothing.
    static func start(appState: AppState) {
        guard !started else { return }
        started = true
        Self.appState = appState
        let defaults = UserDefaults.standard
        if defaults.string(forKey: "uiWindowSize") != nil {
            DispatchQueue.main.async { placeWindow() }
        }
        if let file = defaults.string(forKey: "uiProbeDump") {
            let url = URL(fileURLWithPath: file)
            dump(to: url)
            timer = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { _ in
                MainActor.assumeIsolated { dump(to: url) }
            }
        }
        if let file = defaults.string(forKey: "uiMenuDump") {
            // after the snapshot's delay, so the screen (a fixture's table) has published its menus
            let delay = defaults.object(forKey: "uiSnapshotDelay") != nil ? defaults.double(forKey: "uiSnapshotDelay") : 3
            let quits = defaults.string(forKey: "uiSnapshotTo") == nil
            DispatchQueue.main.asyncAfter(deadline: .now() + max(0, delay)) {
                // the menus enable from the focused scene's values: the main window is made key
                // (never ordered front, and the app is not activated), then read a moment later
                mainWindow?.makeKey()
                DispatchQueue.main.asyncAfter(deadline: .now() + 1) {
                    write(Data(menuTree().utf8), to: URL(fileURLWithPath: file))
                    if quits { quit() }
                }
            }
        }
        if let dir = defaults.string(forKey: "uiSnapshotTo") {
            let delay = defaults.object(forKey: "uiSnapshotDelay") != nil ? defaults.double(forKey: "uiSnapshotDelay") : 3
            DispatchQueue.main.asyncAfter(deadline: .now() + max(0, delay)) {
                snapshot(to: URL(fileURLWithPath: dir, isDirectory: true))
                quit()
            }
        }
    }

    /// The probes' quit: a hard exit. NSApp.terminate at a held seat is the in-game Leave
    /// (SeatedLeave), which brings the app forward and asks; a probe run must never do either.
    private static func quit() {
        fflush(stdout)
        exit(0)
    }

    /// The app's one main window (`Window(id: "main")`).
    private static var mainWindow: NSWindow? {
        NSApp.windows.first { $0.identifier?.rawValue == "main" } ?? NSApp.windows.first { $0.contentView != nil && $0.isVisible }
    }

    /// The window's top left at a fixed point, so window-relative checks repeat.
    private static func placeWindow() {
        guard let window = mainWindow, let screen = window.screen ?? NSScreen.main else { return }
        let visible = screen.visibleFrame
        window.setFrameTopLeftPoint(NSPoint(x: visible.minX + 40, y: visible.maxY - 40))
    }

    // MARK: - Probe dump

    /// What the dump holds now. Pure apart from reading the app's state.
    static func probeValues() -> [String: Any] {
        let socket = SocketService.shared
        let probe = TableDebugProbe.shared
        var values: [String: Any] = [
            "time": Date().timeIntervalSince1970,
            "screen": appState.map { "\($0.screen)" } ?? "-",
            "fixture": UIFixture.name ?? "-",
            "connection": [
                "connected": socket.isConnected,
                "sessionReady": socket.isSessionReady,
                "foregroundProbing": socket.isForegroundProbing,
                "error": socket.connectionError ?? "-",
            ] as [String: Any],
            "presence": [
                "away": MacPresence.shared.away.isAway,
                "napGuardHolding": AppNapGuard.shared.isHolding,
                "active": NSApp.isActive,
            ] as [String: Any],
            "table": [
                "layoutCheck": probe.layoutCheck,
                "state": probe.tableState,
                "extras": probe.tableExtras,
                "zoom": probe.tableZoom,
                "deal": probe.tableDeal,
                "assist": probe.tableAssist,
                "bidClock": probe.bidClock,
                "sizeClasses": probe.sizeClasses,
                "window": "\(Int(probe.window.width))x\(Int(probe.window.height))",
            ] as [String: Any],
        ]
        if let window = mainWindow {
            let f = window.frame
            values["window"] = ["x": f.minX, "y": f.minY, "width": f.width, "height": f.height,
                                "visible": window.isVisible, "key": window.isKeyWindow] as [String: Any]
        }
        return values
    }

    private static func dump(to url: URL) {
        guard let data = try? JSONSerialization.data(withJSONObject: probeValues(), options: [.prettyPrinted, .sortedKeys])
        else { return }
        try? data.write(to: url, options: .atomic)
    }

    // MARK: - Menu dump

    /// The main menu as text (`-uiMenuDump <file>`): each item's title, its shortcut and whether
    /// it is enabled now (the menus validated first, as AppKit does when one opens), indented by
    /// level; separators as a line of dashes. BABCommands' items also say how the key window
    /// would enable (and title) them: an app launched in the background has no focused scene.
    static func menuTree() -> String {
        guard let main = NSApp.mainMenu else { return "(no main menu)\n" }
        var lines: [String] = []
        func shortcut(_ item: NSMenuItem) -> String {
            guard !item.keyEquivalent.isEmpty else { return "" }
            let m = item.keyEquivalentModifierMask
            var s = ""
            if m.contains(.control) { s += "Ctrl-" }
            if m.contains(.option) { s += "Opt-" }
            if m.contains(.shift) { s += "Shift-" }
            if m.contains(.command) { s += "Cmd-" }
            let names: [String: String] = ["\u{8}": "Delete", "\u{7f}": "Delete", "\r": "Return", "\u{1b}": "Esc",
                                           " ": "Space", "\u{f728}": "Forward Delete"]
            let key = item.keyEquivalent
            return s + (names[key] ?? (key.count == 1 && key.first!.isLetter ? key.uppercased() : key))
        }
        // each of BABCommands' items as the key window would enable it (what the screens last
        // published, MacCommandsProbe, through the same CommandsEnablement), by every title it can show
        let e = CommandsEnablement.of(.init(app: MacCommandsProbe.app,
                                            canSendMainRoomActions: SocketService.shared.canSendMainRoomActions,
                                            lobby: MacCommandsProbe.lobby, table: MacCommandsProbe.table,
                                            inspector: MacCommandsProbe.inspector,
                                            voiceActive: VoiceChatManager.shared.isActive,
                                            muted: VoiceChatManager.shared.isSelfMuted,
                                            editingText: false, zoomCeiling: TableZoomCeilingStore.shared.ceiling))
        let atKey: [([String], Bool, String)] = [
            (["New Game", "New \(GybRules.name) Game"], e.newGame, ""),
            (["New Tournament"], e.newTournament, ""),
            (["Ready", "Unready", "Not Ready", e.readyTitle], e.ready, e.readyTitle),
            (["Add Bot"], e.addBot, ""),
            (["Ask a Bot for Advice"], e.askBot, ""),
            (["Tutorial", "Tutorial\u{2026}"], e.tutorial, e.tutorialTitle + (e.tutorialOn ? ", on" : ", off")),
            (["Show Game Log", "Hide Game Log"], e.showGameLog, e.gameLogTitle),
            (["Leave Game\u{2026}"], e.leaveGame, ""),
            (["Mute Microphone", "Unmute Microphone"], e.mute, e.muteTitle),
            (["Voice Panel\u{2026}"], e.voicePanel, ""),
            (["Show Stats"], e.showStats, ""),
            (["Show Game History"], e.showGameHistory, ""),
            (["Show Inspector", "Hide Inspector"], e.inspector, e.inspectorTitle),
            (["Actual Table Size"], e.actualSize, ""),
            (["Larger Table"], e.larger, ""),
            (["Smaller Table"], e.smaller, ""),
            (["Start Tutorial"], e.startTutorial, ""),
        ]
        func keyState(_ title: String) -> String? {
            guard let row = atKey.first(where: { $0.0.contains(title) }) else { return nil }
            return (row.1 ? "enabled" : "disabled") + (row.2.isEmpty || row.2 == title ? "" : " as \"\(row.2)\"")
        }
        func walk(_ menu: NSMenu, depth: Int) {
            menu.update()
            for item in menu.items {
                let pad = String(repeating: "  ", count: depth)
                if item.isSeparatorItem { lines.append(pad + "----"); continue }
                if item.isHidden { continue }
                var line = pad + item.title
                let key = shortcut(item)
                if !key.isEmpty { line += "  [\(key)]" }
                if item.state == .on { line += "  (checked)" }
                if item.submenu == nil { line += item.isEnabled ? "" : "  (disabled)" }
                if item.submenu == nil, let key = keyState(item.title) { line += "  | key window: \(key)" }
                lines.append(line)
                if let sub = item.submenu, depth < 3 { walk(sub, depth: depth + 1) }
            }
        }
        walk(main, depth: 0)
        return lines.joined(separator: "\n") + "\n"
    }

    // MARK: - Snapshot

    private static func snapshot(to dir: URL) {
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        guard let window = mainWindow, let view = window.contentView,
              let rep = view.bitmapImageRepForCachingDisplay(in: view.bounds) else {
            print("[MacProbes] no window to snapshot")
            return
        }
        view.cacheDisplay(in: view.bounds, to: rep)
        let skViews = skViews(in: view)
        let picture = skViews.isEmpty ? rep : composite(rep, scenes: skViews, in: view)
        write(picture.representation(using: .png, properties: [:]), to: dir.appendingPathComponent("window.png"))
        // the whole window frame (its toolbar's items: the score in the principal slot, Mac PR4),
        // drawn the same way (the frame view's cached display; Metal content left out)
        if let frame = view.superview, let frameRep = frame.bitmapImageRepForCachingDisplay(in: frame.bounds) {
            frame.cacheDisplay(in: frame.bounds, to: frameRep)
            write(frameRep.representation(using: .png, properties: [:]), to: dir.appendingPathComponent("frame.png"))
        }
        if let sk = skViews.first, let scene = sk.scene, let image = sk.texture(from: scene)?.cgImage() {
            write(NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:]),
                  to: dir.appendingPathComponent("scene.png"))
        }
        // the other windows shown (`-uiOpenSettings`, `-uiOpenWindow`) and a sheet on each
        for other in NSApp.windows where other !== window && other.isVisible && other.sheetParent == nil
            && other.styleMask.contains(.titled) {
            let name = auxName(other)
            cache(other.contentView, to: dir.appendingPathComponent("\(name)-window.png"))
            cache(other.contentView?.superview, to: dir.appendingPathComponent("\(name)-frame.png"))
            if let sheet = other.attachedSheet { cache(sheet.contentView?.superview, to: dir.appendingPathComponent("\(name)-sheet.png")) }
        }
    }

    /// A window's snapshot name: `settings` for the Settings window, else its scene id.
    private static func auxName(_ window: NSWindow) -> String {
        let id = window.identifier?.rawValue ?? ""
        if id.localizedCaseInsensitiveContains("settings") || window.title == "Settings" { return "settings" }
        let name = id.filter { $0.isLetter || $0.isNumber }
        return name.isEmpty ? "window\(window.windowNumber)" : name
    }

    /// `view`'s cached display as a PNG (Metal content left out, as above).
    private static func cache(_ view: NSView?, to url: URL) {
        guard let view, let rep = view.bitmapImageRepForCachingDisplay(in: view.bounds) else { return }
        view.cacheDisplay(in: view.bounds, to: rep)
        write(rep.representation(using: .png, properties: [:]), to: url)
    }

    /// `cached` with each SKView's scene drawn under it at the view's frame. The cached display
    /// leaves an SKView's Metal content out and paints the flat background behind it instead,
    /// so inside each SKView's frame that background colour (the most common pixel there) is made
    /// clear first: the scene shows through, and the SwiftUI chrome over the table stays on top.
    private static func composite(_ cached: NSBitmapImageRep, scenes: [SKView], in view: NSView) -> NSBitmapImageRep {
        let size = view.bounds.size
        let w = cached.pixelsWide, h = cached.pixelsHigh
        func rgbaRep() -> NSBitmapImageRep? {
            let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: w, pixelsHigh: h, bitsPerSample: 8,
                                       samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                                       colorSpaceName: .deviceRGB, bytesPerRow: w * 4, bitsPerPixel: 32)
            rep?.size = size  // before any context, so its user space is the view's points
            return rep
        }
        guard let keyed = rgbaRep(), let out = rgbaRep(),
              let keyedContext = NSGraphicsContext(bitmapImageRep: keyed),
              let outContext = NSGraphicsContext(bitmapImageRep: out),
              let pixels = keyed.bitmapData else { return cached }
        let whole = CGRect(origin: .zero, size: size)
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = keyedContext
        cached.draw(in: whole, from: .zero, operation: .copy, fraction: 1, respectFlipped: false, hints: nil)
        keyedContext.flushGraphics()
        NSGraphicsContext.restoreGraphicsState()

        let pixelScale = CGFloat(w) / max(size.width, 1)
        var layers: [(image: NSImage, rect: CGRect)] = []
        for sk in scenes {
            guard let scene = sk.scene, let cg = sk.texture(from: scene)?.cgImage() else { continue }
            let r = sk.convert(sk.bounds, to: view)
            let y = view.isFlipped ? size.height - r.maxY : r.minY
            layers.append((NSImage(cgImage: cg, size: r.size), CGRect(x: r.minX, y: y, width: r.width, height: r.height)))
            // the frame in pixel rows from the top (bitmapData's order)
            let top = view.isFlipped ? r.minY : size.height - r.maxY
            let x0 = max(0, Int(r.minX * pixelScale)), x1 = min(w, Int(r.maxX * pixelScale))
            let y0 = max(0, Int(top * pixelScale)), y1 = min(h, Int((top + r.height) * pixelScale))
            guard x1 > x0, y1 > y0 else { continue }
            func pixel(_ x: Int, _ y: Int) -> UInt32 {
                let i = (y * w + x) * 4
                return UInt32(pixels[i]) << 24 | UInt32(pixels[i + 1]) << 16 | UInt32(pixels[i + 2]) << 8 | UInt32(pixels[i + 3])
            }
            var counts: [UInt32: Int] = [:]
            for yy in stride(from: y0, to: y1, by: 8) { for xx in stride(from: x0, to: x1, by: 8) { counts[pixel(xx, yy), default: 0] += 1 } }
            guard let key = counts.max(by: { $0.value < $1.value })?.key else { continue }
            let kr = Int(key >> 24), kg = Int(key >> 16 & 0xFF), kb = Int(key >> 8 & 0xFF), ka = Int(key & 0xFF)
            for yy in y0..<y1 {
                for xx in x0..<x1 {
                    let i = (yy * w + xx) * 4
                    if abs(Int(pixels[i]) - kr) <= 2, abs(Int(pixels[i + 1]) - kg) <= 2,
                       abs(Int(pixels[i + 2]) - kb) <= 2, abs(Int(pixels[i + 3]) - ka) <= 2 {
                        pixels[i] = 0; pixels[i + 1] = 0; pixels[i + 2] = 0; pixels[i + 3] = 0
                    }
                }
            }
        }
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = outContext
        for layer in layers { layer.image.draw(in: layer.rect) }
        keyed.draw(in: whole, from: .zero, operation: .sourceOver, fraction: 1, respectFlipped: false, hints: nil)
        outContext.flushGraphics()
        NSGraphicsContext.restoreGraphicsState()
        return out
    }

    private static func skViews(in view: NSView) -> [SKView] {
        (view as? SKView).map { [$0] } ?? view.subviews.flatMap(skViews(in:))
    }

    private static func write(_ data: Data?, to url: URL) {
        guard let data else { return print("[MacProbes] could not encode \(url.lastPathComponent)") }
        do { try data.write(to: url, options: .atomic) } catch { print("[MacProbes] \(url.path): \(error)") }
    }
}

/// `-uiOpenSettings <pane>` / `-uiOpenWindow <id>` (MacProbes): on the main window, which has the
/// openSettings / openWindow actions, 1.5 s after it appears. Nothing without either flag.
struct MacProbeWindows: ViewModifier {
    @Environment(\.openSettings) private var openSettings
    @Environment(\.openWindow) private var openWindow

    func body(content: Content) -> some View {
        content.onAppear {
            let defaults = UserDefaults.standard
            let pane = defaults.string(forKey: "uiOpenSettings").flatMap(MacSettingsView.Pane.init(rawValue:))
            let window = defaults.string(forKey: "uiOpenWindow")
            guard pane != nil || window != nil else { return }
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) {
                if let pane {
                    MacSettingsView.select(pane)
                    openSettings()
                }
                if let window { openWindow(id: window) }
            }
        }
    }
}
#endif
#endif
