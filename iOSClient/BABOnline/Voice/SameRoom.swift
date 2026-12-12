import Foundation

/// Same room (docs/claude/voice.md "Same room"; the web's `client/src/voice/sameRoom.js`): the
/// app's record of who sits in my physical room, so their voice is turned down here (it already
/// reaches me through the air; playing it again starts an acoustic loop between the two
/// devices). Pure, so the unit tests read every case (SameRoomTests); `SameRoomSync` owns one
/// outside the voice session (a stop, a suspend, play again and a room change keep it) and
/// resets it at sign-out; `VoiceChatManager.setSameRoom` plays by `members(now:)`.
///
///   group      the server's last word (voiceSameRoom.group)
///   pending    my own marks until their ack (or `ackSeconds`); a note's Undo (link) waits for
///              its answer instead (the person may stay in my group through someone else)
///   restoring  the old group after a server restart (a new bootId), kept applied until an
///              answer names the person or `restoreSeconds`
///   dormant    the group as it was when an ask went unanswered (nothing applies then); a later
///              answer from a new process restores it
///   capable    peers[].capable: does that person's app turn me down too
///   roomPeers  the people of my voice room in the last answer
///   available  a voiceSameRoom came (the button shows)
///   declined / shown hints, old-client warnings: once per person per sign-in
struct SameRoomState: Equatable {
    /// The clientHello cap ($defs.clientCapSameRoom).
    static let cap = "sameRoom"
    /// A mark's own effect without an ack lasts this long (the web's SAME_ROOM_ACK_MS).
    static let ackSeconds: TimeInterval = 3
    /// getVoiceSameRoom unanswered this long (SAME_ROOM=off, an old server): nothing applies.
    static let answerSeconds: TimeInterval = 5
    /// The server's apart-grace floor: a restored person not named again by then is let go.
    static let restoreSeconds: TimeInterval = 90

    private(set) var bootId: String?
    private(set) var group: Set<String> = []
    private(set) var pending: [String: (on: Bool, at: Date)] = [:]
    private(set) var restoring: [String: Date] = [:]
    private(set) var dormant: Set<String> = []
    private(set) var capable: [String: Bool] = [:]
    private(set) var roomPeers: Set<String> = []
    private(set) var available = false
    private(set) var declinedHints: Set<String> = []
    private(set) var shownHints: Set<String> = []
    private(set) var oldClientWarned: Set<String> = []

    static func == (a: SameRoomState, b: SameRoomState) -> Bool {
        a.bootId == b.bootId && a.group == b.group && a.restoring == b.restoring && a.dormant == b.dormant
            && a.capable == b.capable && a.roomPeers == b.roomPeers && a.available == b.available
            && a.declinedHints == b.declinedHints && a.shownHints == b.shownHints && a.oldClientWarned == b.oldClientWarned
            && a.pending.mapValues(\.on) == b.pending.mapValues(\.on) && a.pending.mapValues(\.at) == b.pending.mapValues(\.at)
    }

    /// A name the server could mean: any non-empty string, as the web's `isName` ("Unknown" is
    /// a legal account name, so a grouped "Unknown" is turned down too).
    static func isName(_ u: String?) -> Bool {
        guard let u, !u.isEmpty else { return false }
        return true
    }

    /// A panel row's name Same room's tag and house can use: a mesh row's name is the
    /// "Unknown" placeholder when the offer carried none (the web's `VoiceChatUI` rule).
    static func isRowName(_ u: String?) -> Bool {
        isName(u) && u != "Unknown"
    }

    /// One answer this process made (a voiceSameRoom), as `apply` reads it.
    struct Payload: Equatable {
        var bootId: String
        var group: [String]
        var peers: [(username: String, capable: Bool)]?
        var change: Change?
        var ack: (username: String, on: Bool)?
        var refused = false

        struct Change: Equatable {
            var by: String
            var on: Bool
            /// nil: `by` marked or let go of me myself; else who joined or left my group.
            var with: [String]?
        }

        static func == (a: Payload, b: Payload) -> Bool {
            a.bootId == b.bootId && a.group == b.group && a.change == b.change && a.refused == b.refused
                && a.peers?.map(\.username) == b.peers?.map(\.username) && a.peers?.map(\.capable) == b.peers?.map(\.capable)
                && a.ack?.username == b.ack?.username && a.ack?.on == b.ack?.on
        }

