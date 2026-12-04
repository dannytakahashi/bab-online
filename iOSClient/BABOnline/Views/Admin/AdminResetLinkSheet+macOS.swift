#if os(macOS)
import SwiftUI
import AppKit

/// The one-time reset link on the Mac (2026-12-04; the owner's rule: the Mac must look native): a
/// plain Mac sheet in place of the iOS sheet's navigation bar and grouped list. A bold title, the
/// note, the link in a read-only field (selectable, monospaced, wrapping, the text background and
/// a hairline edge, as a read-only value in System Settings), then Copy and Share… at the bottom
/// left and Done, the default button, at the bottom right.
///
/// Every rule of the iOS sheet (AdminResetLinkSheet, iOSClient/CLAUDE.md "iOS admin panel") holds:
/// shown once and closed only by Done (Return presses it; there is no cancel action, so Escape and
/// Cmd-. do nothing, and `interactiveDismissDisabled` stays); the link lives only in
/// `AdminState.resetLink` while the sheet is up and is never logged; VoiceOver names the field and
/// never reads the link; `linkCovered` still covers it (on the Mac nothing sets it: there is no
/// app-switcher snapshot, AppPresence+macOS); Copy is `Pasteboard.copySecret` (this Mac only,
/// `.currentHostOnly`, cleared when the link expires, marked concealed for clipboard managers).
/// Cmd-C in the sheet is Copy too, so the keyboard's copy always takes that path, never the plain
/// pasteboard a text selection writes to.
struct AdminResetLinkMacSheet: View {
    let link: AdminResetLink
    @ObservedObject var admin: AdminState
    /// The pasteboard Copy writes to: `.general` in the app, a named one in the tests.
    var board: NSPasteboard = .general

    @Environment(\.dismiss) private var dismiss
    @State private var copied = false

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(AdminResetLinkMac.title(link.username))
                .font(.headline)
                .accessibilityAddTraits(.isHeader)
                .accessibilityIdentifier("admin.resetLink.title")
            Text(AdminCopy.resetLinkNote(expiresAt: link.expiresAt))
                .font(.callout)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.top, 6)
                .accessibilityIdentifier("admin.resetLink.note")

            linkField
                .padding(.top, 14)

            if copied {
                HStack(spacing: 6) {
                    Image(systemName: "checkmark.circle.fill")
                        .foregroundStyle(.green)
                        .accessibilityHidden(true)
                    Text(AdminCopy.linkCopied)
                        .foregroundStyle(.secondary)
                        .accessibilityIdentifier("admin.resetLink.copied")
                }
                .font(.callout)
                .padding(.top, 8)
            }

            HStack(spacing: 8) {
                Button(action: copy) {
                    Label("Copy", systemImage: "doc.on.doc")
                }
                // the keyboard's copy is this one: never the selection's plain pasteboard
                .keyboardShortcut("c", modifiers: .command)
                .help(AdminResetLinkMac.copyHelp)
                .accessibilityIdentifier("admin.resetLink.copy")
                ShareLink(item: link.url) {
                    Label("Share…", systemImage: "square.and.arrow.up")
                }
                .help(AdminResetLinkMac.shareHelp)
                .accessibilityIdentifier("admin.resetLink.share")
                Spacer(minLength: 16)
                Button("Done") { dismiss() }
                    .keyboardShortcut(.defaultAction)
                    .accessibilityIdentifier("admin.resetLink.done")
            }
            .padding(.top, 20)
        }
        .padding(20)
        .frame(width: AdminResetLinkMac.width)
        .fixedSize(horizontal: false, vertical: true)
        // shown once: only Done closes it
        .interactiveDismissDisabled()
    }

    /// The link in a read-only field, or the cover while the app is not in front.
    @ViewBuilder
    private var linkField: some View {
        Group {
            if admin.linkCovered {
                Text(AdminCopy.resetLinkCovered)
                    .foregroundStyle(.secondary)
                    .accessibilityIdentifier("admin.resetLink.covered")
            } else {
                Text(link.url)
                    .font(.body.monospaced())
                    .textSelection(.enabled)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityLabel("Reset link")
                    // not the link itself: VoiceOver would read the secret aloud
                    .accessibilityValue(AdminCopy.resetLinkSpoken)
                    .accessibilityIdentifier("admin.resetLink.url")
            }
        }
        .frame(maxWidth: .infinity, minHeight: 22, alignment: .leading)
        .padding(.horizontal, 7)
        .padding(.vertical, 5)
        .background(Color(nsColor: .textBackgroundColor), in: RoundedRectangle(cornerRadius: 5))
        .overlay(RoundedRectangle(cornerRadius: 5).strokeBorder(Color(nsColor: .separatorColor)))
    }

    /// This Mac only (no Universal Clipboard), concealed, and only until the link expires.
    private func copy() {
        Pasteboard.copySecret(link.url, expiresAt: link.expiresAt, on: board)
        copied = true
        A11y.announce(AdminCopy.linkCopied)
    }
}

/// The Mac sheet's own words and size (the iOS sheet's title is its navigation bar's "Reset link"
/// over a "Reset link for X" header; a Mac sheet has one title).
enum AdminResetLinkMac {
    static let width: CGFloat = 500
    static func title(_ user: String) -> String { "Reset Link for \(user)" }
    static let copyHelp = "Copy the link to this Mac's clipboard. It is removed from the clipboard when the link expires."
    static let shareHelp = "Send the link with Messages, Mail or another app"
}
#endif
