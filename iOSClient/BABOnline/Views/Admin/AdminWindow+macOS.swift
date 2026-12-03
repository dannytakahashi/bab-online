#if os(macOS)
import SwiftUI
import AppKit

/// The Mac's Admin window (plan §3.1; admins only): the panel's five sections in a sidebar, each
/// section's own view in the detail with the status line over it, and the iOS sheet's rules kept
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
                AdminStatusLine(status: admin.status)
                    .padding(.top, admin.status == nil ? 0 : Theme.Space.s2)
                Divider().background(Theme.divider)
                Group {
                    switch admin.tab {
                    case .players: AdminPlayersView(admin: admin)
                    case .merge: AdminMergeView(admin: admin)
                    case .reports: AdminReportsView(admin: admin)
                    case .admins: AdminAdminsView(admin: admin)
                    case .audit: AdminAuditView(admin: admin)
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
            .background(Theme.background.ignoresSafeArea())
            .navigationTitle(admin.tab.title)
            .toolbar {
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
