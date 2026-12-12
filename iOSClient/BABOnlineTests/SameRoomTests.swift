import XCTest
@testable import BAB_Online

/// Same room (docs/claude/voice.md "Same room"): the pure state (`SameRoomState`, the web's
/// voice/sameRoom.js), its words, the controller's asks, marks, restore, no-answer and hints
/// (`SameRoomSync` with every hook faked and time run by hand), the note / hint queue
/// (`SameRoomNotices`) and the handler's routes. Playback on real calls: OneCallPerPlayerTests
/// and SfuVoiceTests (Same room cases), SameRoomVoiceTests.
@MainActor
final class SameRoomTests: XCTestCase {
    private let t0 = Date(timeIntervalSince1970: 1_000_000)

    private func payload(_ boot: String = "b1", group: [String] = [], peers: [[String: Any]]? = nil,
                         change: [String: Any]? = nil, ack: [String: Any]? = nil, refused: Bool = false) -> [String: Any] {
        var d: [String: Any] = ["bootId": boot, "group": group]
        if let peers { d["peers"] = peers }
        if let change { d["change"] = change }
        if let ack { d["ack"] = ack }
        if refused { d["refused"] = true }
        return d
    }

    private func peer(_ u: String, _ capable: Bool = true) -> [String: Any] { ["username": u, "capable": capable] }

    // MARK: - The cap and the wire

    func testTheCapAndTheEvents() {
        XCTAssertEqual(SameRoomState.cap, "sameRoom")
        XCTAssertEqual((ClientHello.payload()["caps"] as? [String])?.filter { $0 == "sameRoom" }.count, 1)
        XCTAssertEqual(SocketEvents.Client.getVoiceSameRoom, "getVoiceSameRoom")
        XCTAssertEqual(SocketEvents.Client.setVoiceSameRoom, "setVoiceSameRoom")
        XCTAssertEqual(SocketEvents.Server.voiceSameRoom, "voiceSameRoom")
        XCTAssertEqual(SocketEvents.Server.voiceSameRoomHint, "voiceSameRoomHint")
        XCTAssertFalse(ContractSeq.events.contains("voiceSameRoom"), "private and unsequenced")
    }

    func testThePayloadIsReadLeniently() throws {
        XCTAssertNil(SameRoomState.Payload.from(["group": []]), "no bootId")
        XCTAssertNil(SameRoomState.Payload.from(["bootId": "b"]), "no group")
        let p = try XCTUnwrap(SameRoomState.Payload.from([
            "bootId": "b", "group": ["kim", 3, "", "Unknown"],
            "peers": [peer("kim"), ["username": "hal", "capable": 1], ["capable": true]],
            "change": ["by": "kim", "on": true, "with": ["ned", 4]],
            "ack": ["username": "kim", "on": "yes"],
            "refused": 1,
        ] as [String: Any]))
        XCTAssertEqual(p.group, ["kim", "Unknown"], "\"Unknown\" is a legal account name; only empty and non-strings drop")
        XCTAssertEqual(p.peers?.map(\.username), ["kim"], "a number is not a boolean")
        XCTAssertEqual(p.change, .init(by: "kim", on: true, with: ["ned"]))
        XCTAssertNil(p.ack)
        XCTAssertFalse(p.refused)
    }

    // MARK: - The state

