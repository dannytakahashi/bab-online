import Foundation
import Combine

/// Same room on this app (docs/claude/voice.md "Same room"; the web's main.js "Same room"): the
/// people marked as in my physical room are turned down here (their voice already reaches me
/// through the air). Owns the pure `SameRoomState` outside the voice session (a stop, a suspend
/// for no voice alone, play again and a room change keep it; sign-out resets it), asks the
/// server for it, applies it to playback (`VoiceChatManager.setSameRoom`) and drives the note,
/// the hint (SameRoomNotices) and the plain toasts.
///
/// - Asks: c2s `getVoiceSameRoom` after voicePeerList, voicePeerJoined, sfuRoster and an
///   sfuMember naming someone new or joining (`sync`): the first at once, later ones 500 ms
///   after the last. Unanswered in 5 s on the same live socket (SAME_ROOM=off, an older
///   server): nothing applies and the button hides, but the group is kept aside, so a later
///   answer from a new process restores it. Live only (never held for the session).
/// - Marks: `setVoiceSameRoom {username, on}` applies at once until its ack (or 3 s); a note's
///   Undo sends `link: true` and waits for the answer (the person may stay in my group
///   through someone else).
/// - Restart: an answer with a new bootId keeps the old group applied and marks each person
///   again with `restore: true` (no notes); each stays applied until an answer names them or
///   90 s pass.
/// - Hints show only while voice runs; one that comes before waits for the next answer once
///   voice runs, and shows then if that answer's `peers` still name the person.
@MainActor
final class SameRoomSync: ObservableObject {
    static let shared = SameRoomSync(hooks: .live)

    /// The debounce between asks after the first.
    static let debounce: TimeInterval = 0.5

    /// What the controller talks to outside itself (the unit tests replace every one).
    struct Hooks {
        /// c2s getVoiceSameRoom (no payload) and setVoiceSameRoom.
        var ask: @MainActor () -> Void
        var set: @MainActor (_ payload: [String: Any]) -> Void
        /// Connected and signed in on this socket: an ask is answered only then.
        var canAsk: @MainActor () -> Bool
        var socketId: @MainActor () -> String?
        var now: @MainActor () -> Date = { Date() }
        var after: @MainActor (_ seconds: TimeInterval, _ body: @escaping @MainActor () -> Void) -> Void = { s, body in
            DispatchQueue.main.asyncAfter(deadline: .now() + s) { MainActor.assumeIsolated { body() } }
        }
        /// The people turned down now (VoiceChatManager.setSameRoom).
        var play: @MainActor (_ sameRoom: Set<String>) -> Void
        /// A voice session runs (the hint's rule).
        var voiceRunning: @MainActor () -> Bool
        /// A plain info toast, and the refusal's warning.
        var info: @MainActor (_ text: String) -> Void
        var warning: @MainActor (_ text: String) -> Void

        static let live = Hooks(
            ask: { VoiceEmitter.getVoiceSameRoom() },
            set: { VoiceEmitter.setVoiceSameRoom($0) },
            canAsk: { SocketService.shared.isConnected && SocketService.shared.isSessionReady },
            socketId: { SocketService.shared.socketId },
            play: { VoiceChatManager.shared.setSameRoom($0) },
            voiceRunning: { VoiceChatManager.shared.isActive },
            info: { SocketService.shared.serverError = ServerErrorNotice(message: $0, kind: .info) },
            warning: { SocketService.shared.serverError = ServerErrorNotice(message: $0) })
    }

    private let hooks: Hooks
    let notices: SameRoomNotices

    @Published private(set) var state = SameRoomState()
    /// Everyone turned down now (the panel's "Same room" tags and buttons).
    @Published private(set) var members: Set<String> = []

    /// The button shows (an answer came, and the last ask was answered).
    var available: Bool { state.available }
    func isSameRoom(_ username: String) -> Bool { members.contains(username) }
    /// false: that person's app cannot turn me down.
    func capableOf(_ username: String) -> Bool? { state.capableOf(username) }

    /// An answer came on this app run: later asks are debounced, the first is not.
    private var answered = false
    private var syncToken = 0
    /// The pending ask's 5 s wait (nil: none) and the socket it went out on.
    private var answerToken: Int?
    private var askSid: String?
    private var serial = 0
    private var lapseToken = 0
    /// Hints that came while voice was not running.
    private(set) var heldHints: [String] = []
    private var voiceObserver: AnyCancellable?

    init(hooks: Hooks, notices: SameRoomNotices? = nil) {
        self.hooks = hooks
        self.notices = notices ?? .shared
        self.notices.onChoice = { [weak self] kind, choice in self?.chose(kind, choice) }
    }

    /// The live app: voice starting and stopping (the hints' rule) from the shared manager.
    func observeVoice(_ manager: VoiceChatManager) {
        guard voiceObserver == nil else { return }
        voiceObserver = manager.$isActive.removeDuplicates().dropFirst().sink { [weak self] active in
            // @Published sends before the value is stored: act a turn later
            DispatchQueue.main.async {
                MainActor.assumeIsolated { active ? self?.voiceStarted() : self?.voiceStopped() }
            }
        }
    }

    // MARK: - Asking

    /// A voice room's people changed: ask again (the first at once, later ones debounced).
    func sync() {
        syncToken &+= 1
        if !answered && answerToken == nil {
            ask()
            return
        }
        let token = syncToken
        hooks.after(Self.debounce) { [weak self] in
            guard let self, self.syncToken == token else { return }
            self.ask()
        }
    }

