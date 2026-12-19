import Foundation
import Combine

/// One scope's stats on a profile: the last good numbers stay while a refresh runs or after
/// one fails.
struct ProfileStatsLoad: Equatable {
    var stats: ProfileStats?
    var isLoading = false
    var failure: StatsFailure?
}

/// The outcome of a picture change (the web's toasts: "Profile picture updated!", ...).
struct PictureNotice: Equatable {
    let id = UUID()
    let success: Bool
    let message: String

    static func == (a: PictureNotice, b: PictureNotice) -> Bool { a.id == b.id }
}

/// Profiles (iOS 1.2.2): my own in the Settings sheet (`getProfile` -> `profileResponse`, the
/// picture changes `updateProfilePic` -> `profilePicUpdateResponse` and `uploadProfilePic` ->
/// `profilePicUploadResponse`) and the one other player being looked at (`getPlayerProfile` ->
/// `playerProfileResponse`). Stats are kept per scope (All / Humans / Bots, the Stats sheet's
/// choice); every request names its scope, so a success says which page it fills. Main thread
/// only (the socket handler hops to it).
///
/// Instant profiles (owner 2026-12-06: "they should feel instant"): every answer for another
/// player is kept in memory (`cache`, by the name asked for, per scope; never on disk, cleared
/// when the account changes), so opening a profile shows the last answer at once with no
/// spinner and asks again behind it (stale-while-revalidate: the page changes only if the answer
/// differs). The online list prefetches (`prefetch`), a few names at a time inside a budget well
/// under the server's 30 / 10 s limit; a game's end, a badge, an own picture change and an admin
/// rename / merge / delete mark entries old (`invalidate` / `forget`); "Player not found"
/// removes one; an entry older than `maxAge` is never shown.
final class ProfileState: ObservableObject {
    // MARK: Mine

    /// The account the own profile below belongs to ("" before the first request).
    @Published private(set) var ownUsername = ""
    /// My stock picture and my custom picture's path, once a reply or a change said them.
    @Published private(set) var ownStockPic: Int?
    @Published private(set) var ownAvatarPath: String?
    /// The picture just uploaded, shown at once (the server's copy loads from `ownAvatarPath` later).
    @Published private(set) var ownUploaded: PlatformImage?
    @Published private(set) var ownLoads: [StatsScope: ProfileStatsLoad] = [:]
    /// My earned badges, from the latest successful profileResponse (nil before one).
    @Published private(set) var ownBadges: [EarnedBadge]?
    /// My tournament history from the latest successful profileResponse (nil before one, or from
    /// a server without it; TournamentHistory).
    @Published private(set) var ownTournaments: TournamentHistory?
    /// A picture change is waiting for its answer.
    @Published private(set) var pictureBusy = false
    @Published var pictureNotice: PictureNotice?

    /// What the avatar caches load for my picture; nil before the first reply.
    var ownPictureKey: String? { ownAvatarPath ?? ownStockPic.map(String.init) }

    // MARK: Another player

    struct Viewed: Equatable {
        /// The name asked for (a chat line's, a seat's).
        let requested: String
        /// The reply's player (a merged account's old name answers with the account it joined).
        var username: String?
        var pictureKey: String?
        var loads: [StatsScope: ProfileStatsLoad] = [:]
        /// Their earned badges, from the latest successful reply (nil before one).
        var badges: [EarnedBadge]?
        /// Their tournament history from the latest successful reply (nil before one).
        var tournaments: TournamentHistory?
        fileprivate let token: Int

        var displayName: String { username ?? requested }
    }

    /// Every open profile, by the view that shows it (each PlayerProfileView's own id): on the Mac
    /// several stay up at once (the Players, Admin and Stats windows' inspectors beside a seat's
    /// popover or a chat line's sheet; review of the native profile, 2026-12-04: with one slot a
    /// second profile left the first spinning on "Loading statistics…" for good), on iOS one.
    @Published private(set) var viewedBy: [UUID: Viewed] = [:]

    /// The slot of callers that name no viewer (one profile at a time: the unit tests).
    static let soleViewer = UUID(uuidString: "00000000-0000-0000-0000-000000000001")!

