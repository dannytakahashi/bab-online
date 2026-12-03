#if os(macOS)
import XCTest
import SwiftUI
import SpriteKit
@testable import BAB_Online

/// The Mac's Settings window and the not-frontmost behaviour (Mac PR4, plan §3.7 / §3.8):
/// Settings > Voice's devices through `routeDescription` and its monitor (a fake HAL: no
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
        for pane in MacSettingsView.Pane.allCases where pane != .account {
            let view: AnyView
            switch pane {
            case .sound: view = AnyView(SoundSettingsTab())
            case .voice: view = AnyView(VoiceSettingsTab())
            case .table: view = AnyView(TableSettingsTab())
            default:
                #if DEBUG
                view = AnyView(AdvancedSettingsTab())
                #else
                continue
                #endif
            }
            try render(pane.rawValue, view, size: pane.size)
        }
        try render("account-signedOut", AccountSettingsTab(), size: MacSettingsView.Pane.account.size)
        graph.authState.username = "zoe"
        graph.authState.isAuthenticated = true
        defer {
            graph.authState.username = ""
            graph.authState.isAuthenticated = false
        }
        try render("account", AccountSettingsTab(), size: MacSettingsView.Pane.account.size)
        // at a seated table: Sign Out and Delete Account off, with the reason
        graph.appState.screen = .game
        defer { graph.appState.screen = .signIn }
        try render("account-atTable", AccountSettingsTab(), size: MacSettingsView.Pane.account.size)
        try render("window", MacSettingsView(), size: CGSize(width: 620, height: 720))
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

    /// The Settings window's Account tab shows no Safety alert of its own and never clears the
    /// feedback when it goes (the main window's surfaces show it: one alert, not two), read from
    /// the checkout as the view's alert binding is not reachable from a test.
    func testTheSettingsAccountTabLeavesSafetyFeedbackToTheMainWindow() throws {
        let src = try String(contentsOfFile: Self.source("BABOnline/Views/MainRoom/AccountSettingsView.swift"), encoding: .utf8)
        XCTAssertTrue(src.contains("get: { !inSettingsWindow && safetyState.feedbackMessage != nil }"))
        XCTAssertTrue(src.contains("if !inSettingsWindow { safetyState.feedbackMessage = nil }"))
        XCTAssertFalse(src.contains("\n            safetyState.feedbackMessage = nil\n            asTypedRetry.clear()"),
                       "onDisappear clears the feedback only outside the Settings window")
    }

    private static func source(_ path: String) -> String {
        URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .deletingLastPathComponent().appendingPathComponent(path).path
    }
}
#endif
