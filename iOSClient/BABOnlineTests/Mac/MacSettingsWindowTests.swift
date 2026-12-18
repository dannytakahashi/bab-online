#if os(macOS)
import XCTest
import SwiftUI
import SpriteKit
@testable import BAB_Online

/// The Mac's Settings window and the not-frontmost behaviour (Mac PR4, plan §3.7 / §3.8):
/// Settings > Sound & Voice's devices through `routeDescription` and its monitor (a fake HAL: no
/// CoreAudio listener is touched), the Sound setting's policy and the bid tune's
/// notifications, the Table setting's hover raise, and every tab rendered in the offscreen
/// TestWindow (`BAB_SETTINGS_SHEET`, a folder, through `TEST_RUNNER_BAB_SETTINGS_SHEET`, keeps
/// the PNGs; else the temporary folder).
@MainActor
final class MacSettingsWindowTests: XCTestCase {
    /// CoreAudio's default devices, by hand.
    final class FakeHAL: MacAudioHAL {
        var hasInput = true
        var names: [MacVoiceAudio.DeviceKind: String] = [.input: "MacBook Pro Microphone", .output: "MacBook Pro Speakers"]
        private var changed: (@MainActor (MacVoiceAudio.DeviceKind) -> Void)?
        private(set) var starts = 0
        private(set) var stops = 0
        var isListening: Bool { changed != nil }

        func hasDefaultInput() -> Bool { hasInput }
        func startListening(_ changed: @escaping @MainActor (MacVoiceAudio.DeviceKind) -> Void) {
            starts += 1
            self.changed = changed
        }
        func stopListening() {
            stops += 1
            changed = nil
        }
        func defaultDeviceName(_ kind: MacVoiceAudio.DeviceKind) -> String? { names[kind] }
        func change(_ kind: MacVoiceAudio.DeviceKind) { changed?(kind) }
    }

    // MARK: routeDescription

    func testTheRouteNamesTheDefaultDevices() {
        let hal = FakeHAL()
        let voice = MacVoiceAudio(hal: hal, after: { _, _ in }, report: { _ in })
        XCTAssertEqual(voice.routeDescription, MacAudioRoute(input: "MacBook Pro Microphone", output: "MacBook Pro Speakers"))
        XCTAssertEqual(voice.routeDescription.summary, "Microphone: MacBook Pro Microphone. Output: MacBook Pro Speakers.")
        XCTAssertEqual(hal.starts, 0, "reading the names listens to nothing")

        hal.names[.output] = "AirPods Pro"
        XCTAssertEqual(voice.routeDescription.outputText, "AirPods Pro", "read fresh each time")

        hal.hasInput = false
        XCTAssertNil(voice.routeDescription.input, "no default input: no microphone, whatever a name says")
        XCTAssertEqual(voice.routeDescription.inputText, MacAudioRoute.noInput)

        hal.names = [.output: "  "]
        hal.hasInput = true
        XCTAssertEqual(voice.routeDescription, MacAudioRoute(input: nil, output: nil), "a blank name is none")
        XCTAssertEqual(voice.routeDescription.summary, "Microphone: No microphone. Output: No output device.")
    }

    /// A HAL that reads no names (PR3's fakes) still conforms and has none.
    func testAHALWithoutNamesHasNone() {
        final class Bare: MacAudioHAL {
            func hasDefaultInput() -> Bool { true }
            func startListening(_ changed: @escaping @MainActor (MacVoiceAudio.DeviceKind) -> Void) {}
            func stopListening() {}
        }
        XCTAssertEqual(MacAudioRoute(hal: Bare()), MacAudioRoute(input: nil, output: nil))
    }

    func testTheMonitorFollowsChangesOnlyWhileShown() {
        let hal = FakeHAL()
        let monitor = MacAudioRouteMonitor(hal: hal)
        XCTAssertEqual(monitor.route.inputText, "MacBook Pro Microphone")
        XCTAssertFalse(hal.isListening, "nothing followed before the tab shows")
        monitor.start()
        monitor.start()
        XCTAssertEqual(hal.starts, 1, "one listener")
        hal.names[.input] = "USB Mic"
        hal.change(.input)
        XCTAssertEqual(monitor.route.inputText, "USB Mic")
        monitor.stop()
        XCTAssertFalse(hal.isListening)
        XCTAssertEqual(hal.stops, 1)
        monitor.stop()
        XCTAssertEqual(hal.stops, 1)
    }

    /// The system's HAL answers (any Mac has an output; a Mac mini may have no microphone).
    func testTheSystemHALReadsNamesWithoutListening() {
        let hal = CoreAudioHAL()
        let route = MacAudioRoute(hal: hal)
        print("[Settings] Voice devices here: \(route.summary)")
        if let output = route.output { XCTAssertFalse(output.isEmpty) }
    }

    // MARK: Sound while another app is in front

    func testTheSoundPolicy() {
        XCTAssertTrue(MacSoundPolicy.mayPlay(away: false, appActive: true, playsWhenInactive: false))
        XCTAssertTrue(MacSoundPolicy.mayPlay(away: false, appActive: false, playsWhenInactive: true), "the default: kept")
        XCTAssertFalse(MacSoundPolicy.mayPlay(away: false, appActive: false, playsWhenInactive: false))
        XCTAssertFalse(MacSoundPolicy.mayPlay(away: true, appActive: true, playsWhenInactive: true), "asleep or locked: silent")
        XCTAssertFalse(MacSoundPolicy.mayPlay(away: true, appActive: false, playsWhenInactive: true))
    }

