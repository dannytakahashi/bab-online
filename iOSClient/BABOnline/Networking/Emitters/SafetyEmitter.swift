import Foundation

/// Report/block emitters (App Store Guideline 1.2).
enum SafetyEmitter {
    private static var socket: SocketService { .shared }

    /// The Mac: each action's answer belongs to the action (ProfileSheets.actionSent; a profile
    /// that sent it claims it next). iOS has one profile at a time and never claims.
    private static func sent() {
        #if os(macOS)
        ProfileSheets.shared.actionSent()
        #endif
    }

    static func reportUser(username: String, reason: String, context: String? = nil) {
        var payload: [String: Any] = ["username": username, "reason": reason]
        if let context {
            payload["context"] = context
        }
        socket.emit(SocketEvents.Client.reportUser, payload)
        sent()
    }

    static func blockUser(username: String) {
        socket.emit(SocketEvents.Client.blockUser, ["username": username])
        sent()
    }

    static func unblockUser(username: String) {
        socket.emit(SocketEvents.Client.unblockUser, ["username": username])
        sent()
    }
}
