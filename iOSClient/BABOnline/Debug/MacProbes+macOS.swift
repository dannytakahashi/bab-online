#if os(macOS)
#if DEBUG
import AppKit
import SpriteKit
import SwiftUI

/// DEBUG probes for agents' checks on the Mac without the cursor or the screen (plan §2.20),
/// read through UserDefaults' argument domain like the `-ui*` fixture flags:
/// - `-uiWindowSize <w>x<h>` (MacWindow.defaultSize) opens the main window at that size, 40 pt
///   in from the top left of the main screen's visible frame, whatever frame an earlier launch
///   left (`forgetSavedMainFrame`, `placeWindow`);
/// - `-uiWindowCycle <s>` narrows the main window `s` seconds after it appears and grows it back
///   2.5 s later (`cycleWindow`: the table's inspector collapses and comes back by itself);
/// - `-uiProbeDump <file>` writes the app's screen, its connection, MacPresence and
///   TableDebugProbe's values as JSON every second (atomically, so a reader never sees half);
/// - `-uiSnapshotTo <dir>` writes `window.png` (the content view's cached display, each SKView's
///   scene from `texture(from:)` put in as an image subview for the capture, since the cached
///   display leaves the Metal content out), `frame.png` (the window's frame view, its toolbar
///   included, the scenes the same way) and,
///   when a table is showing, `scene.png`, `-uiSnapshotDelay <s>` seconds after the window
///   appears (default 3), then quits;
/// - `-uiMenuDump <file>` writes the main menu (titles, shortcuts, enabled) after the same delay,
///   then quits (after the snapshot, when one is also asked for);
/// - `-uiOpenSettings <pane>` (profile, account, table, sound, notifications, advanced) opens Settings on that pane
///   and `-uiOpenWindow <id>` (gameHistory, stats, admin, players) that window, 1.5 s after the main window
///   appears (`MacProbeWindows`); the snapshot then also writes each other window shown, as
///   `<name>-window.png` / `<name>-frame.png` (`settings` for the Settings window, else the
///   window's id), and a sheet on it as `<name>-sheet.png` (`-uiAccountSheet changePassword |
///   blockedUsers | deleteAccount` opens one on Settings > Account, `-uiHistoryOpen <gameId>[:<hand>]`
///   a game and hand in Game History;
///   `-uiSettingsHeight <h>` makes every Settings pane that tall, so a snapshot shows a whole pane;
///   for `admin` the panel is opened first, as the main room's shield does, and `-uiAdminTab
///   <players|merge|reports|admins|audit>` picks the section, `-uiAdminFilter <text>` types into
///   the Players filter, `-uiAdminMerge <keep>:<a,b>` previews that merge, `-uiAdminResetLink
///   <name>` makes that player's reset link (its sheet), `-uiAdminConfirm <name>` asks the
///   Players table's Sign out everywhere… question for that player (an alert sheet); with
///   `-uiAdmin <mode>`'s fixture data).
/// - `-uiAutoFill <username>:<password>` (`-uiAutoFillDelay <s>`, default 2) fills the sign-in as
///   AppKit's AutoFill writes a login (MacAutoFillProbe).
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
        if defaults.object(forKey: "uiWindowCycle") != nil {
            cycleWindow(after: max(0.5, defaults.double(forKey: "uiWindowCycle")))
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
            DispatchQueue.main.asyncAfter(deadline: .now() + max(0, delay)) {
                // the menus enable from the focused scene's values: the main window is made key
                // (never ordered front, and the app is not activated), then read a moment later
                mainWindow?.makeKey()
                DispatchQueue.main.asyncAfter(deadline: .now() + 1) {
                    write(Data(menuTree().utf8), to: URL(fileURLWithPath: file))
                    // last of the two probes: a snapshot asked for too was taken a second ago
                    quit()
                }
            }
        }
        // `-uiAutoFill <username>:<password>`: a login filled as AppKit's AutoFill writes it
        MacAutoFillProbe.start()
        if let dir = defaults.string(forKey: "uiSnapshotTo") {
            let delay = defaults.object(forKey: "uiSnapshotDelay") != nil ? defaults.double(forKey: "uiSnapshotDelay") : 3
            DispatchQueue.main.asyncAfter(deadline: .now() + max(0, delay)) {
                snapshot(to: URL(fileURLWithPath: dir, isDirectory: true))
                // with a menu dump asked for too, its write a second later quits
                if defaults.string(forKey: "uiMenuDump") == nil { quit() }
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
    /// `-uiWindowCycle <s>`: `s` seconds after the window appears, the main window narrows to
    /// `cycleNarrowWidth` (no room for the table's inspector: it collapses by itself), and
    /// `cycleHold` seconds later grows back to its frame (the inspector shows again by itself), as
    /// a person's resize does; the top left corner stays put. MacGameInspectorUITests: a chat
    /// shown again by a resize never takes the cursor.
    static let cycleNarrowWidth: CGFloat = 1100
    static let cycleHold: TimeInterval = 2.5

    private static func cycleWindow(after seconds: TimeInterval) {
        DispatchQueue.main.asyncAfter(deadline: .now() + seconds) {
            guard let window = mainWindow else { return }
            let frame = window.frame
            var narrow = frame
            narrow.size.width = min(frame.width, cycleNarrowWidth)
            print("MacProbes: window cycle narrows \(frame.size) -> \(narrow.size)")
            window.setFrame(narrow, display: true)
            DispatchQueue.main.asyncAfter(deadline: .now() + cycleHold) {
                print("MacProbes: window cycle grows back to \(frame.size)")
                window.setFrame(frame, display: true)
            }
        }
    }

    /// `-uiWindowSize`: the size asked for at the fixed top left, also over a frame AppKit put
    /// back (`forgetSavedMainFrame`).
    private static func placeWindow() {
        guard let window = mainWindow, let screen = window.screen ?? NSScreen.main else { return }
        let visible = screen.visibleFrame
        let size = MacWindow.defaultSize
        window.setFrame(NSRect(x: visible.minX + 40, y: visible.maxY - 40 - size.height, width: size.width, height: size.height),
                        display: true)
    }

    /// AppKit's saved frame for the main window (its frame autosave, "NSWindow Frame main", in
    /// the app's defaults), which wins over SwiftUI's `defaultSize` at the next launch and which
    /// `-ApplePersistenceIgnoreState YES` does not cover: once any launch left the window
    /// narrowed (a resize, MacWindowLayoutTests), every later `-uiWindowSize 1180x820` launch
    /// opened 960 x 692 (the VM from 2026-12-04, run chatcmd3: MacGameInspectorUITests' 1300 pt
    /// window had no room for the inspector). With `-uiWindowSize`, forgotten before the window
    /// opens (AppGraph); never otherwise.
    static func forgetSavedMainFrame(_ defaults: UserDefaults = .standard) {
        guard defaults.string(forKey: "uiWindowSize") != nil else { return }
        defaults.removeObject(forKey: savedMainFrameKey)
    }

    /// AppKit's key for the main window's (`Window(id: "main")`) saved frame.
    static let savedMainFrameKey = "NSWindow Frame main"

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
                                            editingText: false, zoomCeiling: TableZoomCeilingStore.shared.ceiling,
                                            roomList: MacCommandsProbe.roomList))
        let atKey: [([String], Bool, String)] = [
            (["New Game", "New \(GybRules.name) Game"], e.newGame, ""),
            (["New Tournament"], e.newTournament, ""),
            (["Join", "Rejoin"], e.joinGame, e.joinTitle),
            (["Spectate"], e.spectateGame, ""),
            (["View Players"], e.viewPlayers, ""),
            (["Ready", "Unready", "Not Ready", e.readyTitle], e.ready, e.readyTitle),
            (["Add Bot"], e.addBot, ""),
            (["Ask a Bot for Advice"], e.askBot, ""),
            (["Tutorial", "Tutorial\u{2026}"], e.tutorial, e.tutorialTitle + (e.tutorialOn ? ", on" : ", off")),
            ([CommandsEnablement.exitGameTitle, CommandsEnablement.leaveLobbyTitle, TournamentLobbyMenu.menuTitle(.leave),
              TournamentLobbyMenu.menuTitle(.stopWatching), "Return to Lobby", "Return to Tournament",
              e.leaveTitle], e.leave, e.leaveTitle),
            ([CommandsEnablement.endTournamentTitle], e.endTournament, ""),
            (["Mute Microphone", "Unmute Microphone"], e.mute, e.muteTitle),
            (["Voice Panel\u{2026}"], e.voicePanel, ""),
            (["Show Stats"], e.showStats, ""),
            (["Show Game History"], e.showGameHistory, ""),
            ([MacChatInspectorPlace.label(open: false), MacChatInspectorPlace.label(open: true)], e.inspector, e.inspectorTitle),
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
        // The cached display leaves an SKView's Metal content out. For the capture each SKView
        // gets its scene (`texture(from:)`) as an image subview, so whatever SwiftUI draws over
        // the table (the bid panel, the draw's or the results' translucent scrim) blends over the
        // scene as on screen; removed right after.
        let skViews = skViews(in: view)
        var standIns: [NSImageView] = []
        for sk in skViews {
            guard let scene = sk.scene, let image = sk.texture(from: scene)?.cgImage() else { continue }
            let standIn = NSImageView(frame: sk.bounds)
            standIn.image = NSImage(cgImage: image, size: sk.bounds.size)
            standIn.imageScaling = .scaleAxesIndependently
            standIn.autoresizingMask = [.width, .height]
            sk.addSubview(standIn)
            standIns.append(standIn)
        }
        defer { standIns.forEach { $0.removeFromSuperview() } }
        view.cacheDisplay(in: view.bounds, to: rep)
        write(rep.representation(using: .png, properties: [:]), to: dir.appendingPathComponent("window.png"))
        // the whole window frame (its toolbar's items: the score in the principal slot, Mac PR4),
        // with the scene the same way: the App Store screenshots' source (scripts/mac-screenshots.sh)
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
                if let window {
                    if window == MacWindowID.admin {
                        openAdminWindow()
                    } else {
                        openWindow(id: window)
                    }
                }
            }
        }
    }

    /// The Admin window as the main room opens it (`AdminState.open()`, then the window while the
    /// panel is up), on the section and in the state the `-uiAdmin*` flags ask for.
    private func openAdminWindow() {
        let defaults = UserDefaults.standard
        let admin = AdminState.shared
        admin.open()
        guard admin.isPresented else { return print("[MacProbes] the admin panel did not open (no admin flag)") }
        if let tab = defaults.string(forKey: "uiAdminTab").flatMap(AdminTab.init(rawValue:)) { admin.tab = tab }
        openWindow(id: MacWindowID.admin)
        // after the section's first load (the fixture answers in 0.25 s)
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.8) {
            if let filter = defaults.string(forKey: "uiAdminFilter") { admin.playerFilter = filter }
            if let merge = defaults.string(forKey: "uiAdminMerge"), let colon = merge.firstIndex(of: ":") {
                admin.mergeKeep = String(merge[..<colon])
                admin.mergeSources = String(merge[merge.index(after: colon)...])
                Task { await admin.previewMerge() }
            }
            if let name = defaults.string(forKey: "uiAdminResetLink") { Task { await admin.createResetLink(name) } }
            if let name = defaults.string(forKey: "uiAdminConfirm") { MacAdminProbe.confirmName = name }
        }
    }
}

/// `-uiAdminConfirm <name>` (MacProbeWindows): the Players table asks its Sign out everywhere…
/// question for that player once, as its context menu would.
@MainActor
enum MacAdminProbe {
    static var confirmName: String? {
        didSet { if confirmName != nil { NotificationCenter.default.post(name: asked, object: nil) } }
    }
    static let asked = Notification.Name("MacAdminProbe.asked")
}
#endif
#endif
