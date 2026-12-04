#if os(macOS)
import SwiftUI
import AppKit

/// The Mac's Admin window (plan §3.1; admins only): the panel's five sections in a sidebar, each
/// section in the detail with the status line over it (native tables and a grouped form since
/// 2026-12-04: AdminPlayersTable, AdminMergeForm, AdminReportsTable, AdminAdminsTable,
/// AdminAuditTable, on the window's own background; the section's count is the window's subtitle,
/// the Players filter a search field and Reports' Open / All a segmented control in the toolbar),
/// and the iOS sheet's rules kept
/// (AdminPanelView): a section loads each time it is opened, the reset link's sheet comes up over
/// whichever section shows, and the window cannot be closed while a change waits for its
/// answer. The panel's life is `AdminState`'s: `open()` (the main room) then this window;
/// whatever closes the panel (off the main room, the flag dropping, `forbidden`, sign-out)
/// closes the window, and closing the window closes the panel.
struct AdminWindowView: View {
    @ObservedObject var admin: AdminState
    @Environment(\.dismissWindow) private var dismissWindow

    private var tab: Binding<AdminTab?> {
        Binding(get: { admin.tab }, set: { if let t = $0 { admin.tab = t } })
    }

    /// The section's row count under the title (AdminWindowCopy); none for Merge or before a load.
    private var subtitle: String {
        let words: String?
        switch admin.tab {
        case .players: words = AdminWindowCopy.players(shown: admin.shownPlayers.count, roster: admin.roster, query: admin.playerFilter)
        case .reports: words = AdminWindowCopy.reports(admin.reports?.count, openOnly: admin.reportFilter == .open)
        case .admins: words = AdminWindowCopy.admins(admin.admins?.count)
        case .audit: words = AdminWindowCopy.audit(admin.audit?.count, hasMore: admin.auditHasMore)
        case .merge: words = nil
        }
        return words ?? ""
    }

    var body: some View {
        NavigationSplitView {
            List(AdminTab.allCases, selection: tab) { t in
                Label(t.title, systemImage: MacAuxWindowRules.symbol(t))
                    .tag(t)
                    .accessibilityIdentifier("admin.sidebar.\(t.rawValue)")
            }
            .navigationSplitViewColumnWidth(min: 160, ideal: 180, max: 240)
            .accessibilityIdentifier("admin.tabs")
        } detail: {
            VStack(spacing: 0) {
                if admin.status != nil {
                    AdminStatusLine(status: admin.status)
                        .padding(.top, Theme.Space.s2)
                    Divider()
                }
                Group {
                    switch admin.tab {
                    case .players: AdminPlayersTable(admin: admin)
                    case .merge: AdminMergeForm(admin: admin)
                    case .reports: AdminReportsTable(admin: admin)
                    case .admins: AdminAdminsTable(admin: admin)
                    case .audit: AdminAuditTable(admin: admin)
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
            .navigationTitle(admin.tab.title)
            .navigationSubtitle(subtitle)
            .toolbar {
                if admin.tab == .reports {
                    ToolbarItem(placement: .principal) {
                        Picker("Show", selection: $admin.reportFilter) {
                            ForEach(AdminState.ReportFilter.allCases) { Text($0.title).tag($0) }
                        }
                        .pickerStyle(.segmented)
                        .accessibilityIdentifier("admin.reports.filter")
                        .help("Open reports only, or every report")
                    }
                }
                // the section's lists have no pull to refresh on the Mac (the Stats window's Refresh)
                ToolbarItem(placement: .primaryAction) {
                    Button {
                        Task { await admin.refreshShown() }
                    } label: {
                        Label("Refresh", systemImage: "arrow.clockwise")
                    }
                    .disabled(admin.tab == .merge)
                    .accessibilityIdentifier("admin.refresh")
                    .help("Refresh \(admin.tab.title.lowercased())")
                }
                ToolbarItem(placement: .primaryAction) {
                    if admin.inFlight > 0 {
                        ProgressView()
                            .controlSize(.small)
                            .accessibilityLabel("Waiting for the server")
                            .accessibilityIdentifier("admin.busy")
                            .help("Waiting for the server")
                    }
                }
                if admin.tab == .players {
                    // the system search field in the toolbar (an NSSearchField, MacSearchField: its
                    // id and VoiceOver name kept for the tests and the round-1 label); never a field
                    // in the table, whose focus would swallow its clicks (AdminForm)
                    ToolbarItem(placement: .primaryAction) {
                        MacSearchField(text: $admin.playerFilter, prompt: "Filter by name", identifier: "admin.players.filter",
                                       accessibilityLabel: "Filter by name")
                            .frame(width: 200)
                            .help("Filter by name, or by the account a merged name points at")
                    }
                }
            }
        }
        // opening a section loads it (also the first one, when the window opens); only while the
        // panel is open, so a window shown any other way asks nothing
        .task(id: admin.tab) {
            guard admin.isPresented else { return }
            await admin.tabOpened(admin.tab)
        }
        // a player's profile from the Players table (View Profile, a double click)
        .playerProfileHost()
        // over any section: the link's answer can land after the section changed
        .sheet(item: $admin.resetLink) { AdminResetLinkSheet(link: $0, admin: admin) }
        // a change on its way is not closed away unseen (the sheet's interactiveDismissDisabled)
        .windowDismissBehavior(admin.changing > 0 ? .disabled : .automatic)
        .accessibilityIdentifier("admin.window")
        .onAppear { if !MacAuxWindowRules.adminStaysOpen(isPresented: admin.isPresented) { dismissWindow(id: MacWindowID.admin) } }
        .onChange(of: admin.isPresented) { _, presented in
            guard !MacAuxWindowRules.adminStaysOpen(isPresented: presented) else { return }
            // on the next turn: a change's answer that closes the panel (removing my own admin)
            // ends `changing` in the same update, and the window still had the `.disabled`
            // dismiss behavior of the frame before, which refused this dismiss (the window stayed
            // up, emptied, after "You are no longer an admin."; VM 2026-12-03)
            DispatchQueue.main.async {
                if !MacAuxWindowRules.adminStaysOpen(isPresented: admin.isPresented) { dismissWindow(id: MacWindowID.admin) }
            }
        }
        // the window closed (its button, Cmd-W): the panel closes and forgets what it held
        .onDisappear { admin.close() }
        // the main window closing quits the app: this window goes with it
        .onReceive(NotificationCenter.default.publisher(for: NSWindow.willCloseNotification)) { note in
            if let window = note.object as? NSWindow, MacWindowCloseGuard.isMainWindow(window) {
                dismissWindow(id: MacWindowID.admin)
            }
        }
    }
}
#endif
