import XCTest
@testable import BAB_Online

/// The Settings sheet (the gear's, iOS; owner 2026-12-18, the account settings pass): its words,
/// and what the views must keep, read from the checkout where a view's wiring is not reachable
/// from a test. Five groups in one order on every client: me, this device, the account, About,
/// leaving. The UI tests (ProfileUITests, SoundToggleUITests, AdminPanelUITests,
/// GameHistoryUITests) drive the screens themselves.
final class SettingsSheetTests: XCTestCase {
    private static let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
    private func source(_ path: String) throws -> String { try String(contentsOf: Self.root.appendingPathComponent(path), encoding: .utf8) }

    func testTheWords() {
        XCTAssertEqual(SettingsSheetCopy.title, "Settings")
        XCTAssertEqual(SettingsSheetCopy.signOutQuestion, "Sign out?")
        XCTAssertEqual(SettingsSheetCopy.profileRow, "Profile, statistics and badges")
        XCTAssertEqual(SettingsSheetCopy.blockedFooter, "You don't see their chat, and they can't see yours.")
        XCTAssertEqual(SettingsSheetCopy.blockedCount(0), "None")
        XCTAssertEqual(SettingsSheetCopy.blockedCount(1), "1")
        XCTAssertEqual(SettingsSheetCopy.blockedCount(12), "12")
        // one name for the sound switch on every client
        XCTAssertEqual(SoundCopy.switchName, "Table sounds")
        XCTAssertEqual(GamePushCopy.toggle, "Notify me when someone starts a game")
        XCTAssertEqual(GamePushCopy.when, "While you're not in BAB Online")
    }

    /// The device group names the device, and says its settings stay on it.
    func testTheDeviceGroupNamesTheDevice() {
        XCTAssertEqual(DeviceSettingsCopy.heading(.phone), "This iPhone")
        XCTAssertEqual(DeviceSettingsCopy.heading(.pad), "This iPad")
        XCTAssertEqual(DeviceSettingsCopy.footer(.phone),
                       "These stay on this iPhone. Your other devices keep their own. The silent switch mutes sounds, except during voice chat.")
        // an iPad has no silent switch, so its footer never names one
        XCTAssertEqual(DeviceSettingsCopy.footer(.pad), "These stay on this iPad. Your other devices keep their own.")
        #if os(iOS)
        // the refused line under the switch (iOS only; the Mac's pane has its one shared line)
        XCTAssertEqual(GamePushCopy.denied, "Allow notifications for BAB Online in Settings.")
        #endif
        // Vibrate on my turn: a phone only, as before
        XCTAssertTrue(HapticSettings.isOffered(on: .phone))
        XCTAssertFalse(HapticSettings.isOffered(on: .pad))
    }

    /// "Send a test notification": its words, one line per answer, naming the device.
    func testTheTestNotificationWords() {
        XCTAssertEqual(GamePushCopy.testButton, "Send a test notification")
        XCTAssertEqual(GamePushCopy.result(.sent, device: .phone), "Sent. It should arrive in a few seconds.")
        XCTAssertEqual(GamePushCopy.result(.notRegistered, device: .phone),
                       "This iPhone isn't registered for notifications yet: turn the switch off and on again.")
        XCTAssertEqual(GamePushCopy.result(.notRegistered, device: .pad),
                       "This iPad isn't registered for notifications yet: turn the switch off and on again.")
        XCTAssertEqual(GamePushCopy.result(.systemOff, device: .phone), "Notifications are off for BAB Online in iOS Settings.")
        XCTAssertEqual(GamePushCopy.result(.systemOff, device: .mac), "Notifications are off for BAB Online in System Settings.")
        XCTAssertEqual(GamePushCopy.result(.alertsOff, device: .phone), "Banners are off for BAB Online in iOS Settings.")
        XCTAssertEqual(GamePushCopy.result(.alertsOff, device: .mac), "Banners are off for BAB Online in System Settings.")
        XCTAssertEqual(GamePushCopy.result(.serviceFailed, device: .phone), "The server couldn't get it to Apple. Try again later.")
        XCTAssertEqual(GamePushCopy.result(.refused("BadDeviceToken"), device: .phone), "Apple refused it (BadDeviceToken).")
        XCTAssertEqual(GamePushCopy.result(.serverOff, device: .phone), "Game notifications are off on the server.")
        for r: GamePushTestResult in [.sent, .notRegistered, .systemOff, .alertsOff, .refused("Unregistered"), .serviceFailed, .noReply, .serverOff,
                                      .notConfigured, .tooSoon, .unavailable] {
            let line = GamePushCopy.result(r, device: .pad)
            XCTAssertFalse(line.contains("\n"), "one line: \(r)")
            XCTAssertTrue(line.hasSuffix("."), line)
        }
    }