    /// "Unknown" is a legal account name (server/utils/usernameRules.js reserves no such name):
    /// a grouped "Unknown" is turned down like anyone (the web's `isName`); only the panel keeps
    /// its house and tag off a row named "Unknown", a mesh row's placeholder for no name.
    func testAPlayerNamedUnknownIsTurnedDown() throws {
        XCTAssertTrue(SameRoomState.isName("Unknown"))
        XCTAssertFalse(SameRoomState.isName(""))
        XCTAssertFalse(SameRoomState.isName(nil))
        XCTAssertFalse(SameRoomState.isRowName("Unknown"), "the panel's placeholder row")
        XCTAssertTrue(SameRoomState.isRowName("kim"))
        var s = SameRoomState()
        let p = try XCTUnwrap(SameRoomState.Payload.from(payload(group: ["Unknown"], peers: [peer("Unknown", false)],
                                                               change: ["by": "Unknown", "on": true],
                                                               ack: ["username": "Unknown", "on": true])))
        XCTAssertEqual(p.peers?.map(\.username), ["Unknown"])
        XCTAssertEqual(p.change, .init(by: "Unknown", on: true))
        XCTAssertEqual(p.ack?.username, "Unknown")
        _ = s.apply(p, now: t0)
        XCTAssertTrue(s.isSameRoom("Unknown", now: t0))
        XCTAssertEqual(s.members(now: t0), ["Unknown"])
        XCTAssertEqual(s.capableOf("Unknown"), false)
        XCTAssertTrue(s.takeOldClientWarning("Unknown"))
    }

    func testTheGroupPeersAckAndRefusal() {
        var s = SameRoomState()
        XCTAssertFalse(s.available)
        _ = s.apply(.from(payload(group: ["kim"], peers: [peer("kim"), peer("ned", false)]))!, now: t0)
        XCTAssertTrue(s.available)
        XCTAssertTrue(s.isSameRoom("kim", now: t0))
        XCTAssertFalse(s.isSameRoom("ned", now: t0))
        XCTAssertEqual(s.capableOf("ned"), false)
        XCTAssertEqual(s.capableOf("kim"), true)
        XCTAssertNil(s.capableOf("zed"))
        XCTAssertTrue(s.inRoom("ned"))

        // my mark applies at once until its ack
        XCTAssertEqual(s.mark("ned", on: true, now: t0) as NSDictionary, ["username": "ned", "on": true])
        XCTAssertTrue(s.isSameRoom("ned", now: t0))
        // an unrelated push (no ack) keeps it
        _ = s.apply(.from(payload(group: ["kim"]))!, now: t0.addingTimeInterval(0.5))
        XCTAssertTrue(s.isSameRoom("ned", now: t0.addingTimeInterval(0.5)))
        // the refusal ends it, and says whom
        let r = s.apply(.from(payload(group: ["kim"], ack: ["username": "ned", "on": true], refused: true))!, now: t0.addingTimeInterval(1))
        XCTAssertEqual(r.refused, "ned")
        XCTAssertFalse(s.isSameRoom("ned", now: t0.addingTimeInterval(1)))

        // a mark with no answer lapses after 3 s
        _ = s.mark("hal", on: true, now: t0)
        XCTAssertTrue(s.isSameRoom("hal", now: t0.addingTimeInterval(2.9)))
        XCTAssertFalse(s.isSameRoom("hal", now: t0.addingTimeInterval(3)))
        // an unmark of a grouped person applies at once
        _ = s.mark("kim", on: false, now: t0.addingTimeInterval(4))
        XCTAssertEqual(s.members(now: t0.addingTimeInterval(4)), [])
        // a note's Undo (link) waits for the answer
        var u = SameRoomState()
        _ = u.apply(.from(payload(group: ["kim"]))!, now: t0)
        XCTAssertEqual(u.mark("kim", on: false, link: true, now: t0) as NSDictionary, ["username": "kim", "on": false, "link": true])
        XCTAssertTrue(u.isSameRoom("kim", now: t0), "kim may stay grouped through someone else")
    }

    func testARestartKeepsTheOldGroupAndMarksItAgain() {
        var s = SameRoomState()
        _ = s.apply(.from(payload("b1", group: ["kim", "ned"]))!, now: t0)
        let r = s.apply(.from(payload("b2", group: []))!, now: t0.addingTimeInterval(1))
        XCTAssertEqual(r.restore, ["kim", "ned"])
        XCTAssertEqual(s.members(now: t0.addingTimeInterval(1)), ["kim", "ned"], "kept applied")
        // kim's restore made the pair; ned's waits (no ack, not named): still applied
        _ = s.apply(.from(payload("b2", group: ["kim"], ack: ["username": "kim", "on": true]))!, now: t0.addingTimeInterval(2))
        XCTAssertEqual(s.members(now: t0.addingTimeInterval(2)), ["kim", "ned"])
        XCTAssertEqual(s.nextLapse(), t0.addingTimeInterval(1 + SameRoomState.restoreSeconds))
        // a let-go restore is answered with a plain ack: not named, not kept
        var l = s
        _ = l.apply(.from(payload("b2", group: ["kim"], ack: ["username": "ned", "on": true]))!, now: t0.addingTimeInterval(3))
        XCTAssertEqual(l.members(now: t0.addingTimeInterval(3)), ["kim"])
        // never named within the grace: let go
        XCTAssertEqual(s.members(now: t0.addingTimeInterval(1 + SameRoomState.restoreSeconds)), ["kim"])
    }

