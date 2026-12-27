import SwiftUI

@main
struct BABOnlineApp: App {
    #if os(iOS)
    /// Orientation policy per window scene (item 27-1).
    @UIApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate
    #elseif os(macOS)
    /// One window is the app; quitting sends the SFU leave first (App/MacAppDelegate.swift).
    @NSApplicationDelegateAdaptor(MacAppDelegate.self) private var appDelegate
    #endif
    /// The state objects and the socket's wiring (App/AppGraph.swift).
    @StateObject private var graph: AppGraph
    @Environment(\.scenePhase) private var scenePhase

    init() {
        // made here, as the state objects were made in this init before AppGraph
        let graph = AppGraph()
        _graph = StateObject(wrappedValue: graph)
    }

    var body: some Scene {
        #if os(iOS)
        WindowGroup {
            ContentView()
                .inject(graph)
                .onAppear {
                    graph.setupSocket()
                }
                // the background keep-alive, the mic and the connection check (AppPresence+iOS)
                .onChange(of: scenePhase) { _, newPhase in
                    AppPresence.shared.handleScenePhase(newPhase)
                }
                // a profile sheet of the screen that went away no longer holds the Safety alerts back
                .onChange(of: graph.appState.screen) { _, _ in ProfileSheets.shared.screenChanged() }
                // a tap on the games widget (GamesLink: WidgetKit opens the app with it)
                .onOpenURL { GamesWidgetTaps.open($0) }
        }
        #elseif os(macOS)
        // one main window, never a second: one socket per process means one ContentView (§3.1)
        Window("BAB Online", id: "main") {
            ContentView()
                // the menus' screen and session, New Game's choices, the window's subtitle
                // (BABCommands); inside `inject`, whose environment objects it reads
                .macAppCommands()
                .inject(graph)
                .onAppear {
                    graph.setupSocket()
                }
                // the Mac always takes the iPad's regular layouts (size classes are nil on macOS,
                // and a nil `== .regular` check would take the phone branch)
                .environment(\.horizontalSizeClass, .regular)
                .environment(\.verticalSizeClass, .regular)
                // sleep, the screen lock and user switching, never scenePhase (AppPresence+macOS);
                // no App Nap while seated or in voice (AppNapGuard+macOS)
                .onAppear {
                    AppPresence.shared.startMacPresence()
                    AppNapGuard.shared.start(appState: graph.appState)
                    // Cmd-= as View > Larger Table, beside the menu's Cmd-+ (App/TableSizeKeys+macOS)
                    TableSizeKeys.install()
                    #if DEBUG
                    // agents' probes: -uiProbeDump, -uiSnapshotTo, the window's origin (Debug/MacProbes+macOS)
                    MacProbes.start(appState: graph.appState)
                    #endif
                }
                // a profile sheet of the screen that went away no longer holds the Safety alerts back
                .onChange(of: graph.appState.screen) { _, _ in ProfileSheets.shared.screenChanged() }
                // a click on the games widget that launched the app; while it is running,
                // MacAppDelegate's application(_:open:) hears it instead
                .onOpenURL { GamesWidgetTaps.open($0) }
                #if DEBUG
                // agents' snapshots: -uiOpenSettings <pane>, -uiOpenWindow <id> (Debug/MacProbes+macOS)
                .modifier(MacProbeWindows())
                #endif
                .frame(minWidth: MacWindow.minSize.width, minHeight: MacWindow.minSize.height)
        }
        // the menus and their shortcuts (plan §3.4)
        .commands { BABCommands(auth: graph.authState) }
        .defaultSize(MacWindow.defaultSize)
        .windowResizability(.contentMinSize)
        .windowToolbarStyle(.unified)
        // a hosted unit-test run opens no window
        .defaultLaunchBehavior(MacAppDelegate.underXCTest ? .suppressed : .automatic)

        // Cmd-, (the app menu's Settings…): Account, Sound, Voice, Table (and Advanced in Debug
        // builds), from the same state objects as the main window (Views/Settings)
        Settings {
            MacSettingsView()
                .inject(graph)
                .environment(\.horizontalSizeClass, .regular)
                .environment(\.verticalSizeClass, .regular)
        }

        // the Stats and Admin windows, with sidebars (App/MacAuxWindows.swift); iOS keeps sheets
        MacAuxWindows(graph: graph)
        #endif
    }
}
