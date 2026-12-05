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
    /// Players' profile inspector (its toggle is this toolbar's).
    @State private var showsProfile = false

    private var tab: Binding<AdminTab?> {
        Binding(get: { admin.tab }, set: { if let t = $0 { admin.tab = t } })
    }

    var body: some View {
        NavigationSplitView {
            List(AdminTab.allCases, selection: tab) { t in
                Label(t.title, systemImage: MacAuxWindowRules.symbol(t))
                    .tag(t)
                    .accessibilityIdentifier("admin.sidebar.\(t.rawValue)")
            }
            .navigationSplitViewColumnWidth(min: MacAuxWindowRules.adminSidebarMin, ideal: MacAuxWindowRules.adminSidebarIdeal,
                                                max: MacAuxWindowRules.adminSidebarMax)
            .accessibilityIdentifier("admin.tabs")
        } detail: {
            Group {
                switch admin.tab {
                case .players: AdminPlayersTable(admin: admin, showsProfile: $showsProfile)
                case .merge: AdminMergeForm(admin: admin)
                case .reports: AdminReportsTable(admin: admin)
                case .admins: AdminAdminsTable(admin: admin)
                case .audit: AdminAuditTable(admin: admin)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            // the status in a bar under the section, never over it: a status line above the
            // table pushed every row down ~30 pt when it came and back up when it went, under
            // the pointer (review 2026-12-04)
            .safeAreaInset(edge: .bottom, spacing: 0) {
                if admin.status != nil {
                    VStack(spacing: 0) {
                        Divider()
                        AdminStatusLine(status: admin.status)
                            .padding(.top, Theme.Space.s2)
                    }
                    .background(.bar)
                }
            }
            #if DEBUG
            // the subtitle's words for the UI tests (a window's subtitle has no identifier): the
            // same `windowSubtitle` the window shows; under Players only, where the tests read it
            .overlay(alignment: .topLeading) {
                if UIFixture.isActive, admin.tab == .players, let words = admin.windowSubtitle {
                    Text(words)
                        .font(.system(size: 1))
                        .frame(width: 1, height: 1)
                        .opacity(0.01)
                        .allowsHitTesting(false)
                        .accessibilityLabel(words)
                        .accessibilityIdentifier("admin.players.count")
                }
            }
            #endif
            .navigationTitle(admin.tab.title)
            .navigationSubtitle(admin.windowSubtitle ?? "")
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
                // the section's lists have no pull to refresh on the Mac (the Stats window's Refresh).
                // While a request waits, the button shows the spinner in place of its arrow, as
                // Safari's reload does: a spinner as a toolbar item of its own, coming and going,
                // left Refresh's glass stretched toward where it had been (a capsule cut off at
                // the window's edge, or reaching under the search field; review 2026-12-04)
                ToolbarItem(placement: .primaryAction) {
                    Button {
                        Task { await admin.refreshShown() }
                    } label: {
                        if admin.inFlight > 0 {
                            ProgressView()
                                .controlSize(.small)
                                .accessibilityLabel("Waiting for the server")
                                .accessibilityIdentifier("admin.busy")
                        } else {
                            Label("Refresh", systemImage: "arrow.clockwise")
                                .labelStyle(.iconOnly)
                        }
                    }
                    .disabled(admin.tab == .merge)
                    .accessibilityIdentifier("admin.refresh")
                    .help(admin.inFlight > 0 ? "Waiting for the server" : "Refresh \(admin.tab.title.lowercased())")
                }
                if admin.tab == .players {
                    // a gap of its own: next to Refresh with nothing between, macOS 26 drew both
                    // in one glass capsule, Refresh's arrow where the field's glass would be
                    // (review 2026-12-04)
                    ToolbarSpacer(.fixed, placement: .primaryAction)
                    // the system search field, magnifying glass included, in the toolbar (an
                    // NSSearchField, MacSearchField: its id and VoiceOver name kept for the tests
                    // and the round-1 label); never a field in the table, whose focus would
                    // swallow its clicks (AdminForm)
                    ToolbarItem(placement: .primaryAction) {
                        MacSearchField(text: $admin.playerFilter, prompt: "Filter by name", identifier: "admin.players.filter",
                                       accessibilityLabel: "Filter by name", showsSearchGlass: true)
                            .frame(width: 200)
                            .help("Filter by name, or by the account a merged name points at")
                    }
                    // the profile inspector's toggle, last, in its own glass
                    ToolbarSpacer(.fixed, placement: .primaryAction)
                    ToolbarItem(placement: .primaryAction) { MacProfileInspectorToggle(isPresented: $showsProfile) }
                }
            }
        }
        // opening a section loads it (also the first one, when the window opens); only while the
        // panel is open, so a window shown any other way asks nothing
        .task(id: admin.tab) {
            guard admin.isPresented else { return }
            await admin.tabOpened(admin.tab)
        }
        // over any section: the link's answer can land after the section changed
        .sheet(item: $admin.resetLink) { AdminResetLinkSheet(link: $0, admin: admin) }
        // a change on its way is not closed away unseen (the sheet's interactiveDismissDisabled)
        .windowDismissBehavior(admin.changing > 0 ? .disabled : .automatic)
        .accessibilityIdentifier("admin.window")
        // View > Show Profile / Hide Profile (Option-Command-I) while this window is key, under Players
        .macCommands(inspector: InspectorCommand(isOpen: showsProfile && admin.tab == .players, enabled: admin.tab == .players,
                                                 titles: MacProfileInspectorRules.menuTitles, toggle: { showsProfile.toggle() }))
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