    /// sfuMember: a member already known needs no ask (its mic, a reconnect), nor one that left;
    /// one that joins again does (another app may have come).
    func sfuMember(event: String, username: String) {
        if event == "left" { return }
        if event != "joined", state.capableOf(username) != nil { return }
        sync()
    }

    private func ask() {
        guard hooks.canAsk() else { return }
        hooks.ask()
        let sid = hooks.socketId()
        if answerToken != nil, askSid == sid { return }
        serial &+= 1
        let token = serial
        answerToken = token
        askSid = sid
        hooks.after(SameRoomState.answerSeconds) { [weak self] in
            guard let self, self.answerToken == token else { return }
            self.answerToken = nil
            // the socket dropped since: no answer could come (the reconnect asks again)
            guard self.hooks.canAsk(), self.hooks.socketId() == sid else { return }
            self.state.noAnswer()
            self.applyPlayback()
        }
    }

    // MARK: - The server

    /// s2c voiceSameRoom.
    func receive(_ any: Any?) {
        guard let payload = SameRoomState.Payload.from(any) else { return }
        answerToken = nil
        let outcome = state.apply(payload, now: hooks.now())
        answered = true
        // an answer names my room's people: held hints for others are stale, the rest show
        // once voice runs
        if payload.peers != nil {
            heldHints = heldHints.filter { state.inRoom($0) }
            if hooks.voiceRunning() {
                let held = heldHints
                heldHints = []
                for u in held { showHint(u) }
            }
        }
        // a server restart: my old group is marked again (no notes, no refusals)
        for u in outcome.restore {
            hooks.set(["username": u, "on": true, "restore": true])
        }
        if let refused = outcome.refused { hooks.warning(SameRoomCopy.refused(refused)) }
        let now = state.members(now: hooks.now())
        // a prompt about someone now in my group is answered (the note may follow)
        closeHints(now)
        if let change = outcome.note, let text = SameRoomCopy.change(change) {
            if change.on && change.with == nil {
                notices.enqueue(.note(by: change.by), text: text)
            } else {
                hooks.info(text)
            }
        }
        for u in now.sorted() { warnOldClient(u) }
        applyPlayback()
    }

    /// s2c voiceSameRoomHint.
    func receiveHint(_ username: String) {
        guard SameRoomState.isName(username) else { return }
        if hooks.voiceRunning() {
            showHint(username)
        } else if !heldHints.contains(username) {
            heldHints.append(username)
        }
    }

    // MARK: - My choices

    /// The panel's button: mark, or let go of, this person.
    func toggle(_ username: String) {
        send(username, on: !isSameRoom(username))
    }

    /// Mark or unmark someone (the panel, the hint, the note's Undo with `link`).
    func send(_ username: String, on: Bool, link: Bool = false) {
        guard state.available, SameRoomState.isName(username), hooks.canAsk() else { return }
        hooks.set(state.mark(username, on: on, link: link, now: hooks.now()))
        if on {
            warnOldClient(username)
            closeHints([username])
        }
        applyPlayback()
    }

    private func chose(_ kind: SameRoomNotices.Kind, _ choice: SameRoomNotices.Choice) {
        switch (kind, choice) {
        case (.note(let by), .primary):
            send(by, on: false, link: true)
        case (.hint(let u), .primary):
            send(u, on: true)
        case (.hint(let u), .secondary), (.hint(let u), .timeout):
            state.declineHint(u)
        default:
            break
        }
    }

    // MARK: - Voice

    /// Voice started: the group applies to the new calls; held hints show with the next
    /// answer, which names this room's people, so ask for it.
    func voiceStarted() {
        applyPlayback()
        if !heldHints.isEmpty { sync() }
    }

    /// Voice stopped (or another room): a hint for this room no longer applies. The group stays.
    func voiceStopped() {
        heldHints = []
        notices.drop { if case .hint = $0 { return true }; return false }
    }

    /// Signed out: no one is in my room any more.
    func reset() {
        syncToken &+= 1
        answerToken = nil
        askSid = nil
        lapseToken &+= 1
        answered = false
        heldHints = []
        notices.reset()
        state.reset()
        applyPlayback()
    }

    #if DEBUG
    /// UI fixtures (`-uiSameRoom YES`): an answered room with these people grouped.
    func seedFixture(group: Set<String>, capable: [String: Bool]) {
        state.seedFixture(group: group, capable: capable)
        members = state.members(now: hooks.now())
    }
    #endif

    // MARK: - Helpers

    private func showHint(_ username: String) {
        let now = hooks.now()
        guard state.takeHint(username, now: now) else { return }
        notices.enqueue(.hint(username: username), text: SameRoomCopy.hint(username))
    }

    private func closeHints(_ names: Set<String>) {
        guard !names.isEmpty else { return }
        heldHints.removeAll { names.contains($0) }
        notices.drop { if case .hint(let u) = $0 { return names.contains(u) }; return false }
    }

    /// A grouped person whose app cannot turn me down: say so once.
    private func warnOldClient(_ username: String) {
        if state.capableOf(username) == false, state.takeOldClientWarning(username) {
            hooks.info(SameRoomCopy.oldClient(username))
        }
    }

    /// Playback and the panel follow the state; again once a pending mark or a restored person
    /// lapses.
    private func applyPlayback() {
        let now = hooks.now()
        let m = state.members(now: now)
        if m != members { members = m }
        hooks.play(m)
        lapseToken &+= 1
        guard let lapse = state.nextLapse() else { return }
        let token = lapseToken
        hooks.after(max(0, lapse.timeIntervalSince(now)) + 0.05) { [weak self] in
            guard let self, self.lapseToken == token else { return }
            self.applyPlayback()
        }
    }
}
