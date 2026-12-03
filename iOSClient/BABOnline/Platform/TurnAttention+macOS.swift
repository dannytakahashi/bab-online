#if os(macOS)
import AppKit

extension TurnAttention {
    /// The Dock icon bounces once (informational), cancelled when the app activates; nothing in
    /// a hosted unit-test run (an accessory test host, no Dock icon).
    static var platformOutput: Output {
        guard ProcessInfo.processInfo.environment["XCTestConfigurationFilePath"] == nil else { return .none }
        return Output(isActive: { NSApp.isActive },
                      request: { NSApp.requestUserAttention(.informationalRequest) },
                      cancel: { NSApp.cancelUserAttentionRequest($0) })
    }

    static func observeActivation(_ activated: @escaping @MainActor () -> Void) {
        _ = NotificationCenter.default.addObserver(forName: NSApplication.didBecomeActiveNotification, object: nil,
                                                   queue: .main) { _ in
            MainActor.assumeIsolated { activated() }
        }
    }
}
#endif