        /// Lenient (`[String: Any]`, as every voice handler): nil without a bootId or a group;
        /// a malformed optional key is absent.
        static func from(_ any: Any?) -> Payload? {
            guard let d = any as? [String: Any], let boot = d["bootId"] as? String, !boot.isEmpty,
                  let group = d["group"] as? [Any] else { return nil }
            var p = Payload(bootId: boot, group: group.compactMap { $0 as? String }.filter { SameRoomState.isName($0) })
            if let peers = d["peers"] as? [Any] {
                p.peers = peers.compactMap { any in
                    guard let e = any as? [String: Any], let u = e["username"] as? String, SameRoomState.isName(u),
                          let c = Self.bool(e["capable"]) else { return nil }
                    return (u, c)
                }
            }
            if let c = d["change"] as? [String: Any], let by = c["by"] as? String, SameRoomState.isName(by), let on = Self.bool(c["on"]) {
                let with = (c["with"] as? [Any]).map { $0.compactMap { $0 as? String }.filter { SameRoomState.isName($0) } }
                p.change = Change(by: by, on: on, with: with)
            }
            if let a = d["ack"] as? [String: Any], let u = a["username"] as? String, SameRoomState.isName(u), let on = Self.bool(a["on"]) {
                p.ack = (u, on)
            }
            p.refused = Self.bool(d["refused"]) == true
            return p
        }

        /// A JSON boolean (never a number: NSNumber bridges 0 / 1 to Bool).
        static func bool(_ any: Any?) -> Bool? {
            guard let n = any as? NSNumber, CFGetTypeID(n) == CFBooleanGetTypeID() else { return nil }
            return n.boolValue
        }
    }

    /// What one answer asks of the app.
    struct Outcome: Equatable {
        /// The old group to mark again (restore: true) after a server restart.
        var restore: [String] = []
        /// The note or info toast's change.
        var note: Payload.Change?
        /// The refused mark's person (the warning toast).
        var refused: String?
    }

    // MARK: - Reading

    private mutating func prune(_ now: Date) {
        pending = pending.filter { now.timeIntervalSince($0.value.at) < Self.ackSeconds }
        restoring = restoring.filter { now.timeIntervalSince($0.value) < Self.restoreSeconds }
    }

    /// Is this person in my physical room (what playback follows)?
    mutating func isSameRoom(_ username: String?, now: Date) -> Bool {
        guard let username, Self.isName(username) else { return false }
        prune(now)
        if let p = pending[username] { return p.on }
        return group.contains(username) || restoring[username] != nil
    }

    /// Everyone applied now (the group, restoring and pending marks).
    mutating func members(now: Date) -> Set<String> {
        prune(now)
        var out = group.union(restoring.keys)
        for (u, p) in pending {
            if p.on { out.insert(u) } else { out.remove(u) }
        }
        return out
    }

    /// false: that person's app cannot turn me down; nil: not known.
    func capableOf(_ username: String) -> Bool? { capable[username] }

    /// Was this person in my voice room at the last answer?
    func inRoom(_ username: String) -> Bool { roomPeers.contains(username) }

    /// The earliest moment a pending mark or a restored person lapses (to apply again then).
    func nextLapse() -> Date? {
        let a = pending.values.map { $0.at.addingTimeInterval(Self.ackSeconds) }
        let b = restoring.values.map { $0.addingTimeInterval(Self.restoreSeconds) }
        return (a + b).min()
    }

    // MARK: - Changing

    /// My button or a hint's Same room: applies at once (an Undo of one link waits for the
    /// answer). Returns what to send.
    mutating func mark(_ username: String, on: Bool, link: Bool = false, now: Date) -> [String: Any] {
        if link { return ["username": username, "on": on, "link": true] }
        pending[username] = (on, now)
        return ["username": username, "on": on]
    }

