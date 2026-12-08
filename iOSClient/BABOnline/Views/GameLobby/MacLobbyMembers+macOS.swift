#if os(macOS)
import SwiftUI

// The members' pictures and profiles in the Mac's game and tournament lobbies (owner 2026-12-07:
// "on the macOS client in a game lobby I can't see player avatars (and they're not clickable to
// see the profile)"). The lobby events carry names only (a game lobby's `players` / `members`
// have no picture; a tournament's `pic` is the stock number at most), so every row drew its
// initial. As the web's lobbyRows.js does, the lobby asks for its people's cards (c2s
// `playerCards {usernames}` -> s2c `playerCardsResponse`, the Players window's request, which
// fills `PlayerSearchState.cards`), and a row draws its card's picture once known. A person's
// picture is a button that opens their profile in a popover from it (`MacProfileEntry.lobbyPlayers`,
// the popover form the main room's View Players uses); a click on the name does the same, and
// so does the row's context menu ("View Profile") and VoiceOver's "View Profile" action. Bots
// have no profile: their chip stays plain. iOS keeps its own rows.

/// The words and pure rules of a lobby member's picture and profile.
enum MacLobbyProfileRules {
    /// The tooltip, the context menu item and VoiceOver's action (the Players window's word).
    static let viewProfile = "View Profile"

    /// VoiceOver's hint on a picture (the Players window's words: a hint never names the gesture).
    static func hint(isMe: Bool) -> String { isMe ? "Opens your profile" : "Opens their profile" }

    /// The picture a row draws: the card's (a custom photo's `/avatar/...` path or the stock
    /// number) once known, else what the lobby event carried (a tournament member's stock `pic`),
    /// else nil (the initial).
    static func pictureKey(_ username: String, pic: String?, cards: [String: String]) -> String? {
        cards[username] ?? pic
    }

    /// The people whose cards a lobby asks for: every human name once, in list order (bots have
    /// no account; an empty name is nobody).
    static func people(_ names: [(username: String, isBot: Bool)]) -> [String] {
        var seen = Set<String>()
        return names.compactMap { n in
            guard !n.isBot, !n.username.isEmpty, seen.insert(n.username).inserted else { return nil }
            return n.username
        }
    }

    /// The fixture probe's value (`lobby.pictures` / `tournament.pictures`): each row's picture
    /// as drawn, "name:key", "name:-" for the initial, "name:bot" for a bot's chip.
    static func probe(_ rows: [(username: String, isBot: Bool, key: String?)]) -> String {
        rows.map { "\($0.username):\($0.isBot ? "bot" : ($0.key ?? "-"))" }.joined(separator: ",")
    }
}

/// The lobby's requests for its people's cards (the web's lobbyRows.js wantPictures): each name
/// once per lobby (`room`: a new lobby or tournament asks again, which also refreshes a changed
/// picture), 300 ms after the list last changed, 100 names a request (the server's
/// PLAYER_CARDS_MAX), only while connected (a name not sent stays wanted, and the next `want`
/// after the reconnect sends it). A name still without a card `retryDelay` after it was sent (a
/// refused request: the rate limit, which PlayerSearchState claims without a toast; a reply lost
/// with its socket) is asked once more, never again in that lobby. The replies land in
/// `PlayerSearchState.cards` (ProfileSocketHandler), which the rows observe. Main thread only.
final class LobbyPictureRequests {
    static let shared = LobbyPictureRequests()

    // MARK: Hooks (tests replace them; fixture mode answers through PlayerSearchState.sendCards)

