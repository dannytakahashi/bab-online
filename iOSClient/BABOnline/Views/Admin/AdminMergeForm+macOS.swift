#if os(macOS)
import SwiftUI

/// Merge on the Mac: the iOS section's steps (name the accounts or take a look-alike group,
/// preview the plan, type the kept name to apply; AdminMergeView) as a native grouped Form:
/// labelled fields, standard push buttons, LabeledContent rows, real section headers, the
/// warnings with the system's caution symbol. The words, ids and rules are the iOS view's.
struct AdminMergeForm: View {
    @ObservedObject var admin: AdminState
    @State private var confirmText = ""

    var body: some View {
        Form {
            Section {
                TextField("Keep this account", text: $admin.mergeKeep, prompt: Text("e.g. Alan"))
                    .autocorrectionDisabled()
                    .accessibilityIdentifier("admin.merge.keep")
                TextField("Merge these accounts into it", text: $admin.mergeSources, prompt: Text("e.g. alan2, AlanB"))
                    .autocorrectionDisabled()
                    .help("Comma separated")
                    .accessibilityIdentifier("admin.merge.sources")
                HStack {
                    Button("Find Look-alike Names") { Task { await admin.findDuplicates() } }
                        .accessibilityIdentifier("admin.merge.findDuplicates")
                    Spacer()
                    Button("Preview Merge") { Task { await admin.previewMerge() } }
                        .accessibilityIdentifier("admin.merge.preview")
                }
            } header: {
                Text("Accounts")
            } footer: {
                Text("Separate the accounts to merge with commas. Nothing changes until you preview the merge and confirm it.")
                    .foregroundStyle(.secondary)
            }
            // a merge on its way keeps the names it was previewed with
            .disabled(admin.applyingMerge)

            if let groups = admin.duplicates { duplicates(groups) }

            if let note = admin.planNote {
                Section {
                    Text(note)
                        .fixedSize(horizontal: false, vertical: true)
                        .accessibilityIdentifier("admin.merge.note")
                }
            }
            if let plan = admin.plan { planSections(plan) }
            if let result = admin.mergeResult {
                Section("Merged") {
                    ForEach(AdminCopy.mergedLines(result), id: \.self) { Text($0) }
                }
                .accessibilityIdentifier("admin.merge.result")
            }
        }
        .formStyle(.grouped)
        .onChange(of: admin.plan) { confirmText = "" }
    }

    // MARK: Look-alike names