    func testNoAnswerAppliesNothingButKeepsTheGroupForTheNextProcess() {
        var s = SameRoomState()
        _ = s.apply(.from(payload("b1", group: ["kim"]))!, now: t0)
        s.noAnswer()
        XCTAssertFalse(s.available)
        XCTAssertEqual(s.members(now: t0), [])
        // the same process answers later: its group is the truth (no restore)
        var same = s
        XCTAssertEqual(same.apply(.from(payload("b1", group: []))!, now: t0).restore, [])
        // a new process: the group kept aside is restored
        let r = s.apply(.from(payload("b2", group: []))!, now: t0)
        XCTAssertEqual(r.restore, ["kim"])
        XCTAssertTrue(s.isSameRoom("kim", now: t0))
    }

    func testHintsAndOldClientWarningsAreOncePerPerson() {
        var s = SameRoomState()
        _ = s.apply(.from(payload(group: ["kim"]))!, now: t0)
        XCTAssertFalse(s.takeHint("kim", now: t0), "already grouped")
        XCTAssertTrue(s.takeHint("hal", now: t0))
        XCTAssertFalse(s.takeHint("hal", now: t0), "shown once")
        s.declineHint("ned")
        XCTAssertFalse(s.takeHint("ned", now: t0), "declined")
        XCTAssertFalse(s.takeHint("", now: t0))
        XCTAssertTrue(s.takeOldClientWarning("ned"))
        XCTAssertFalse(s.takeOldClientWarning("ned"))
        s.reset()
        XCTAssertTrue(s.takeHint("hal", now: t0), "a sign-out forgets them")
        XCTAssertNil(s.bootId)
    }

    // MARK: - Words

    func testTheWordsNameEveryoneAndNeverAPronoun() {
        typealias C = SameRoomState.Payload.Change
        XCTAssertEqual(SameRoomCopy.change(C(by: "Mom", on: true)), "Mom marked you as in the same room.")
        XCTAssertEqual(SameRoomCopy.change(C(by: "Mom", on: false)), "Mom turned off Same room with you.")
        XCTAssertEqual(SameRoomCopy.change(C(by: "Mom", on: true, with: ["Mom"])), "Mom is now in the same room as you.")
        XCTAssertEqual(SameRoomCopy.change(C(by: "Mom", on: false, with: ["Mom"])), "Mom turned off Same room.")
        XCTAssertEqual(SameRoomCopy.change(C(by: "Mom", on: true, with: ["Dad", "Gran"])), "Mom marked Dad and Gran as in the same room as you.")
        XCTAssertEqual(SameRoomCopy.change(C(by: "Mom", on: false, with: ["Dad"])), "Mom turned off Same room for Dad.")
        XCTAssertEqual(SameRoomCopy.change(C(by: "Mom", on: true, with: ["Mom", "Dad", "Gran"])), "Mom, Dad and Gran are now in the same room as you.")
        XCTAssertNil(SameRoomCopy.change(C(by: "Mom", on: true, with: [])))
        XCTAssertEqual(SameRoomCopy.hint("Dad"), "You and Dad look like you're on the same Wi-Fi. Sitting together?")
        XCTAssertEqual(SameRoomCopy.oldClient("Dad"), "Ask Dad to mute you. Dad's app can't do this yet.")
        XCTAssertEqual(SameRoomCopy.refused("Dad"), "Same room isn't available for Dad right now.")
        XCTAssertEqual(SameRoomCopy.label("Dad"), "Same room as Dad")
        for text in [SameRoomCopy.hint("x"), SameRoomCopy.oldClient("x"), SameRoomCopy.refused("x")] {
            for word in [" he ", " she ", " his ", " her ", "tap", "click"] {
                XCTAssertFalse(text.lowercased().contains(word), "\(text): \(word)")
            }
        }
    }