    var send: ([String]) -> Void = { names in PlayerSearchState.shared.sendCards(names) }
    var isConnected: () -> Bool = { PlayerSearchState.shared.isConnected() }
    var known: () -> [String: String] = { PlayerSearchState.shared.cards }
    /// Runs `work` after `delay` seconds; the returned closure cancels it.
    var schedule: (TimeInterval, @escaping () -> Void) -> () -> Void = { delay, work in
        let item = DispatchWorkItem(block: work)
        DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: item)
        return { item.cancel() }
    }
    var debounce: TimeInterval = 0.3
    var retryDelay: TimeInterval = 10
    static let batch = 100

    /// The lobby the names belong to ("lobby:<id>", "tournament:<id>"); nil: none on screen.
    private(set) var room: String?
    private var wanted: [String] = []
    private(set) var asked = Set<String>()
    private(set) var retried = Set<String>()
    private var cancelSend: (() -> Void)?
    private var cancelRetry: (() -> Void)?

    /// The lobby on screen lists `names` (people only: `MacLobbyProfileRules.people`).
    func want(_ names: [String], room: String) {
        if room != self.room {
            stop()
            self.room = room
        }
        wanted = names
        guard wanted.contains(where: { !asked.contains($0) }) else { return }
        cancelSend?()
        cancelSend = schedule(debounce) { [weak self] in self?.sendWanted() }
    }

    /// The lobby went: nothing waits, and the next lobby asks afresh.
    func stop() {
        cancelSend?(); cancelSend = nil
        cancelRetry?(); cancelRetry = nil
        room = nil
        wanted = []
        asked = []
        retried = []
    }

    private func sendWanted() {
        cancelSend = nil
        guard room != nil, isConnected() else { return }
        let names = wanted.filter { !asked.contains($0) }
        guard !names.isEmpty else { return }
        asked.formUnion(names)
        sendInBatches(names)
        scheduleRetry()
    }

    private func sendInBatches(_ names: [String]) {
        var start = 0
        while start < names.count {
            send(Array(names[start..<min(start + Self.batch, names.count)]))
            start += Self.batch
        }
    }

    private func scheduleRetry() {
        guard cancelRetry == nil else { return }
        cancelRetry = schedule(retryDelay) { [weak self] in
            guard let self else { return }
            self.cancelRetry = nil
            guard self.room != nil, self.isConnected() else { return }
            let cards = self.known()
            let again = self.wanted.filter { self.asked.contains($0) && !self.retried.contains($0) && cards[$0] == nil }
            guard !again.isEmpty else { return }
            self.retried.formUnion(again)
            self.sendInBatches(again)
        }
    }
}

/// A person's picture in a Mac lobby row, as a button that opens their profile (`open`): the
/// card's picture (else the initial), the tooltip "View Profile", VoiceOver the name with the
/// hint and the "View Profile" action, `lobby.avatar.<name>` (the tests click it). A plain button:
/// Tab reaches it with Keyboard Navigation on, and Space opens the profile.
struct MacLobbyAvatarButton: View {
    let username: String
    let pictureKey: String?
    let isMe: Bool
    let size: CGFloat
    var identifierPrefix = "lobby"
    let open: () -> Void

    var body: some View {
        Button(action: open) {
            AvatarImageView(pictureKey: pictureKey, name: username)
                .frame(width: size, height: size)
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .help(MacLobbyProfileRules.viewProfile)
        .accessibilityLabel(username)
        .accessibilityHint(MacLobbyProfileRules.hint(isMe: isMe))
        .accessibilityAction(named: MacLobbyProfileRules.viewProfile, open)
        .accessibilityIdentifier("\(identifierPrefix).avatar.\(username)")
    }
}

extension View {
    /// A lobby row's name that opens the profile on a click (the picture's button is the keyboard
    /// and VoiceOver control, so the name stays the row's static text, which the tests read).
    func macLobbyNameOpensProfile(_ open: (() -> Void)?) -> some View {
        modifier(MacLobbyNameOpensProfile(open: open))
    }
}

private struct MacLobbyNameOpensProfile: ViewModifier {
    let open: (() -> Void)?

    func body(content: Content) -> some View {
        if let open {
            content
                .contentShape(Rectangle())
                .onTapGesture(perform: open)
                .help(MacLobbyProfileRules.viewProfile)
        } else {
            content
        }
    }
}

#if DEBUG
/// The rows' pictures as drawn, for the UI tests (fixture mode only; 1x1, nearly transparent).
struct MacLobbyPicturesProbe: View {
    let identifier: String
    let value: String

    var body: some View {
        if UIFixture.isActive {
            Rectangle()
                .fill(Color.black)
                .frame(width: 1, height: 1)
                .opacity(0.01)
                .allowsHitTesting(false)
                .accessibilityElement()
                .exposesValueOnMac()
                .accessibilityLabel(identifier)
                .accessibilityIdentifier(identifier)
                .accessibilityValue(value)
        }
    }
}
#endif
#endif
