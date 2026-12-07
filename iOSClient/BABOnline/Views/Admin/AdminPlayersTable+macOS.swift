#if os(macOS)
import SwiftUI

/// Players on the Mac (owner 2026-12-04, the iOS card list "doesn't seem native style?"): a
/// native Table with the web's columns, each header sorting as the iOS Sort menu does
/// (`AdminPlayerComparator` onto `AdminState.playerSort`, so `shownPlayers` keeps every rule),
/// the system's alternating rows and selection. A row's actions are its context menu (the iOS
/// More menu's words and order, `AdminPlayerMenu`). A click on a live account's row opens its
/// profile in the window's inspector on the trailing side, which then follows the selection
/// (MacProfileInspector, 2026-12-04; a click since 2026-12-05, owner: "single click is more
/// appropriate"), and a double click does the one harmless thing (that profile; a merged or
/// renamed name's account).
/// Every confirmation,
/// sheet and guard is the iOS view's. The filter is the window toolbar's search field and the
/// count the window's subtitle (AdminWindow+macOS); the cap note is a bar under the table.
struct AdminPlayersTable: View {
    @ObservedObject var admin: AdminState
    /// The profile inspector (the window toolbar's toggle shares it).
    @Binding var showsProfile: Bool

    @State private var selection: AdminPlayer.ID?
    /// The selection while the inspector is hidden (`MacProfileInspectorRules.selection`).
    @State private var selectionAside: AdminPlayer.ID?
    @State private var confirm: AdminPendingConfirm?
    @State private var typed: TypedPrompt?
    @State private var renaming: AdminPlayer?

    /// A typed confirmation for one row.
    private struct TypedPrompt: Identifiable {
        let player: AdminPlayer
        let spec: AdminTypedConfirm
        var id: String { player.username }
    }

    private var sortOrder: Binding<[AdminPlayerComparator]> {
        Binding(get: { AdminTableSort.comparators(for: admin.playerSort) },
                set: { admin.playerSort = AdminTableSort.sort(from: $0, keeping: admin.playerSort) })
    }