    /// The one open profile of callers that name no viewer.
    var viewed: Viewed? { viewedBy[Self.soleViewer] }

    /// `viewer`'s open profile.
    func viewed(by viewer: UUID) -> Viewed? { viewedBy[viewer] }

    // MARK: Cache (memory only)

    /// One player's last answers (playerProfileResponse), whatever the scope asked.
    struct CachedProfile: Equatable {
        /// The reply's player (a merged account's old name answers with the account it joined).
        var username: String
        var pictureKey: String?
        var stats: [StatsScope: ProfileStats] = [:]
        /// When each scope was last answered; emptied by `invalidate` (fetched again even if recent).
        var fetchedAt: [StatsScope: Date] = [:]
        var badges: [EarnedBadge]?
        var tournaments: TournamentHistory?
        /// The last answer of any scope (the `maxAge` clock).
        var updatedAt: Date
    }

    /// The cached answers by the name asked for (not @Published: views read it through `preview`
    /// and the open profiles).
    private(set) var cache: [String: CachedProfile] = [:]
    /// A scope answered this recently is not prefetched again (the server's own caches are 60 s).
    static let freshFor: TimeInterval = 60
    /// An entry older than this is never shown: the next open shows the spinner again.
    static let maxAge: TimeInterval = 600
    /// At most this many names per prefetch call (the online list's first rows, a hover's one).
    static let prefetchMax = 8
    /// getPlayerProfile requests of every kind sent in the last `budgetWindow` at which prefetching
    /// stops (the server allows 30 per 10 s per socket, rateLimiter; opens are never held back).
    static let prefetchBudget = 12
    static let budgetWindow: TimeInterval = 10
    /// At most this many players are kept (the oldest answers go first).
    static let cacheLimit = 200
    /// Tests move the clock.
    var now: () -> Date = Date.init
    private var sendTimes: [Date] = []

    /// `username`'s cached entry while it is younger than `maxAge`.
    func cached(_ username: String) -> CachedProfile? {
        guard let e = cache[username] else { return nil }
        return now().timeIntervalSince(e.updatedAt) < Self.maxAge ? e : nil
    }

    /// What a profile of `username` shows before its view has opened it (its first frame): the
    /// cached answer, else my own profile's when it is my name; nil when nothing is known.
    func preview(_ username: String) -> Viewed? {
        var v = Viewed(requested: username, token: -1)
        return seed(&v) ? v : nil
    }

    /// Fills a new open profile from the cache (or my own answers for my own name). False when
    /// nothing is known.
    private func seed(_ v: inout Viewed) -> Bool {
        if let e = cached(v.requested) {
            v.username = e.username
            v.pictureKey = e.pictureKey
            v.loads = e.stats.mapValues { ProfileStatsLoad(stats: $0) }
            v.badges = e.badges
            v.tournaments = e.tournaments
            return true
        }
        if v.requested == ownUsername, !ownUsername.isEmpty, ownLoads.values.contains(where: { $0.stats != nil }) {
            v.username = ownUsername
            v.pictureKey = ownPictureKey
            v.loads = ownLoads.compactMapValues { $0.stats.map { ProfileStatsLoad(stats: $0) } }
            v.badges = ownBadges
            v.tournaments = ownTournaments
            return true
        }
        return false
    }

    /// Keeps an answer under the name asked for.
    private func remember(_ p: PlayerProfile, scope: StatsScope, as key: String) {
        let t = now()
        var e = cached(key) ?? CachedProfile(username: p.username, updatedAt: t)
        if e.username != p.username { e = CachedProfile(username: p.username, updatedAt: t) }
        e.pictureKey = p.pictureKey
        e.stats[scope] = p.stats
        e.fetchedAt[scope] = t
        e.badges = p.badges
        e.tournaments = p.tournaments
        e.updatedAt = t
        cache[key] = e
        if cache.count > Self.cacheLimit, let oldest = cache.min(by: { $0.value.updatedAt < $1.value.updatedAt })?.key {
            cache[oldest] = nil
        }
    }