    /// The test row sits under the switch, only while the switch is on on a server that answers it.
    func testTheTestRowFollowsTheSwitch() throws {
        let sheet = try source("BABOnline/Views/MainRoom/AccountSettingsView.swift")
        let device = try XCTUnwrap(sheet.components(separatedBy: "struct DeviceSettingsSection: View").dropFirst().first?
            .components(separatedBy: "struct GamePushTestRow: View").first)
        let toggle = try XCTUnwrap(device.range(of: "\"settings.newGamePush\"")).lowerBound
        let row = try XCTUnwrap(device.range(of: "if push.showsTestButton {\n                GamePushTestRow(push: push, device: device)")).lowerBound
        let denied = try XCTUnwrap(device.range(of: "\"settings.newGamePushDenied\"")).lowerBound
        XCTAssertLessThan(toggle, row)
        XCTAssertLessThan(row, denied)
        for id in ["settings.testPush", "settings.testPushResult", "settings.testPushOpenSettings"] {
            XCTAssertTrue(sheet.contains("\"\(id)\""), id)
        }
    }

    /// Only the arrangement changed: every switch keeps its key on the device.
    func testThePreferenceKeysAreUnchanged() throws {
        XCTAssertEqual(SoundPlayer.enabledKey, "soundEnabled")
        XCTAssertEqual(SoundPlayer.volumeKey, "soundVolume")
        XCTAssertEqual(HapticSettings.turnKey, "vibrateOnTurn")
        XCTAssertTrue(try source("BABOnline/State/GamePushSettings.swift").contains("\"newGamePushOn\""))
    }

    /// The top level: five groups in the one order, and nothing else.
    func testTheTopLevelIsFiveGroupsInOrder() throws {
        let sheet = try source("BABOnline/Views/MainRoom/AccountSettingsView.swift")
        let list = try XCTUnwrap(sheet.components(separatedBy: "            List {\n").dropFirst().first?
            .components(separatedBy: "            }\n").first)
        XCTAssertEqual(list.split(whereSeparator: \.isWhitespace).map(String.init),
                       ["meSection", "DeviceSettingsSection()", "accountSection", "aboutSection", "leavingSection"])
        XCTAssertTrue(sheet.contains(".navigationTitle(SettingsSheetCopy.title)"))
        // each row in its group, in order
        let ids = ["account.profile", "account.gameHistory", "settings.vibrateOnTurn", "settings.newGamePush", "settings.newGamePushDenied",
                   "settings.newGamePushOpenSettings", "settings.sound", "settings.soundVolume"]
        for id in ids { XCTAssertTrue(sheet.contains("\"\(id)\""), id) }
        func section(_ name: String) throws -> String {
            try XCTUnwrap(sheet.components(separatedBy: "private var \(name): some View {").dropFirst().first?
                .components(separatedBy: "\n    }\n").first, name)
        }
        let me = try section("meSection")
        XCTAssertLessThan(try XCTUnwrap(me.range(of: "\"account.profile\"")).lowerBound, try XCTUnwrap(me.range(of: "\"account.gameHistory\"")).lowerBound)
        let account = try section("accountSection")
        XCTAssertLessThan(try XCTUnwrap(account.range(of: "\"account.changePassword\"")).lowerBound,
                          try XCTUnwrap(account.range(of: "\"account.blockedUsers\"")).lowerBound)
        XCTAssertTrue(account.contains("Text(\"Account\")"))
        let about = try section("aboutSection")
        XCTAssertTrue(about.contains("Text(\"About\")"))
        XCTAssertTrue(about.contains("https://babonline.io/privacy") && about.contains("https://babonline.io/terms"))
        // leaving, last and apart: Sign Out, then Delete Account
        let leaving = try section("leavingSection")
        XCTAssertLessThan(try XCTUnwrap(leaving.range(of: "\"account.signOut\"")).lowerBound, try XCTUnwrap(leaving.range(of: "\"account.delete\"")).lowerBound)
        // the device's own group: sound and volume, vibrate, then the notification switch
        let device = try XCTUnwrap(sheet.components(separatedBy: "struct DeviceSettingsSection: View").dropFirst().first?
            .components(separatedBy: "\n#endif").first)
        let rows = ["SoundVolumeRows()", "\"settings.vibrateOnTurn\"", "\"settings.newGamePush\"", "\"settings.newGamePushDenied\""]
            .map { device.range(of: $0)?.lowerBound }
        XCTAssertFalse(rows.contains(nil))
        XCTAssertEqual(rows.compactMap { $0 }, rows.compactMap { $0 }.sorted())
        XCTAssertTrue(device.contains("Text(DeviceSettingsCopy.heading(device))"))
        XCTAssertEqual(device.components(separatedBy: "Section {").count - 1, 1, "one group, one footer")
    }