    func testTheTuneStopsAndResumesWithTheAppOnlyWhenSoundsAreKeptToIt() {
        var keepsSounds = true
        let posts = NotificationCenter()
        let presence = MacPresence(workspace: NotificationCenter(), distributed: NotificationCenter(), posts: posts,
                                   application: NotificationCenter(), now: { 0 }, napAllowed: { false }, probe: {},
                                   playsSoundsWhenInactive: { keepsSounds })
        var heard: [Notification.Name] = []
        var tokens: [NSObjectProtocol] = []
        for name in AppPresence.resignActiveNotifications + [AppPresence.becomeActiveNotification] {
            tokens.append(posts.addObserver(forName: name, object: nil, queue: nil) { n in
                MainActor.assumeIsolated { heard.append(n.name) }
            })
        }
        defer { tokens.forEach { posts.removeObserver($0) } }

        presence.handleActivation(active: false)
        presence.handleActivation(active: true)
        XCTAssertEqual(heard, [], "the default: losing focus never stops a sound")

        keepsSounds = false
        presence.handleActivation(active: false)
        presence.handleActivation(active: true)
        XCTAssertEqual(heard, [MacPresence.soundsPausedNotification, MacPresence.soundsResumedNotification])

        // the Mac away and back: the tune's own notifications, resumed with the return
        heard = []
        presence.handle(.screenLocked)
        presence.handleActivation(active: false)
        XCTAssertEqual(heard, [MacPresence.wentAwayNotification], "away: no second pause")
        presence.handle(.screenUnlocked)
        XCTAssertEqual(heard, [MacPresence.wentAwayNotification, MacPresence.soundsResumedNotification])
    }

    // MARK: The hover raise's setting

    func testTheHoverRaiseCanBeTurnedOff() throws {
        let size = CGSize(width: 1180, height: 820)
        OpponentHandNode.avatarLoader = StubAvatarLoader()
        let window = TestWindow(size: size)
        let view = SKView(frame: window.bounds)
        window.add(view)
        window.show()
        defer {
            view.presentScene(nil)
            view.removeFromSuperview()
            window.hide()
        }
        let h = ReplayHarness()
        let scene = GameSKScene(size: size)
        scene.animator = InstantAnimator()
        scene.configure(gameState: h.store, actions: h.actions)
        view.presentScene(scene)
        h.store.apply(.snapshot(try T.snapshot("trick-mid-lead3"), .rejoin, hints: nil))
        let hand = try XCTUnwrap(TableRenderModel(h.store.state).hand)
        let legal = try XCTUnwrap(hand.cards.first { hand.legalIds.contains($0.id) })
        XCTAssertTrue(scene.handNode.isPlayable(legal.id))

        scene.handNode.hoverLiftsOverride = false
        scene.handNode.setHovered(legal.id)
        XCTAssertEqual(scene.handNode.hoveredCardId, legal.id, "still the hovered card (the cursor, a click)")
        XCTAssertEqual(scene.handNode.raisedIds, [], "off: the card stays down")
        scene.handNode.setHovered(nil)

        scene.handNode.hoverLiftsOverride = true
        scene.handNode.setHovered(legal.id)
        XCTAssertEqual(scene.handNode.raisedIds, [legal.id], "on: raised")
    }

    // MARK: The window's tabs

    /// Each tab lays out with the app's state objects (signed out and in) and is drawn to a PNG.
    func testEveryTabRenders() throws {
        let graph = AppGraph()
        let folder = ProcessInfo.processInfo.environment["BAB_SETTINGS_SHEET"] ?? NSTemporaryDirectory()
        try FileManager.default.createDirectory(atPath: folder, withIntermediateDirectories: true)
        func render<V: View>(_ name: String, _ view: V, size: CGSize) throws {
            let window = TestWindow(size: size)
            defer { window.hide() }
            window.host(view.frame(width: size.width, height: size.height).inject(graph).environment(\.horizontalSizeClass, .regular).preferredColorScheme(.dark))
            window.show()
            window.layout()
            RunLoop.main.run(until: Date().addingTimeInterval(0.3))
            let image = window.snapshot()
            XCTAssertEqual(image.width, Int(size.width * window.scale), name)
            let png = try XCTUnwrap(PlatformImage(cgImage: image, scale: window.scale).pngData())
            let url = URL(fileURLWithPath: folder).appendingPathComponent("mac-settings-\(name).png")
            try png.write(to: url)
            print("[Settings] \(name) -> \(url.path)")
        }
        for pane in MacSettingsView.Pane.allCases where pane != .account && pane != .profile {
            let view: AnyView
            switch pane {
            case .table: view = AnyView(TableSettingsTab())
            case .sound: view = AnyView(SoundVoiceSettingsTab())
            case .notifications: view = AnyView(NotificationsSettingsTab())
            default:
                #if DEBUG
                view = AnyView(AdvancedSettingsTab())
                #else
                continue
                #endif
            }
            try render(pane.rawValue, view, size: pane.size)
        }
        try render("profile-signedOut", ProfileSettingsTab(), size: MacSettingsView.Pane.profile.size)
        try render("account-signedOut", AccountSettingsTab(), size: MacSettingsView.Pane.account.size)
        graph.authState.username = "zoe"
        graph.authState.isAuthenticated = true
        defer {
            graph.authState.username = ""
            graph.authState.isAuthenticated = false
        }
        try render("profile", ProfileSettingsTab(), size: MacSettingsView.Pane.profile.size)
        try render("account", AccountSettingsTab(), size: MacSettingsView.Pane.account.size)
        // at a seated table: Sign Out and Delete Account off, with the reason
        graph.appState.screen = .game
        defer { graph.appState.screen = .signIn }
        try render("account-atTable", AccountSettingsTab(), size: MacSettingsView.Pane.account.size)
        try render("window", MacSettingsView(), size: CGSize(width: 620, height: 720))
    }