    /// The words are the web's, word for word (client/src/voice/sameRoom.js, read here): every
    /// template of `changeText` and `sameRoomStrings` filled in is one of ours, and each of ours
    /// is one of theirs.
    func testTheWordsAreTheWebs() throws {
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        let url = root.appendingPathComponent("client/src/voice/sameRoom.js")
        guard FileManager.default.fileExists(atPath: url.path) else { throw XCTSkip("the checkout is not reachable from this test host") }
        let js = try String(contentsOf: url, encoding: .utf8)
        let start = try XCTUnwrap(js.range(of: "export function changeText"))
        let label = try XCTUnwrap(js.range(of: "label: (name) =>", range: start.upperBound..<js.endIndex))
        let end = try XCTUnwrap(js.range(of: "\n", range: label.upperBound..<js.endIndex))
        let region = String(js[start.lowerBound..<end.lowerBound])
        let templates = try NSRegularExpression(pattern: "`([^`]*)`").matches(in: region, range: NSRange(region.startIndex..., in: region))
            .map { String(region[Range($0.range(at: 1), in: region)!]) }
            .filter { !$0.contains("names[") }  // listNames' joins: the lists filled in below
        XCTAssertEqual(templates.count, 11, "\(templates)")
        func filled(_ t: String, list: String) -> String {
            t.replacingOccurrences(of: "${name}", with: "Dad").replacingOccurrences(of: "${note.by}", with: "Mom")
                .replacingOccurrences(of: "${isAre}", with: "are").replacingOccurrences(of: "${listNames(names)}", with: list)
        }
        typealias C = SameRoomState.Payload.Change
        let ours: [String] = [
            C(by: "Mom", on: true), C(by: "Mom", on: false), C(by: "Mom", on: false, with: ["Mom"]),
            C(by: "Mom", on: true, with: ["Mom", "Dad", "Gran"]), C(by: "Mom", on: false, with: ["Mom", "Dad", "Gran"]),
            C(by: "Mom", on: true, with: ["Dad", "Gran"]), C(by: "Mom", on: false, with: ["Dad", "Gran"]),
        ].compactMap(SameRoomCopy.change) + [SameRoomCopy.hint("Dad"), SameRoomCopy.oldClient("Dad"), SameRoomCopy.refused("Dad"), SameRoomCopy.label("Dad")]
        let theirs = Set(templates.flatMap { [filled($0, list: "Dad and Gran"), filled($0, list: "Mom, Dad and Gran")] })
        for line in ours { XCTAssertTrue(theirs.contains(line), "not the web's: \(line)") }
        for t in templates {
            XCTAssertTrue(ours.contains(filled(t, list: "Dad and Gran")) || ours.contains(filled(t, list: "Mom, Dad and Gran")), "not ours: \(t)")
        }
    }

    // MARK: - The controller

    /// A controller with every hook faked: time is `clock`, timers run by `step`.
    @MainActor final class Rig {
        var clock: Date
        var timers: [(at: Date, body: @MainActor () -> Void)] = []
        var asks = 0
        var sets: [[String: Any]] = []
        var canAsk = true
        var sid: String? = "s1"
        var played: [Set<String>] = []
        var voice = true
        var infos: [String] = []
        var warnings: [String] = []
        let notices = SameRoomNotices()
        var announced: [String] = []
        var sync: SameRoomSync!