    /// Sign Out asks first (owner 2026-12-18; the Mac already did): the row only raises the
    /// question, and the centred alert's destructive Sign Out is what signs out.
    func testSignOutAsksFirst() throws {
        let sheet = try source("BABOnline/Views/MainRoom/AccountSettingsView.swift")
        XCTAssertTrue(sheet.contains("Button { confirmsSignOut = true } label: {"))
        XCTAssertTrue(sheet.contains(".alert(SettingsSheetCopy.signOutQuestion, isPresented: $confirmsSignOut) {\n"
                                     + "                Button(\"Sign Out\", role: .destructive, action: signOut)\n"
                                     + "                Button(\"Cancel\", role: .cancel) {}"))
        XCTAssertEqual(sheet.components(separatedBy: "action: signOut").count - 1, 1, "the alert's button is the only way to signOut()")
        XCTAssertFalse(sheet.contains("confirmationDialog"), "a centred alert, never an action sheet (the UI rule)")
        // what signing out does is what it did
        for step in ["GamePushSettings.shared.signingOut()", "authState.clearCredentials()", "gameState.reset()", "mainRoomState.reset()",
                     "lobbyState.reset()", "tournamentState.reset()", "safetyState.reset()", "VoiceChatManager.shared.forgetVolumes()",
                     "VoiceChatManager.shared.forgetSessionMute()", "SameRoomSync.shared.reset()", "appState.screen = .signIn",
                     "socketService.forceReconnect()"] {
            XCTAssertTrue(sheet.contains(step), step)
        }
        // and it no longer sits under Choose Avatar
        let profile = try source("BABOnline/Views/Profile/OwnProfileSections.swift")
        XCTAssertFalse(profile.contains("Sign Out"))
        XCTAssertFalse(profile.contains("signOut"))
    }

    /// The shield in the main room is the one Admin entry: the sheet has no row for it.
    func testTheSheetHasNoAdminRow() throws {
        for file in ["BABOnline/Views/MainRoom/AccountSettingsView.swift", "BABOnline/Views/MainRoom/AccountSettingsPages.swift"] {
            let text = try source(file)
            XCTAssertFalse(text.contains("account.admin"), file)
            XCTAssertFalse(text.contains("openAdmin"), file)
            XCTAssertFalse(text.contains("isAdmin"), file)
        }
        XCTAssertEqual(try source("BABOnline/Views/MainRoom/MainRoomView.swift").components(separatedBy: "\"mainRoom.admin\"").count - 1, 4,
                       "the header's, the Duo bar's, the iPad column's and the Mac toolbar's shield")
    }

