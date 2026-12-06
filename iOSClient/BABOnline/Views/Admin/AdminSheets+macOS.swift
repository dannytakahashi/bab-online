#if os(macOS)
import SwiftUI

/// The Admin window's typed confirmations and rename on the Mac (2026-12-05; owner: "the delete
/// confirmation in admin panel in macOS doesn't have the native design language"): plain Mac
/// sheets in place of the iOS sheets' navigation bar, grouped form and full-width buttons, as the
/// reset link's (AdminResetLinkSheet+macOS). A bold title, the consequences in the system's
/// secondary text, a standard text field, the refusal in red under it, and the buttons at the
/// bottom right: Cancel (Escape, Cmd-.) and the action. No `Theme` colour: the system's.
///
/// Every rule of the iOS sheets (AdminTypedConfirmSheet, AdminRenameSheet; iOSClient/CLAUDE.md
/// "iOS admin panel") holds: the action enables only on the exact name (rename: the new name
/// twice, `AdminCopy.renameReady`); a refusal stays in the sheet, is announced and puts the
/// cursor back in the field; while the request is in flight nothing closes the sheet (Cancel is
/// disabled, so Escape does nothing, and `interactiveDismissDisabled`). The identifiers are the
/// iOS sheets', so `AdminPanelUITests` reads both. Unlike iOS the field takes the cursor when the
/// sheet opens: there is no keyboard to scroll the consequences away.
struct AdminTypedConfirmMacSheet: View {
    let spec: AdminTypedConfirm
    /// The server's answer; nil when none came (the panel says why).
    let submit: (String) async -> AdminResponse?

    @Environment(\.dismiss) private var dismiss
    @State private var typed = ""
    @State private var busy = false
    @State private var refusal: String?
    @FocusState private var focused: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(spec.title)
                .font(.headline)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityAddTraits(.isHeader)
                .accessibilityIdentifier("admin.confirm.title")
            if let intro = spec.intro {
                Text(intro)
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.top, 6)
            }
            AdminMacBullets(lines: spec.lines)
                .padding(.top, spec.intro == nil ? 8 : 6)

            Text(AdminSheetsMac.typePrompt(spec.expected))
                .font(.callout)
                .padding(.top, 16)
                .accessibilityHidden(true)
            TextField("", text: $typed, prompt: Text(spec.expected))
                .textFieldStyle(.roundedBorder)
                .labelsHidden()
                .autocorrectionDisabled()
                .focused($focused)
                .onSubmit(run)
                .onChange(of: typed) { refusal = nil }
                .padding(.top, 6)
                .accessibilityLabel("Type \(spec.expected) to confirm")
                .accessibilityIdentifier("admin.confirm.field")
            if let refusal {
                AdminMacRefusal(text: refusal, identifier: "admin.confirm.alert")
                    .padding(.top, 8)
            }

            HStack(spacing: 8) {
                if busy { ProgressView().controlSize(.small) }
                Spacer(minLength: 16)
                Button("Cancel") { dismiss() }
                    .keyboardShortcut(.cancelAction)
                    .disabled(busy)
                    .accessibilityIdentifier("admin.confirm.cancel")
                // destructive, so never the default button (Apple's HIG); Return in the field runs
                // it only once the name matches (`run`)
                Button(spec.confirmLabel, role: .destructive, action: run)
                    .disabled(!spec.isReady(typed) || busy)
                    .accessibilityIdentifier("admin.confirm.submit")
            }
            .padding(.top, 20)
        }
        .padding(20)
        .frame(width: AdminSheetsMac.width)
        .fixedSize(horizontal: false, vertical: true)
        .interactiveDismissDisabled(busy)
        .onAppear { focused = true }
    }

    private func run() {
        guard spec.isReady(typed), !busy else { return }
        busy = true
        Task {
            let res = await submit(typed)
            busy = false
            if let res, !res.ok {
                refusal = res.message
                A11y.announce(res.message)
                focused = true
            } else {
                dismiss()
            }
        }
    }
}

/// Rename on the Mac: the new name and the same again in a two-column form (labels at the right
/// of their column, as System Settings' forms), what it becomes, the name rules, and Rename, the
/// default button (Return), enabled only when both fields agree.
struct AdminRenameMacSheet: View {
    let oldName: String
    /// (newName trimmed, the second field as typed) -> the server's answer, nil when none came.
    let submit: (String, String) async -> AdminResponse?

