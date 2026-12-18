#if os(iOS)
import SwiftUI
import PhotosUI

// The pages the Settings sheet pushes (AccountSettingsView, SettingsPage): Profile, Change
// Password, Blocked Users and Delete Account. A form with a keyboard has its own page, so the
// sheet's list never changes height, and Back is each form's Cancel. Each page owns what it
// typed and clears its result when it goes, so no stale message shows on the way back in.

/// Profile: my picture with Upload Photo and Choose Avatar, then my statistics, tournaments and
/// badges (OwnProfileSections). The rows only set the two bindings; OwnProfileHost on the
/// sheet's stack acts on them.
struct OwnProfilePage: View {
    @Binding var pickedPhoto: PhotosPickerItem?
    @Binding var showsAvatarPicker: Bool

    var body: some View {
        List {
            OwnProfileSections(pickedPhoto: $pickedPhoto, showsAvatarPicker: $showsAvatarPicker)
        }
        .settingsPage("Profile")
    }
}

/// Change Password (changePassword -> changePasswordResponse): the three fields, the rule's
/// problem or the server's answer, then the button. Left with its request still out, it says so
/// (`leftPending`), and the sheet shows the answer over wherever the player went.
struct ChangePasswordPage: View {
    @EnvironmentObject var authState: AuthState
    @EnvironmentObject var socketService: SocketService
    /// The sheet's: true while a request sent from this page is unanswered and the page is gone.
    @Binding var leftPending: Bool

    @State private var currentPassword = ""
    @State private var newPassword = ""
    @State private var newPasswordAgain = ""
    @State private var isChangingPassword = false
    @State private var passwordChangeAttempt = 0
    /// The change with the current password exactly as typed, sent once if the trimmed one is
    /// refused as the wrong current password (PasswordEntry, AsTypedRetry).
    @State private var asTypedRetry = AsTypedRetry<PasswordChangeRequest>()

    var body: some View {
        List {
            Section {
                SecureField("Current password", text: $currentPassword)
                    .textContentType(.password)
                    .foregroundColor(Theme.textPrimary)
                    .accessibilityIdentifier("account.currentPassword")
                SecureField("New password (at least \(PasswordRule.minLength) characters)", text: $newPassword)
                    .textContentType(.newPassword)
                    .foregroundColor(Theme.textPrimary)
                    .accessibilityIdentifier("account.newPassword")
                SecureField("New password again", text: $newPasswordAgain)
                    .textContentType(.newPassword)
                    .foregroundColor(Theme.textPrimary)
                    .accessibilityIdentifier("account.newPasswordAgain")
            } footer: {
                Text("Your other devices will be signed out.")
            }
            .listRowBackground(Theme.surface)

            Section {
                if let problem = PasswordEntry.changeProblem(current: currentPassword, new: newPassword, again: newPasswordAgain) {
                    Text(problem)
                        .font(.caption)
                        .foregroundColor(Theme.error)
                } else if let result = authState.changePasswordResult {
                    Text(result.message)
                        .font(.caption)
                        .foregroundColor(result.success ? Theme.success : Theme.error)
                        .accessibilityIdentifier("account.changePasswordResult")
                }

                Button(action: changePassword) {
                    HStack {
                        if isChangingPassword {
                            ProgressView()
                                .scaleEffect(0.8)
                        }
                        Text("Change Password")
                            .bold()
                    }
                }
                .disabled(isChangingPassword || !socketService.isConnected
                          || !PasswordEntry.canChange(current: currentPassword, new: newPassword, again: newPasswordAgain))
                .accessibilityIdentifier("account.changePasswordSubmit")
            }
            .listRowBackground(Theme.surface)
        }
        .settingsPage("Change Password")
        .onAppear {
            // back on the page: an answer still on its way shows in the row again
            leftPending = false
            authState.changePasswordResult = nil
        }
        .onChange(of: authState.changePasswordResult) { _, result in
            guard let result else { return }
            if !result.success, let again = asTypedRetry.resend(afterRefusal: result.message, wrongPassword: PasswordEntry.wrongCurrentPassword) {
                // the trimmed current password was the wrong one, and the typed one had a
                // space at an edge (an account made before 1.2.2 may have it): that one
                // goes once, with the new password that was sent the first time
                authState.changePasswordResult = nil
                AuthEmitter.changePassword(current: again.current, new: again.new)
                return
            }
            asTypedRetry.clear()
            isChangingPassword = false
            if result.success {
                currentPassword = ""
                newPassword = ""
                newPasswordAgain = ""
            }
            A11y.announce(result.message)
        }
        .onDisappear {
            // Back with the request still out: its answer is the sheet's to show
            leftPending = isChangingPassword
            isChangingPassword = false
            authState.changePasswordResult = nil
            asTypedRetry.clear()
        }
    }