    private func duplicates(_ groups: [[AdminDuplicate]]) -> some View {
        Section("Look-alike names (most games first)") {
            if groups.isEmpty {
                Text(AdminCopy.noDuplicates)
                    .foregroundStyle(.secondary)
                    .accessibilityIdentifier("admin.merge.noDuplicates")
            }
            ForEach(Array(groups.enumerated()), id: \.offset) { i, group in
                LabeledContent {
                    Button("Use") { admin.use(group) }
                        .disabled(admin.applyingMerge)
                        .accessibilityLabel("Use \(group.map(\.username).joined(separator: ", "))")
                        .accessibilityIdentifier("admin.merge.use.\(i)")
                } label: {
                    Text(AdminCopy.duplicateLine(group))
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        }
    }

    // MARK: The plan

    @ViewBuilder
    private func planSections(_ plan: AdminMergePlan) -> some View {
        if !plan.errors.isEmpty {
            Section(AdminCopy.planHeading(plan)) {
                ForEach(plan.errors, id: \.self) { text in
                    Label {
                        Text(text).fixedSize(horizontal: false, vertical: true)
                    } icon: {
                        Image(systemName: "xmark.octagon").foregroundStyle(.red)
                    }
                }
            }
            .accessibilityIdentifier("admin.merge.errors")
        } else {
            Section {
                ForEach(plan.accounts) { account($0) }
            } header: {
                Text(AdminCopy.planHeading(plan))
                    .accessibilityIdentifier("admin.merge.planHeading")
            }

            if !plan.statChanges.isEmpty {
                Section("Stats that change") {
                    ForEach(plan.statChanges) { Text(AdminCopy.statChange($0)).monospacedDigit() }
                }
            }
            if !plan.botStatChanges.isEmpty {
                Section("Bot-game stats that change") {
                    // their own row ids: a stat's key is also a row of the section above
                    ForEach(plan.botStatChanges, id: \.macBotGamesRowID) { Text(AdminCopy.statChange($0)).monospacedDigit() }
                }
            }

            Section("What changes") {
                ForEach(AdminCopy.planLines(plan), id: \.self) { Text($0).fixedSize(horizontal: false, vertical: true) }
                if !plan.gameRecords.isEmpty {
                    DisclosureGroup("Game records (\(plan.gameRecords.count))") {
                        ForEach(Array(plan.gameRecords.prefix(AdminCopy.gameRecordsShown).enumerated()), id: \.offset) { _, r in
                            detailLine(AdminCopy.gameRecordLine(r))
                        }
                        if plan.gameRecords.count > AdminCopy.gameRecordsShown {
                            detailLine("and \(plan.gameRecords.count - AdminCopy.gameRecordsShown) more")
                        }
                    }
                }
                if !plan.reports.isEmpty || !plan.otherUsersBlocks.isEmpty {
                    DisclosureGroup("Reports and block lists") {
                        ForEach(Array(plan.reports.enumerated()), id: \.offset) { _, r in detailLine(AdminCopy.reportLine(r)) }
                        ForEach(Array(plan.otherUsersBlocks.enumerated()), id: \.offset) { _, u in detailLine(AdminCopy.blocksLine(u)) }
                    }
                }
            }

            if !plan.warnings.isEmpty {
                Section("Warnings") {
                    ForEach(plan.warnings, id: \.self) { text in
                        Label {
                            Text(text).fixedSize(horizontal: false, vertical: true)
                        } icon: {
                            Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.yellow)
                        }
                    }
                }
            }

            Section {
                Text(AdminCopy.changeCount(plan))
                    .fontWeight(.semibold)
                    .accessibilityIdentifier("admin.merge.count")
                if plan.changeCount > 0 {
                    TextField("Type \(plan.target) to confirm", text: $confirmText)
                        .autocorrectionDisabled()
                        .disabled(admin.applyingMerge)
                        .accessibilityIdentifier("admin.merge.confirm")
                    HStack {
                        Spacer()
                        if admin.applyingMerge { ProgressView().controlSize(.small) }
                        Button("Merge Accounts", role: .destructive) {
                            let typed = confirmText
                            Task { await admin.applyMerge(typed: typed) }
                        }
                        .disabled(confirmText != plan.target || admin.applyingMerge || !admin.hasPreview)
                        .accessibilityIdentifier("admin.merge.apply")
                    }
                }
            } header: {
                Text("Apply")
            } footer: {
                if plan.changeCount > 0 {
                    Text(AdminCopy.mergeConfirmNote(plan.target))
                        .foregroundStyle(.secondary)
                }
            }
        }
    }

    private func detailLine(_ text: String) -> some View {
        Text(text)
            .font(.callout)
            .foregroundStyle(.secondary)
            .fixedSize(horizontal: false, vertical: true)
    }

    /// One account of the merge: its name and numbers, its role (Keep / Merge / Result) on the right.
    private func account(_ a: AdminMergePlan.Account) -> some View {
        let n = StatsWire.display
        return LabeledContent {
            Text(AdminCopy.roleLabel(a.role))
                .foregroundStyle(.secondary)
        } label: {
            VStack(alignment: .leading, spacing: 2) {
                Text(a.username).fontWeight(.semibold)
                Group {
                    if a.role != "result" { Text("Created \(AdminDates.day(a.createdAt))") }
                    Text("Games \(n(a.stats.gamesPlayed)) · W / L / D \(n(a.stats.wins)) / \(n(a.stats.losses)) / \(n(a.stats.draws))")
                    Text("Points \(n(a.stats.totalPoints)) · Bot games \(n(a.botStats.gamesPlayed))")
                    if let note = a.note { Text(note) }
                }
                .font(.callout)
                .foregroundStyle(.secondary)
            }
        }
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("admin.merge.account.\(a.role).\(a.username)")
    }
}

private extension AdminMergePlan.StatChange {
    /// The bot-game section's row id, apart from the Stats section's (`id`, the key).
    var macBotGamesRowID: String { "botGames." + key }
}
#endif
