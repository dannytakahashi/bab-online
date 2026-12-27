#if os(macOS)
import AppKit

/// The macOS app's delegate (BABOnlineApp's `@NSApplicationDelegateAdaptor`; iOS has
/// AppDelegate). One socket and one `SocketService.shared` per process mean one window, so the
/// window is the app: closing it quits.
///
/// While I hold a seat, Cmd-Q (`applicationShouldTerminate`) and Cmd-W or the red close button
/// (`windowShouldClose`, through `MacWindowCloseGuard` on the main window) open the in-game
/// Leave (SeatedLeave: the same "Exit game?" sheet and flow as the Exit button): Exit leaves the
/// game, then the app quits / the window closes (which quits); Cancel keeps the window. Off a
/// seat they quit and close as usual. Every quit sends the SFU room's sfuLeave first.
@MainActor
final class MacAppDelegate: NSObject, NSApplicationDelegate {
    /// A hosted unit-test run (the test host never takes focus, a Dock slot or a window).
    nonisolated static var underXCTest: Bool {
        ProcessInfo.processInfo.environment["XCTestConfigurationFilePath"] != nil
    }

    private let seatedLeave: SeatedLeave
    private let terminate: @MainActor () -> Void
    private let leaveVoiceRoom: @MainActor () -> Void
    /// Brings the app and its window forward for the Leave sheet (a Quit from the Dock's menu
    /// while the window is minimized or another app is in front).
    private let reveal: @MainActor () -> Void
    /// The main window is on screen now (not hidden with the app, not in the Dock).
    private let windowShown: @MainActor () -> Bool
    /// Runs its work once the main window is back on screen after `reveal` (or after a short
    /// wait if it never is): activation, unhiding and the Dock's deminiaturize are asynchronous.
    private let whenShown: @MainActor (@escaping @MainActor () -> Void) -> Void
    /// A quit is waiting for the window to come back before it asks (`terminateReply`).
    private var quitWaitsForWindow = false
    /// Exit was answered and the table has gone (or the wait ran out): the next close or quit
    /// goes through without asking.
    private(set) var exitConfirmed = false
    private var windowObservers: [NSObjectProtocol] = []

    /// `terminate`: NSApp.terminate; `leaveVoiceRoom`: the SFU room's sfuLeave before quitting
    /// (MacShellTests inject both).
    init(seatedLeave: SeatedLeave? = nil,
         terminate: @escaping @MainActor () -> Void = { NSApp.terminate(nil) },
         leaveVoiceRoom: @escaping @MainActor () -> Void = { VoiceChatManager.shared.appWillTerminate() },
         reveal: (@MainActor () -> Void)? = nil,
         windowShown: (@MainActor () -> Bool)? = nil,
         whenShown: (@MainActor (@escaping @MainActor () -> Void) -> Void)? = nil) {
        self.seatedLeave = seatedLeave ?? .shared
        self.terminate = terminate
        self.leaveVoiceRoom = leaveVoiceRoom
        self.reveal = reveal ?? { MacAppDelegate.revealMainWindow() }
        self.windowShown = windowShown ?? { MacAppDelegate.mainWindowShown() }
        self.whenShown = whenShown ?? { MacAppDelegate.whenMainWindowShown($0) }
        super.init()
    }

    /// The app's delegate (`@NSApplicationDelegateAdaptor` makes it through `init()`).
    override convenience init() {
        self.init(seatedLeave: nil)
    }

    func applicationWillFinishLaunching(_ notification: Notification) {
        if Self.underXCTest { NSApp.setActivationPolicy(.accessory) }
        // a click on a notification brings the main window forward, out of the Dock too
        else { MacNotificationClicks.shared.install() }
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        guard !Self.underXCTest else { return }
        // the Dock bounce on my turn, cancelled when the app comes to the front
        TurnAttention.shared.start()
        // the main window's close asks while I hold a seat (SwiftUI makes the window after
        // launch, and may make it again: wrapped whenever it becomes main)
        let center = NotificationCenter.default
        // (occlusion: the window shown at launch while the app is still in the background, so a
        // click on its close button before the app is ever active is guarded too)
        for name in [NSWindow.didBecomeMainNotification, NSWindow.didBecomeKeyNotification,
                     NSWindow.didChangeOcclusionStateNotification] {
            windowObservers.append(center.addObserver(forName: name, object: nil, queue: .main) { [weak self] note in
                MainActor.assumeIsolated { self?.guardClose(of: note.object as? NSWindow) }
            })
        }
        for window in NSApp.windows { guardClose(of: window) }
        DispatchQueue.main.async { [weak self] in
            MainActor.assumeIsolated { for window in NSApp.windows { self?.guardClose(of: window) } }
        }
    }