        @MainActor
        init(_ t0: Date) {
            clock = t0
            notices.schedule = { [unowned self] s, body in self.timers.append((self.clock.addingTimeInterval(s), body)) }
            notices.announce = { [unowned self] in self.announced.append($0) }
            sync = SameRoomSync(hooks: .init(
                ask: { [unowned self] in self.asks += 1 },
                set: { [unowned self] in self.sets.append($0) },
                canAsk: { [unowned self] in self.canAsk },
                socketId: { [unowned self] in self.sid },
                now: { [unowned self] in self.clock },
                after: { [unowned self] s, body in self.timers.append((self.clock.addingTimeInterval(s), body)) },
                play: { [unowned self] in self.played.append($0) },
                voiceRunning: { [unowned self] in self.voice },
                info: { [unowned self] in self.infos.append($0) },
                warning: { [unowned self] in self.warnings.append($0) }), notices: notices)
        }

        /// Time passes: every timer due by then runs, in order.
        @MainActor
        func step(_ seconds: TimeInterval) {
            let end = clock.addingTimeInterval(seconds)
            while let i = timers.indices.filter({ timers[$0].at <= end }).min(by: { timers[$0].at < timers[$1].at }) {
                let t = timers.remove(at: i)
                clock = max(clock, t.at)
                t.body()
            }
            clock = end
        }

        var playing: Set<String> { played.last ?? [] }
    }

    func testTheFirstAskGoesAtOnceThenDebounced() {
        let r = Rig(t0)
        r.sync.sync()
        XCTAssertEqual(r.asks, 1, "the first at once")
        r.sync.sync()
        r.sync.sync()
        XCTAssertEqual(r.asks, 1)
        r.step(0.5)
        XCTAssertEqual(r.asks, 2, "later ones 500 ms after the last")
        r.sync.receive(payload(group: [], peers: []))
        r.sync.sync()
        XCTAssertEqual(r.asks, 2, "answered: debounced")
        r.step(0.5)
        XCTAssertEqual(r.asks, 3)
        // not connected or not signed in: nothing goes out (live only)
        r.canAsk = false
        r.sync.sync()
        r.step(1)
        XCTAssertEqual(r.asks, 3)
    }

    func testSfuMembersAskOnlyWhenSomeoneNewComes() {
        let r = Rig(t0)
        r.sync.receive(payload(group: [], peers: [peer("kim")]))
        r.sync.sfuMember(event: "updated", username: "kim")
        r.sync.sfuMember(event: "left", username: "zed")
        r.step(1)
        XCTAssertEqual(r.asks, 0, "a known member's mic or reconnect, a member leaving: no ask")
        r.sync.sfuMember(event: "updated", username: "zed")
        r.step(1)
        XCTAssertEqual(r.asks, 1, "someone new")
        r.sync.sfuMember(event: "joined", username: "kim")
        r.step(1)
        XCTAssertEqual(r.asks, 2, "joined again: another app may have come")
    }

    func testNoAnswerIn5sClearsPlaybackAndHidesTheButtonButADroppedSocketDoesNot() {
        let r = Rig(t0)
        r.sync.receive(payload("b1", group: ["kim"], peers: [peer("kim")]))
        XCTAssertEqual(r.playing, ["kim"])
        XCTAssertTrue(r.sync.available)
        // an ask on a socket that drops: never taken for a switched-off server
        r.sync.sync()
        r.step(0.5)
        r.sid = "s2"
        r.step(5)
        XCTAssertEqual(r.playing, ["kim"])
        XCTAssertTrue(r.sync.available)
        // the new socket asks and nobody answers (SAME_ROOM=off)
        r.sync.sync()
        r.step(0.5 + SameRoomState.answerSeconds)
        XCTAssertEqual(r.playing, [], "playback comes back")
        XCTAssertFalse(r.sync.available, "the button hides")
        // a new process answers later: the group kept aside is restored
        r.sync.receive(payload("b2", group: [], peers: [peer("kim")]))
        XCTAssertEqual(r.sets.last as NSDictionary?, ["username": "kim", "on": true, "restore": true])
        XCTAssertEqual(r.playing, ["kim"])
        XCTAssertTrue(r.infos.isEmpty && r.warnings.isEmpty, "a restore says nothing")
    }

