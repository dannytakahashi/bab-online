import Foundation
import Security

enum GamesWidgetKind {
    /// WidgetKit's name for the widget: widgets already on a Home Screen are lost if it changes.
    static let games = "Games"
}

/// The signed-in session the games widget reads: one keychain item, written by the app, in an
/// access group the two share (docs/claude/ios-widget.md, Credentials). Compiled into both.
struct GamesWidgetSession: Codable, Equatable, Sendable {
    let username: String
    let sessionToken: String
    /// The game server's origin (`ServerConfig.baseURL` of the app that signed in).
    let server: String

    /// `server` when the token may go there: https, or a server on this machine (Debug builds).
    var origin: URL? {
        guard let c = URLComponents(string: server), let host = c.host, !host.isEmpty,
              c.path.isEmpty || c.path == "/", c.query == nil, c.fragment == nil, c.user == nil,
              c.scheme == "https" || (c.scheme == "http" && ["localhost", "127.0.0.1"].contains(host)) else { return nil }
        return c.url
    }

    var isUsable: Bool { !username.isEmpty && !sessionToken.isEmpty && origin != nil }

    static func decode(_ data: Data) -> GamesWidgetSession? {
        guard let session = try? JSONDecoder().decode(Self.self, from: data), session.isUsable else { return nil }
        return session
    }

    func encode() -> Data? { try? JSONEncoder().encode(self) }
}

/// Where the session is kept for the widget.
protocol GamesWidgetSessionStore {
    func read() -> GamesWidgetSessionRead
    /// nil removes it. Failures are silent: the widget then asks for a sign-in.
    func write(_ session: GamesWidgetSession?)
}

enum GamesWidgetSessionRead: Equatable {
    case signedIn(GamesWidgetSession)
    case signedOut
    /// The keychain cannot be read now (before the first unlock after a restart).
    case locked
}

/// The keychain item.
struct GamesWidgetKeychain: GamesWidgetSessionStore {
    /// The entitlement `$(AppIdentifierPrefix)com.bab-online.shared`; the prefix is the team's.
    static let accessGroup = "9SYNY7K2HE.com.bab-online.shared"
    /// Never the app's own service ("com.bab-online.auth"), whose queries name no access group and
    /// would find this item too.
    static let service = "com.bab-online.widget-session"

    /// The containing app's bundle id: a Debug Mac build (`.dev`) and the App Store's app on one
    /// Mac share the access group, and each widget must read its own app's session.
    let app: String

    init(app: String = Self.appBundleID(Bundle.main.bundleIdentifier ?? "")) { self.app = app }

    static func appBundleID(_ bundleID: String) -> String {
        bundleID.hasSuffix(".Widget") ? String(bundleID.dropLast(".Widget".count)) : bundleID
    }

    var query: [String: Any] {
        var query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: Self.service,
            kSecAttrAccount as String: app,
            kSecAttrAccessGroup as String: Self.accessGroup,
        ]
        #if os(macOS)
        query[kSecUseDataProtectionKeychain as String] = true
        #endif
        return query
    }

    func read() -> GamesWidgetSessionRead {
        var query = query
        query[kSecReturnData as String] = true
        query[kSecMatchLimit as String] = kSecMatchLimitOne
        var result: AnyObject?
        switch SecItemCopyMatching(query as CFDictionary, &result) {
        case errSecSuccess: return (result as? Data).flatMap(GamesWidgetSession.decode).map(GamesWidgetSessionRead.signedIn) ?? .signedOut
        case errSecInteractionNotAllowed: return .locked
        default: return .signedOut
        }
    }

    func write(_ session: GamesWidgetSession?) {
        guard let data = session?.encode() else {
            SecItemDelete(query as CFDictionary)
            return
        }
        let values: [String: Any] = [
            kSecValueData as String: data,
            // the widget refreshes while the device is locked; never in a backup or on another device
            kSecAttrAccessible as String: kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly,
        ]
        if SecItemUpdate(query as CFDictionary, values as CFDictionary) == errSecItemNotFound {
            SecItemAdd(query.merging(values) { $1 } as CFDictionary, nil)
        }
    }
}