    /// Game notifications: the APNs token (`GamePushSettings`; registered only while
    /// "Notify me when someone starts a game" is on).
    func application(_ application: NSApplication, didRegisterForRemoteNotificationsWithDeviceToken deviceToken: Data) {
        GamePushSettings.shared.registered(token: deviceToken)
    }

    func application(_ application: NSApplication, didFailToRegisterForRemoteNotificationsWithError error: Error) {
        GamePushSettings.shared.registrationFailed(error)
    }

    /// A click on the games widget (`GamesWidgetTaps`; the app opens no other URL).
    func application(_ application: NSApplication, open urls: [URL]) {
        urls.forEach { GamesWidgetTaps.open($0) }
    }

    /// Closing the window quits, except in a hosted test run: there is no main window then, and
    /// the windows the unit tests put views in (TestWindow) must not end the run when they go.
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { !Self.underXCTest }

    func applicationSupportsSecureRestorableState(_ app: NSApplication) -> Bool { true }

    /// Quitting: seated, the Leave first (cancelled now; Exit quits again once the table is
    /// gone); then the SFU room's sfuLeave goes out (best effort, as iOS's willTerminate), so the
    /// room drops my track at once.
    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        terminateReply()
    }

    /// `applicationShouldTerminate`'s answer (MacShellTests call it directly).
    ///
    /// A quit while the window is not on screen (the app hidden with Cmd-H, the window in the
    /// Dock: a Quit from the Dock's menu) brings it back and is cancelled; once the window is
    /// back (`whenShown`) the quit runs again and asks, since the sheet needs a window on screen.
    func terminateReply() -> NSApplication.TerminateReply {
        if !exitConfirmed, seatedLeave.hasTable {
            reveal()
            if !quitWaitsForWindow, !windowShown() {
                quitWaitsForWindow = true
                // the quit again (NSApp.terminate: back here, where the flag skips this wait)
                whenShown { [weak self] in
                    guard let self, self.quitWaitsForWindow else { return }
                    self.terminate()
                }
                return .terminateCancel
            }
            quitWaitsForWindow = false
            if seatedLeave.request({ [weak self] exit in self?.leaveAnswered(exit) { $0.terminate() } }) {
                return .terminateCancel
            }
        }
        quitWaitsForWindow = false
        leaveVoiceRoom()
        return .terminateNow
    }

    /// Cmd-W or the close button on the main window: seated, the Leave first (the window stays;
    /// Exit closes it once the table is gone, and the app quits).
    func shouldClose(_ window: NSWindow) -> Bool {
        if exitConfirmed { return true }
        let asked = seatedLeave.request { [weak self, weak window] exit in
            self?.leaveAnswered(exit) { _ in window?.close() }
        }
        return !asked
    }

    /// The Leave answered: Cancel keeps everything; Exit (its /leave sent) waits for the table to
    /// go, at most `SeatedLeave.leaveWait`, then quits or closes.
    private func leaveAnswered(_ exit: Bool, then finish: @escaping @MainActor (MacAppDelegate) -> Void) {
        guard exit else { return }
        seatedLeave.afterLeaving { [weak self] in
            guard let self else { return }
            self.exitConfirmed = true
            finish(self)
        }
    }

    /// The app in front and its main window out of the Dock, so the Leave sheet is seen.
    static func revealMainWindow() {
        if NSApp.isHidden { NSApp.unhide(nil) }
        NSApp.activate()
        for window in NSApp.windows where MacWindowCloseGuard.isMainWindow(window) && window.isMiniaturized {
            window.deminiaturize(nil)
        }
    }

    /// The main window is on screen: the app not hidden, the window visible and not in the Dock.
    static func mainWindowShown() -> Bool {
        !NSApp.isHidden && NSApp.windows.contains { MacWindowCloseGuard.isMainWindow($0) && $0.isVisible && !$0.isMiniaturized }
    }

    /// How long a quit waits for the window to come back before it asks anyway.
    static let revealWait: TimeInterval = 1.5

    /// `work` on the first main-queue turn the main window is on screen, checked every 50 ms,
    /// at most `revealWait` (then it runs anyway: the Leave answers Cancel with no window).
    static func whenMainWindowShown(_ work: @escaping @MainActor () -> Void) {
        let deadline = Date().addingTimeInterval(revealWait)
        func check() {
            if mainWindowShown() || Date() >= deadline { return work() }
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) { MainActor.assumeIsolated { check() } }
        }
        DispatchQueue.main.async { MainActor.assumeIsolated { check() } }
    }

    /// The main window (SwiftUI's `Window(id: "main")`) gets the close guard in front of its
    /// delegate; any other window (a sheet, a panel, a later Stats window) closes as usual.
    private func guardClose(of window: NSWindow?) {
        guard let window, MacWindowCloseGuard.isMainWindow(window), !(window.delegate is MacWindowCloseGuard) else { return }
        let guarded = MacWindowCloseGuard(inner: window.delegate) { [weak self] in self?.shouldClose($0) ?? true }
        closeGuards[ObjectIdentifier(window)] = guarded
        window.delegate = guarded
        print("[App] Close guard on the main window (\(window.identifier?.rawValue ?? "-"))")
    }

    /// The guards (a window's delegate is weak).
    private var closeGuards: [ObjectIdentifier: MacWindowCloseGuard] = [:]
}