    /// Asks for the profiles of `names` in `scope` ahead of a click (the Players list as it
    /// appears, a row under the pointer on the Mac): at most `prefetchMax` per call, nothing
    /// fresh (`freshFor`), already waiting or open, no bot, and nothing once `prefetchBudget`
    /// requests went out in the last `budgetWindow`. Returns the names asked for.
    @discardableResult
    func prefetch(_ names: [String], scope: StatsScope) -> [String] {
        let t = now()
        sendTimes.removeAll { t.timeIntervalSince($0) >= Self.budgetWindow }
        var sent: [String] = []
        var seen = Set<String>()
        for name in names where seen.insert(name).inserted {
            if sent.count >= Self.prefetchMax || sendTimes.count >= Self.prefetchBudget { break }
            if name.isEmpty || name.hasPrefix("🤖") { continue }
            if let at = cached(name)?.fetchedAt[scope], t.timeIntervalSince(at) < Self.freshFor { continue }
            if playerWaiting.contains(where: { $0.username == name && $0.scope == scope }) { continue }
            sendPlayerRequest(name, scope, token: Self.prefetchToken, quiet: true)
            sent.append(name)
        }
        return sent
    }

    /// Something about these players changed (a game they played ended, a badge, a picture):
    /// their entries are fetched again by the next prefetch, and an open profile of theirs asks
    /// again quietly. nil: everyone.
    func invalidate(_ names: [String]?) {
        let set = names.map(Set.init)
        for key in cache.keys where set.map({ $0.contains(key) || $0.contains(cache[key]!.username) }) ?? true {
            cache[key]?.fetchedAt = [:]
        }
        refreshOpen(matching: set)
    }

    /// These names no longer mean what they meant (an admin rename, merge or delete): their
    /// entries go, and an open profile of theirs asks again.
    func forget(_ names: [String]) {
        let set = Set(names)
        cache = cache.filter { !set.contains($0.key) && !set.contains($0.value.username) }
        refreshOpen(matching: set)
    }

    /// A game ended: its players' entries are old (s2c gameEnd's `playerStats[pos].username`).
    /// A payload that names nobody marks everyone.
    func gameEnded(_ dict: [String: Any]) {
        let names = (dict["playerStats"] as? [String: Any])?.values
            .compactMap { ($0 as? [String: Any])?["username"] as? String } ?? []
        invalidate(names.isEmpty ? nil : names + [ownUsername])
    }

    /// s2c badgesAwarded (always mine): my entry is old.
    func badgesAwarded() {
        if !ownUsername.isEmpty { invalidate([ownUsername]) }
    }

    /// Another account, or none (sign-out, a forced sign-out, a deletion): nothing cached stays.
    func clearCache() {
        cache = [:]
        sendTimes = []
    }

    private func refreshOpen(matching set: Set<String>?) {
        for (viewer, v) in viewedBy where set.map({ $0.contains(v.requested) || v.username.map($0.contains) == true }) ?? true {
            for scope in v.loads.keys { requestViewed(scope: scope, viewer: viewer) }
        }
    }

    // MARK: Requests (the emitters; tests and fixture mode replace them)

    var sendOwn: (StatsScope) -> Void = { ProfileEmitter.getProfile(scope: $0) }
    var sendPlayer: (String, StatsScope) -> Void = { ProfileEmitter.getPlayerProfile(username: $0, scope: $1) }
    var sendStockPic: (Int) -> Void = { ProfileEmitter.updateProfilePic($0) }
    var sendUpload: (String) -> Void = { ProfileEmitter.uploadProfilePic(imageData: $0) }
    /// How long a request may wait for its reply.
    var timeout: TimeInterval = 10

    static let noAnswer = "No answer from the server. Try again."
    /// playerProfileResponse's failure for a name with no account (server profileHandlers.js;
    /// server/socket/__tests__/iosCopies.test.js holds this copy to the server's).
    static let playerNotFound = "Player not found"

    private var serial = 0
    private func nextId() -> Int { serial += 1; return serial }

