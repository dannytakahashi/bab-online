import XCTest
#if os(macOS)
import Darwin
#endif

/// macOS XCUITest moves the real cursor and types on the real keyboard, so a UI test runs on the
/// Mac only in BABOnlineUI-macOS.xctestplan, which sets `TEST_RUNNER_BAB_MAC_UI=1`, and only
/// inside a VM (`kern.hv_vmm_present` 1: the tart guest, a GitHub runner), checked here in the
/// test process itself, so the plan picked in Xcode or run by xcodebuild on the owner's Mac skips
/// every class (`iOSClient/scripts/mac-ui-tests.sh` also refuses there; iOSClient/CLAUDE.md,
/// "macOS app"). The one way past the VM check is the script's `--i-am-at-the-keyboard`.
/// Every UI test class's `setUpWithError` calls `try MacUIGuard.require(…)` first
/// (`scripts/check-apple-platform.js` fails on a class without it). On iOS it returns at once.
enum MacUIGuard {
    /// Why a suite (or some of its tests) skips on the Mac for now.
    enum Reason: String {
        /// Tests that click the felt (SpriteKit: seats, cards, bids, the draw). Mac PR3 gave the
        /// felt its mouse input (unit-tested in MacInputTests); these classes are not yet adapted
        /// to it and run in the Mac UI VM.
        case tableInput = "macOS: the felt's mouse input (Mac PR3) is not yet adapted and run in the Mac UI VM"
        /// Tests that only look at the table screen (its chrome, accessibility tree and `table.*`
        /// probes) or click its SwiftUI chrome, not the felt: Mac PR3's table (toolbar, inspector)
        /// is not yet adapted and run in the Mac UI VM.
        case table = "macOS: the game table screen (Mac PR3: toolbar, inspector) is not yet adapted and run in the Mac UI VM; PR2b's Mac UI plan covers the screens around it"
        /// Live voice: on in the Mac app since Mac PR3 (unit-tested in MacVoiceRoutingTests and the
        /// silent-device voice suites), not yet run live in the Mac UI VM. Fixture mode draws the
        /// mic from `-uiVoice` / `-uiSpectatorVoice` instead, so the fixture voice tests do not
        /// use this reason.
        case voice = "macOS: Mac voice (on since Mac PR3) is not yet run live in the Mac UI VM"
        /// Rotation, the Duo's poses and its vertical bar: a Mac window has none of them.
        case device = "macOS: no device rotation, Duo pose or vertical bar on a Mac (window sizes are MacWindowLayoutTests')"
        /// iOS's background (the Home button, the keep-alive, suspension): a hidden Mac window
        /// keeps its socket (MacPresence; sleep and lock are MacPresenceTests').
        case background = "macOS: hiding the window is no background (MacPresence keeps the socket); sleep and lock are MacPresenceTests'"
        /// An iPad page sheet's "everything on screen, unscrolled" check: a Mac sheet is not one.
        case pageSheet = "macOS: no iPad page sheet on the Mac (plan §3.1: the Account sheet becomes Settings, profiles popovers); this checks the iPad's page sheet"
    }

    /// The macOS UI plan's switch: the plan sets `TEST_RUNNER_BAB_MAC_UI=1` in the runner's
    /// environment, and xcodebuild hands a `TEST_RUNNER_BAB_MAC_UI=1` of its own environment to
    /// the runner as `BAB_MAC_UI=1`. Not enough on its own: see `enabled`.
    static var planSwitch: Bool {
        let env = ProcessInfo.processInfo.environment
        return env["TEST_RUNNER_BAB_MAC_UI"] == "1" || env["BAB_MAC_UI"] == "1"
    }

    /// `mac-ui-tests.sh --i-am-at-the-keyboard` exports `TEST_RUNNER_BAB_MAC_UI_AT_KEYBOARD=1`,
    /// which the runner sees as `BAB_MAC_UI_AT_KEYBOARD=1`. No plan sets it.
    static var atTheKeyboard: Bool {
        let env = ProcessInfo.processInfo.environment
        return env["BAB_MAC_UI_AT_KEYBOARD"] == "1" || env["TEST_RUNNER_BAB_MAC_UI_AT_KEYBOARD"] == "1"
    }

    #if os(macOS)
    /// `sysctl kern.hv_vmm_present`: 1 in a virtual machine (a tart guest, a GitHub macOS
    /// runner), 0 on a real Mac. A failed read counts as not a VM.
    static var vmmPresent: Int32 {
        var value: Int32 = 0
        var size = MemoryLayout<Int32>.size
        return sysctlbyname("kern.hv_vmm_present", &value, &size, nil, 0) == 0 ? value : 0
    }
    #endif

    /// Whether a macOS UI test may drive the cursor: the plan's switch AND (a VM, or a run the
    /// owner chose at the keyboard). iOS: the plan's switch alone (never read there).
    static var enabled: Bool {
        #if os(macOS)
        return planSwitch && (vmmPresent == 1 || atTheKeyboard)
        #else
        return planSwitch
        #endif
    }

    /// The whole class: on macOS, skips unless the macOS UI plan runs it in a VM, and then for
    /// `reason` when one is given. iOS: returns at once.
    static func require(_ reason: Reason? = nil) throws {
        #if os(macOS)
        guard planSwitch else {
            throw XCTSkip("macOS: UI tests drive the real cursor and keyboard; they run only in BABOnlineUI-macOS.xctestplan in a VM (TEST_RUNNER_BAB_MAC_UI=1, scripts/mac-ui-tests.sh)")
        }
        guard enabled else {
            throw XCTSkip("macOS: not a VM (kern.hv_vmm_present=\(vmmPresent)); UI tests drive the real cursor and keyboard, so run iOSClient/scripts/mac-ui-tests.sh in the tart VM bab-mac-ui")
        }
        if let reason { throw XCTSkip(reason.rawValue) }
        #endif
    }

    /// Some tests of a class: as `require()`, and on macOS the tests named in `tests` (method
    /// names, "testFoo") skip for `reason`. iOS: returns at once.
    static func require(_ testCase: XCTestCase, _ reason: Reason, for tests: Set<String>) throws {
        try require()
        #if os(macOS)
        if tests.contains(methodName(testCase.name)) { throw XCTSkip(reason.rawValue) }
        #endif
    }

    /// Inside one test, before an iOS device check that macOS would otherwise fall through
    /// (`Fixture.isPad` is false on a Mac): on macOS skips for `reason`. iOS: returns at once.
    static func skipOnMac(_ reason: Reason) throws {
        #if os(macOS)
        throw XCTSkip(reason.rawValue)
        #endif
    }

    /// "-[ProfileUITests testSeatAvatarOpensProfile]" -> "testSeatAvatarOpensProfile".
    static func methodName(_ name: String) -> String {
        let last = name.split(separator: " ").last.map(String.init) ?? name
        return last.hasSuffix("]") ? String(last.dropLast()) : last
    }
}
