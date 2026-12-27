import Combine
import Foundation
import Security

/// Authentication state with Keychain persistence.
final class AuthState: ObservableObject {
    @Published var username: String = ""
    @Published var sessionToken: String = ""
    @Published var isAuthenticated: Bool = false
    @Published var error: String?
    @Published var deleteAccountError: String?
    /// A retryable restore failure is being retried with the saved token (AuthSocketHandler):
    /// the connection toast says "Reconnecting...".
    @Published var restoreRetrying = false
    /// One line to show once after a sign-in / restore (the passwordReset notice).
    @Published var accountNotice: String?
    /// The last changePasswordResponse (Settings sheet).
    @Published var changePasswordResult: ChangePasswordResult?
    /// signInResponse / restoreSessionResponse `isAdmin: true`: the main room shows its
    /// Admin entry. Display only, never authority (the server checks every adminRequest
    /// against the database); cleared by a sign-out, forceLogout, a failed restore, a
    /// `forbidden` answer and removing one's own admin.
    @Published var isAdmin = false

    private let keychainService = "com.bab-online.auth"
    private let usernameKey = "username"
    private let sessionTokenKey = "sessionToken"

    /// Whether we have stored credentials that can be used for session restore
    var hasStoredSession: Bool {
        !username.isEmpty && !sessionToken.isEmpty
    }

    /// The games widget's copy of the session (docs/claude/ios-widget.md, Credentials). None in a
    /// hosted test run: a widget on that device would send the server a test's made-up session.
    var widgetSession: GamesWidgetSessionStore? =
        ProcessInfo.processInfo.environment["XCTestConfigurationFilePath"] == nil ? GamesWidgetKeychain() : nil
    /// After that copy was written or removed (`GamesWidgetReloader`).
    let widgetSessionChanged = PassthroughSubject<Void, Never>()

    init() {
        loadCredentials()
    }

    func saveCredentials() {
        saveKeychainItem(key: usernameKey, value: username)
        saveKeychainItem(key: sessionTokenKey, value: sessionToken)
        shareWithWidget()
    }

    /// Gives the games widget this session, or takes it back when there is none. Also after a
    /// restore, which saves nothing: a player signed in since before the widget existed gets it.
    func shareWithWidget() {
        widgetSession?.write(hasStoredSession
            ? GamesWidgetSession(username: username, sessionToken: sessionToken, server: ServerConfig.baseURL) : nil)
        widgetSessionChanged.send()
    }

    func loadCredentials() {
        if let stored = loadKeychainItem(key: usernameKey), !stored.isEmpty {
            self.username = stored
        }
        if let stored = loadKeychainItem(key: sessionTokenKey), !stored.isEmpty {
            self.sessionToken = stored
        }
    }

    func clearCredentials() {
        deleteKeychainItem(key: usernameKey)
        deleteKeychainItem(key: sessionTokenKey)

        username = ""
        sessionToken = ""
        shareWithWidget()
        isAuthenticated = false
        error = nil
        deleteAccountError = nil
        restoreRetrying = false
        accountNotice = nil
        changePasswordResult = nil
        isAdmin = false
    }

    // MARK: - Keychain Helpers

    private func saveKeychainItem(key: String, value: String) {
        guard let data = value.data(using: .utf8) else { return }
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: keychainService,
            kSecAttrAccount as String: key,
        ]
        SecItemDelete(Self.keychainQuery(query) as CFDictionary)

        var addQuery = Self.keychainQuery(query)
        addQuery[kSecValueData as String] = data
        SecItemAdd(addQuery as CFDictionary, nil)
    }

    private func loadKeychainItem(key: String) -> String? {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: keychainService,
            kSecAttrAccount as String: key,
            kSecReturnData as String: true,
            kSecMatchLimit as String: kSecMatchLimitOne,
        ]

        var result: AnyObject?
        let status = SecItemCopyMatching(Self.keychainQuery(query) as CFDictionary, &result)

        if status == errSecSuccess, let data = result as? Data {
            return String(data: data, encoding: .utf8)
        }
        return nil
    }

    private func deleteKeychainItem(key: String) {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: keychainService,
            kSecAttrAccount as String: key,
        ]
        SecItemDelete(Self.keychainQuery(query) as CFDictionary)
    }

    /// `query` as this platform's keychain wants it: unchanged on iOS; on macOS in the data
    /// protection keychain (iOS item semantics, no login-keychain access prompts).
    private static func keychainQuery(_ query: [String: Any]) -> [String: Any] {
        #if os(macOS)
        var query = query
        query[kSecUseDataProtectionKeychain as String] = true
        #endif
        return query
    }
}
