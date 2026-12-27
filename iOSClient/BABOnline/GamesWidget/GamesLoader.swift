import Foundation

/// What the widget shows at a moment.
enum GamesState: Equatable, Sendable {
    /// `aged`: read half an hour ago or more, so it says when.
    case list(GamesList, readAt: Date, aged: Bool)
    /// Too old to show (or never read): open the app to see.
    case expired
    case signedOut

    /// The first thing on.
    var items: [GamesItem] { if case .list(let list, _, _) = self { return list.items } else { return [] } }

    /// The tap target of a widget with one: its item, else the app.
    var link: GamesLink { items.first?.link ?? .app }
}

struct GamesEntry: Equatable, Sendable {
    let date: Date
    let state: GamesState
}

/// The timeline's ages (docs/claude/ios-widget.md, Ages): the system decides when a widget is
/// refreshed, so each timeline also holds what to show if nothing comes.
struct GamesTimeline: Equatable, Sendable {
    let entries: [GamesEntry]
    /// When to ask again (`TimelineReloadPolicy.after`).
    let next: Date

    static let agedAfter: TimeInterval = 30 * 60
    static let expiresAfter: TimeInterval = 2 * 60 * 60
    static let refreshBusy: TimeInterval = 15 * 60
    /// The system asks later than told: early enough that an empty list is read again before it
    /// is marked as aged.
    static let refreshQuiet: TimeInterval = 20 * 60
    static let refreshSignedOut: TimeInterval = 30 * 60

    static func of(_ list: GamesList, readAt: Date, now: Date) -> GamesTimeline {
        // a clock set back does not make a list younger than new
        let readAt = min(readAt, now)
        func state(at date: Date) -> GamesState {
            let age = date.timeIntervalSince(readAt)
            return age >= expiresAfter ? .expired : .list(list, readAt: readAt, aged: age >= agedAfter)
        }
        let dates = [now] + [agedAfter, expiresAfter].map { readAt.addingTimeInterval($0) }.filter { $0 > now }
        return GamesTimeline(entries: dates.map { GamesEntry(date: $0, state: state(at: $0)) },
                             next: now.addingTimeInterval(list.isEmpty ? refreshQuiet : refreshBusy))
    }

    static func signedOut(now: Date) -> GamesTimeline {
        GamesTimeline(entries: [GamesEntry(date: now, state: .signedOut)], next: now.addingTimeInterval(refreshSignedOut))
    }

    static func unread(now: Date) -> GamesTimeline {
        GamesTimeline(entries: [GamesEntry(date: now, state: .expired)], next: now.addingTimeInterval(refreshBusy))
    }
}

/// What the extension keeps in its own container: the last list read, and the push token
/// WidgetKit last gave. Files, not UserDefaults (a required-reason API).
struct GamesWidgetFiles: Sendable {
    /// The last answer, whose it was and when it was read.
    struct Kept: Codable, Equatable, Sendable {
        let username: String
        let server: String
        let readAt: Date
        let answer: Data
    }

    let folder: URL

    init(folder: URL = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        .appendingPathComponent("Games", isDirectory: true)) {
        self.folder = folder
    }

    private var keptURL: URL { folder.appendingPathComponent("last-list.json") }
    private var tokenURL: URL { folder.appendingPathComponent("push-token") }

    /// The last list, if it is this session's account and server.
    func kept(for session: GamesWidgetSession) -> (list: GamesList, readAt: Date)? {
        guard let data = try? Data(contentsOf: keptURL), let kept = try? JSONDecoder().decode(Kept.self, from: data),
              kept.username == session.username, kept.server == session.server,
              let list = GamesList.from(kept.answer) else { return nil }
        return (list, kept.readAt)
    }

    func keep(_ answer: Data, of session: GamesWidgetSession, readAt: Date) {
        let kept = Kept(username: session.username, server: session.server, readAt: readAt, answer: answer)
        if let data = try? JSONEncoder().encode(kept) { write(data, to: keptURL) }
    }

    func dropList() { try? FileManager.default.removeItem(at: keptURL) }

    var pushToken: Data? { try? Data(contentsOf: tokenURL) }
    func keep(pushToken: Data) { write(pushToken, to: tokenURL) }

    private func write(_ data: Data, to url: URL) {
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try? data.write(to: url, options: .atomic)
    }
}

/// One timeline: the session, the read, the last list when the read fails.
struct GamesLoader {
    var session: () -> GamesWidgetSessionRead
    var push: () async -> GamesPushDevice? = { nil }
    var fetch: (GamesWidgetSession, GamesPushDevice?) async -> GamesFetch.Answer = { await GamesFetch.run($0, push: $1) }
    var files = GamesWidgetFiles()
    var now: () -> Date = Date.init

    func load() async -> GamesTimeline {
        let session: GamesWidgetSession
        switch self.session() {
        case .signedIn(let s): session = s
        case .signedOut:
            files.dropList()
            return .signedOut(now: now())
        case .locked: return .unread(now: now())
        }
        switch await fetch(session, await push()) {
        case .list(let data):
            guard let list = GamesList.from(data) else { return .unread(now: now()) }
            let readAt = now()
            files.keep(data, of: session, readAt: readAt)
            return .of(list, readAt: readAt, now: readAt)
        case .signedOut:
            files.dropList()
            return .signedOut(now: now())
        case .failed:
            guard let kept = files.kept(for: session) else { return .unread(now: now()) }
            return .of(kept.list, readAt: kept.readAt, now: now())
        }
    }
}

/// Widgets on several screens ask at the same moment: the ones asking for the same session, with
/// the same push token, share one read. A token WidgetKit has just given goes out with a read of
/// its own.
actor GamesSharedFetch {
    static let shared = GamesSharedFetch()
    /// How long an answer serves the widgets that ask just after it came. Shorter than the wait
    /// between a change and the reload it causes (`GamesWidgetReloader.listWait`, the server's
    /// push), so a reload never gets the list from before its change.
    static let kept: TimeInterval = 1

    private var last: (key: String, answer: GamesFetch.Answer, at: ContinuousClock.Instant)?
    private var running: [String: Task<GamesFetch.Answer, Never>] = [:]

    func run(_ session: GamesWidgetSession, push: GamesPushDevice?,
             fetch: @escaping @Sendable (GamesWidgetSession, GamesPushDevice?) async -> GamesFetch.Answer = { await GamesFetch.run($0, push: $1) }) async -> GamesFetch.Answer {
        let key = [session.server, session.username, session.sessionToken, push?.token ?? ""].joined(separator: "\n")
        if let last, last.key == key, last.at.duration(to: .now) < .seconds(Self.kept) { return last.answer }
        last = nil
        if let task = running[key] { return await task.value }
        let task = Task { await fetch(session, push) }
        running[key] = task
        let answer = await task.value
        running[key] = nil
        // a failed read is tried again
        if answer != .failed { last = (key, answer, .now) }
        return answer
    }
}