    /// A voiceSameRoom for this socket.
    mutating func apply(_ p: Payload, now: Date) -> Outcome {
        prune(now)
        var out = Outcome()
        if let boot = bootId, p.bootId != boot {
            // a server restart: the old group stays applied and is marked again
            let old = group.union(restoring.keys).union(dormant)
            for u in old.sorted() {
                if restoring[u] == nil { restoring[u] = now }
                out.restore.append(u)
            }
        }
        dormant = []
        bootId = p.bootId
        group = Set(p.group)
        for u in group { restoring[u] = nil }
        if let peers = p.peers {
            roomPeers = Set(peers.map(\.username))
            for peer in peers { capable[peer.username] = peer.capable }
        }
        if let ack = p.ack {
            if let mine = pending[ack.username], mine.on == ack.on { pending[ack.username] = nil }
            // a restore the server let go (blocked, full): not named, not kept
            if !group.contains(ack.username) { restoring[ack.username] = nil }
            if p.refused {
                pending[ack.username] = nil
                out.refused = ack.username
            }
        }
        available = true
        out.note = p.change
        return out
    }

    /// getVoiceSameRoom went unanswered (SAME_ROOM=off): nothing applies, no button. The bootId
    /// and the group are kept aside, so a later answer from a new process still restores them.
    mutating func noAnswer() {
        dormant = dormant.union(group).union(restoring.keys)
        group = []
        pending = [:]
        restoring = [:]
        roomPeers = []
        available = false
    }

    /// A hint for this person: show it (true, remembered) or not.
    mutating func takeHint(_ username: String, now: Date) -> Bool {
        guard Self.isName(username), !isSameRoom(username, now: now) else { return false }
        guard !declinedHints.contains(username), !shownHints.contains(username) else { return false }
        shownHints.insert(username)
        return true
    }

    mutating func declineHint(_ username: String) {
        if Self.isName(username) { declinedHints.insert(username) }
    }

    /// The old-client toast for this person: once (true) per sign-in.
    mutating func takeOldClientWarning(_ username: String) -> Bool {
        guard Self.isName(username), !oldClientWarned.contains(username) else { return false }
        oldClientWarned.insert(username)
        return true
    }

    /// Signed out (or another account): forget everything.
    mutating func reset() {
        self = SameRoomState()
    }

    #if DEBUG
    /// UI fixtures (`-uiSameRoom YES`): an answered room with these people grouped.
    mutating func seedFixture(group: Set<String>, capable: [String: Bool]) {
        bootId = "fixture"
        self.group = group
        self.capable = capable
        roomPeers = Set(capable.keys)
        available = true
    }
    #endif
}

/// The words (names only, never a pronoun for a player; no "tap" or "click", so the Mac needs
/// no variant). The web's `changeText` / `sameRoomStrings`.
enum SameRoomCopy {
    /// The button's caption / tag.
    static let tag = "Same room"

    static func label(_ name: String) -> String { "Same room as \(name)" }
    static func hint(_ name: String) -> String { "You and \(name) look like you're on the same Wi-Fi. Sitting together?" }
    static func oldClient(_ name: String) -> String { "Ask \(name) to mute you. \(name)'s app can't do this yet." }
    static func refused(_ name: String) -> String { "Same room isn't available for \(name) right now." }
    static let undo = "Undo"
    static let noThanks = "No thanks"

    /// The note's or toast's words for a change. No `with`: I was the one marked or let go.
    /// With `with`: who joined or left my group through someone else's mark (`by` among them:
    /// their own).
    static func change(_ c: SameRoomState.Payload.Change) -> String? {
        guard let names = c.with else {
            return c.on ? "\(c.by) marked you as in the same room." : "\(c.by) turned off Same room with you."
        }
        guard !names.isEmpty else { return nil }
        let isAre = names.count > 1 ? "are" : "is"
        if names.contains(c.by) {
            if !c.on && names.count == 1 { return "\(c.by) turned off Same room." }
            return c.on ? "\(list(names)) \(isAre) now in the same room as you."
                : "\(list(names)) \(isAre) no longer in the same room as you."
        }
        return c.on ? "\(c.by) marked \(list(names)) as in the same room as you."
            : "\(c.by) turned off Same room for \(list(names))."
    }

    /// "Ann", "Ann and Bo", "Ann, Bo and Cy".
    static func list(_ names: [String]) -> String {
        if names.count <= 1 { return names.joined() }
        if names.count == 2 { return "\(names[0]) and \(names[1])" }
        return names.dropLast().joined(separator: ", ") + " and " + names[names.count - 1]
    }
}