    @Environment(\.dismiss) private var dismiss
    @State private var newName = ""
    @State private var again = ""
    @State private var busy = false
    @State private var refusal: String?
    @FocusState private var focused: Bool

    private var trimmed: String { newName.trimmingCharacters(in: .whitespaces) }
    private var ready: Bool { AdminCopy.renameReady(old: oldName, newName: newName, again: again) }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(AdminSheetsMac.renameTitle(oldName))
                .font(.headline)
                .accessibilityAddTraits(.isHeader)
                .accessibilityIdentifier("admin.rename.title")
            AdminMacBullets(lines: AdminCopy.renameLines(oldName))
                .padding(.top, 8)

            Form {
                TextField("New name:", text: $newName)
                    .autocorrectionDisabled()
                    .focused($focused)
                    .accessibilityLabel("New name")
                    .accessibilityIdentifier("admin.rename.new")
                TextField("Again:", text: $again)
                    .autocorrectionDisabled()
                    .accessibilityLabel("Type the new name again to confirm")
                    .accessibilityIdentifier("admin.rename.again")
                LabeledContent("Becomes:") {
                    Text("\(oldName) → \(trimmed.isEmpty ? "…" : trimmed)")
                        .foregroundStyle(trimmed.isEmpty ? .secondary : .primary)
                        .accessibilityLabel("\(oldName) becomes \(trimmed.isEmpty ? "the new name" : trimmed)")
                        .accessibilityIdentifier("admin.rename.summary")
                }
            }
            .formStyle(.columns)
            .padding(.top, 16)
            .onChange(of: newName) { refusal = nil }
            .onChange(of: again) { refusal = nil }

            Text(AdminCopy.renameRules)
                .font(.callout)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.top, 10)
            if let refusal {
                AdminMacRefusal(text: refusal, identifier: "admin.rename.alert")
                    .padding(.top, 8)
            }

            HStack(spacing: 8) {
                if busy { ProgressView().controlSize(.small) }
                Spacer(minLength: 16)
                Button("Cancel") { dismiss() }
                    .keyboardShortcut(.cancelAction)
                    .disabled(busy)
                    .accessibilityIdentifier("admin.rename.cancel")
                Button("Rename", action: run)
                    .keyboardShortcut(.defaultAction)
                    .disabled(!ready || busy)
                    .accessibilityIdentifier("admin.rename.submit")
            }
            .padding(.top, 20)
        }
        .padding(20)
        .frame(width: AdminSheetsMac.width)
        .fixedSize(horizontal: false, vertical: true)
        .interactiveDismissDisabled(busy)
        .onAppear { focused = true }
    }

    private func run() {
        guard ready, !busy else { return }
        busy = true
        Task {
            let res = await submit(trimmed, again)
            busy = false
            if let res, !res.ok {
                refusal = res.message
                A11y.announce(res.message)
                focused = true
            } else {
                dismiss()
            }
        }
    }
}

/// The consequences as a plain list: a dot and the line, in the system's secondary text.
private struct AdminMacBullets: View {
    let lines: [String]

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            ForEach(lines, id: \.self) { line in
                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    Text("•").accessibilityHidden(true)
                    Text(line)
                        .fixedSize(horizontal: false, vertical: true)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
            }
        }
        .font(.callout)
        .foregroundStyle(.secondary)
    }
}

/// The server's refusal under the field: red, with the system's warning symbol.
private struct AdminMacRefusal: View {
    let text: String
    let identifier: String

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 6) {
            Image(systemName: "exclamationmark.triangle.fill").accessibilityHidden(true)
            Text(text)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityIdentifier(identifier)
        }
        .font(.callout)
        .foregroundStyle(.red)
    }
}

/// The Mac sheets' words and width (the iOS sheets' are their navigation bars' "Confirm" and
/// "Rename X" over grouped rows; a Mac sheet has one title).
enum AdminSheetsMac {
    static let width: CGFloat = 500
    static func renameTitle(_ user: String) -> String { "Rename \(user)" }
    /// "Type **hal** to confirm:" (the name in bold, so a long one is easy to read off).
    static func typePrompt(_ expected: String) -> AttributedString {
        var name = AttributedString(expected)
        name.inlinePresentationIntent = .stronglyEmphasized
        return AttributedString("Type ") + name + AttributedString(" to confirm:")
    }
}
#endif
