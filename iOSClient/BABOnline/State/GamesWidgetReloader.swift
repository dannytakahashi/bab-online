import Combine
import Foundation
import WidgetKit

/// Asks WidgetKit to refresh the games widget (docs/claude/ios-widget.md, Refreshes): when the
/// session it reads was written or removed, when the main room's lists change in a way it shows,
/// and when the app goes to the background.
@MainActor
final class GamesWidgetReloader {
    static let shared = GamesWidgetReloader()

    /// A burst of list changes is one refresh.
    nonisolated static let listWait: TimeInterval = 3
    /// The least between two refreshes for list changes while the app is not in front: those count
    /// against what the system allows a widget in a day. (A Mac's main room behind other windows
    /// keeps receiving lists.)
    nonisolated static let behindGap: TimeInterval = 120
    /// The sign-in's save and what follows it are one refresh.
    nonisolated static let sessionWait: TimeInterval = 0.5

    private let ask: () -> Void
    private let isFront: @MainActor () -> Bool
    private var watchers: [AnyCancellable] = []
    private var lastAsked: Date?
    /// The refresh waiting for `behindGap`; it reads whatever is on by then.
    private var waiting: DispatchWorkItem?

    init(isFront: @escaping @MainActor () -> Bool = { SystemPushCenter.appIsFront },
         reload: @escaping () -> Void = { WidgetCenter.shared.reloadTimelines(ofKind: GamesWidgetKind.games) }) {
        self.isFront = isFront
        ask = reload
    }

    private func reload() {
        waiting?.cancel()
        waiting = nil
        lastAsked = Date()
        ask()
    }

    private func listChanged(gap: TimeInterval) {
        let left = isFront() ? 0 : gap - (lastAsked.map { Date().timeIntervalSince($0) } ?? gap)
        guard left > 0 else { return reload() }
        guard waiting == nil else { return }
        let item = DispatchWorkItem { [weak self] in self?.reload() }
        waiting = item
        DispatchQueue.main.asyncAfter(deadline: .now() + left, execute: item)
    }

    func attach(auth: AuthState, mainRoom: MainRoomState, presence: AppPresence? = nil,
                listWait: TimeInterval = listWait, sessionWait: TimeInterval = sessionWait, behindGap: TimeInterval = behindGap) {
        let session = auth.widgetSessionChanged
            .debounce(for: .seconds(sessionWait), scheduler: DispatchQueue.main)
        // unchanged since the last refresh, not since the last event: there and back is nothing
        var last = Shown(mainRoom.lobbies, mainRoom.inProgressGames, mainRoom.tournaments)
        let lists = Publishers.CombineLatest3(mainRoom.$lobbies, mainRoom.$inProgressGames, mainRoom.$tournaments)
            .map(Shown.init)
            .debounce(for: .seconds(listWait), scheduler: DispatchQueue.main)
            .filter { shown in
                defer { last = shown }
                return shown != last
            }
        let background = (presence ?? .shared).transitions.filter { $0 == .background }.map { _ in () }
        watchers = [
            session.sink { [weak self] in self?.reload() },
            lists.sink { [weak self] _ in self?.listChanged(gap: behindGap) },
            background.sink { [weak self] in self?.reload() },
        ]
    }

    /// What the widget shows of the main room's lists: its first items (`GamesList.items`' order),
    /// as many as the largest family has rows, and how many of each kind. Not pictures, hosts or who
    /// watches: a watcher who comes or goes is not worth a refresh.
    struct Shown: Equatable {
        struct Row: Equatable {
            let id: String
            var texts: [String] = []
            var numbers: [Int?] = []
        }

        let rows: [Row]
        let counts: [Int]

        init(_ lobbies: [Lobby], _ games: [Lobby], _ tournaments: [TournamentSummary]) {
            func hasSeat(_ lobby: Lobby) -> Bool { lobby.members < lobby.mode.seats }
            let rows = (lobbies.filter(hasSeat) + lobbies.filter { !hasSeat($0) })
                .map { Row(id: $0.id, texts: [$0.name] + $0.memberList, numbers: [$0.members, $0.seatsTotal]) }
                + games.map { game in
                    let p = game.progress
                    return Row(id: game.id, texts: game.memberList + (p?.soloScores?.map(\.name) ?? []),
                               numbers: [p?.currentHand, p?.team1Score, p?.team2Score] + (p?.soloScores?.map(\.score) ?? []))
                }
                + tournaments.map { Row(id: $0.id, texts: [$0.name, $0.phase], numbers: [$0.currentRound, $0.totalRounds, $0.cut ? 1 : 0]) }
            self.rows = Array(rows.prefix(GamesFamily.mostRows))
            counts = [lobbies.count, games.count, tournaments.count]
        }
    }
}

/// A tap on the games widget. A lobby joins as a tapped notification does (`NewGameTaps`: from the
/// main room only, kept until it is ready, the refusal's toasts); a game or a tournament only opens
/// the app, which WidgetKit has done.
@MainActor
enum GamesWidgetTaps {
    static func open(_ url: URL, taps: NewGameTaps? = nil) {
        guard let link = GamesLink(url) else { return }
        #if os(macOS)
        // the system activates the app, but leaves a minimized window in the Dock
        if !MacAppDelegate.underXCTest { MacNotificationClicks.showMainWindow() }
        #endif
        if case let .lobby(id, host) = link { (taps ?? .shared).tapped(NewGameTap(lobbyId: id, host: host)) }
    }
}
