#if os(macOS)
import SwiftUI

/// The Mac's sign-in / register keys (Mac native-design audit 2026-12-04, item 5: "Return should
/// sign in from either field, with Sign In as the blue default button and Esc going back from
/// Register. Put the cursor in the password field when the username is already filled in").
///
/// Return in any field does what the screen's default button does when the form can go (the
/// HIG's default button: Return activates it wherever the keyboard focus is, a text field
/// included, as a Mac sign-in sheet or Mail's account sheet does); when it cannot (an empty
/// field, not connected, a request out), Return moves on to the next field, as iOS's Next key
/// does there, and does nothing in the last one (AppKit's disabled default button ignores it).
/// The field's own Return (`MacAuthTextField.onReturn`) and the button's `.defaultAction`
/// shortcut both lead here, so whichever of them takes the key, one request goes.
enum MacAuthKeys {
    enum Step<Field: Equatable>: Equatable {
        /// The screen's default action (Sign In / Register).
        case submit
        /// Focus moves to this field.
        case focus(Field)
        /// Nothing (the last field with a form that cannot go).
        case stay
    }

    /// Return in `field` of a form whose fields are `order`.
    static func onReturn<Field: Equatable>(in field: Field, order: [Field], canSubmit: Bool) -> Step<Field> {
        if canSubmit { return .submit }
        guard let i = order.firstIndex(of: field), i + 1 < order.count else { return .stay }
        return .focus(order[i + 1])
    }

    /// The sign-in's field with the cursor when it appears: Password when the username is
    /// already there (the remembered last user), Username otherwise.
    static func firstFocus<Field>(username: String, usernameField: Field, passwordField: Field) -> Field {
        username.isEmpty ? usernameField : passwordField
    }
}

/// The screen's default button on the Mac: the system's prominent push button in the accent
/// colour (blue unless the person picked another), full width at the fields' extra large size,
/// Return's `.defaultAction`; a small spinner beside the title while a request is out. The
/// sign-in's Sign In and the register's Register. iOS keeps the kit's AuthButtonStyle.
struct MacAuthDefaultButton: View {
    let title: String
    let isLoading: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 6) {
                if isLoading {
                    ProgressView()
                        .controlSize(.small)
                        .accessibilityHidden(true)
                }
                Text(title)
            }
            .frame(maxWidth: .infinity)
        }
        .buttonStyle(.borderedProminent)
        .controlSize(.extraLarge)
        .keyboardShortcut(.defaultAction)
    }
}
#endif

#if os(macOS)
/// A link-looking button on the Mac sign-in / register (Create Account, Back to Sign In): the
/// link colour and the pointing-hand cursor, but a plain Button, so it stays a button to
/// VoiceOver and the UI tests (`app.buttons`, which the live tests sign up through). SwiftUI's
/// `.buttonStyle(.link)` makes it an AXLink, which `.accessibilityAddTraits(.isButton)` does not
/// change (VM run 2026-12-04: `app.buttons["Create Account"]` matched nothing).
struct MacAuthLinkButton: View {
    let title: String
    let action: () -> Void

    var body: some View {
        Button(title, action: action)
            .buttonStyle(.plain)
            .foregroundStyle(.link)
            .pointerStyle(.link)
    }
}
#endif