    /// Own stats requests in the order sent (a failure names no scope: it answers the oldest).
    private var ownWaiting: [(id: Int, scope: StatsScope)] = []
    /// A getPlayerProfile on its way. `quiet`: the profile already shows an answer for that scope
    /// (from the cache), so it neither dims nor shows a failure (only "Player not found" does).
    private struct PlayerRequest { let id: Int; var token: Int; let username: String; let scope: StatsScope; var quiet: Bool }
    /// The token of a prefetch (no open profile; `nextId` starts at 1).
    private static let prefetchToken = 0
    /// getPlayerProfile requests in the order sent, earlier sheets' included, so a late answer
    /// to an earlier sheet is not shown under the open one.
    private var playerWaiting: [PlayerRequest] = []
    private var pictureRequest = 0
    private var lastOwnScope: StatsScope = .standard
    private var pendingUpload: PlatformImage?
    private var forgetObserver: NSObjectProtocol?

    init() {
        forgetObserver = NotificationCenter.default.addObserver(forName: ProfileCacheNotice.forgetNames, object: nil,
                                                                queue: .main) { [weak self] note in
            guard let names = note.userInfo?["names"] as? [String] else { return }
            self?.forget(names)
        }
    }

    deinit {
        if let forgetObserver { NotificationCenter.default.removeObserver(forgetObserver) }
    }

    // MARK: - Mine

    /// Asks for my stats in `scope` unless that request is already waiting. Another account
    /// than the last one (a sign-out, a deletion) starts from nothing.
    func requestOwn(username: String, scope: StatsScope) {
        if username != ownUsername { resetOwn(username: username) }
        lastOwnScope = scope
        var load = ownLoads[scope] ?? ProfileStatsLoad()
        if load.isLoading || ownWaiting.contains(where: { $0.scope == scope }) { return }
        // numbers already shown stay as they are while they are checked (no dimming)
        load.isLoading = load.stats == nil
        load.failure = nil
        if ownLoads[scope] != load { ownLoads[scope] = load }
        let id = nextId()
        ownWaiting.append((id, scope))
        sendOwn(scope)
        DispatchQueue.main.asyncAfter(deadline: .now() + timeout) { [weak self] in
            guard let self, let i = self.ownWaiting.firstIndex(where: { $0.id == id }) else { return }
            self.ownWaiting.remove(at: i)
            // a quiet check that got no answer keeps the numbers shown, with no failure
            if self.ownLoads[scope]?.stats == nil { self.finishOwn(scope, failure: .noReply) }
        }
    }

    /// profileResponse.
    func applyOwn(response dict: [String: Any]) {
        if let profile = PlayerProfile.from(response: dict) {
            // every request named its scope, so a success without an echo is human games
            // (an echo this build does not know: dropped)
            guard let scope = StatsScope.echo(of: dict) ?? .some(.human), profile.username == ownUsername else { return }
            if let i = ownWaiting.firstIndex(where: { $0.scope == scope }) { ownWaiting.remove(at: i) }
            if ownStockPic != profile.profilePic { ownStockPic = profile.profilePic }
            if profile.avatarPath != ownAvatarPath {
                ownAvatarPath = profile.avatarPath
                ownUploaded = nil
            }
            if ownLoads[scope]?.stats != profile.stats { ownLoads[scope, default: ProfileStatsLoad()].stats = profile.stats }
            // the same badges whatever the scope: every success says them
            if ownBadges != profile.badges { ownBadges = profile.badges }
            // the same history whatever the scope (a tournament is not a game)
            if ownTournaments != profile.tournaments { ownTournaments = profile.tournaments }
            finishOwn(scope, failure: nil)
        } else if !ownWaiting.isEmpty {
            let head = ownWaiting.removeFirst()
            finishOwn(head.scope, failure: StatsFailure(message: Self.message(dict, "Failed to load profile")))
        }
    }

    private func finishOwn(_ scope: StatsScope, failure: StatsFailure?) {
        var load = ownLoads[scope] ?? ProfileStatsLoad()
        load.isLoading = false
        load.failure = failure
        // an unchanged answer publishes nothing (no redraw)
        if ownLoads[scope] != load { ownLoads[scope] = load }
    }