    /// The forms are pages of their own, with the fields, rules, messages and requests the sheet
    /// had; Back is each form's Cancel, and a page clears its result when it goes.
    func testThePushedPagesKeepTheirFormsAndRules() throws {
        let sheet = try source("BABOnline/Views/MainRoom/AccountSettingsView.swift")
        for page in ["case .profile: OwnProfilePage(", "case .changePassword: ChangePasswordPage(leftPending: $passwordLeftPending)", "case .blockedUsers: BlockedUsersPage()",
                     "case .deleteAccount: DeleteAccountPage()"] {
            XCTAssertTrue(sheet.contains(page), page)
        }
        XCTAssertFalse(sheet.contains("SecureField"), "no form opens in the list")
        // my picture's host is on the stack, alive under every page
        XCTAssertTrue(sheet.contains("        }\n        // on the stack, alive under every page"))
        XCTAssertTrue(sheet.contains(".modifier(OwnProfileHost(pickedPhoto: $pickedPhoto, showsAvatarPicker: $showsAvatarPicker))"))
        // Game History's state is the whole sheet's
        XCTAssertEqual(sheet.components(separatedBy: "GameHistoryState.shared.close()").count - 1, 1)

        let pages = try source("BABOnline/Views/MainRoom/AccountSettingsPages.swift")
        for title in ["\"Profile\"", "\"Change Password\"", "\"Blocked Users\"", "\"Delete Account\""] {
            XCTAssertTrue(pages.contains(".settingsPage(\(title))"), title)
        }
        for id in ["account.currentPassword", "account.newPassword", "account.newPasswordAgain", "account.changePasswordResult",
                   "account.changePasswordSubmit", "account.deletePassword", "account.deleteError", "account.deleteConfirm"] {
            XCTAssertTrue(pages.contains("\"\(id)\""), id)
        }
        for kept in ["PasswordEntry.changeProblem(current: currentPassword, new: newPassword, again: newPasswordAgain)",
                     "PasswordEntry.canChange(current: currentPassword, new: newPassword, again: newPasswordAgain)",
                     "PasswordChangePlan.make(current: currentPassword, new: newPassword)", "asTypedRetry.arm(plan.fallback)",
                     "asTypedRetry.resend(afterRefusal: result.message, wrongPassword: PasswordEntry.wrongCurrentPassword)",
                     "AuthEmitter.changePassword(current: plan.first.current, new: plan.first.new)",
                     "\"No answer from the server. Try again.\"", "\"Your other devices will be signed out.\"",
                     "AuthEmitter.deleteAccount(password: deletePassword)", "SafetyEmitter.unblockUser(username: username)",
                     "\"No blocked users\"", "SettingsSheetCopy.blockedFooter",
                     "Permanently deletes your account, statistics, and profile. This cannot be undone. Your username stays reserved for 30 days."] {
            XCTAssertTrue(pages.contains(kept), kept)
        }
        XCTAssertFalse(pages.contains("Button(\"Cancel\")"), "Back is the Cancel")
        // an unblock's answer is the sheet's alert, on its stack (after the stack's closing brace),
        // so it shows over any page and after Back; no page has one of its own
        XCTAssertEqual(sheet.components(separatedBy: "\"Safety\",").count - 1, 1)
        XCTAssertFalse(pages.contains("\"Safety\""))
        let onStack = try XCTUnwrap(sheet.components(separatedBy: "        // on the stack, alive under every page").dropFirst().first?
            .components(separatedBy: "\n    // MARK: - Groups").first)
        XCTAssertTrue(onStack.contains("\"Safety\","))
        XCTAssertTrue(onStack.contains("get: { safetyState.feedbackMessage != nil }"))
        // Change Password left with its request out: the page says so, and the sheet shows the
        // answer that the page's row no longer can
        XCTAssertTrue(pages.contains("leftPending = isChangingPassword"))
        XCTAssertTrue(pages.contains("leftPending = false\n            authState.changePasswordResult = nil"))
        XCTAssertTrue(onStack.contains("guard passwordLeftPending, let result else { return }\n"
                                       + "            passwordLeftPending = false\n"
                                       + "            latePasswordAnswer = result.message"))
        XCTAssertTrue(onStack.contains("\"Change Password\",\n            isPresented: Binding(\n                get: { latePasswordAnswer != nil }"))
        // and the surfaces under the sheet hold theirs back while it is up (one that presented
        // would take the sheet down)
        XCTAssertTrue(sheet.contains(".onAppear { ProfileSheets.shared.opened(sheetId) }"))
        XCTAssertTrue(sheet.contains("ProfileSheets.shared.closed(sheetId)"))
        XCTAssertFalse(ProfileSheets.surfaceShowsFeedback(isUp: true, owner: nil))
        XCTAssertEqual(pages.components(separatedBy: ".onDisappear").count - 1, 2, "the two forms clear their result on the way out")
        XCTAssertTrue(pages.contains("authState.changePasswordResult = nil\n            asTypedRetry.clear()"))
        XCTAssertTrue(pages.contains(".onDisappear { authState.deleteAccountError = nil }"))
    }
}
