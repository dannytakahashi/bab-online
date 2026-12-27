import SwiftUI
import WidgetKit

/// The widget extension (docs/claude/ios-widget.md): one widget, Games. What it shows, reads and
/// links to is in BABOnline/GamesWidget/, compiled into the app too, where the unit tests reach it.
@main
struct BABOnlineWidgetBundle: WidgetBundle {
    var body: some Widget { GamesWidget() }
}

struct GamesWidget: Widget {
    /// Extra large is offered on iPad and the Mac only; an iPhone leaves it out by itself.
    private static var families: [WidgetFamily] {
        #if os(iOS)
        return [.systemSmall, .systemMedium, .systemLarge, .systemExtraLarge, .accessoryRectangular, .accessoryInline]
        #else
        return [.systemSmall, .systemMedium, .systemLarge, .systemExtraLarge]
        #endif
    }

    var body: some WidgetConfiguration {
        Self.pushed(StaticConfiguration(kind: GamesWidgetKind.games, provider: GamesProvider()) { GamesWidgetView(entry: $0) }
            .configurationDisplayName(GamesWords.displayName)
            .description(GamesWords.description)
            .supportedFamilies(Self.families))
    }

    /// From iOS 26 the server says when the list changes (`GamesPushHandler`).
    private static func pushed(_ configuration: some WidgetConfiguration) -> some WidgetConfiguration {
        if #available(iOS 26.0, macOS 26.0, *) {
            return configuration.pushHandler(GamesPushHandler.self)
        } else {
            return configuration
        }
    }
}

struct GamesWidgetView: View {
    let entry: GamesEntry
    @Environment(\.widgetFamily) private var family
    @Environment(\.widgetRenderingMode) private var mode

    var body: some View {
        GamesFace(state: entry.state, family: GamesFamily(family), look: GamesLook(rendering: mode))
            .containerBackground(for: .widget) { GamesFelt() }
            // several things have links of their own; a tap between them opens the app
            .widgetURL(GamesFamily(family).link(entry.state).url)
    }
}

/// WidgetKit gave the extension a push token, or a new one: kept, and sent with the next read
/// (`GamesProvider`), which this asks for.
@available(iOS 26.0, macOS 26.0, *)
struct GamesPushHandler: WidgetPushHandler {
    func pushTokenDidChange(_ pushInfo: WidgetPushInfo, widgets: [WidgetInfo]) {
        let files = GamesWidgetFiles()
        guard files.pushToken != pushInfo.token else { return }
        files.keep(pushToken: pushInfo.token)
        WidgetCenter.shared.reloadTimelines(ofKind: GamesWidgetKind.games)
    }
}
