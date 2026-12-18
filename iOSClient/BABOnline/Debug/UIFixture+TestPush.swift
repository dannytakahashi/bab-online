#if DEBUG
import Foundation

/// "Send a test notification" in fixture mode (no socket): `-uiTestPush <answer>` turns the game
/// notifications switch on for the launch (a fake token, a server that answers testPush) and
/// answers each press 0.6 s later, as the server would, with `answer`: `sent`, `noDevice`,
/// `rejected` (BadDeviceToken), `failed` (timeout), `off`, `notConfigured`, `limit` or `silent`
/// (never answers: the timeout, shortened to 3 s). The system's permission is granted (with it
/// off the sheet turns the switch off, so the button never shows: NewGamePushTests covers the
/// check). Each press shows in "fixture.sent" as `testPush`.
extension UIFixture {
    static let testPushAnswer: String? = isActive ? UserDefaults.standard.string(forKey: "uiTestPush") : nil

    /// A notification center that has granted the permission (no system prompt).
    private final class FixtureCenter: PushCenter {
        func authorization() async -> PushAuthorization { .authorized }
        func requestAuthorization() async -> Bool { true }
        func registerForRemoteNotifications() {}
    }

    @MainActor
    static func seedTestPush(_ push: GamePushSettings) {
        guard let answer = testPushAnswer else { return }
        push.center = FixtureCenter()
        push.seedForFixture(token: String(repeating: "ab", count: 32))
        push.sessionReady = { true }
        push.send = { _ in }
        if answer == "silent" { push.testTimeout = 3 }
        push.sendTest = { [weak push] _ in
            noteTestPush()
            guard answer != "silent" else { return }
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) { push?.testAnswered(testPushReply(answer)) }
        }
    }

    /// The server's testPushResult for `answer` (contract s2c testPushResult).
    @MainActor
    static func testPushReply(_ answer: String) -> [String: Any] {
        func tried(_ device: [String: Any]) -> [String: Any] {
            ["result": "tried", "devices": [["platform": GamePushSettings.platform, "environment": "sandbox"].merging(device) { $1 }]]
        }
        switch answer {
        case "sent": return tried(["outcome": "sent"])
        case "rejected": return tried(["outcome": "rejected", "reason": "BadDeviceToken", "removed": true])
        case "failed": return tried(["outcome": "failed", "reason": "timeout"])
        case "noDevice", "off", "notConfigured": return ["result": answer]
        case "limit": return ["result": "refused", "refused": "Try again in a minute"]
        default: return ["result": "refused", "refused": "Try again later"]
        }
    }

    private static func noteTestPush() {
        DispatchQueue.main.async {
            let probe = TableDebugProbe.shared
            probe.sent = probe.sent == "-" ? "testPush" : probe.sent + "|testPush"
        }
    }
}
#endif