    /// Five panes that each say one thing (owner 2026-12-18), in this order, under monochrome
    /// outline symbols; the window has no tint of the app's own, so the selected toolbar item and
    /// the controls take the system's accent colour.
    func testThePanesTheirOrderAndTheirSymbols() throws {
        var panes = MacSettingsView.Pane.allCases
        #if DEBUG
        XCTAssertEqual(panes.removeLast(), .advanced, "Advanced stays last, in Debug builds only")
        #endif
        XCTAssertEqual(panes, [.profile, .account, .table, .sound, .notifications])
        XCTAssertEqual(panes.map(\.title), ["Profile", "Account", "Table", "Sound & Voice", "Notifications"])
        XCTAssertEqual(panes.map(\.symbol), ["person.crop.circle", "key", "suit.spade", "speaker.wave.2", "bell"])
        for pane in MacSettingsView.Pane.allCases {
            XCTAssertNotNil(NSImage(systemSymbolName: pane.symbol, accessibilityDescription: nil), pane.symbol)
            XCTAssertFalse(pane.symbol.hasSuffix(".fill"), "\(pane.symbol): outlines, as the system's Settings toolbars")
        }
        let window = try String(contentsOfFile: Self.source("BABOnline/Views/Settings/MacSettingsView+macOS.swift"), encoding: .utf8)
        XCTAssertFalse(window.contains(".tint("), "no tint: the system's accent colour")
        XCTAssertFalse(window.contains("Theme.primary"))
        // nor on the shared sound rows: the felt's tint is iOS's
        let sheet = try String(contentsOfFile: Self.source("BABOnline/Views/MainRoom/AccountSettingsView.swift"), encoding: .utf8)
        let rows = try XCTUnwrap(sheet.components(separatedBy: "struct SoundVolumeRows: View").last?
            .components(separatedBy: "enum SoundCopy").first)
        for felt in ["Theme.primary", "Theme.text", ".tint("] {
            XCTAssertFalse(rows.contains(felt), "SoundVolumeRows has no \(felt): feltControl / feltDim are iOS's")
        }
        // every pane is a grouped Form of system controls
        for file in ["TableSettingsTab", "VoiceSettingsTab", "NotificationsSettingsTab", "AccountPane"] {
            let src = try String(contentsOfFile: Self.source("BABOnline/Views/Settings/\(file)+macOS.swift"), encoding: .utf8)
            XCTAssertTrue(src.contains(".formStyle(.grouped)"), file)
            for chrome in ["Theme.surface", "Theme.background", "Theme.primary", "BABTextFieldStyle", "primaryButtonStyle"] {
                XCTAssertFalse(src.contains(chrome), "\(file): no \(chrome)")
            }
        }
    }

    /// The remembered pane (`macSettingsPane`): the names the window has always written still
    /// read, the Voice pane's reads as Sound & Voice (where its rows are), and an unknown one is
    /// nil, so `@AppStorage` falls back to its default.
    func testAnOlderStoredPaneStillOpensTheRightPane() {
        typealias Pane = MacSettingsView.Pane
        XCTAssertEqual(Pane(rawValue: "account"), .account)
        XCTAssertEqual(Pane(rawValue: "sound"), .sound)
        XCTAssertEqual(Pane(rawValue: "table"), .table)
        XCTAssertEqual(Pane(rawValue: "voice"), .sound, "the Voice pane is part of Sound & Voice")
        XCTAssertNil(Pane(rawValue: "nonsense"))
        for pane in Pane.allCases {
            XCTAssertEqual(Pane(rawValue: pane.rawValue), pane, "\(pane) round-trips")
        }
        XCTAssertEqual(Pane.sound.rawValue, "sound", "never written back as voice")
        XCTAssertEqual(Pane.profile.rawValue, "profile")
        XCTAssertEqual(Pane.notifications.rawValue, "notifications")
    }