    private func resetOwn(username: String) {
        ownUsername = username
        ownStockPic = nil
        ownAvatarPath = nil
        ownUploaded = nil
        ownLoads = [:]
        ownBadges = nil
        ownTournaments = nil
        ownWaiting = []
        pictureBusy = false
        pictureNotice = nil
        pictureRequest += 1
        pendingUpload = nil
    }

    // MARK: - My picture

    /// Choose Avatar: a stock picture (1...82).
    func chooseStockPic(_ number: Int) {
        guard !pictureBusy, (1...ProfilePicture.stockCount).contains(number) else { return }
        beginPictureChange()
        sendStockPic(number)
    }

    /// Upload Photo: a picked file, cropped and encoded as the web does it (ProfilePicture).
    func upload(imageData data: Data) {
        guard !pictureBusy else { return }
        upload(prepared: ProfilePicture.upload(from: data))
    }

    /// The same with the image already made (the Settings sheet makes it off the main thread).
    func upload(prepared: Result<(url: String, image: PlatformImage), ProfilePicture.Failure>) {
        guard !pictureBusy else { return }
        switch prepared {
        case .failure(let failure):
            pictureNotice = PictureNotice(success: false, message: failure.message)
        case .success(let made):
            beginPictureChange()
            pendingUpload = made.image
            sendUpload(made.url)
        }
    }

    /// The picked photo could not be read at all.
    func uploadFailed(_ failure: ProfilePicture.Failure = .unreadable) {
        pictureNotice = PictureNotice(success: false, message: failure.message)
    }

    private func beginPictureChange() {
        pictureBusy = true
        pictureNotice = nil
        pendingUpload = nil
        pictureRequest += 1
        let request = pictureRequest
        DispatchQueue.main.asyncAfter(deadline: .now() + timeout) { [weak self] in
            guard let self, self.pictureBusy, self.pictureRequest == request else { return }
            self.pictureBusy = false
            self.pendingUpload = nil
            self.pictureNotice = PictureNotice(success: false, message: Self.noAnswer)
        }
    }

    /// profilePicUpdateResponse: the stock picture is mine now (the web shows it in place of a
    /// custom one too).
    func applyStockPic(response dict: [String: Any]) {
        pictureBusy = false
        if dict["success"] as? Bool == true, let n = StatsWire.int(dict["profilePic"]), (1...ProfilePicture.stockCount).contains(n) {
            let hadCustom = ownAvatarPath != nil || ownUploaded != nil
            ownStockPic = n
            ownAvatarPath = nil
            ownUploaded = nil
            pictureNotice = PictureNotice(success: true, message: "Profile picture updated!")
            // my picture changed: the cached copy of my own profile goes (my row shows mine)
            forget([ownUsername])
            // with a custom picture before, the server says which one others see now (a server
            // that keeps the custom picture answers with its avatarUrl again): the hero follows it
            if hadCustom, !ownUsername.isEmpty { requestOwn(username: ownUsername, scope: lastOwnScope) }
        } else {
            pictureNotice = PictureNotice(success: false, message: Self.message(dict, "Failed to update profile picture"))
        }
    }

    /// profilePicUploadResponse: the picture sent is shown at once; `avatarUrl` (the new
    /// version's path) is what every cache loads from now on.
    func applyUpload(response dict: [String: Any]) {
        pictureBusy = false
        let sent = pendingUpload
        pendingUpload = nil
        if dict["success"] as? Bool == true {
            ownAvatarPath = StatsWire.string(dict["avatarUrl"]).flatMap { HTTPAvatarLoader.isAvatarPath($0) ? $0 : nil }
            ownUploaded = sent ?? StatsWire.string(dict["customProfilePic"]).flatMap(ProfilePicture.image(fromDataURL:))
            pictureNotice = PictureNotice(success: true, message: "Profile picture uploaded!")
            // my picture changed: the cached copy of my own profile goes (my row shows mine)
            forget([ownUsername])
        } else {
            pictureNotice = PictureNotice(success: false, message: Self.message(dict, "Failed to upload profile picture"))
        }
    }

    // MARK: - Another player

