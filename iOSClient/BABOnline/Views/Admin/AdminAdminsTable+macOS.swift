#if os(macOS)
import SwiftUI

/// Admins on the Mac: a native Table (Admin, Since; sortable). Remove admin… is the row's context
/// menu with the iOS button's question (AdminCopy.adminConfirm; removing myself closes the panel,
/// the server never leaves zero admins); a double click shows the admin under Players.
struct AdminAdminsTable: View {
    @ObservedObject var admin: AdminState
    @State private var selection: AdminRoleEntry.ID?
    @State private var confirm: AdminPendingConfirm?
    @State private var sortOrder = [KeyPathComparator(\AdminRoleEntry.sortSince)]

    private var rows: [AdminRoleEntry] { (admin.admins ?? []).sorted(using: sortOrder) }

    var body: some View {
        Table(rows, selection: $selection, sortOrder: $sortOrder) {
            TableColumn("Admin", value: \.sortName) { a in
                Text(a.username + (admin.isSelf(a.username) ? " (you)" : ""))
                    .fontWeight(.medium)
                    .lineLimit(1)
                    .truncationMode(.middle)
                    .help(a.username)
                    .accessibilityIdentifier("admin.admins.row.\(a.username)")
            }
            .width(AdminTableColumns.adminName)
            TableColumn("Since", value: \.sortSince) { a in
                Text(AdminDates.day(a.adminSince))
                    .lineLimit(1)
            }
            .width(AdminTableColumns.adminSince)
        }
        .contextMenu(forSelectionType: AdminRoleEntry.ID.self) { ids in
            if ids.count == 1, let name = ids.first {
                Button("Show in Players") { admin.showPlayer(name) }
                Divider()
                Button("Remove admin…", role: .destructive) { askRemove(name) }
                    .disabled(admin.makingLink)
            }
        } primaryAction: { ids in
            if ids.count == 1, let name = ids.first { admin.showPlayer(name) }
        }
        .overlay {
            if admin.admins == nil {
                if admin.inFlight > 0 {
                    ProgressView()
                } else {
                    ContentUnavailableView {
                        Label("No List Yet", systemImage: "shield")
                    } description: {
                        Text(AdminCopy.noListYet)
                    }
                }
            }
        }
        .safeAreaInset(edge: .bottom, spacing: 0) {
            VStack(spacing: 0) {
                Divider()
                Text(AdminCopy.adminsNote)
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 6)
            }
            .background(.bar)
        }
        .adminConfirm($confirm)
    }

    private func askRemove(_ name: String) {
        guard !admin.makingLink else { return }
        confirm = AdminPendingConfirm(spec: AdminCopy.adminConfirm(name, make: false, isSelf: admin.isSelf(name))) {
            await admin.setAdmin(name, false)
        }
    }
}
#endif
