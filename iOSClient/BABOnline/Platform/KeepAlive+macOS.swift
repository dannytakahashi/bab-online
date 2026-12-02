#if os(macOS)
import Foundation

typealias PlatformKeepAlive = InertKeepAlive

/// macOS has no background time limit, so there is nothing to hold: `begin` never starts one
/// (SocketService then neither logs one nor arms `-keepAliveLimit`), and a foreground is never
/// "within the keep-alive" by this (AppPresence+macOS decides that from how long it was away).
final class InertKeepAlive: KeepAlive {
    var isActive: Bool { false }
    var token: Int { 0 }
    func begin(expired: @escaping () -> Void) -> Bool { false }
    func end() -> Bool { false }
}
#endif
