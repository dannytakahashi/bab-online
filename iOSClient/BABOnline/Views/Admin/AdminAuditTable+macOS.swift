#if os(macOS)
import SwiftUI

/// Audit on the Mac: a read-only native Table (Time, Action, Result, Actor, Target, Detail), in
/// the server's order, newest first. Not sortable: the log is paged by the server's cursor
/// (`AdminState.loadAudit(append:)` reads the last row in that order), and a sort of a part of
/// the log would mislead. Load more stays a bar under the table: a list's last row kept a stale
/// accessibility frame after a scroll on the Mac (VM 2026-12-03), and a table builds only the
/// rows in sight. The result is a symbol and its word, never a coloured capsule.
struct AdminAuditTable: View {
    @ObservedObject var admin: AdminState
    @State private var selection: AdminAuditEntry.ID?

    var body: some View {
        // widths: AdminTableColumns (names in full at the default window's size, middle truncation
        // and a tooltip where one is still cut short)
        Table(admin.audit ?? [], selection: $selection) {
            TableColumn("Time") { e in
                Text(AdminDates.dateTime(e.at))
                    .monospacedDigit()
                    .lineLimit(1)
            }
            .width(AdminTableColumns.auditTime)
            TableColumn("Action") { e in
                Text(e.action)
                    .fontWeight(.medium)
                    .lineLimit(1)
                    .accessibilityIdentifier("admin.audit.row.\(e.id)")
            }
            .width(AdminTableColumns.auditAction)
            TableColumn("Result") { e in
                let result = AdminWindowCopy.auditResult(e.result)
                Label(result.word, systemImage: result.symbol)
                    .foregroundStyle(e.result == "ok" ? .secondary : .primary)
                    .lineLimit(1)
            }
            .width(AdminTableColumns.auditResult)
            TableColumn("Actor") { e in
                nameCell(e.actor)
            }
            .width(AdminTableColumns.auditActor)
            TableColumn("Target") { e in
                nameCell(e.target)
            }
            .width(AdminTableColumns.auditTarget)
            TableColumn("Detail") { e in
                Text(e.detail ?? "")
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .help(e.detail ?? "")
            }
            .width(AdminTableColumns.auditDetail)
        }
        .contextMenu(forSelectionType: AdminAuditEntry.ID.self) { ids in
            if ids.count == 1, let e = admin.audit?.first(where: { $0.id == ids.first }) {
                // the target only when it is an account (a resolveReport may log the report's id)
                let account = AdminWindowCopy.auditAccount(e)
                if let account { Button("Show \(account) in Players") { admin.showPlayer(account) } }
                if let actor = e.actor, actor != account { Button("Show \(actor) in Players") { admin.showPlayer(actor) } }
            }
        }
        .overlay {
            if let audit = admin.audit {
                if audit.isEmpty {
                    ContentUnavailableView("No Admin Actions", systemImage: "list.bullet.rectangle",
                                           description: Text("No admin actions yet."))
                }
            } else if admin.inFlight > 0 {
                ProgressView()
            } else {
                ContentUnavailableView {
                    Label("No List Yet", systemImage: "list.bullet.rectangle")
                } description: {
                    Text(AdminCopy.noListYet)
                }
            }
        }
        .safeAreaInset(edge: .bottom, spacing: 0) {
            if admin.audit != nil && admin.auditHasMore {
                VStack(spacing: 0) {
                    Divider()
                    HStack {
                        Button("Load More") { Task { await admin.loadAudit(append: true) } }
                            .accessibilityIdentifier("admin.audit.more")
                        Spacer(minLength: 0)
                    }
                    .padding(.horizontal, 12)
                    .padding(.vertical, 6)
                }
                .background(.bar)
            }
        }
    }

    /// An actor or a target: a name, kept whole as its tooltip; "—" when there is none.
    @ViewBuilder
    private func nameCell(_ name: String?) -> some View {
        if let name, !name.isEmpty {
            Text(name)
                .lineLimit(1)
                .truncationMode(.middle)
                .help(name)
        } else {
            Text("—").lineLimit(1)
        }
    }
}
#endif