    var body: some View {
        Table(admin.shownPlayers, selection: $selection, sortOrder: sortOrder) {
            // widths (AdminTableColumns): a 20-character name in full at the default window's size,
            // Last Seen fits "11/30/26, 12:51 AM", Merged, last, takes what is left; every column
            // can be dragged, a name cut short truncates in the middle, and every truncated cell
            // has its words as a tooltip
            TableColumn("Player", sortUsing: AdminPlayerComparator(.username)) { p in
                nameCell(p)
            }
            .width(AdminTableColumns.player)
            TableColumn("Created", sortUsing: AdminPlayerComparator(.createdAt)) { p in
                cell(p, AdminDates.day(p.createdAt))
            }
            .width(AdminTableColumns.created)
            TableColumn("Last Seen", sortUsing: AdminPlayerComparator(.lastSeenAt)) { p in
                cell(p, AdminCopy.lastSeen(p), id: "lastSeen")
            }
            .width(AdminTableColumns.lastSeen)
            // numbers and the checkmark: the header and the values share one alignment, as in
            // Finder's Size column
            TableColumn("Games", sortUsing: AdminPlayerComparator(.gamesPlayed)) { p in
                number(p, p.gamesPlayed, id: "games")
            }
            .width(AdminTableColumns.games)
            .alignment(.numeric)
            TableColumn("Bot Games", sortUsing: AdminPlayerComparator(.botGamesPlayed)) { p in
                number(p, p.botGamesPlayed, id: "botGames")
            }
            .width(AdminTableColumns.botGames)
            .alignment(.numeric)
            TableColumn("Admin", sortUsing: AdminPlayerComparator(.isAdmin)) { p in
                if p.isAdmin {
                    Image(systemName: "checkmark")
                        .foregroundStyle(.secondary)
                        .accessibilityLabel("admin")
                        .accessibilityIdentifier("admin.player.\(p.username).admin")
                }
            }
            .width(AdminTableColumns.admin)
            .alignment(.center)
            TableColumn("Merged", sortUsing: AdminPlayerComparator(.mergedInto)) { p in
                cell(p, note(p), id: "note")
            }
            .width(AdminTableColumns.merged)
        }
        .contextMenu(forSelectionType: AdminPlayer.ID.self) { ids in
            if let p = player(ids) { menu(p) }
        } primaryAction: { ids in
            if let p = player(ids), let action = AdminPlayerMenu.primary(for: p),
               AdminPlayerMenu.enabled(makingLink: admin.makingLink) {
                perform(action, p)
            }
        }
        .accessibilityIdentifier("admin.players.list")
        .overlay { emptyState }
        // a MacTray, as every Mac tray (owner 2026-12-06; MacTray+macOS.swift)
        .macTray(isPresented: $showsProfile, width: MacProfileLayout.inspectorIdeal) {
            MacProfileInspector(subject: AdminPlayerMenu.inspected(player(selection.map { [$0] } ?? [])), entry: .adminPlayers)
        }
        // a click on a live account's row opens its profile (MacProfileInspectorRules.opensOnSelect;
        // a merged, renamed or held name has none); closing it sets the selection aside
        .onChange(of: selection) { _, now in
            let subject = AdminPlayerMenu.inspected(player(now.map { [$0] } ?? []))
            guard let name = MacProfileInspectorRules.opensOnSelect(subject, isOpen: showsProfile) else { return }
            MacProfileInspectorRules.announceOpening(name, wasOpen: false)
            showsProfile = true
        }
        .onChange(of: showsProfile) { _, open in
            let next = MacProfileInspectorRules.selection(selection, aside: selectionAside, isOpen: open)
            selectionAside = next.aside
            // a set-aside row the filter now hides is not brought back (it would be an invisible
            // selection, and clearing the filter would jump the open inspector to it)
            selection = next.selection.flatMap { id in admin.shownPlayers.contains { $0.id == id } ? id : nil }
        }
        .safeAreaInset(edge: .bottom, spacing: 0) {
            if let roster = admin.roster, let cap = AdminCopy.capNote(roster) {
                VStack(spacing: 0) {
                    Divider()
                    Label(cap, systemImage: "info.circle")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.horizontal, 12)
                        .padding(.vertical, 6)
                        .accessibilityElement(children: .combine)
                        .accessibilityLabel(cap)
                        .accessibilityIdentifier("admin.players.cap")
                }
                .background(.bar)
            }
        }
        #if DEBUG
        // `-uiAdminConfirm <name>`: the snapshot probe's question (MacProbes)
        .onReceive(NotificationCenter.default.publisher(for: MacAdminProbe.asked)) { _ in
            guard let name = MacAdminProbe.confirmName,
                  let p = admin.roster?.players.first(where: { $0.username == name }) else { return }
            MacAdminProbe.confirmName = nil
            perform(.signOutEverywhere, p)
        }
        #endif
        .adminConfirm($confirm)
        .sheet(item: $typed) { prompt in
            AdminTypedConfirmSheet(spec: prompt.spec) { await admin.submitDelete(prompt.player, typed: $0) }
        }
        .sheet(item: $renaming, onDismiss: { Task { await admin.renameSheetClosed() } }) { player in
            AdminRenameSheet(oldName: player.username) { newName, again in
                await admin.submitRename(player, newName: newName, confirm: again)
            }
        }
    }

    // MARK: Cells

    /// The name, with "(you)" for my own account and a green dot for an online one.
    private func nameCell(_ p: AdminPlayer) -> some View {
        HStack(spacing: 6) {
            Circle()
                .fill(p.online ? Color.green : Color.clear)
                .frame(width: 7, height: 7)
                .accessibilityHidden(!p.online)
                .accessibilityLabel("online")
                .accessibilityIdentifier(p.online ? "admin.player.\(p.username).online" : "")
            Text(p.username + (admin.isSelf(p.username) ? " (you)" : ""))
                .fontWeight(p.isTombstone ? .regular : .medium)
                .foregroundStyle(p.isTombstone ? .secondary : .primary)
                .lineLimit(1)
                // a name cut short keeps its start and its end, as Finder's names do
                .truncationMode(.middle)
                .accessibilityIdentifier("admin.player.\(p.username)")
        }
        // a name the column cuts off can still be read
        .help(p.username)
    }

    private func cell(_ p: AdminPlayer, _ text: String, id: String? = nil) -> some View {
        Text(text)
            .foregroundStyle(p.isTombstone ? .secondary : .primary)
            .lineLimit(1)
            .help(text)
            .accessibilityIdentifier(id.map { "admin.player.\(p.username).\($0)" } ?? "")
    }

    /// Games and bot games: a tombstone has none of its own ("—").
    private func number(_ p: AdminPlayer, _ n: Int, id: String) -> some View {
        Text(p.isTombstone ? "—" : "\(n)")
            .monospacedDigit()
            .foregroundStyle(p.isTombstone ? .secondary : .primary)
            .accessibilityIdentifier("admin.player.\(p.username).\(id)")
    }

    /// The Merged column: what a tombstone is, or a live account's unfinished rename.
    private func note(_ p: AdminPlayer) -> String {
        if let note = AdminCopy.tombstoneNote(p) { return note }
        if let from = p.renameUnfinished { return "rename unfinished (from \(from))" }
        return ""
    }

    @ViewBuilder
    private var emptyState: some View {
        if admin.roster == nil {
            if admin.inFlight > 0 {
                ProgressView()
            } else {
                ContentUnavailableView {
                    Label("No List Yet", systemImage: "person.2")
                } description: {
                    Text(AdminCopy.noListYet)
                }
            }
        } else if admin.shownPlayers.isEmpty {
            let query = admin.playerFilter.trimmingCharacters(in: .whitespacesAndNewlines)
            ContentUnavailableView {
                Label(query.isEmpty ? "No Accounts" : "No Matches", systemImage: query.isEmpty ? "person.2" : "magnifyingglass")
            } description: {
                Text(AdminCopy.emptyPlayers(query: admin.playerFilter))
                    .accessibilityIdentifier("admin.players.empty")
            }
        }
    }

    // MARK: Actions

    private func player(_ ids: Set<AdminPlayer.ID>) -> AdminPlayer? {
        guard ids.count == 1, let id = ids.first else { return nil }
        return admin.shownPlayers.first { $0.id == id }
    }

    @ViewBuilder
    private func menu(_ p: AdminPlayer) -> some View {
        let enabled = AdminPlayerMenu.enabled(makingLink: admin.makingLink)
        ForEach(Array(AdminPlayerMenu.actions(for: p).enumerated()), id: \.offset) { _, action in
            if action == .divider {
                Divider()
            } else {
                Button(action.title, role: action.isDestructive ? .destructive : nil) { perform(action, p) }
                    .disabled(!enabled)
            }
        }
    }

    private func perform(_ action: AdminPlayerAction, _ p: AdminPlayer) {
        // a reset link on its way: nothing else may take the place of its sheet
        guard AdminPlayerMenu.enabled(makingLink: admin.makingLink) else { return }
        switch action {
        case .viewProfile:
            selection = p.id
            MacProfileInspectorRules.announceOpening(p.username, wasOpen: showsProfile)
            showsProfile = true
        case .show(let kept): admin.showPlayer(kept)
        case .deleteName, .deleteAccount:
            if let spec = admin.deletePrompt(p) { typed = TypedPrompt(player: p, spec: spec) }
        case .finishRename(let from):
            confirm = AdminPendingConfirm(spec: AdminCopy.finishRenameConfirm(from: from, to: p.username)) {
                await admin.finishRename(p)
            }
        case .resetLink: Task { await admin.createResetLink(p.username) }
        case .rename: if admin.canRename(p) { renaming = p }
        case .makeAdmin: askAdmin(p, make: true)
        case .removeAdmin: askAdmin(p, make: false)
        case .signOutEverywhere:
            confirm = AdminPendingConfirm(spec: AdminCopy.signOutConfirm(p.username)) {
                await admin.signOutEverywhere(p.username)
            }
        case .divider: break
        }
    }

    private func askAdmin(_ p: AdminPlayer, make: Bool) {
        confirm = AdminPendingConfirm(spec: AdminCopy.adminConfirm(p.username, make: make, isSelf: admin.isSelf(p.username))) {
            await admin.setAdmin(p.username, make)
        }
    }
}
#endif