    /// The words that moved keep their wording: the sound switch has one name on every client,
    /// the Voice chat section's footer is the old Devices footer and Muting paragraph, and both
    /// notification switches share one refused line.
    func testThePanesWords() throws {
        XCTAssertEqual(SoundCopy.switchName, "Table sounds")
        XCTAssertTrue(SoundSettingsCopy.footer.hasPrefix("Card, turn and trick sounds, and the bid clock's tune."))
        XCTAssertTrue(SoundSettingsCopy.footer.hasSuffix("The Mac's sleep and screen lock always silence them."))
        XCTAssertEqual(VoiceSettingsCopy.devices, "Voice uses the devices chosen in System Settings > Sound, and follows a change during a call.")
        XCTAssertTrue(VoiceSettingsCopy.muting.hasPrefix("Voice starts muted."))
        let soundVoice = try String(contentsOfFile: Self.source("BABOnline/Views/Settings/VoiceSettingsTab+macOS.swift"), encoding: .utf8)
        XCTAssertTrue(soundVoice.contains("Text(\"Sound\")") && soundVoice.contains("Text(\"Voice chat\")"), "the pane's two headings")
        // the Profile header's drop ring follows the system accent, as the rest of the window
        let drop = try String(contentsOfFile: Self.source("BABOnline/Views/Settings/OwnPictureImport+macOS.swift"), encoding: .utf8)
        XCTAssertTrue(drop.contains(".strokeBorder(Color.accentColor, lineWidth: 2)"))
        XCTAssertFalse(drop.contains("Theme.primary"))
        XCTAssertEqual(NotificationSettingsCopy.denied, "Notifications are off for BAB Online.")
        XCTAssertFalse(NotificationSettingsCopy.showsDenied(turn: false, newGames: false))
        XCTAssertTrue(NotificationSettingsCopy.showsDenied(turn: true, newGames: false))
        XCTAssertTrue(NotificationSettingsCopy.showsDenied(turn: false, newGames: true))
        XCTAssertTrue(NotificationSettingsCopy.showsDenied(turn: true, newGames: true))
        let pane = try String(contentsOfFile: Self.source("BABOnline/Views/Settings/NotificationsSettingsTab+macOS.swift"), encoding: .utf8)
        XCTAssertEqual(pane.components(separatedBy: "Open System Settings").count - 1, 1, "one refused line with one link")
        XCTAssertEqual(pane.components(separatedBy: "\"settings.notifyDenied\"").count - 1, 1)
        XCTAssertFalse(pane.contains("settings.newGamePushDenied"), "no second line for the same permission")
        // Table keeps Cards only
        let table = try String(contentsOfFile: Self.source("BABOnline/Views/Settings/TableSettingsTab+macOS.swift"), encoding: .utf8)
        XCTAssertEqual(table.components(separatedBy: "Section {").count - 1, 1, "Cards only")
        for moved in ["settings.bounceOnTurn", "settings.notifyOnTurn", "settings.newGamePush"] {
            XCTAssertFalse(table.contains(moved), moved)
            XCTAssertTrue(pane.contains("\"\(moved)\""), moved)
        }
    }

    // MARK: Notifications: New games (game notifications)

    /// A notification center that answers as told (no system prompt).
    private final class PushCenterStub: PushCenter {
        var grants: Bool
        init(grants: Bool) { self.grants = grants }
        func authorization() async -> PushAuthorization { grants ? .authorized : .denied }
        func requestAuthorization() async -> Bool { grants }
        func registerForRemoteNotifications() {}
    }

    /// The pane's switches (AppKit's, under SwiftUI's Toggles), top to bottom, with their frames in
    /// the window's content (top-left origin).
    private func switches(in root: NSView) -> [(on: Bool, frame: CGRect)] {
        func walk(_ v: NSView) -> [NSSwitch] { ((v as? NSSwitch).map { [$0] } ?? []) + v.subviews.flatMap(walk) }
        let content = root.window?.contentView ?? root
        return walk(root).map { sw -> (on: Bool, frame: CGRect) in
            var f = sw.convert(sw.bounds, to: content)
            if !content.isFlipped { f.origin.y = content.bounds.height - f.maxY }
            return (sw.state == .on, f)
        }.sorted { $0.frame.minY < $1.frame.minY }
    }

