import SwiftUI

/// The sign-in screen in the web's look (SignIn.js; AuthChrome.swift): the night card room,
/// the logo with a phrase, and a card with Username, Password, Sign In, "New user?" and
/// Create Account.
struct SignInView: View {
    @EnvironmentObject var appState: AppState
    @EnvironmentObject var authState: AuthState
    @EnvironmentObject var socketService: SocketService

    @State private var username = ""
    @State private var password = ""
    @State private var isLoading = false
    /// The sign-in with the password exactly as typed, sent once if the trimmed one is refused
    /// as a wrong password (PasswordEntry, AsTypedRetry).
    @State private var asTypedRetry = AsTypedRetry<SignInRequest>()
    @State private var attempt = 0
    /// One phrase per screen, as the web picks one when its screen is made.
    @State private var phrase = SplashPhrases.random()
    #if os(macOS)
    /// The screen's focus (AuthField's macOS note: never a FocusState there).
    @State private var focus: Field?
    #else
    @FocusState private var focus: Field?
    #endif

    private enum Field { case username, password }

    var body: some View {
        AuthScreen(phrase: phrase) {
            AuthCard {
                // Connection status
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
                          onReturn: { returnKey(in: .username) }, onFilled: afterUsernameFill)
                    .submitLabel(.next)
                    .onSubmit(toPassword)

                AuthField(label: "Password", text: $password, secure: true, contentType: .password, focus: $focus, field: .password,
                          onReturn: { returnKey(in: .password) })
                    .submitLabel(.go)
                    .onSubmit(submit)

                if let error = authState.error {
                    Text(error)
                        .font(.caption)
                        .foregroundColor(Theme.error)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }

                #if os(macOS)
                // the system's buttons (audit 2026-12-04, item 5): Sign In the blue default
                // button (Return), Create Account a link beside "New user?", as a Mac sign-in
                MacAuthDefaultButton(title: "Sign In", isLoading: isLoading, action: submit)
                    .disabled(!canSignIn)

                HStack(spacing: 4) {
                    Text("New user?")
                        .foregroundStyle(.secondary)
                    // a button to VoiceOver and the UI tests (`app.buttons`), as before
                    MacAuthLinkButton(title: "Create Account") { appState.screen = .register }
                }
                .padding(.top, Theme.Space.s1)
                #else
                Button(action: signIn) {
                    HStack(spacing: Theme.Space.s2) {
                        if isLoading {
                            ProgressView()
                                .tint(Theme.buttonForeground)
                                .scaleEffect(0.8)
                        }
                        Text("Sign In")
                    }
                }
                .buttonStyle(AuthButtonStyle(kind: .primary))
                .disabled(!canSignIn)

                AuthDivider(text: "New user?")

                Button("Create Account") { appState.screen = .register }
                    .buttonStyle(AuthButtonStyle(kind: .secondary))
                #endif
            }
        }
        .onAppear {
            // Pre-fill from Keychain
            if !authState.username.isEmpty {
                username = authState.username
            }
            authState.error = nil
            #if os(macOS)
            // the cursor where the typing starts: Password under a remembered username, else
            // Username. Read from the source, not `username`: a @State written in this closure
            // can still read its old (empty) value here, which put the cursor in Username (VM
            // run 2026-12-04). Set on the next turn (a FocusState set before the fields are up
            // is dropped) and whatever the focus is by then: nobody has clicked yet, and AppKit's
            // or SwiftUI's own first pick (Username, the first key view) must not win.
            let first = MacAuthKeys.firstFocus(username: firstFocusUsername, usernameField: Field.username, passwordField: .password)
            DispatchQueue.main.async { focus = first }
            #endif
        }
        .onChange(of: authState.error) { _, error in
            // the trimmed password was refused and the typed one had a space at an edge: an
            // account made before 1.2.2 may have it in its password, so that one goes once
            // (only for the wrong-password reply: a throttle or any other refusal is shown)
            guard error != nil, let again = asTypedRetry.resend(afterRefusal: error, wrongPassword: PasswordEntry.signInRefused) else { return }
            authState.error = nil
            AuthEmitter.signIn(username: again.username, password: again.password)
        }
        .onDisappear { asTypedRetry.clear() }
    }

    /// The username the screen opens with: the remembered one (Keychain), else what the field
    /// already holds.
    private var firstFocusUsername: String { authState.username.isEmpty ? username : authState.username }

    /// Return / Next in Username.
    private func toPassword() { focus = .password }

    /// Return / Go in Password; the Mac's Sign In button.
    private func submit() { if canSignIn { signIn() } }

    /// macOS: Return in a field (`MacAuthTextField.onReturn`): signs in from either field when
    /// the form can go, else Username moves on to Password (MacAuthKeys). iOS: the keyboard's
    /// Next / Go run `onSubmit` (toPassword / submit); AuthField ignores `onReturn` there.
    private func returnKey(in field: Field) {
        #if os(macOS)
        switch MacAuthKeys.onReturn(in: field, order: [Field.username, .password], canSubmit: canSignIn) {
        case .submit: signIn()
        case .focus(let next): focus = next
        case .stay: break
        }
        #endif
    }

    /// macOS: AutoFill wrote the username alone (its group worked out from Username's field
    /// editor holds no password: MacAuthTextField): on to an empty Password, where AutoFill's
    /// list comes back with both fields, so picking the login again fills it.
    private func afterUsernameFill() { if password.isEmpty { focus = .password } }

    private var canSignIn: Bool {
        !username.isEmpty && !PasswordEntry.sent(password).isEmpty && socketService.isConnected && !isLoading
    }

    private func signIn() {
        isLoading = true
        authState.error = nil
        attempt += 1
        let sent = attempt, name = username
        asTypedRetry.arm(PasswordEntry.asTypedFallback(password).map { SignInRequest(username: name, password: $0) })
        AuthEmitter.signIn(username: name, password: PasswordEntry.sent(password))

        // Reset loading after timeout (a reply that never came gets no resend later)
        DispatchQueue.main.asyncAfter(deadline: .now() + 5) {
            isLoading = false
            if sent == attempt { asTypedRetry.clear() }
        }
    }
}

// MARK: - Custom TextField Style

/// The chat fields' style (main room, lobbies, the game log). macOS: the system field alone (its
/// own bezel and focus ring; owner 2026-12-03: the box drawn round it read as "a field within a
/// field"), at the large control size.
struct BABTextFieldStyle: TextFieldStyle {
    func _body(configuration: TextField<Self._Label>) -> some View {
        #if os(macOS)
        configuration
            .controlSize(.large)
        #else
        configuration
            .padding(Theme.Space.s3)
            .background(Theme.inputBackground)
            .cornerRadius(Theme.Radius.md)
            .overlay(RoundedRectangle(cornerRadius: Theme.Radius.md).stroke(Theme.inputBorder, lineWidth: 1))
            .foregroundColor(Theme.textPrimary)
        #endif
    }
}