/// Stands in front of a window's own delegate (SwiftUI's): `windowShouldClose` asks `shouldClose`
/// first, then the inner delegate; every other delegate message goes to the inner one unchanged
/// (`responds(to:)` / `forwardingTarget(for:)`), so SwiftUI's window handling is untouched.
final class MacWindowCloseGuard: NSObject, NSWindowDelegate {
    private(set) weak var inner: NSWindowDelegate?
    private let shouldClose: @MainActor (NSWindow) -> Bool

    init(inner: NSWindowDelegate?, shouldClose: @escaping @MainActor (NSWindow) -> Bool) {
        self.inner = inner
        self.shouldClose = shouldClose
    }

    /// The app's one main window: SwiftUI names it after the scene's id ("main").
    static func isMainWindow(_ window: NSWindow) -> Bool {
        guard !(window is NSPanel), window.sheetParent == nil, window.styleMask.contains(.closable) else { return false }
        let id = window.identifier?.rawValue ?? ""
        return id == "main" || id.hasPrefix("main-")
    }

    override func responds(to selector: Selector!) -> Bool {
        super.responds(to: selector) || (inner?.responds(to: selector) ?? false)
    }

    override func forwardingTarget(for selector: Selector!) -> Any? {
        if let inner, inner.responds(to: selector) { return inner }
        return super.forwardingTarget(for: selector)
    }

    func windowShouldClose(_ sender: NSWindow) -> Bool {
        let allowed = MainActor.assumeIsolated { shouldClose(sender) }
        guard allowed else { return false }
        return inner?.windowShouldClose?(sender) ?? true
    }
}

/// The main window's sizes (plan §3.1 / §3.6).
enum MacWindow {
    /// The iPad Air 11 landscape pane the table's tests already pin.
    static let standardSize = CGSize(width: 1180, height: 820)
    /// The smallest content: the table runs at zoom 1 there, the iPad split-view layout.
    static let minSize = CGSize(width: 960, height: 640)

    /// The size a new window opens at. DEBUG: `-uiWindowSize <w>x<h>` (with
    /// `-ApplePersistenceIgnoreState YES`, and MacProbes forgets AppKit's saved frame, so no
    /// earlier launch's frame wins), never below `minSize`.
    static var defaultSize: CGSize {
        #if DEBUG
        if let size = UserDefaults.standard.string(forKey: "uiWindowSize").flatMap(parse) { return size }
        #endif
        return standardSize
    }

    /// "1280x800" -> 1280 x 800, clamped up to `minSize`; nil when it does not read.
    static func parse(_ text: String) -> CGSize? {
        let parts = text.lowercased().split(separator: "x").compactMap { Double($0) }
        guard parts.count == 2, parts.allSatisfy({ $0 > 0 }) else { return nil }
        return CGSize(width: max(parts[0], minSize.width), height: max(parts[1], minSize.height))
    }
}
#endif