    /// Opens `username`'s profile in `viewer`'s slot (its view shows it) and asks for `scope`.
    /// A cached answer shows at once (no spinner) and is checked behind it.
    func view(_ username: String, scope: StatsScope, viewer: UUID = soleViewer) {
        var v = Viewed(requested: username, token: nextId())
        _ = seed(&v)
        viewedBy[viewer] = v
        requestViewed(scope: scope, viewer: viewer)
    }

    /// Asks for `viewer`'s open profile's stats in `scope` unless that request is already waiting.
    func requestViewed(scope: StatsScope, viewer: UUID = soleViewer) {
        guard var v = viewedBy[viewer] else { return }
        var load = v.loads[scope] ?? ProfileStatsLoad()
        if playerWaiting.contains(where: { $0.token == v.token && $0.scope == scope }) { return }
        // a cached page stays as it is while it is checked (no dimming, no spinner)
        let quiet = load.stats != nil
        load.isLoading = !quiet
        load.failure = nil
        v.loads[scope] = load
        setViewed(v, viewer)
        // a prefetch of this name and scope already on its way answers for this profile too
        if let i = playerWaiting.firstIndex(where: { $0.token == Self.prefetchToken && $0.username == v.requested && $0.scope == scope }) {
            playerWaiting[i].token = v.token
            playerWaiting[i].quiet = quiet
            return
        }
        sendPlayerRequest(v.requested, scope, token: v.token, quiet: quiet)
    }

    private func sendPlayerRequest(_ username: String, _ scope: StatsScope, token: Int, quiet: Bool) {
        let id = nextId()
        playerWaiting.append(PlayerRequest(id: id, token: token, username: username, scope: scope, quiet: quiet))
        sendTimes.append(now())
        sendPlayer(username, scope)
        DispatchQueue.main.asyncAfter(deadline: .now() + timeout) { [weak self] in
            guard let self, let i = self.playerWaiting.firstIndex(where: { $0.id == id }) else { return }
            let request = self.playerWaiting.remove(at: i)
            self.finishViewed(request, failure: .noReply)
        }
    }

    /// Stores `v` only when it differs, so an unchanged answer redraws nothing.
    private func setViewed(_ v: Viewed, _ viewer: UUID) {
        if viewedBy[viewer] != v { viewedBy[viewer] = v }
    }

    /// `requested`'s view closed (a newer profile in that slot stays; other viewers' are theirs).
    func closeViewed(_ requested: String, viewer: UUID = soleViewer) {
        if viewedBy[viewer]?.requested == requested { viewedBy[viewer] = nil }
    }

    /// The viewer whose open profile carries `token` (a request's), if it is still open.
    private func viewer(of token: Int) -> UUID? {
        viewedBy.first(where: { $0.value.token == token })?.key
    }

    /// playerProfileResponse. A success names its player and scope: it answers the oldest
    /// request for that name and scope, else (a merged account's old name) the one request of
    /// that scope when only one waits; with several waiting it could be any of them (a reply
    /// lost or overtaken would put one player's numbers under another's name, review of the
    /// native profile, 2026-12-04), so it is dropped and they time out. A failure names nothing:
    /// it answers the oldest request.
    func applyPlayer(response dict: [String: Any]) {
        if let profile = PlayerProfile.from(response: dict) {
            guard let scope = StatsScope.echo(of: dict) ?? .some(.human) else { return }
            var tokens: [Int]
            let ofScope = playerWaiting.indices.filter { playerWaiting[$0].scope == scope }
            if let i = ofScope.first(where: { playerWaiting[$0].username == profile.username })
                ?? (ofScope.count == 1 ? ofScope.first : nil) {
                let request = playerWaiting.remove(at: i)
                remember(profile, scope: scope, as: request.username)
                tokens = [request.token]
            } else {
                // no request waits (it timed out, or an earlier request's late failure took its
                // place in the queue), but the answer names an open profile's player: shown there
                tokens = []
                if cache[profile.username] != nil || viewedBy.values.contains(where: { $0.requested == profile.username }) {
                    remember(profile, scope: scope, as: profile.username)
                }
            }
            // every open profile of that player shows it (two views of one name, or one whose
            // own request is still behind a prefetch's)
            tokens += viewedBy.values.filter { $0.requested == profile.username || $0.username == profile.username }.map(\.token)
            for token in Set(tokens) {
                guard let key = viewer(of: token), var v = viewedBy[key] else { continue }
                v.username = profile.username
                v.pictureKey = profile.pictureKey
                v.loads[scope, default: ProfileStatsLoad()].stats = profile.stats
                v.loads[scope]?.isLoading = false
                v.loads[scope]?.failure = nil
                v.badges = profile.badges
                v.tournaments = profile.tournaments
                setViewed(v, key)
            }
        } else if !playerWaiting.isEmpty {
            let request = playerWaiting.removeFirst()
            finishViewed(request, failure: StatsFailure(message: Self.message(dict, "Failed to load profile")))
        }
    }