    func testAMarkAppliesAtOnceAndLapsesWithoutAnAck() {
        let r = Rig(t0)
        r.sync.send("kim", on: true)
        XCTAssertTrue(r.sets.isEmpty, "no button before an answer")
        r.sync.receive(payload(group: [], peers: [peer("kim"), peer("ned", false)]))
        r.sync.toggle("kim")
        XCTAssertEqual(r.sets.last as NSDictionary?, ["username": "kim", "on": true])
        XCTAssertEqual(r.playing, ["kim"])
        XCTAssertTrue(r.sync.isSameRoom("kim"))
        r.step(SameRoomState.ackSeconds + 0.1)
        XCTAssertEqual(r.playing, [], "no answer: kim plays again")
        // ned's app lacks the cap: the old-app toast, once
        r.sync.toggle("ned")
        r.sync.receive(payload(group: ["ned"], ack: ["username": "ned", "on": true]))
        r.sync.toggle("ned")
        r.sync.toggle("ned")
        XCTAssertEqual(r.infos.filter { $0 == SameRoomCopy.oldClient("ned") }.count, 1)
        // a refusal: the warning, and the person plays
        r.sync.toggle("kim")
        r.sync.receive(payload(group: [], ack: ["username": "kim", "on": true], refused: true))
        XCTAssertEqual(r.warnings, [SameRoomCopy.refused("kim")])
        XCTAssertFalse(r.playing.contains("kim"))
    }

    func testTheNoteWithUndoAndThePlainToasts() {
        let r = Rig(t0)
        r.sync.receive(payload(group: ["Mom"], change: ["by": "Mom", "on": true]))
        XCTAssertEqual(r.notices.shown?.kind, .note(by: "Mom"))
        XCTAssertEqual(r.notices.shown?.text, "Mom marked you as in the same room.")
        XCTAssertEqual(r.notices.shown?.primary, "Undo")
        XCTAssertNil(r.notices.shown?.secondary)
        XCTAssertEqual(r.announced, ["Mom marked you as in the same room."], "said once")
        r.notices.choose(.primary)
        XCTAssertEqual(r.sets.last as NSDictionary?, ["username": "Mom", "on": false, "link": true], "Undo removes only our link")
        XCTAssertEqual(r.playing, ["Mom"], "and waits for the answer")
        r.sync.receive(payload(group: [], ack: ["username": "Mom", "on": false]))
        XCTAssertEqual(r.playing, [])
        // indirect changes and removals are plain info toasts
        r.sync.receive(payload(group: ["Dad"], change: ["by": "Mom", "on": true, "with": ["Dad"]]))
        r.sync.receive(payload(group: [], change: ["by": "Mom", "on": false]))
        XCTAssertEqual(r.infos, ["Mom marked Dad as in the same room as you.", "Mom turned off Same room with you."])
        XCTAssertNil(r.notices.shown)
    }

    func testAHintShowsOnlyWhileVoiceRunsAndClosesOnceGrouped() {
        let r = Rig(t0)
        r.voice = false
        r.sync.receive(payload(group: [], peers: [peer("hal"), peer("kim")]))
        r.sync.receiveHint("hal")
        r.sync.receiveHint("zed")
        XCTAssertNil(r.notices.shown, "held until voice runs")
        XCTAssertEqual(r.sync.heldHints, ["hal", "zed"])
        r.voice = true
        let asked = r.asks
        r.sync.voiceStarted()
        r.step(0.5)
        XCTAssertEqual(r.asks, asked + 1, "voice starting asks for the room's people")
        r.sync.receive(payload(group: [], peers: [peer("hal"), peer("kim")]))
        XCTAssertEqual(r.notices.shown?.kind, .hint(username: "hal"), "shown with that answer")
        XCTAssertEqual(r.notices.shown?.text, SameRoomCopy.hint("hal"))
        XCTAssertEqual(r.notices.waiting.count, 0, "zed is not in the room any more: dropped")
        // [Same room]
        r.notices.choose(.primary)
        XCTAssertEqual(r.sets.last as NSDictionary?, ["username": "hal", "on": true])
        // a hint about kim closes once kim marks me (the note follows)
        r.sync.receiveHint("kim")
        XCTAssertEqual(r.notices.shown?.kind, .hint(username: "kim"))
        r.sync.receive(payload(group: ["hal", "kim"], change: ["by": "kim", "on": true], ack: ["username": "hal", "on": true]))
        XCTAssertEqual(r.notices.shown?.kind, .note(by: "kim"), "the hint went, the note shows")
        // a declined hint never comes back
        r.notices.choose(.timeout)
        r.sync.receiveHint("ned")
        r.notices.choose(.secondary)
        r.sync.receiveHint("ned")
        XCTAssertNil(r.notices.shown)
        // voice stopping drops a held hint
        r.voice = false
        r.sync.receiveHint("ivy")
        r.sync.voiceStopped()
        XCTAssertEqual(r.sync.heldHints, [])
    }

