import WidgetKit

extension GamesEntry: TimelineEntry {}

/// The timeline: one read for each request (`GamesLoader`).
struct GamesProvider: TimelineProvider {
    private static let loader = GamesLoader(
        session: { GamesWidgetKeychain().read() },
        push: { await GamesProvider.pushDevice() },
        fetch: { await GamesSharedFetch.shared.run($0, push: $1) })

    /// The token WidgetKit has now, else the last one it gave the push handler.
    private static func pushDevice() async -> GamesPushDevice? {
        guard #available(iOS 26.0, macOS 26.0, *) else { return nil }
        let current = await WidgetCenter.shared.currentPushInfo?.token
        return GamesPushDevice(token: current ?? GamesWidgetFiles().pushToken)
    }

    func placeholder(in context: Context) -> GamesEntry {
        GamesEntry(date: .now, state: GamesSample.state(at: .now))
    }

    func getSnapshot(in context: Context, completion: @escaping @Sendable (GamesEntry) -> Void) {
        if context.isPreview { return completion(placeholder(in: context)) }
        Task { completion(await Self.loader.load().entries[0]) }
    }

    func getTimeline(in context: Context, completion: @escaping @Sendable (Timeline<GamesEntry>) -> Void) {
        Task {
            let timeline = await Self.loader.load()
            completion(Timeline(entries: timeline.entries, policy: .after(timeline.next)))
        }
    }
}