    /// `serverError {code: "rateLimit", handler}` (the `error` event's `type` likewise) for one
    /// of the two profile requests: the server's per-socket limits answer on that channel, not
    /// with a failed reply. The oldest waiting request of that kind fails now with the server's
    /// words instead of waiting out its timeout. True when a request took it (no toast then).
    @discardableResult
    func applyServerError(_ dict: [String: Any]) -> Bool {
        guard (dict["code"] as? String ?? dict["type"] as? String) == "rateLimit" else { return false }
        let failure = StatsFailure(message: Self.message(dict, "Too many requests, please slow down"))
        switch dict["handler"] as? String {
        case SocketEvents.Client.getProfile:
            guard !ownWaiting.isEmpty else { return false }
            finishOwn(ownWaiting.removeFirst().scope, failure: failure)
            return true
        case SocketEvents.Client.getPlayerProfile:
            guard !playerWaiting.isEmpty else { return false }
            let request = playerWaiting.removeFirst()
            finishViewed(request, failure: failure)
            return true
        default:
            return false
        }
    }

    /// A request ended without an answer for its profile (a failure, a rate limit, no reply).
    /// "Player not found" is believed whatever was cached (a blocked, renamed or deleted
    /// account): the entry goes and the open profile says so. Any other failure of a quiet
    /// request keeps the cached page as it was.
    private func finishViewed(_ request: PlayerRequest, failure: StatsFailure?) {
        let notFound = failure?.message == Self.playerNotFound
        if notFound { cache[request.username] = nil }
        guard let key = viewer(of: request.token), var v = viewedBy[key] else { return }
        if notFound {
            v = Viewed(requested: v.requested, token: v.token)
            v.loads[request.scope] = ProfileStatsLoad(isLoading: false, failure: failure)
        } else {
            v.loads[request.scope, default: ProfileStatsLoad()].isLoading = false
            if !request.quiet || v.loads[request.scope]?.stats == nil { v.loads[request.scope]?.failure = failure }
        }
        setViewed(v, key)
    }

    private static func message(_ dict: [String: Any], _ fallback: String) -> String {
        (dict["message"] as? String).flatMap { $0.isEmpty ? nil : $0 } ?? fallback
    }
}

/// An admin rename, merge or delete went through (AdminState.call): the names it touched no
/// longer mean what the profile cache holds for them, so every ProfileState forgets them.
enum ProfileCacheNotice {
    static let forgetNames = Notification.Name("ProfileState.forgetNames")

    /// The names an admin action that worked touched (nil for an action that changes no profile).
    static func names(_ action: AdminAction, _ args: [String: Any]) -> [String]? {
        let strings: (String) -> [String] = { key in
            if let one = args[key] as? String { return [one] }
            return args[key] as? [String] ?? []
        }
        switch action {
        case .renameAccount: return strings("username") + strings("newName")
        case .deleteAccount: return strings("username")
        case .applyMerge: return strings("target") + strings("sources")
        default: return nil
        }
    }

    static func post(_ action: AdminAction, _ args: [String: Any]) {
        guard let names = names(action, args), !names.isEmpty else { return }
        NotificationCenter.default.post(name: forgetNames, object: nil, userInfo: ["names": names])
    }
}
