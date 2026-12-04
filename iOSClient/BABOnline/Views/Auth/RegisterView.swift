import SwiftUI

/// The register screen in the web's look (Register.js; AuthChrome.swift): the sign-in's room
/// and logo (no phrase), and a card titled "Create Account" with the three fields, Register,
/// the terms and "Back to Sign In".
struct RegisterView: View {
    @EnvironmentObject var appState: AppState
    @EnvironmentObject var authState: AuthState
    @EnvironmentObject var socketService: SocketService

    @State private var username = ""
    @State private var password = ""
    @State private var confirmPassword = ""
    @State private var isLoading = false
    #if os(macOS)
    /// The screen's focus (AuthField's macOS note: never a FocusState there).
    @State private var focus: Field?
    #else
    @FocusState private var focus: Field?
    #endif

    private enum Field { case username, password, confirm }

    var body: some View {
        AuthScreen {
            AuthCard {
                Text("Create Account")
                    .themeFont(Theme.TypeScale.lg, weight: Theme.Weight.bold, relativeTo: .title3)
                    .foregroundColor(Theme.textPrimary)
                    .multilineTextAlignment(.center)
                    .frame(maxWidth: .infinity)
                    .padding(.bottom, Theme.Space.s1)
                    .accessibilityAddTraits(.isHeader)

                // Connection status (the same as the sign-in's)
                if !socketService.isConnected {
                    HStack(spacing: Theme.Space.s2) {
                        ProgressView()
                            .tint(Theme.warning)
                            .scaleEffect(0.8)
                        Text("Connecting to server...")
                            .font(.caption)
                            .foregroundColor(Theme.warning)
                    }
                    .accessibilityElement(children: .combine)
                }

                AuthField(label: "Username", text: $username, contentType: .username, focus: $focus, field: .username,
                          onReturn: { returnKey(in: .username) }, onEscape: back)
                    .submitLabel(.next)
                    .onSubmit(toPassword)

                AuthField(label: "Password", text: $password, secure: true, contentType: .newPassword, focus: $focus, field: .password,
                          onReturn: { returnKey(in: .password) }, onEscape: back)
                    .submitLabel(.next)
                    .onSubmit(toConfirm)

                AuthField(label: "Confirm Password", text: $confirmPassword, secure: true, contentType: .newPassword,
                          focus: $focus, field: .confirm, onReturn: { returnKey(in: .confirm) }, onEscape: back)
                    .submitLabel(.go)
                    .onSubmit(submit)

                if let error = authState.error {
                    Text(error)
                        .font(.caption)
                        .foregroundColor(Theme.error)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }

                // the server's rule for new passwords (8-100); hidden until something is typed
                if !password.isEmpty, let problem = PasswordRule.newPasswordProblem(password) {
                    Text(problem)
                        .font(.caption)
                        .foregroundColor(Theme.error)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .accessibilityIdentifier("register.passwordRule")
                }

                if !confirmPassword.isEmpty && password != confirmPassword {
                    Text("Passwords do not match")
                        .font(.caption)
                        .foregroundColor(Theme.error)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }

                #if os(macOS)
                // the system's default button (audit 2026-12-04, item 5): Return registers
                MacAuthDefaultButton(title: "Register", isLoading: isLoading, action: submit)
                    .disabled(!canRegister)
                #else
                Button(action: signUp) {
                    HStack(spacing: Theme.Space.s2) {
                        if isLoading {
                            ProgressView()
                                .tint(Theme.buttonForeground)
                                .scaleEffect(0.8)
                        }
                        Text("Register")
                    }
                }
                .buttonStyle(AuthButtonStyle(kind: .primary))
                .disabled(!canRegister)
                #endif

                Text(.init("By creating an account you agree to the [Terms of Use](https://babonline.io/terms) — zero tolerance for abusive content."))
                    .themeFont(Theme.TypeScale.xs, relativeTo: .caption)
                    .foregroundColor(Theme.Auth.dividerText)
                    .tint(Theme.Auth.link)
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity)

                #if os(macOS)
                // a link, as the sign-in's Create Account; Esc is its cancel action (the fields'
                // own Esc goes to `back` as well: `onEscape`)
                // a button to VoiceOver and the UI tests (`app.buttons`), as before
                MacAuthLinkButton(title: "Back to Sign In", action: back)
                    .keyboardShortcut(.cancelAction)
                #else
                Button("Back to Sign In") { appState.screen = .signIn }
                    .buttonStyle(AuthButtonStyle(kind: .ghost))
                #endif
            }
        }
        .onAppear {
            authState.error = nil
            #if os(macOS)
            // the cursor in Username (next turn: once the fields are up and in the window)
            DispatchQueue.main.async { focus = .username }
            #endif
        }
    }

    /// Back to the sign-in: the Mac's Back to Sign In and Esc in any field.
    private func back() { appState.screen = .signIn }

    /// macOS: Return in a field (`MacAuthTextField.onReturn`): registers from any field when the
    /// form can go, else moves on to the next field (MacAuthKeys). iOS: the keyboard's Next / Go
    /// run `onSubmit` (toPassword / toConfirm / submit); AuthField ignores `onReturn` there.
    private func returnKey(in field: Field) {
        #if os(macOS)
        switch MacAuthKeys.onReturn(in: field, order: [Field.username, .password, .confirm], canSubmit: canRegister) {
        case .submit: signUp()
        case .focus(let next): focus = next
        case .stay: break
        }
        #endif
    }

    /// Return / Next in Username.
    private func toPassword() { focus = .password }

    /// Return / Next in Password.
    private func toConfirm() { focus = .confirm }

    /// Return / Go in Confirm Password; the Mac's Register button.
    private func submit() { if canRegister { signUp() } }

    private var canRegister: Bool {
        // the password as it is sent: without spaces at its edges, like the web's (PasswordEntry)
        !username.isEmpty && !PasswordEntry.sent(password).isEmpty
            && PasswordEntry.sent(password) == PasswordEntry.sent(confirmPassword)
            && PasswordRule.newPasswordProblem(PasswordEntry.sent(password)) == nil
            && socketService.isConnected && !isLoading
    }

    private func signUp() {
        isLoading = true
        authState.error = nil
        AuthEmitter.signUp(username: username, password: PasswordEntry.sent(password))

        DispatchQueue.main.asyncAfter(deadline: .now() + 5) {
            isLoading = false
        }
    }
}
