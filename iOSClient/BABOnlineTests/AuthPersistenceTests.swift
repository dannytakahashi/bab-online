#if os(macOS)
import XCTest
import Security
@testable import BAB_Online

/// "Stay signed in" on the Mac: AuthState keeps the username and the session token in the data
/// protection keychain (`AuthState.keychainQuery`), a new AuthState reads them back, and a
/// sign-out clears them. Whatever this host had saved is put back afterwards. macOS only: an
/// unsigned iOS simulator build (CODE_SIGNING_ALLOWED=NO, as the agents' and CI's runs) saves
/// nothing either (both of these failed there, 2026-12-02), so on iOS the same check would need
/// a signed host too.
final class AuthPersistenceTests: XCTestCase {
    private var saved: (username: String, token: String)?

    override func setUpWithError() throws {
        try super.setUpWithError()
        // The data protection keychain answers errSecMissingEntitlement (-34018) to a process
        // without a keychain-access-groups / application-identifier entitlement: an unsigned or
        // ad-hoc signed test host (CODE_SIGNING_ALLOWED=NO, CI) has none, and an ad-hoc signature
        // cannot carry one (it needs a team's provisioning). The app then signs in without
        // staying signed in (iOSClient/CLAUDE.md, "macOS app"). A development-signed host runs this.
        let status = Self.probeDataProtectionKeychain()
        if status == errSecMissingEntitlement {
            throw XCTSkip("macOS: this test host is not signed with a team, so the data protection keychain refuses it (errSecMissingEntitlement, -34018); run it from a development-signed build")
        }
        XCTAssertEqual(status, errSecSuccess, "the keychain probe")
        let before = AuthState()
        saved = (before.username, before.sessionToken)
    }

    override func tearDown() {
        let auth = AuthState()
        if let saved, !saved.username.isEmpty || !saved.token.isEmpty {
            auth.username = saved.username
            auth.sessionToken = saved.token
            auth.saveCredentials()
        } else {
            auth.clearCredentials()
        }
        super.tearDown()
    }

    func testCredentialsSurviveANewAuthStateAndASignOutClearsThem() {
        let auth = AuthState()
        auth.username = "persist-test"
        auth.sessionToken = "token-\(UUID().uuidString)"
        auth.saveCredentials()

        let relaunched = AuthState()
        XCTAssertEqual(relaunched.username, "persist-test")
        XCTAssertEqual(relaunched.sessionToken, auth.sessionToken)
        XCTAssertTrue(relaunched.hasStoredSession)

        relaunched.clearCredentials()
        let afterSignOut = AuthState()
        XCTAssertEqual(afterSignOut.username, "")
        XCTAssertEqual(afterSignOut.sessionToken, "")
        XCTAssertFalse(afterSignOut.hasStoredSession)
    }

    func testANewTokenReplacesTheSavedOne() {
        let auth = AuthState()
        auth.username = "persist-test"
        auth.sessionToken = "first"
        auth.saveCredentials()
        auth.sessionToken = "second"
        auth.saveCredentials()
        XCTAssertEqual(AuthState().sessionToken, "second", "one item per key, never a stale one first")
    }

    /// Adds and deletes a throwaway item in the data protection keychain; its status.
    private static func probeDataProtectionKeychain() -> OSStatus {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: "com.bab-online.auth.probe",
            kSecAttrAccount as String: "probe",
            kSecUseDataProtectionKeychain as String: true,
        ]
        SecItemDelete(query as CFDictionary)
        var add = query
        add[kSecValueData as String] = Data("probe".utf8)
        let status = SecItemAdd(add as CFDictionary, nil)
        SecItemDelete(query as CFDictionary)
        return status
    }
}
#endif