    func testAHintTimesOutAsDeclined() {
        let r = Rig(t0)
        r.sync.receive(payload(group: [], peers: [peer("hal")]))
        r.sync.receiveHint("hal")
        XCTAssertNotNil(r.notices.shown)
        r.step(SameRoomNotices.hintSeconds + 0.1)
        XCTAssertNil(r.notices.shown)
        XCTAssertTrue(r.sync.state.declinedHints.contains("hal"))
    }

    func testSignOutForgetsEverything() {
        let r = Rig(t0)
        r.sync.receive(payload(group: ["kim"], peers: [peer("kim")], change: ["by": "kim", "on": true]))
        XCTAssertNotNil(r.notices.shown)
        r.sync.reset()
        XCTAssertEqual(r.playing, [])
        XCTAssertFalse(r.sync.available)
        XCTAssertNil(r.notices.shown)
        r.sync.sync()
        XCTAssertEqual(r.asks, 1, "the next account's first ask goes at once")
    }

    // MARK: - The notices

    func testNoticesQueueCoverAndAnnounceOnce() {
        let r = Rig(t0)
        let n = r.notices
        n.enqueue(.note(by: "a"), text: "A")
        n.enqueue(.hint(username: "b"), text: "B")
        n.enqueue(.hint(username: "b"), text: "B")
        XCTAssertEqual(n.waiting.count, 1, "not added twice")
        n.cover(.notice, true)
        XCTAssertNil(n.shown, "a toast covers the spot")
        r.step(SameRoomNotices.noteSeconds + 1)
        XCTAssertEqual(n.current?.kind, .note(by: "a"), "its time stopped while covered")
        n.cover(.notice, false)
        XCTAssertEqual(n.shown?.kind, .note(by: "a"))
        XCTAssertEqual(r.announced, ["A"], "said once")
        r.step(SameRoomNotices.noteSeconds)
        XCTAssertEqual(n.shown?.kind, .hint(username: "b"), "the next one")
        n.cover(.badge, true)
        n.cover(.badge, false)
        XCTAssertEqual(r.announced, ["A", "B"])
        n.drop { $0 == .hint(username: "b") }
        XCTAssertNil(n.shown)
    }

    // MARK: - The handler

    func testTheHandlerRoutesBothEvents() {
        let r = Rig(t0)
        VoiceSocketHandler.routeSameRoom(SocketEvents.Server.voiceSameRoom, [payload(group: ["kim"], peers: [peer("kim")])], to: r.sync)
        XCTAssertEqual(r.playing, ["kim"])
        VoiceSocketHandler.routeSameRoom(SocketEvents.Server.voiceSameRoomHint, [["username": "hal"]], to: r.sync)
        XCTAssertEqual(r.notices.shown?.kind, .hint(username: "hal"))
        VoiceSocketHandler.routeSameRoom(SocketEvents.Server.voiceSameRoomHint, [["username": 3]], to: r.sync)
        VoiceSocketHandler.routeSameRoom(SocketEvents.Server.voiceSameRoom, ["junk"], to: r.sync)
        XCTAssertEqual(r.playing, ["kim"], "a malformed payload changes nothing")
    }
}