    private func changePassword() {
        isChangingPassword = true
        authState.changePasswordResult = nil
        passwordChangeAttempt += 1
        let attempt = passwordChangeAttempt
        // trimmed like the web's form, so the new password is the one both sign-ins send
        let plan = PasswordChangePlan.make(current: currentPassword, new: newPassword)
        asTypedRetry.arm(plan.fallback)
        AuthEmitter.changePassword(current: plan.first.current, new: plan.first.new)

        // the button must not spin forever if no response arrives
        DispatchQueue.main.asyncAfter(deadline: .now() + 10) {
            guard isChangingPassword, attempt == passwordChangeAttempt else { return }
            isChangingPassword = false
            asTypedRetry.clear()
            authState.changePasswordResult = ChangePasswordResult(success: false, message: "No answer from the server. Try again.")
        }
    }
}

/// Blocked Users: each name with Unblock, or none. An unblock's answer is the sheet's Safety
/// alert (on its stack, so it shows here and after Back).
struct BlockedUsersPage: View {
    @EnvironmentObject var safetyState: SafetyState

    var body: some View {
        List {
            Section {
                if safetyState.blockedUsers.isEmpty {
                    Text("No blocked users")
                        .foregroundColor(Theme.textDim)
                } else {
                    ForEach(safetyState.blockedUsers.sorted(), id: \.self) { username in
                        HStack {
                            Text(username)
                                .foregroundColor(Theme.textPrimary)
                            Spacer()
                            Button("Unblock") {
                                SafetyEmitter.unblockUser(username: username)
                            }
                            .font(.callout.bold())
                            .foregroundColor(Theme.primary)
                            .buttonStyle(.borderless)
                            .accessibilityIdentifier("account.unblock.\(username)")
                        }
                    }
                }
            } footer: {
                Text(SettingsSheetCopy.blockedFooter)
                    .foregroundColor(Theme.textDim)
            }
            .listRowBackground(Theme.surface)
        }
        .settingsPage("Blocked Users")
    }
}

/// Delete Account (App Store Guideline 5.1.1(v)): what it does, the password, then Permanently
/// Delete. A refusal (a wrong password) stays on the page; success signs out (AuthSocketHandler).
struct DeleteAccountPage: View {
    @EnvironmentObject var authState: AuthState

    @State private var deletePassword = ""
    @State private var isDeleting = false

    var body: some View {
        List {
            Section {
                Text("Permanently deletes your account, statistics, and profile. This cannot be undone. Your username stays reserved for 30 days.")
                    .font(.caption)
                    .foregroundColor(Theme.textSecondary)

                SecureField("Confirm password", text: $deletePassword)
                    .textContentType(.password)
                    .foregroundColor(Theme.textPrimary)
                    .accessibilityIdentifier("account.deletePassword")

                if let error = authState.deleteAccountError {
                    Text(error)
                        .font(.caption)
                        .foregroundColor(Theme.error)
                        .accessibilityIdentifier("account.deleteError")
                }
            }
            .listRowBackground(Theme.surface)

            Section {
                Button(role: .destructive, action: deleteAccount) {
                    HStack {
                        if isDeleting {
                            ProgressView()
                                .tint(Theme.error)
                                .scaleEffect(0.8)
                        }
                        Text("Permanently Delete")
                            .bold()
                    }
                }
                .disabled(deletePassword.isEmpty || isDeleting)
                .accessibilityIdentifier("account.deleteConfirm")
            }
            .listRowBackground(Theme.surface)
        }
        .settingsPage("Delete Account")
        .onAppear { authState.deleteAccountError = nil }
        .onChange(of: authState.deleteAccountError) { _, newValue in
            if newValue != nil {
                isDeleting = false
            }
        }
        .onDisappear { authState.deleteAccountError = nil }
    }

    private func deleteAccount() {
        isDeleting = true
        authState.deleteAccountError = nil
        AuthEmitter.deleteAccount(password: deletePassword)

        // Fallback so the button doesn't spin forever if no response arrives
        DispatchQueue.main.asyncAfter(deadline: .now() + 5) {
            isDeleting = false
        }
    }
}

private extension View {
    /// A pushed page of the Settings sheet: the sheet's list look, on the felt, under its title.
    func settingsPage(_ title: String) -> some View {
        groupedInsetList()
            .scrollContentBackground(.hidden)
            .background(Theme.background)
            .navigationTitle(title)
            .inlineNavigationTitle()
    }
}
#endif