    /// Pixels of the error red (`Theme.error`, the refused line) in `image` below `y` (points from the top).
    private func errorRedPixels(_ image: CGImage, below y: CGFloat, scale: CGFloat) -> Int {
        let w = image.width, h = image.height
        var px = [UInt8](repeating: 0, count: w * h * 4)
        let ctx = CGContext(data: &px, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4,
                            space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        ctx.draw(image, in: CGRect(x: 0, y: 0, width: w, height: h))
        var n = 0
        for row in Int(y * scale)..<h {
            for col in 0..<w {
                let i = (row * w + col) * 4
                let r = Int(px[i]), g = Int(px[i + 1]), b = Int(px[i + 2])
                if r > 150, r - g > 70, r - b > 70 { n += 1 }
            }
        }
        return n
    }

    /// Settings > Notifications' New games section, off, on and refused, in the pane's own size:
    /// its switch is the pane's last (on only when on) and inside the window, and the one refused
    /// line (the error red) shows at the top of the pane, above every switch, only when refused
    /// (the pane fits its sections with it). PNGs as `testEveryTabRenders`.
    func testTheNewGamesSectionInTheNotificationsPane() throws {
        let graph = AppGraph()
        let folder = ProcessInfo.processInfo.environment["BAB_SETTINGS_SHEET"] ?? NSTemporaryDirectory()
        try FileManager.default.createDirectory(atPath: folder, withIntermediateDirectories: true)
        let suite = "MacNewGamesSection-\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let size = MacSettingsView.Pane.notifications.size

        for state in ["off", "on", "denied"] {
            defaults.removePersistentDomain(forName: suite)
            let push = GamePushSettings(defaults: defaults, center: PushCenterStub(grants: state != "denied"))
            push.send = { _ in }
            push.sessionReady = { false }
            if state != "off" {
                var done = false
                Task { @MainActor in
                    await push.set(true)
                    done = true
                }
                let deadline = Date().addingTimeInterval(5)
                while !done, Date() < deadline { RunLoop.main.run(until: Date().addingTimeInterval(0.02)) }
            }
            XCTAssertEqual(push.isOn, state == "on", state)
            XCTAssertEqual(push.denied, state == "denied", state)

            let window = TestWindow(size: size)
            defer { window.hide() }
            let root = window.host(NotificationsSettingsTab(push: push).frame(width: size.width, height: size.height)
                .inject(graph).preferredColorScheme(.dark))
            window.show()
            window.layout()
            RunLoop.main.run(until: Date().addingTimeInterval(0.4))
            window.layout()

            let image = window.snapshot()
            let png = try XCTUnwrap(PlatformImage(cgImage: image, scale: window.scale).pngData())
            let url = URL(fileURLWithPath: folder).appendingPathComponent("mac-settings-notifications-newGames-\(state).png")
            try png.write(to: url)
            print("[Settings] notifications New games \(state) -> \(url.path)")

            // Dock bounce, turn notifications, new games
            let found = switches(in: root)
            XCTAssertEqual(found.count, 3, "\(state): the pane's switches")
            let newGames = try XCTUnwrap(found.last, state)
            XCTAssertEqual(newGames.on, state == "on", "\(state): the New games switch")
            let bounds = CGRect(origin: .zero, size: size)
            XCTAssertTrue(bounds.contains(newGames.frame), "\(state): the switch at \(newGames.frame) is outside the pane")
            let first = try XCTUnwrap(found.first, state)
            let red = errorRedPixels(image, below: 0, scale: window.scale)
            if state == "denied" {
                XCTAssertGreaterThan(red, 200, "the refused line shows")
                XCTAssertEqual(errorRedPixels(image, below: first.frame.minY, scale: window.scale), 0,
                               "once, above every switch: one line for the one permission")
            } else {
                XCTAssertEqual(red, 0, "\(state): no refused line")
            }
        }
    }

    /// The pane's accessibility element with `identifier` (SwiftUI's Form draws its buttons and
    /// texts itself, no NSButton: found the way VoiceOver and the UI tests find them).
    private func axElement(_ identifier: String, in root: NSView) -> NSAccessibilityProtocol? {
        var seen = Set<ObjectIdentifier>()
        func walk(_ element: Any, depth: Int) -> NSAccessibilityProtocol? {
            guard depth < 40, let e = element as? NSAccessibilityProtocol & NSObject,
                  seen.insert(ObjectIdentifier(e)).inserted else { return nil }
            if e.accessibilityIdentifier() == identifier { return e }
            for child in e.accessibilityChildren() ?? [] {
                if let found = walk(child, depth: depth + 1) { return found }
            }
            return nil
        }
        return walk(root, depth: 0)
    }

    /// "Send Test Notification" in the New games section: a native button (an enabled accessibility
    /// button, as the UI tests see it) under the switch, only while the switch is on on a server
    /// that answers testPush; a press through the button sends this Mac's token and the answer is
    /// the row's secondary text. Every state in the pane's own size (PNGs as above, for a look only).
    func testTheTestNotificationRowInTheNotificationsPane() throws {
        let graph = AppGraph()
        let folder = ProcessInfo.processInfo.environment["BAB_SETTINGS_SHEET"] ?? NSTemporaryDirectory()
        try FileManager.default.createDirectory(atPath: folder, withIntermediateDirectories: true)
        let suite = "MacTestPushRow-\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let size = MacSettingsView.Pane.notifications.size
        func spin(until done: () -> Bool) {
            let deadline = Date().addingTimeInterval(5)
            while !done(), Date() < deadline { RunLoop.main.run(until: Date().addingTimeInterval(0.02)) }
        }

        for state in ["oldServer", "ready", "sent", "refused"] {
            defaults.removePersistentDomain(forName: suite)
            let push = GamePushSettings(defaults: defaults, center: PushCenterStub(grants: true))
            var tests: [[String: Any]] = []
            push.send = { _ in }
            push.sendTest = { tests.append($0) }
            push.announce = { _ in }
            push.sessionReady = { true }
            var on = false
            Task { @MainActor in
                await push.set(true)
                on = true
            }
            spin { on }
            push.registered(hexToken: "ab01ff")
            push.acknowledged(state == "oldServer" ? ["on": true] : ["on": true, "caps": ["testPush"]])
            XCTAssertEqual(push.showsTestButton, state != "oldServer", state)

            let window = TestWindow(size: size)
            defer { window.hide() }
            let root = window.host(NotificationsSettingsTab(push: push).frame(width: size.width, height: size.height)
                .inject(graph).preferredColorScheme(.dark))
            window.show()
            func settle() {
                window.layout()
                RunLoop.main.run(until: Date().addingTimeInterval(0.4))
                window.layout()
            }
            settle()

            let toggles = switches(in: root)
            XCTAssertEqual(toggles.count, 3, "\(state): the pane's switches")
            let newGames = try XCTUnwrap(toggles.last, state)
            XCTAssertTrue(CGRect(origin: .zero, size: size).contains(newGames.frame), "\(state): the switch is inside the pane")
            let button = axElement("settings.testPush", in: root)
            if state == "oldServer" {
                XCTAssertNil(button, "an older server: no button")
            } else {
                let button = try XCTUnwrap(button, "\(state): the button")
                XCTAssertEqual(button.accessibilityRole(), .button, state)
                XCTAssertTrue(button.isAccessibilityEnabled(), "\(state): enabled")
                XCTAssertEqual(button.accessibilityLabel(), NotificationSettingsCopy.testButton, state)
                // under the switch: screen coordinates go up, the pane's go down
                let switchOnScreen = window.window.convertToScreen(CGRect(x: newGames.frame.minX, y: size.height - newGames.frame.maxY,
                                                                          width: newGames.frame.width, height: newGames.frame.height))
                XCTAssertLessThan(button.accessibilityFrame().maxY, switchOnScreen.minY + 1, "\(state): under the switch")
                if state == "sent" || state == "refused" {
                    // the press goes through the button
                    XCTAssertTrue(button.accessibilityPerformPress(), state)
                    spin { !tests.isEmpty }
                    XCTAssertEqual(tests.count, 1, state)
                    XCTAssertEqual(tests.first?["token"] as? String, "ab01ff", state)
                    XCTAssertTrue(push.testing, state)
                    let id = try XCTUnwrap(tests.first?["id"] as? Int, state)
                    push.testAnswered(state == "sent"
                        ? ["result": "tried", "devices": [["platform": "macos", "environment": "sandbox", "outcome": "sent"]], "id": id]
                        : ["result": "tried", "devices": [["platform": "macos", "outcome": "rejected", "reason": "BadDeviceToken", "removed": true]], "id": id])
                    let expected: GamePushTestResult = state == "sent" ? .sent : .refused("BadDeviceToken")
                    XCTAssertEqual(push.testResult, expected, state)
                    XCTAssertFalse(push.testing, state)
                    settle()
                    let line = try XCTUnwrap(axElement("settings.testPushResult", in: root), "\(state): the answer")
                    let words = GamePushCopy.result(expected, device: .mac)
                    XCTAssertTrue([line.accessibilityLabel(), line.accessibilityValue() as? String].contains(words),
                                  "\(state): \(String(describing: line.accessibilityLabel()))")
                } else {
                    XCTAssertNil(axElement("settings.testPushResult", in: root), "no answer before a press")
                }
            }

            let image = window.snapshot()
            let png = try XCTUnwrap(PlatformImage(cgImage: image, scale: window.scale).pngData())
            let url = URL(fileURLWithPath: folder).appendingPathComponent("mac-settings-notifications-testPush-\(state).png")
            try png.write(to: url)
            print("[Settings] notifications test row \(state) -> \(url.path)")
        }
    }

    // MARK: Account: leaving only through the Leave flow

    /// Cmd-, opens Settings on any screen: Sign Out and Delete Account work only from the main
    /// room (the iOS sheet's only screen); in a lobby or at a seat they would leave without the
    /// Leave flow's question, so they are off with the reason. The iOS sheet is never blocked.
    func testSignOutAndDeleteWaitForTheMainRoomInTheSettingsWindow() {
        for screen in [AppState.Screen.mainRoom, .signIn, .register] {
            XCTAssertNil(AccountActionsRule.blockedReason(inSettingsWindow: true, screen: screen), "\(screen)")
        }
        XCTAssertEqual(AccountActionsRule.blockedReason(inSettingsWindow: true, screen: .game),
                       "Leave the game to sign out or delete your account.")
        XCTAssertEqual(AccountActionsRule.blockedReason(inSettingsWindow: true, screen: .gameLobby),
                       "Leave the lobby to sign out or delete your account.")
        XCTAssertEqual(AccountActionsRule.blockedReason(inSettingsWindow: true, screen: .tournamentLobby),
                       "Leave the tournament to sign out or delete your account.")
        for screen in [AppState.Screen.mainRoom, .gameLobby, .tournamentLobby, .game] {
            XCTAssertNil(AccountActionsRule.blockedReason(inSettingsWindow: false, screen: screen), "the iOS sheet: \(screen)")
        }
    }

    /// The Settings window's panes show no Safety alert of their own and never clear the
    /// feedback when they go (the main window's surfaces show it: one alert, not two), read from
    /// the checkout as a view's alert binding is not reachable from a test. The iOS sheet, which
    /// does both, is iOS's alone: it is never built in the Settings window.
    func testTheSettingsWindowLeavesSafetyFeedbackToTheMainWindow() throws {
        let src = try String(contentsOfFile: Self.source("BABOnline/Views/MainRoom/AccountSettingsView.swift"), encoding: .utf8)
        XCTAssertTrue(src.contains("#if os(iOS)\n/// The gear's sheet"), "the sheet is compiled for iOS only")
        XCTAssertFalse(src.contains("inSettingsWindow = "), "no Settings-window mode of the iOS sheet")
        for file in ["AccountPane", "MacSettingsView", "TableSettingsTab", "VoiceSettingsTab", "NotificationsSettingsTab"] {
            let pane = try String(contentsOfFile: Self.source("BABOnline/Views/Settings/\(file)+macOS.swift"), encoding: .utf8)
            XCTAssertFalse(pane.contains("feedbackMessage"), file)
            XCTAssertFalse(pane.contains("AccountSettingsView("), file)
        }
    }

    // MARK: The main room's gear (Mac PR4b)

    /// The gear selects Profile before it opens Settings (the pane is remembered, so Settings
    /// could otherwise come up on Sound & Voice or Table): `select` writes the pane's raw value
    /// under the key the window's `@AppStorage` reads.
    func testTheGearSelectsTheProfilePane() {
        let defaults = UserDefaults.standard, key = MacSettingsView.paneKey
        XCTAssertEqual(key, "macSettingsPane", "the key PR4's window already remembers its tab under")
        let stored = defaults.object(forKey: key)
        defer { defaults.set(stored, forKey: key) }
        MacSettingsView.select(.sound)
        XCTAssertEqual(defaults.string(forKey: key), "sound")
        MacSettingsView.select(.profile)
        XCTAssertEqual(defaults.string(forKey: key), "profile")
    }

    /// A Settings window already open switches to the tab `select` writes: an `@AppStorage` on
    /// the same key, laid out in a window, follows the write from outside the view.
    func testAnOpenSettingsWindowFollowsTheSelection() {
        let defaults = UserDefaults.standard, key = MacSettingsView.paneKey
        let stored = defaults.object(forKey: key)
        defer { defaults.set(stored, forKey: key) }
        MacSettingsView.select(.table)
        let seen = PaneBox()
        let window = TestWindow(size: CGSize(width: 200, height: 100))
        defer { window.hide() }
        window.host(PaneProbe(box: seen).frame(width: 200, height: 100))
        window.show()
        window.layout()
        func settle() { RunLoop.main.run(until: Date().addingTimeInterval(0.3)); window.layout() }
        settle()
        XCTAssertEqual(seen.pane, .table, "the remembered tab")
        MacSettingsView.select(.profile)
        settle()
        XCTAssertEqual(seen.pane, .profile, "the open window follows the gear's selection")
        // a pane stored by an older build (the Voice pane) shows Sound & Voice
        defaults.set("voice", forKey: key)
        settle()
        XCTAssertEqual(seen.pane, .sound, "an old stored Voice pane opens Sound & Voice")
    }

    final class PaneBox { var pane: MacSettingsView.Pane? }

    /// Reads the pane as MacSettingsView does and reports each value it draws.
    private struct PaneProbe: View {
        let box: PaneBox
        @AppStorage(MacSettingsView.paneKey) private var pane: MacSettingsView.Pane = .profile

        var body: some View {
            box.pane = pane
            return Text(pane.title)
        }
    }

    /// The main room's toolbar as AppKit builds it (Mac PR4b): MainRoomView in a titled window
    /// whose hosting controller bridges its toolbar as the app's scene does, the items read from
    /// the window's NSToolbar. Leading (navigational): New Game and the trophy; trailing: the
    /// count, Admin only for an admin, the gear, then the chat toggle after a space; none once
    /// the screen is no longer the main room (ContentView's crossfade). The whole window, title
    /// bar included, is drawn to `mac-mainroom-toolbar(-admin).png` in `BAB_SETTINGS_SHEET`.
    func testTheMainRoomToolbarHoldsItsControls() throws {
        let graph = AppGraph()
        graph.appState.screen = .mainRoom
        graph.mainRoomState.onlineCount = 7
        defer {
            graph.appState.screen = .signIn
            graph.authState.isAdmin = false
            graph.mainRoomState.onlineCount = 0
        }
        let size = CGSize(width: 960, height: 640)
        let window = NSWindow(contentRect: CGRect(origin: TestWindow.offscreenOrigin, size: size),
                              styleMask: [.titled, .closable, .resizable, .miniaturizable, .fullSizeContentView],
                              backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.animationBehavior = .none
        window.toolbarStyle = .unified
        window.title = "BAB Online"
        let vc = NSHostingController(rootView: MainRoomView().inject(graph).preferredColorScheme(.dark))
        vc.sceneBridgingOptions = [.toolbars]
        window.contentViewController = vc
        window.setContentSize(size)
        window.setFrameOrigin(TestWindow.offscreenOrigin)
        window.orderFrontRegardless()
        defer { window.orderOut(nil) }
        func items() -> [NSToolbarItem] {
            RunLoop.main.run(until: Date().addingTimeInterval(0.4))
            vc.view.layoutSubtreeIfNeeded()
            return window.toolbar?.items ?? []
        }
        func labels() -> [String] {
            items().map { $0.itemIdentifier == .space ? "space" : $0.itemIdentifier == .flexibleSpace ? "flexible" : $0.label }
        }
        let folder = ProcessInfo.processInfo.environment["BAB_SETTINGS_SHEET"] ?? NSTemporaryDirectory()
        func draw(_ name: String) throws {
            guard let frame = window.contentView?.superview else { return }
            frame.layoutSubtreeIfNeeded()
            guard let rep = frame.bitmapImageRepForCachingDisplay(in: frame.bounds) else { return }
            frame.cacheDisplay(in: frame.bounds, to: rep)
            let url = URL(fileURLWithPath: folder).appendingPathComponent("mac-mainroom-\(name).png")
            try rep.representation(using: .png, properties: [:])?.write(to: url)
            print("[Toolbar] \(name) -> \(url.path)")
        }
        try FileManager.default.createDirectory(atPath: folder, withIntermediateDirectories: true)
        let closedKey = "macMainRoomInspectorClosed", wasClosed = UserDefaults.standard.object(forKey: closedKey)
        defer { UserDefaults.standard.set(wasClosed, forKey: closedKey) }
        UserDefaults.standard.set(false, forKey: closedKey)

        // the flexible gap holds the trailing group right once the window's title is gone (MacAppCommands)
        XCTAssertEqual(labels(), ["New Game", "Leaderboard", "flexible", "7 online", "Account settings", "space", "Hide Chat"])
        XCTAssertEqual(items().map(\.isNavigational), [true, true, false, false, false, false, false],
                       "New Game and the trophy lead (the navigation placement)")
        try draw("toolbar")
        graph.authState.isAdmin = true
        XCTAssertEqual(labels(), ["New Game", "Leaderboard", "flexible", "7 online", "Admin", "Account settings", "space", "Hide Chat"],
                       "an admin's shield before the gear")
        try draw("toolbar-admin")
        graph.mainRoomState.onlineCount = 12
        XCTAssertEqual(labels()[3], "12 online", "the count follows the room")
        UserDefaults.standard.set(true, forKey: closedKey)
        XCTAssertEqual(labels().last, "Show Chat")
        graph.appState.screen = .gameLobby
        XCTAssertEqual(labels(), [], "the main room's items go with the screen")
    }

    /// The main room's controls on the Mac (read from the checkout: the window toolbar is the
    /// scene's, which the offscreen window cannot show): one toolbar builder, gated on the main
    /// room, holds New Game and the trophy (MainRoomControls), the count, Admin, the gear and the
    /// chat toggle, with the ids the UI tests read; the content has no header row; every gear
    /// calls `openAccount`, which on the Mac selects Account and opens Settings; the Account
    /// sheet and its state are iOS's only; Settings > Account has no Admin row.
    func testTheMainRoomGearOpensSettingsAndItsControlsAreTheToolbars() throws {
        let src = try String(contentsOfFile: Self.source("BABOnline/Views/MainRoom/MainRoomView.swift"), encoding: .utf8)
        func count(_ s: String) -> Int { src.components(separatedBy: s).count - 1 }
        // the toolbar: one builder, only while the main room is the screen
        XCTAssertEqual(count(".toolbar { macToolbar }"), 1)
        XCTAssertTrue(src.contains("private var macToolbar: some ToolbarContent {\n        if appState.screen == .mainRoom {"))
        XCTAssertTrue(src.contains("ToolbarItemGroup(placement: .navigation) {\n                ForEach(MainRoomControls.items"))
        for id in ["mainRoom.online", "mainRoom.admin", "mainRoom.settings", "mainRoom.inspector"] {
            XCTAssertTrue(src.contains("accessibilityIdentifier(\"\(id)\")"), id)
        }
        let builder = try XCTUnwrap(src.components(separatedBy: "private var macToolbar").last?
            .components(separatedBy: "private func macToolbarControl").first)
        let order = ["mainRoom.online", "mainRoom.admin", "mainRoom.settings", "inspectorToggle"]
            .map { builder.range(of: $0)?.lowerBound }
        XCTAssertFalse(order.contains(nil), "\(order)")
        XCTAssertEqual(order.compactMap { $0 }, order.compactMap { $0 }.sorted(), "count, Admin, gear, then the chat toggle")
        let control = try XCTUnwrap(src.components(separatedBy: "private func macToolbarControl").last?
            .components(separatedBy: "/// The inspector shows").first)
        XCTAssertTrue(control.contains(".labelStyle(.titleAndIcon)"), "New Game and the trophy keep their words")
        XCTAssertTrue(control.contains(".foregroundStyle(color(item, in: .header))"), "in the header's tints")
        XCTAssertTrue(control.contains("Menu { newGameChoices }"), "New Game is the spade menu, Tournament among its choices")
        XCTAssertEqual(control.components(separatedBy: ".controlTraits(item)").count - 1, 2, "each with its hint, id and session gate")
        for word in ["\"Tournament\"", "\"Stats\"", "avatar", "Avatar"] {
            XCTAssertFalse(builder.contains(word), "no \(word) in the toolbar: one action = one icon")
        }
        // the content: the lobby list alone, no header row
        XCTAssertTrue(src.contains("#if os(macOS)\n            // the lobby list fills the window under its toolbar"))
        XCTAssertTrue(src.contains("            LobbyListView()\n"), "the Mac's room is the lobby list alone")
        // laid out in place, never animated (the screen change's 0.3 s grew the empty room's suits
        // out of the window's corner, owner 2026-12-05), then iOS's branch
        XCTAssertTrue(src.contains("                .transaction { $0.animation = nil }\n            #else"))
        // the gears
        XCTAssertEqual(count("Button(action: openAccount)"), 3, "the header's, the Duo bar's and the toolbar's")
        XCTAssertEqual(count("showAccountSettings = true"), 1, "only openAccount's iOS half")
        XCTAssertTrue(src.contains("#if os(macOS)\n        MacSettingsView.select(.profile)\n        openSettings()\n        #else\n        showAccountSettings = true"))
        XCTAssertTrue(src.contains("#if os(iOS)\n        // the Settings sheet"), "the Settings sheet is iOS's")
        XCTAssertTrue(src.contains("#if os(iOS)\n    @State private var showAccountSettings = false\n    #endif"))
        // the shield is the one Admin entry on every platform: the sheet opens no panel
        XCTAssertFalse(src.contains("openAdminAfterAccount"))
        XCTAssertTrue(src.contains("            AccountSettingsView()\n"), "the sheet takes no Admin action")
        let sheet = try String(contentsOfFile: Self.source("BABOnline/Views/MainRoom/AccountSettingsView.swift"), encoding: .utf8)
        XCTAssertFalse(sheet.contains("account.admin"), "no Admin row in the iOS sheet")
        XCTAssertFalse(sheet.contains("openAdmin"))
        // nor in the Settings window
        let settings = try String(contentsOfFile: Self.source("BABOnline/Views/Settings/MacSettingsView+macOS.swift"), encoding: .utf8)
        XCTAssertTrue(settings.contains("            ProfilePane()"), "the Mac's own grouped Forms (AccountPane+macOS)")
        XCTAssertTrue(settings.contains("            AccountPane()"))
        XCTAssertFalse(settings.contains("AccountSettingsView("), "the iOS sheet is never a Settings pane")
        XCTAssertFalse(settings.contains("openAdmin"), "no Admin row in Settings")
    }

    private static func source(_ path: String) -> String {
        URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .deletingLastPathComponent().appendingPathComponent(path).path
    }
}
#endif
