#if os(macOS)
import AppKit

/// The macOS app's delegate (BABOnlineApp's `@NSApplicationDelegateAdaptor`; iOS has
/// AppDelegate). One socket and one `SocketService.shared` per process mean one window, so the
/// window is the app: closing it quits.
@MainActor
final class MacAppDelegate: NSObject, NSApplicationDelegate {
    /// A hosted unit-test run (the test host never takes focus, a Dock slot or a window).
    nonisolated static var underXCTest: Bool {
        ProcessInfo.processInfo.environment["XCTestConfigurationFilePath"] != nil
    }

    func applicationWillFinishLaunching(_ notification: Notification) {
        if Self.underXCTest { NSApp.setActivationPolicy(.accessory) }
    }

    /// Closing the window quits, except in a hosted test run: there is no main window then, and
    /// the windows the unit tests put views in (TestWindow) must not end the run when they go.
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { !Self.underXCTest }

    func applicationSupportsSecureRestorableState(_ app: NSApplication) -> Bool { true }

    /// Quitting: the SFU room's sfuLeave goes out first (best effort, as iOS's willTerminate), so
    /// the room drops my track at once. The seated Exit flow on Cmd-Q comes with the Mac's input.
    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        VoiceChatManager.shared.appWillTerminate()
        return .terminateNow
    }
}

/// The main window's sizes (plan §3.1 / §3.6).
enum MacWindow {
    /// The iPad Air 11 landscape pane the table's tests already pin.
    static let standardSize = CGSize(width: 1180, height: 820)
    /// The smallest content: the table runs at zoom 1 there, the iPad split-view layout.
    static let minSize = CGSize(width: 960, height: 640)

    /// The size a new window opens at. DEBUG: `-uiWindowSize <w>x<h>` (with
    /// `-ApplePersistenceIgnoreState YES`, so no saved frame wins), never below `minSize`.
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
