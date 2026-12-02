import SwiftUI

@main
struct BABOnlineApp: App {
    #if os(iOS)
    /// Orientation policy per window scene (item 27-1).
    @UIApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate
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
        WindowGroup {
            ContentView()
                .inject(graph)
                .onAppear {
                    graph.setupSocket()
                }
                #if os(iOS)
                // the background keep-alive, the mic and the connection check (AppPresence+iOS)
                .onChange(of: scenePhase) { _, newPhase in
                    AppPresence.shared.handleScenePhase(newPhase)
                }
                #elseif os(macOS)
                // the Mac always takes the iPad's regular layouts (size classes are nil on macOS,
                // and a nil `== .regular` check would take the phone branch)
                .environment(\.horizontalSizeClass, .regular)
                .environment(\.verticalSizeClass, .regular)
                // sleep, the screen lock and user switching, never scenePhase (AppPresence+macOS);
                // no App Nap while seated or in voice (AppNapGuard+macOS)
                .onAppear {
                    AppPresence.shared.startMacPresence()
                    AppNapGuard.shared.start(appState: graph.appState)
                }
                #endif
                // a profile sheet of the screen that went away no longer holds the Safety alerts back
                .onChange(of: graph.appState.screen) { _, _ in ProfileSheets.shared.screenChanged() }
        }
    }
}
