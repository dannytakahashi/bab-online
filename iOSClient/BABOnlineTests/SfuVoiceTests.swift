import XCTest
@preconcurrency import WebRTC
@testable import BAB_Online

/// The SFU transport (PR 3; docs/claude/voice.md "The client protocol", "SFU voice, iOS"): every
/// step and error code against `FakeSfuServer` (a scripted server whose sessions are real
/// RTCPeerConnections on the silent audio device), with the transport's clock run by hand
/// (`SfuTestClock`), so the 12 s reply wait, the backoff, the 2 s disconnect wait, the 25 s
/// window, the 20 s hold and the stall detector are exact.
@MainActor
final class SfuVoiceTests: XCTestCase {
    // MARK: - Harness

    private var clock: SfuTestClock!
    private var server: FakeSfuServer!
    private var manager: VoiceChatManager!
    private var claims = 0, releases = 0
    private var sfu: SfuVoice { manager.sfu }

    override func setUp() async throws {
        clock = SfuTestClock()
        server = FakeSfuServer()
        claims = 0
        releases = 0
        makeManager()
    }

    /// `micAllowed`: the microphone was allowed before (a start may resume an unmute).
    private func makeManager(micAllowed: Bool = false) {
        let server = self.server!
        manager = VoiceChatManager.silent(recordPermissionGranted: { micAllowed },
                                          configureAudioSession: { [weak self] in self?.claims += 1 },
                                          deactivateAudioSession: { [weak self] in self?.releases += 1 },
                                          sendSfu: { event, payload in server.receive(event, payload) },
                                          sfuClock: clock.hooks)
        server.deliver = { [weak manager] in manager?.sfu.handleReply($0) }
    }

    override func tearDown() async throws {
        manager.shutdown()
        server.close()
        manager = nil
        server = nil
    }

    private func waitFor(_ what: String, timeout: TimeInterval = 5, file: StaticString = #filePath, line: UInt = #line,
                         _ cond: () -> Bool) async {
        let end = Date().addingTimeInterval(timeout)
        while !cond() {
            if Date() > end {
                XCTFail("timed out waiting for \(what)", file: file, line: line)
                return
            }
            try? await Task.sleep(nanoseconds: 5_000_000)
        }
    }

    /// A short real wait: whatever the transport would do next has had its chance.
    private func settle() async {
        for _ in 0..<20 { try? await Task.sleep(nanoseconds: 5_000_000) }
    }

    private static func member(_ username: String, session: String?, track: String? = "mic", state: String = "live") -> [String: Any] {
        ["username": username, "sessionId": session ?? NSNull(), "trackName": (session == nil ? nil : track) ?? NSNull(), "state": state]
    }

    /// `game`: a table's room (nil: the tournament lobby's, whose payloads carry no gameId).
    private func rosterDict(_ members: [[String: Any]], status: String = "admitted", boot: String = "boot-1",
                            me: [String: Any]? = nil, cap: Int = 100, game: String? = nil) -> [String: Any] {
        var d: [String: Any] = ["tournamentId": "T1", "bootId": boot, "rev": 1, "status": status, "cap": cap, "graceMs": 38000,
                                "self": me ?? ["sessionId": NSNull(), "trackName": NSNull(), "state": "live"],
                                "members": members]
        if let game { d["gameId"] = game }
        return d
    }

    private func roster(_ members: [[String: Any]], status: String = "admitted", boot: String = "boot-1",
                        me: [String: Any]? = nil, cap: Int = 100, game: String? = nil) -> SfuRoster {
        SfuRoster.from(rosterDict(members, status: status, boot: boot, me: me, cap: cap, game: game))!
    }

    private func memberEvent(_ event: String, _ m: [String: Any], boot: String = "boot-1", game: String? = nil) -> SfuMemberEvent {
        var d: [String: Any] = ["tournamentId": "T1", "bootId": boot, "rev": 2, "event": event, "member": m]
        if let game { d["gameId"] = game }
        return SfuMemberEvent.from(d)!
    }

    /// `n` other members, each publishing on its own session (the fake knows their names).
    private func publishers(_ names: [String]) -> [[String: Any]] {
        names.map { name in
            let sid = "pub-\(name)"
            server.publishers[sid] = name
            return Self.member(name, session: sid)
        }
    }

    /// Voice running, admitted with `members`, and every resulting pull done.
    private func startIn(_ members: [[String: Any]], unmuted: Bool = false) async throws {
        try await manager.initialize()
        manager.applySfuRoster(roster(members))
        if unmuted { manager.unmute() }
    }

    private func pulledAll(_ names: [String]) async {
        await waitFor("pulls of \(names)") { Set(sfu.pulls.keys) == Set(names) && server.count("sfuRenegotiate") > 0 && sfu.generation >= 0 }
        await waitFor("idle") { server.busy == 0 }
    }

    private func publish() async {
        manager.unmute()
        await waitFor("the push") { sfu.publishedTrackName != nil }
    }

    // MARK: - The wire and the rules (pure)

    func testTheCapEventsAndWire() {
        XCTAssertTrue(ClientHello.caps.contains("sfuVoice"))
        XCTAssertEqual(SfuPolicy.cap, "sfuVoice")
        XCTAssertEqual(SfuPolicy.tablesCap, "sfuTables")
        XCTAssertEqual(ClientHello.caps.filter { $0 == "sfuTables" }.count, 1)
        XCTAssertEqual([SocketEvents.Client.sfuSession, SocketEvents.Client.sfuPush, SocketEvents.Client.sfuPull,
                        SocketEvents.Client.sfuRenegotiate, SocketEvents.Client.sfuClose, SocketEvents.Client.sfuIceRestart,
                        SocketEvents.Client.sfuResume, SocketEvents.Client.sfuLeave],
                       ["sfuSession", "sfuPush", "sfuPull", "sfuRenegotiate", "sfuClose", "sfuIceRestart", "sfuResume", "sfuLeave"])
        XCTAssertEqual([SocketEvents.Server.sfuReply, SocketEvents.Server.sfuRoster, SocketEvents.Server.sfuMember],
                       ["sfuReply", "sfuRoster", "sfuMember"])
        let r = roster([Self.member("ann", session: "s1"), Self.member("bo", session: nil, state: "reconnecting")],
                       me: ["sessionId": "mine", "trackName": "mic", "state": "reconnecting"])
        XCTAssertEqual(r.status, .admitted)
        XCTAssertEqual(r.me, SfuRoster.Me(sessionId: "mine", trackName: "mic", state: .reconnecting))
        XCTAssertEqual(r.members.map(\.track), [SfuTrackKey(sessionId: "s1", trackName: "mic"), nil])
        XCTAssertEqual(r.members[1].state, .reconnecting)
        XCTAssertNil(SfuRoster.from(["tournamentId": "T1", "status": "admitted"]), "no bootId")
        XCTAssertNil(SfuRoster.from(["tournamentId": "T1", "bootId": "b", "status": "sideways"]))
        // the room: a table's gameId, or the lobby's (absent, null or empty)
        XCTAssertEqual(r.room, SfuRoomKey(tournamentId: "T1", gameId: nil))
        XCTAssertEqual(roster([], game: "G1").room, SfuRoomKey(tournamentId: "T1", gameId: "G1"))
        XCTAssertNil(roster([], game: "").gameId)
        XCTAssertEqual(memberEvent("joined", Self.member("ann", session: nil), game: "G1").room, SfuRoomKey(tournamentId: "T1", gameId: "G1"))
        XCTAssertNil(memberEvent("joined", Self.member("ann", session: nil)).gameId)
        let left = memberEvent("left", Self.member("ann", session: nil))
        XCTAssertTrue(left.isLeft)
        let e = SfuError.from(["code": "busy", "retryable": true, "retryAfterMs": 500])
        XCTAssertEqual(e, SfuError(code: "busy", retryable: true, retryAfterMs: 500, status: nil, cfCode: nil))
        XCTAssertEqual(SfuPulledTrack.from(["sessionId": "s", "trackName": "mic", "mid": "3", "errorCode": NSNull()])?.outcome, .pulled)
        XCTAssertEqual(SfuPulledTrack.from(["sessionId": "s", "trackName": "mic", "mid": NSNull(), "errorCode": "empty_track_error"])?.outcome, .retryLater)
        XCTAssertEqual(SfuPulledTrack.from(["sessionId": "s", "trackName": "mic", "mid": NSNull(), "errorCode": "not_found_track_error"])?.outcome, .retryLater)
        for code in ["not_in_room", "own_track", "blocked", "duplicate", "too_many_pulls", "no_result"] {
            XCTAssertEqual(SfuPulledTrack.from(["mid": NSNull(), "errorCode": code])?.outcome, .refused, code)
        }
    }

    /// Step 8, code by code.
    func testEveryErrorCodeHasItsAction() {
        func a(_ code: String, _ retryable: Bool = false) -> SfuErrorAction {
            SfuErrorAction.of(SfuError(code: code, retryable: retryable, retryAfterMs: nil, status: nil, cfCode: nil))
        }
        XCTAssertEqual(a("session_gone"), .newSession)
        XCTAssertEqual(a("client_timeout"), .newSession)
        XCTAssertEqual(a("superseded"), .drop)
        XCTAssertEqual(a("not_your_session"), .resume)
        XCTAssertEqual(a("not_in_room"), .stopUntilRoster)
        for code in ["rate_limited", "busy", "timeout", "cloudflare_unreachable"] { XCTAssertEqual(a(code, true), .retry, code) }
        XCTAssertEqual(a("cloudflare_error", true), .retry)
        XCTAssertEqual(a("cloudflare_error", false), .giveUp)
        XCTAssertEqual(a("server_error", true), .retry)
        for code in ["invalid", "bad_token", "already_published", "no_local_track", "unavailable", "anything_else"] {
            XCTAssertEqual(a(code), .giveUp, code)
        }
        XCTAssertEqual((0..<6).map { SfuPolicy.backoffDelay(attempt: $0, retryAfterMs: nil) }, [0.5, 1, 2, 4, 4, 4])
        XCTAssertEqual(SfuPolicy.backoffDelay(attempt: 0, retryAfterMs: 1000), 1, "at least the server's retryAfterMs")
        XCTAssertEqual(SfuPolicy.replyTimeout, 12)
    }

    func testThePullPlan() {
        let k = { (s: String) in SfuTrackKey(sessionId: s, trackName: "mic") }
        func m(_ u: String, _ s: String?, _ state: SfuMemberRecord.State = .live) -> SfuMemberRecord {
            SfuMemberRecord(username: u, sessionId: s, trackName: s == nil ? nil : "mic", state: state)
        }
        // equal: nothing; left: close; unpublished: close; a new session: close then pull it
        var p = SfuPlan.reconcile(held: ["ann": k("a1"), "bo": k("b1"), "cy": k("c1"), "di": k("d1")],
                                  members: ["ann": m("ann", "a1"), "cy": m("cy", nil), "di": m("di", "d2")])
        XCTAssertEqual(p.close, ["bo", "cy", "di"])
        XCTAssertEqual(p.pull.map(\.username), ["di"])
        XCTAssertEqual(p.pull.first?.key, k("d2"))
        // reconnecting: kept, whatever its record says
        p = SfuPlan.reconcile(held: ["ann": k("a1")], members: ["ann": m("ann", nil, .reconnecting)])
        XCTAssertEqual(p, SfuPlan.Result())
        // the restart hold: missing or null session kept; a changed session still closes
        p = SfuPlan.reconcile(held: ["ann": k("a1"), "bo": k("b1"), "cy": k("c1")],
                              members: ["bo": m("bo", nil), "cy": m("cy", "c2")], holding: true)
        XCTAssertEqual(p.close, ["cy"])
        XCTAssertEqual(p.pull.map(\.username), ["cy"])
        // after the hold
        p = SfuPlan.reconcile(held: ["ann": k("a1"), "bo": k("b1")], members: ["bo": m("bo", nil)])
        XCTAssertEqual(p.close, ["ann", "bo"])
        // busy and refused tracks are not pulled; a refused track's new session is
        p = SfuPlan.reconcile(held: [:], members: ["ann": m("ann", "a1"), "bo": m("bo", "b1"), "cy": m("cy", "c2")],
                              busy: ["ann"], refused: ["bo": k("b1"), "cy": k("c1")])
        XCTAssertEqual(p.pull.map(\.username), ["cy"])
        XCTAssertEqual(SfuPlan.batches(Array(0..<130)).map(\.count), [64, 64, 2])
    }

    func testTheRecoveryChoice() {
        XCTAssertEqual(SfuRecovery.decide(away: 3, sessionGone: false, published: true, restartTries: 0), .iceRestart)
        XCTAssertEqual(SfuRecovery.decide(away: 24.9, sessionGone: false, published: true, restartTries: 1), .iceRestart)
        XCTAssertEqual(SfuRecovery.decide(away: 25, sessionGone: false, published: true, restartTries: 0), .newSession)
        XCTAssertEqual(SfuRecovery.decide(away: 3, sessionGone: true, published: true, restartTries: 0), .newSession)
        XCTAssertEqual(SfuRecovery.decide(away: 3, sessionGone: false, published: false, restartTries: 0), .newSession)
        XCTAssertEqual(SfuRecovery.decide(away: 3, sessionGone: false, published: true, restartTries: 2), .newSession)
        XCTAssertEqual(SfuRecovery.decide(away: 3, sessionGone: false, published: true, restartTries: 0, everConnected: false), .newSession,
                       "a session that never connected is replaced, never restarted")
    }

    func testASessionThatNeverConnectedIsReplacedNotRestarted() async throws {
        try await startIn(publishers(["ann"]), unmuted: true)
        await waitFor("ready") { sfu.pulls["ann"] != nil && sfu.publishedTrackName != nil && server.busy == 0 }
        let old = sfu.sessionId
        sfu.simulateConnection(.connecting)
        sfu.everConnected = false  // never connected (made while the path to the SFU was down)
        sfu.simulateConnection(.failed)
        await waitFor("a new session") { sfu.sessionId != old && sfu.sessionId != nil && sfu.pulls["ann"] != nil && sfu.publishedTrackName != nil }
        XCTAssertEqual(server.count("sfuIceRestart"), 0)
    }

    func testTheStallDetector() {
        var d = SfuStallDetector()
        let t0 = Date(timeIntervalSince1970: 0)
        d.sample("ann", packets: 10, now: t0)
        d.sample("bo", packets: 5, now: t0)
        XCTAssertFalse(d.check(connected: true, pulls: ["ann", "bo"], now: t0.addingTimeInterval(1)))
        d.sample("ann", packets: 10, now: t0.addingTimeInterval(1))
        d.sample("bo", packets: 9, now: t0.addingTimeInterval(1))  // bo still arrives
        XCTAssertFalse(d.check(connected: true, pulls: ["ann", "bo"], now: t0.addingTimeInterval(2.5)), "one member quiet is their network")
        d.sample("bo", packets: 9, now: t0.addingTimeInterval(2.5))
        XCTAssertTrue(d.check(connected: true, pulls: ["ann", "bo"], now: t0.addingTimeInterval(3.1)), "all of them: ours")
        XCTAssertFalse(d.check(connected: true, pulls: ["ann", "bo"], now: t0.addingTimeInterval(9)), "once per 10 s")
        XCTAssertTrue(d.check(connected: true, pulls: ["ann", "bo"], now: t0.addingTimeInterval(13.2)))
        XCTAssertFalse(d.check(connected: false, pulls: ["ann"], now: t0.addingTimeInterval(40)), "not connected: step 9's own path")
        XCTAssertFalse(d.check(connected: true, pulls: [], now: t0.addingTimeInterval(40)), "nothing pulled")
    }

    // MARK: - Steps 1-4: mode, lazy session, one PeerConnection, push on the first unmute

    func testAMutedListenerWithNobodyPublishingMakesNoSession() async throws {
        try await startIn([Self.member("ann", session: nil)])
        await settle()
        XCTAssertEqual(server.requests.count, 0, "no session until there is something to pull or push")
        XCTAssertTrue(manager.tournamentCompany(me: "me"), "the roster's member is company (step 2)")
        // ann publishes: a session, and her track pulled; I push nothing while muted
        server.publishers["sA"] = "ann"
        manager.applySfuMember(memberEvent("published", Self.member("ann", session: "sA")))
        await pulledAll(["ann"])
        XCTAssertEqual(server.requests.map(\.event), ["sfuSession", "sfuPull", "sfuRenegotiate"])
        XCTAssertEqual(server.count("sfuPush"), 0, "a muted-at-start member pushes nothing (step 4)")
        XCTAssertNil(sfu.localTransceiver, "no sending transceiver before the first unmute")
    }

    func testOnePeerConnectionWithMaxBundleAndTheSfusStun() async throws {
        XCTAssertEqual(SfuVoice.Hooks(send: { _, _ in }).iceServers, ["stun:stun.cloudflare.com:3478"])
        try await startIn(publishers(["ann", "bo", "cy"]))
        await pulledAll(["ann", "bo", "cy"])
        XCTAssertEqual(sfu.counts["peerConnection"], 1, "one RTCPeerConnection per session, not per peer")
        XCTAssertEqual(sfu.configuration?.bundlePolicy, .maxBundle)
        XCTAssertEqual(sfu.configuration?.sdpSemantics, .unifiedPlan)
        XCTAssertEqual(manager.peerInfos.keys.sorted(), ["sfu:ann", "sfu:bo", "sfu:cy"])
        XCTAssertEqual(claims, 1, "the PeerConnection claimed the audio session")
    }

    func testTheFirstUnmutePushesASendonlyTrackAndAMuteSendsNothing() async throws {
        try await startIn([Self.member("ann", session: nil)])
        await settle()
        XCTAssertEqual(server.requests.count, 0)
        await publish()
        XCTAssertEqual(server.requests.map(\.event), ["sfuSession", "sfuPush"])
        let push = try XCTUnwrap(server.last("sfuPush"))
        XCTAssertEqual(push["trackName"] as? String, "mic")
        XCTAssertEqual(push["mid"] as? String, sfu.localMid)
        XCTAssertEqual((push["offer"] as? [String: Any])?["type"] as? String, "offer")
        XCTAssertEqual(sfu.localTransceiver?.direction, .sendOnly)
        XCTAssertEqual(manager.localTrackEnabled, true)
        let before = server.requests.count
        manager.mute()
        manager.unmute()
        manager.mute()
        await settle()
        XCTAssertEqual(server.requests.count, before, "mute / unmute after the push is isEnabled, no request")
        XCTAssertEqual(manager.localTrackEnabled, false)
        XCTAssertEqual(sfu.localSender?.track?.isEnabled, false, "the published sender keeps sending silence")
    }

    func testAMyTrackErrorOnThePushLeavesItUnpublished() async throws {
        try await startIn([])
        server.script["sfuPush"] = [.error("already_published")]
        manager.applySfuRoster(roster([Self.member("ann", session: nil)]))
        await publish_attempt()
        XCTAssertNil(sfu.publishedTrackName)
        XCTAssertEqual(server.count("sfuPush"), 1, "already_published is never retried")
    }

    private func publish_attempt() async {
        manager.unmute()
        await waitFor("a push") { server.count("sfuPush") > 0 }
        await settle()
    }

    // MARK: - Step 5: pulls

    func testPullsAreBatchedWithEachMidMappedToItsMember() async throws {
        try await startIn(publishers(["ann", "bo", "cy"]))
        await pulledAll(["ann", "bo", "cy"])
        XCTAssertEqual(server.count("sfuPull"), 1, "one batch")
        let tracks = try XCTUnwrap(server.last("sfuPull")?["tracks"] as? [[String: Any]])
        XCTAssertEqual(tracks.compactMap { $0["sessionId"] as? String }, ["pub-ann", "pub-bo", "pub-cy"])
        for name in ["ann", "bo", "cy"] {
            let mid = try XCTUnwrap(sfu.pulls[name]?.mid)
            XCTAssertEqual(sfu.midOwners[mid], name)
            XCTAssertEqual(server.pulled[sfu.sessionId!]?["pub-\(name)"], mid)
            XCTAssertNotNil(manager.sfuTrack(name), "\(name)'s track")
        }
        // per-player mute and volume on the pulled tracks (RTCAudioTrack.source.volume)
        manager.setPeerVolume("sfu:bo", 1.5)
        XCTAssertEqual(manager.remoteTrackVolume("sfu:bo"), 1.5)
        manager.togglePeerMute("sfu:cy")
        XCTAssertEqual(manager.remoteTrackEnabled("sfu:cy"), false)
        XCTAssertEqual(manager.savedVolume(for: "bo"), 1.5)
        XCTAssertEqual(manager.savedMute(for: "cy"), true)
    }

    /// Same room (docs/claude/voice.md "Same room"): a pulled track of someone sitting in my room
    /// is off, whatever my per-person mute says; leaving the group gives back the manual choice
    /// (cy stays muted by hand), and a member who never unmuted is listed for the panel.
    func testSameRoomTurnsPulledTracksOffAndGivesBackTheManualChoice() async throws {
        manager.setSameRoom(["bo"])
        try await startIn(publishers(["ann", "bo", "cy"]) + [Self.member("dee", session: nil)])
        await pulledAll(["ann", "bo", "cy"])
        XCTAssertEqual(manager.remoteTrackEnabled("sfu:bo"), false, "pulled while grouped: off from the start")
        XCTAssertEqual(manager.remoteTrackEnabled("sfu:ann"), true)
        XCTAssertEqual(manager.peerInfos["sfu:bo"]?.isMuted, false, "never written into the manual mute")
        manager.togglePeerMute("sfu:cy")
        manager.setSameRoom(["bo", "cy"])
        XCTAssertEqual(manager.remoteTrackEnabled("sfu:cy"), false)
        manager.unmutePeer("sfu:bo")
        XCTAssertEqual(manager.remoteTrackEnabled("sfu:bo"), false, "an unmute by hand never plays a same-room member")
        manager.setSameRoom([])
        XCTAssertEqual(manager.remoteTrackEnabled("sfu:bo"), true, "back to the manual choice: unmuted")
        XCTAssertEqual(manager.remoteTrackEnabled("sfu:cy"), false, "still muted by hand")
        XCTAssertEqual(manager.savedMute(for: "cy"), true)
        XCTAssertEqual(manager.savedMute(for: "bo"), false, "only my unmute by hand is saved: Same room writes none")
        XCTAssertEqual(manager.sfuMembersWithoutTrack, ["dee"], "a member with no track gets a Same room row")
        // kept through a suspend (no voice alone) and cleared at sign-out
        manager.setSameRoom(["ann"])
        manager.suspend()
        XCTAssertEqual(manager.sameRoom, ["ann"])
        manager.forgetVolumes()
        XCTAssertEqual(manager.sameRoom, [])
    }

    func testMoreThan64TracksGoInTwoPulls() async throws {
        let names = (0..<70).map { String(format: "p%02d", $0) }
        try await startIn(publishers(names))
        await waitFor("70 pulls", timeout: 30) { sfu.pulls.count == 70 }
        XCTAssertEqual(server.requests.filter { $0.event == "sfuPull" }.map { ($0.payload["tracks"] as? [Any])?.count ?? 0 }, [64, 6])
        XCTAssertEqual(sfu.counts["peerConnection"], 1)
    }

    func testEmptyTracksAreRetriedEverySecondTenTimesAndRefusalsWaitForTheRoster() async throws {
        server.publishers["pub-ann"] = "ann"
        server.publishers["pub-bo"] = "bo"
        server.script["sfuPull"] = [.trackErrors(["pub-ann": "empty_track_error", "pub-bo": "blocked"])]
        try await startIn([Self.member("ann", session: "pub-ann"), Self.member("bo", session: "pub-bo")])
        await waitFor("the first pull") { server.count("sfuPull") == 1 && server.busy == 0 }
        await settle()
        XCTAssertEqual(server.count("sfuRenegotiate"), 0, "no offer: nothing pulled")
        // ann again after 1 s, alone (bo was refused: blocked)
        server.script["sfuPull"] = Array(repeating: .trackErrors(["pub-ann": "not_found_track_error"]), count: 9)
        for n in 2...10 {
            clock.advance(0.99)
            await settle()
            XCTAssertEqual(server.count("sfuPull"), n - 1, "not before the second")
            clock.advance(0.02)
            await waitFor("pull \(n)") { server.count("sfuPull") == n && server.busy == 0 }
            XCTAssertEqual((server.last("sfuPull")?["tracks"] as? [[String: Any]])?.compactMap { $0["sessionId"] as? String }, ["pub-ann"])
        }
        clock.advance(1.01)
        await waitFor("the 11th") { server.count("sfuPull") == 11 && server.busy == 0 }
        await waitFor("ann pulled at last") { sfu.pulls["ann"] != nil }
        XCTAssertNil(sfu.pulls["bo"], "blocked: not asked again")
        // a roster change: bo is asked again
        manager.applySfuMember(memberEvent("resumed", Self.member("cy", session: nil)))
        await waitFor("bo asked again") { sfu.pulls["bo"] != nil }
    }

    func testEmptyTracksStopAfterTenRetries() async throws {
        server.publishers["pub-ann"] = "ann"
        server.script["sfuPull"] = Array(repeating: .trackErrors(["pub-ann": "empty_track_error"]), count: 20)
        try await startIn([Self.member("ann", session: "pub-ann")])
        await waitFor("the first pull") { server.count("sfuPull") == 1 && server.busy == 0 }
        for _ in 0..<15 {
            clock.advance(1.01)
            await settle()
        }
        XCTAssertEqual(server.count("sfuPull"), 11, "the first and 10 retries")
    }

    // MARK: - Steps 6, 7: closes and roster events

    func testALeftMemberIsClosedNegotiatedAndANewSessionIsPulledAgain() async throws {
        // published: my mic's m-section keeps the bundle when every pull closes (a pull-only
        // session's last close goes by force: `testAPullOnlySessionsLastCloseIsForced`)
        try await startIn(publishers(["ann", "bo"]), unmuted: true)
        await waitFor("ready") { sfu.pulls.count == 2 && sfu.publishedTrackName != nil && server.busy == 0 }
        let annMid = try XCTUnwrap(sfu.pulls["ann"]?.mid)
        manager.applySfuMember(memberEvent("left", Self.member("ann", session: nil)))
        await waitFor("ann closed") { server.count("sfuClose") == 1 && server.busy == 0 && sfu.pulls["ann"] == nil }
        let close = try XCTUnwrap(server.last("sfuClose"))
        XCTAssertEqual(close["mids"] as? [String], [annMid])
        XCTAssertNotNil(close["offer"], "negotiated")
        XCTAssertNil(close["force"])
        XCTAssertNil(manager.peerInfos["sfu:ann"], "her row went")
        // bo on a new session: close the old pull, then pull the new track
        server.publishers["pub-bo-2"] = "bo"
        manager.applySfuMember(memberEvent("session", Self.member("bo", session: "pub-bo-2")))
        await waitFor("bo's new track") { sfu.pulls["bo"]?.key.sessionId == "pub-bo-2" && server.busy == 0 }
        let tail = server.requests.suffix(3).map(\.event)
        XCTAssertEqual(tail, ["sfuClose", "sfuPull", "sfuRenegotiate"])
        // an unknown member's record is a join
        server.publishers["pub-cy"] = "cy"
        manager.applySfuMember(memberEvent("session", Self.member("cy", session: "pub-cy")))
        await waitFor("cy") { sfu.pulls["cy"] != nil }
    }

    func testAPullOnlySessionsLastCloseIsForcedAndTheSessionStaysUsable() async throws {
        try await startIn(publishers(["ann"]))
        await pulledAll(["ann"])
        let sid = sfu.sessionId
        manager.applySfuMember(memberEvent("left", Self.member("ann", session: nil)))
        await waitFor("closed") { server.count("sfuClose") == 1 && server.busy == 0 && sfu.pulls.isEmpty }
        XCTAssertEqual(server.last("sfuClose")?["force"] as? Bool, true, "with max-bundle an offer with every m-section stopped cannot be made")
        XCTAssertEqual(sfu.sessionId, sid)
        // she comes back: pulled again (on this session, or a new one if the SFU's offer cannot be applied)
        manager.applySfuMember(memberEvent("session", Self.member("ann", session: "pub-ann")))
        await waitFor("ann again") { sfu.pulls["ann"] != nil && server.busy == 0 }
    }

    func testAReconnectingMemberKeepsItsPullAndAResumedOneNeedsNothing() async throws {
        try await startIn(publishers(["ann"]))
        await pulledAll(["ann"])
        let n = server.requests.count
        manager.applySfuMember(memberEvent("reconnecting", Self.member("ann", session: "pub-ann", state: "reconnecting")))
        await settle()
        manager.applySfuMember(memberEvent("resumed", Self.member("ann", session: "pub-ann")))
        await settle()
        XCTAssertEqual(server.requests.count, n, "kept, nothing re-pulled")
        XCTAssertNotNil(sfu.pulls["ann"])
    }

    func testACloseThatIsRefusedIsDoneByForce() async throws {
        try await startIn(publishers(["ann"]), unmuted: true)
        await waitFor("ready") { sfu.pulls["ann"] != nil && sfu.publishedTrackName != nil && server.busy == 0 }
        server.script["sfuClose"] = [.error("cloudflare_error", retryable: false)]
        manager.applySfuMember(memberEvent("left", Self.member("ann", session: nil)))
        await waitFor("the force close") { server.count("sfuClose") == 2 && server.busy == 0 }
        XCTAssertEqual(server.last("sfuClose")?["force"] as? Bool, true)
        XCTAssertNil(server.last("sfuClose")?["offer"])
        XCTAssertEqual(sfu.pc?.signalingState, .stable, "the offer was rolled back")
    }

    // MARK: - Step 8: errors, retries, the reply wait, the queue

    func testRetryableRefusalsBackOff() async throws {
        for code in ["rate_limited", "busy", "timeout", "cloudflare_unreachable", "cloudflare_error"] {
            try await setUp()
            server.script["sfuSession"] = [.error(code, retryable: true), .error(code, retryable: true)]
            try await startIn(publishers(["ann"]))
            await waitFor("\(code): first") { server.count("sfuSession") == 1 }
            await settle()
            clock.advance(0.49)
            await settle()
            XCTAssertEqual(server.count("sfuSession"), 1, "\(code): not before 0.5 s")
            clock.advance(0.02)
            await waitFor("\(code): second") { server.count("sfuSession") == 2 }
            await settle()
            clock.advance(0.99)
            await settle()
            XCTAssertEqual(server.count("sfuSession"), 2, "\(code): then 1 s")
            clock.advance(0.02)
            await pulledAll(["ann"])
            XCTAssertEqual(server.count("sfuSession"), 3, code)
            try await tearDown()
        }
        try await setUp()
    }

    func testGiveUpCodesAreNeverRetried() async throws {
        for code in ["invalid", "bad_token", "already_published", "no_local_track", "unavailable"] {
            try await setUp()
            server.script["sfuSession"] = [.error(code)]
            try await startIn(publishers(["ann"]))
            await waitFor("\(code)") { server.count("sfuSession") == 1 }
            for _ in 0..<5 { clock.advance(5); await settle() }
            XCTAssertEqual(server.count("sfuSession"), 1, "\(code): not again")
            XCTAssertNil(sfu.sessionId)
            try await tearDown()
        }
        try await setUp()
    }

    func testSessionGoneMakesANewSessionPushesAgainAndRepullsEveryone() async throws {
        try await startIn(publishers(["ann", "bo"]), unmuted: true)
        await waitFor("published and pulled") { sfu.publishedTrackName != nil && sfu.pulls.count == 2 && server.busy == 0 }
        let old = try XCTUnwrap(sfu.sessionId)
        server.dead.insert(old)
        manager.applySfuMember(memberEvent("left", Self.member("bo", session: nil)))
        await waitFor("a new session") { sfu.sessionId != nil && sfu.sessionId != old && sfu.publishedTrackName != nil && sfu.pulls["ann"] != nil }
        XCTAssertNil(sfu.pulls["bo"])
        XCTAssertEqual(server.count("sfuSession"), 2)
        XCTAssertEqual(server.count("sfuPush"), 2, "pushed again (I was unmuted)")
        XCTAssertEqual(sfu.counts["peerConnection"], 2, "the old PeerConnection closed, a new one")
        XCTAssertFalse(server.requests.contains { $0.event != "sfuSession" && $0.payload["sessionId"] as? String == old && $0.event == "sfuIceRestart" },
                       "never a restart on a 410 session")
    }

    func testSupersededIsDropped() async throws {
        server.script["sfuPull"] = [.error("superseded")]
        try await startIn(publishers(["ann"]))
        await waitFor("the pull") { server.count("sfuPull") == 1 }
        for _ in 0..<3 { clock.advance(5); await settle() }
        XCTAssertEqual(server.count("sfuPull"), 1)
        XCTAssertEqual(server.count("sfuSession"), 1, "no new session for superseded work")
    }

    func testNotYourSessionResumes() async throws {
        server.script["sfuPull"] = [.error("not_your_session")]
        try await startIn(publishers(["ann"]))
        await waitFor("the resume") { server.count("sfuResume") == 1 }
        let resume = try XCTUnwrap(server.last("sfuResume"))
        XCTAssertEqual(resume["sessionId"] as? String, sfu.sessionId)
        XCTAssertEqual((resume["sessionToken"] as? String)?.count, 43)
        XCTAssertTrue(resume["trackName"] is NSNull)
        XCTAssertTrue(resume["mid"] is NSNull)
        await waitFor("then pulled") { sfu.pulls["ann"] != nil }
    }

    func testNotInRoomStopsUntilTheNextRoster() async throws {
        server.script["sfuPull"] = [.error("not_in_room")]
        try await startIn(publishers(["ann"]))
        await waitFor("stopped") { server.count("sfuPull") == 1 && sfu.sessionId == nil }
        XCTAssertEqual(sfu.status, .none)
        for _ in 0..<3 { clock.advance(5); await settle() }
        XCTAssertEqual(server.requests.count, 2, "nothing more")
        manager.applySfuRoster(roster(publishers(["ann"])))
        await pulledAll(["ann"])
    }

    func testAReplyThatNeverComesIsGivenUpAfter12sAndALateOneIgnored() async throws {
        server.script["sfuPull"] = [.noReply]
        try await startIn(publishers(["ann"]))
        await waitFor("the pull") { server.count("sfuPull") == 1 }
        let pullId = try XCTUnwrap(server.last("sfuPull")?["requestId"] as? String)
        clock.advance(11.9)
        await settle()
        XCTAssertEqual(server.count("sfuSession"), 1, "still waiting")
        clock.advance(0.2)
        // the session's state is unknown after a lost pull: a new session, everything again
        await waitFor("a new session") { server.count("sfuSession") == 2 && sfu.pulls["ann"] != nil }
        let session = sfu.sessionId
        sfu.handleReply(["requestId": pullId, "op": "pull", "ok": false, "error": ["code": "session_gone"]])
        await settle()
        XCTAssertEqual(sfu.sessionId, session, "the late reply did nothing")
        XCTAssertEqual(server.count("sfuSession"), 2)
    }

    func testTheQueueIsSerialAndAReplacedSessionDropsItsWork() async throws {
        server.replyDelay = 0.02
        try await startIn(publishers(["ann", "bo", "cy"]), unmuted: true)
        for name in ["dd", "ee", "ff"] {
            server.publishers["pub-\(name)"] = name
            manager.applySfuMember(memberEvent("session", Self.member(name, session: "pub-\(name)")))
        }
        manager.applySfuMember(memberEvent("left", Self.member("ann", session: nil)))
        await waitFor("all done", timeout: 10) { sfu.pulls.count == 5 && sfu.publishedTrackName != nil && server.busy == 0 && sfu.inFlight == 0 }
        XCTAssertEqual(sfu.maxInFlight, 1, "one request at a time")
        XCTAssertEqual(server.maxBusy, 1)
        // queued work of a replaced session answers at once and never reaches the server
        server.script["sfuPull"] = [.noReply]
        server.publishers["pub-gg"] = "gg"
        manager.applySfuMember(memberEvent("session", Self.member("gg", session: "pub-gg")))
        await waitFor("the pull waits") { server.count("sfuPull") >= 2 && sfu.inFlight == 1 }
        let old = sfu.generation
        sfu.renewSession(why: "test")
        XCTAssertEqual(sfu.inFlight, 0, "the waiting request answered at once (superseded)")
        XCTAssertGreaterThan(sfu.generation, old)
        await waitFor("the new session pulls everyone") { sfu.pulls.count == 6 && server.busy == 0 }
    }

    // MARK: - Step 9: media drops

    private func connectedSession(published: Bool = true) async throws {
        try await startIn(publishers(["ann"]), unmuted: published)
        await waitFor("ready") { sfu.pulls["ann"] != nil && (sfu.publishedTrackName != nil) == published && server.busy == 0 }
        sfu.simulateConnection(.connected)
    }

    func testTheFirstDisconnectedWaits2sThenAnIceRestartOnTheSameSession() async throws {
        try await connectedSession()
        let session = sfu.sessionId
        sfu.simulateConnection(.disconnected)
        clock.advance(1.9)
        await settle()
        XCTAssertEqual(server.count("sfuIceRestart"), 0, "never on the first disconnected")
        clock.advance(0.2)
        await waitFor("the restart") { server.count("sfuIceRestart") == 1 && server.busy == 0 }
        let r = try XCTUnwrap(server.last("sfuIceRestart"))
        XCTAssertEqual(r["sessionId"] as? String, session)
        XCTAssertEqual((r["offer"] as? [String: Any])?["type"] as? String, "offer")
        XCTAssertTrue(((r["offer"] as? [String: Any])?["sdp"] as? String ?? "").contains("a=ice-ufrag"), "a new ufrag")
        sfu.simulateConnection(.connected)
        await waitFor("recovered") { !sfu.recovering }
        XCTAssertEqual(sfu.sessionId, session)
        XCTAssertEqual(server.count("sfuSession"), 1)
        XCTAssertEqual(sfu.recoveries.last?.hasPrefix("iceRestart ok"), true)
        // a later forced recovery while connected (a stall, the probe) restarts again
        sfu.recover(force: true, why: "again")
        await waitFor("a second restart") { server.count("sfuIceRestart") == 2 && server.busy == 0 && !sfu.recovering }
        XCTAssertEqual(sfu.restartTries, 0)
    }

    func testAFailedPeerConnectionStopsRetriesSoItsRecoveryRunsFirst() async throws {
        try await connectedSession()
        server.script["sfuPull"] = [.error("timeout", retryable: true), .error("timeout", retryable: true)]
        server.publishers["pub-bo"] = "bo"
        manager.applySfuMember(memberEvent("published", Self.member("bo", session: "pub-bo")))
        await waitFor("the pull's first timeout") { server.count("sfuPull") == 1 && server.busy == 0 }
        await settle()
        sfu.simulateConnection(.failed)  // the recovery queues behind the pull's backoff
        clock.advance(0.6)
        await waitFor("the restart") { server.count("sfuIceRestart") == 1 }
        XCTAssertEqual(server.count("sfuPull"), 2, "ann's, then bo's once: no retry on a failed PeerConnection: \(server.requests.map(\.event))")
        XCTAssertNil(sfu.pulls["bo"])
        sfu.simulateConnection(.connected)
        // connected again: what was given up on is asked again (its second timeout backs off 0.5 s)
        await waitFor("bo asked again") { server.count("sfuPull") == 3 && server.busy == 0 }
        await settle()
        clock.advance(0.6)
        await waitFor("bo pulled") { sfu.pulls["bo"] != nil }
    }

    func testADropThatHealsWithin2sDoesNothing() async throws {
        try await connectedSession()
        sfu.simulateConnection(.disconnected)
        clock.advance(1.5)
        sfu.simulateConnection(.connected)
        clock.advance(5)
        await settle()
        XCTAssertEqual(server.count("sfuIceRestart"), 0)
    }

    func testFailedWithTwoFailedRestartsFallsBackToANewSession() async throws {
        try await connectedSession()
        let old = sfu.sessionId
        sfu.simulateConnection(.failed)
        for _ in 0..<2 {
            let n = server.count("sfuIceRestart")
            await waitFor("restart \(n + 1)") { server.count("sfuIceRestart") == n + 1 && server.busy == 0 }
            await settle()
            clock.advance(6.1)  // never connected
        }
        await waitFor("a new session") { sfu.sessionId != nil && sfu.sessionId != old && sfu.pulls["ann"] != nil && sfu.publishedTrackName != nil }
        XCTAssertEqual(server.count("sfuIceRestart"), 2, "at most 2 tries")
    }

    func testAwayOver25sMakesANewSession() async throws {
        try await connectedSession()
        let old = sfu.sessionId
        sfu.networkPath(satisfied: true, signature: "en0")
        sfu.networkPath(satisfied: false, signature: "none")
        sfu.simulateConnection(.disconnected)
        clock.advance(2.1)
        await settle()
        XCTAssertEqual(server.count("sfuIceRestart"), 0, "the network is down: wait for it")
        clock.advance(30)
        sfu.networkPath(satisfied: true, signature: "en0")  // NWPathMonitor: satisfied again
        await waitFor("a new session") { sfu.sessionId != old && sfu.sessionId != nil && sfu.pulls["ann"] != nil }
        XCTAssertEqual(server.count("sfuIceRestart"), 0, "away 32 s: no restart")
    }

    func testTheNetworkComingBackWithin25sRestartsIce() async throws {
        try await connectedSession()
        sfu.networkPath(satisfied: true, signature: "en0")
        sfu.networkPath(satisfied: false, signature: "none")
        sfu.simulateConnection(.disconnected)
        clock.advance(8)
        await settle()
        XCTAssertEqual(server.count("sfuIceRestart"), 0)
        sfu.networkPath(satisfied: true, signature: "en0")
        await waitFor("the restart on network up") { server.count("sfuIceRestart") == 1 }
    }

    func testAPathChangeRestartsIceThoughConnected() async throws {
        try await connectedSession()
        sfu.networkPath(satisfied: true, signature: "en0")
        sfu.networkPath(satisfied: true, signature: "pdp_ip0")  // Wi-Fi to cellular
        await waitFor("the restart") { server.count("sfuIceRestart") == 1 }
    }

    func testAPullOnlySessionRecoversWithANewSession() async throws {
        try await connectedSession(published: false)
        let old = sfu.sessionId
        sfu.simulateConnection(.failed)
        await waitFor("a new session") { sfu.sessionId != old && sfu.sessionId != nil && sfu.pulls["ann"] != nil }
        XCTAssertEqual(server.count("sfuIceRestart"), 0, "the restart form needs my own track")
    }

    func testNoLocalTrackOnARestartMakesANewSession() async throws {
        try await connectedSession()
        let old = sfu.sessionId
        server.script["sfuIceRestart"] = [.error("no_local_track")]
        sfu.simulateConnection(.failed)
        await waitFor("a new session") { sfu.sessionId != old && sfu.sessionId != nil && server.busy == 0 && sfu.publishedTrackName != nil }
    }

    // MARK: - Step 10: the downlink stall detector

    func testADownlinkStallRestartsIceAtMostOncePer10s() async throws {
        try await connectedSession()
        sfu.noteInbound("ann", packets: 100)
        clock.advance(1)
        sfu.noteInbound("ann", packets: 150)
        sfu.checkStall()
        clock.advance(1.5)
        sfu.noteInbound("ann", packets: 150)
        sfu.checkStall()
        await settle()
        XCTAssertEqual(server.count("sfuIceRestart"), 0, "1.5 s silent")
        clock.advance(0.6)
        sfu.noteInbound("ann", packets: 150)
        sfu.checkStall()
        await waitFor("the forced restart") { server.count("sfuIceRestart") == 1 && server.busy == 0 }
        await waitFor("recovered") { !sfu.recovering }
        clock.advance(3)
        sfu.noteInbound("ann", packets: 150)
        sfu.checkStall()
        await settle()
        XCTAssertEqual(server.count("sfuIceRestart"), 1, "not again within 10 s")
    }

    // MARK: - Steps 11, 12: socket reconnect and server restart

    func testANewSocketsRosterResumesAtOnceWithMyTrackAndPulls() async throws {
        try await connectedSession()
        let sid = try XCTUnwrap(sfu.sessionId)
        let annMid = try XCTUnwrap(sfu.pulls["ann"]?.mid)
        // tournamentJoined on the new socket: the room change keeps the session for the roster
        manager.changeRoom(keepSfuFor: "T1")
        XCTAssertTrue(sfu.awaitingRoster)
        XCTAssertNotNil(sfu.pc, "kept")
        XCTAssertEqual(releases, 0, "the kept PeerConnection keeps the audio session")
        manager.applySfuRoster(roster([Self.member("ann", session: "pub-ann")], me: ["sessionId": sid, "trackName": "mic", "state": "reconnecting"]))
        await waitFor("the resume") { server.count("sfuResume") == 1 }
        let r = try XCTUnwrap(server.last("sfuResume"))
        XCTAssertEqual(r["sessionId"] as? String, sid)
        XCTAssertEqual(r["trackName"] as? String, "mic")
        XCTAssertEqual(r["mid"] as? String, sfu.localMid)
        XCTAssertEqual((r["pulls"] as? [[String: Any]])?.first?["mid"] as? String, annMid)
        XCTAssertEqual(server.count("sfuSession"), 1, "never a new session for a signaling-only outage")
        XCTAssertFalse(server.requests.contains { $0.event == "sfuLeave" }, "never sfuLeave on a socket drop")
        // voice starts again on the lobby: the kept pull is a row again, nothing re-pulled
        try await manager.initialize()
        await settle()
        XCTAssertNotNil(manager.peerInfos["sfu:ann"])
        XCTAssertEqual(server.count("sfuPull"), 1)
        XCTAssertEqual(sfu.localSender?.track?.isEnabled, false, "the new local track (muted) is the one sent")
        manager.unmute()
        await waitFor("the unmute reaches the published sender") { sfu.localSender?.track?.isEnabled == true }
        XCTAssertEqual(server.count("sfuPush"), 1, "no push again: the track is replaced on the sender")
    }

    func testAReconnectWithADeadPeerConnectionMakesANewSession() async throws {
        try await connectedSession()
        let sid = try XCTUnwrap(sfu.sessionId)
        manager.changeRoom(keepSfuFor: "T1")
        sfu.simulateConnection(.failed)
        try await manager.initialize()
        manager.applySfuRoster(roster(publishers(["ann"]), me: ["sessionId": sid, "trackName": "mic", "state": "reconnecting"]))
        await waitFor("a new session") { sfu.sessionId != sid && sfu.sessionId != nil && sfu.pulls["ann"] != nil }
        XCTAssertEqual(server.count("sfuResume"), 0)
    }

    func testMySessionNullOnTheSameBootIdClosesIt() async throws {
        try await connectedSession(published: false)
        manager.applySfuRoster(roster([Self.member("ann", session: nil)], me: ["sessionId": NSNull(), "trackName": NSNull(), "state": "live"]))
        await settle()
        XCTAssertNil(sfu.sessionId, "the server dropped it (the grace ran out)")
        XCTAssertNil(sfu.pc)
        XCTAssertEqual(server.count("sfuResume"), 0, "never resumed: session_gone")
    }

    func testANewBootIdResumesTheSameSessionAndHoldsPulls20s() async throws {
        try await startIn(publishers(["ann", "bo"]), unmuted: true)
        await waitFor("ready") { sfu.pulls.count == 2 && sfu.publishedTrackName != nil && server.busy == 0 }
        sfu.simulateConnection(.connected)
        let sid = sfu.sessionId
        // the new process: nobody registered yet, then ann joins with no session, then her old one
        manager.applySfuRoster(roster([], boot: "boot-2"))
        await waitFor("the resume") { server.count("sfuResume") == 1 }
        manager.applySfuMember(memberEvent("joined", Self.member("ann", session: nil), boot: "boot-2"))
        await settle()
        XCTAssertEqual(server.count("sfuClose"), 0, "missing and null-session members are held")
        manager.applySfuMember(memberEvent("session", Self.member("ann", session: "pub-ann"), boot: "boot-2"))
        await settle()
        XCTAssertEqual(server.count("sfuPull"), 1, "ann's pull is unchanged: kept")
        clock.advance(19.9)
        await settle()
        XCTAssertEqual(server.count("sfuClose"), 0)
        clock.advance(0.2)
        await waitFor("bo closed after the hold") { server.count("sfuClose") == 1 && sfu.pulls["bo"] == nil }
        XCTAssertNotNil(sfu.pulls["ann"])
        XCTAssertEqual(sfu.sessionId, sid)
        XCTAssertEqual(server.count("sfuSession"), 1)
    }

    // MARK: - Background / foreground

    func testAShortBackgroundRestartsIceAndALongOneMakesANewSession() async throws {
        try await connectedSession()
        let sid = sfu.sessionId
        manager.handleBackground()
        clock.advance(5)
        sfu.simulateConnection(.disconnected)
        manager.handleForeground()
        await waitFor("a restart") { server.count("sfuIceRestart") == 1 }
        sfu.simulateConnection(.connected)
        await waitFor("recovered") { !sfu.recovering }
        XCTAssertEqual(sfu.sessionId, sid)

        manager.handleBackground()
        clock.advance(60)
        sfu.simulateConnection(.failed)
        manager.handleForeground()
        await waitFor("a new session") { sfu.sessionId != sid && sfu.sessionId != nil && sfu.pulls["ann"] != nil }
        XCTAssertEqual(server.count("sfuIceRestart"), 1, "away 60 s: no restart")
    }

    func testAForegroundAfterALongBackgroundNeverResumesAStaleSession() async throws {
        try await connectedSession()
        let sid = try XCTUnwrap(sfu.sessionId)
        manager.handleBackground()
        clock.advance(60)
        sfu.simulateConnection(.disconnected)
        manager.handleForeground()
        // the socket was rebuilt meanwhile: the roster says resume, but the session is past 30 s
        manager.changeRoom(keepSfuFor: "T1")
        manager.applySfuRoster(roster(publishers(["ann"]), me: ["sessionId": sid, "trackName": "mic", "state": "reconnecting"]))
        try await manager.initialize()
        await waitFor("a new session") { sfu.sessionId != sid && sfu.sessionId != nil && sfu.pulls["ann"] != nil }
        XCTAssertEqual(server.count("sfuResume"), 0)
    }

    func testAReconnectAfterASuspensionMakesANewSessionThoughThePeerConnectionReadsConnected() async throws {
        try await connectedSession()
        let sid = try XCTUnwrap(sfu.sessionId)
        manager.handleBackground()
        clock.advance(60)  // suspended: the PeerConnection saw nothing and still reads connected
        manager.handleForeground()
        manager.changeRoom(keepSfuFor: "T1")  // the socket died meanwhile: a new one re-enters
        manager.applySfuRoster(roster(publishers(["ann"]), me: ["sessionId": sid, "trackName": "mic", "state": "reconnecting"]))
        try await manager.initialize()
        await waitFor("a new session") { sfu.sessionId != sid && sfu.sessionId != nil && sfu.pulls["ann"] != nil }
        XCTAssertEqual(server.count("sfuResume"), 0)
    }

    func testAReconnectStillInTheBackgroundAfterASuspensionMakesANewSession() async throws {
        try await connectedSession()
        let sid = try XCTUnwrap(sfu.sessionId)
        manager.handleBackground()
        clock.advance(60)  // resumed in the background: the socket reconnects before the foreground
        manager.changeRoom(keepSfuFor: "T1")
        manager.applySfuRoster(roster(publishers(["ann"]), me: ["sessionId": sid, "trackName": "mic", "state": "reconnecting"]))
        try await manager.initialize()
        await waitFor("a new session") { sfu.sessionId != sid && sfu.sessionId != nil }
        XCTAssertEqual(server.count("sfuResume"), 0)
        manager.handleForeground()
    }

    func testAReconnectAfterAShortBackgroundResumes() async throws {
        try await connectedSession()
        let sid = try XCTUnwrap(sfu.sessionId)
        manager.handleBackground()
        clock.advance(10)
        manager.handleForeground()
        manager.changeRoom(keepSfuFor: "T1")
        manager.applySfuRoster(roster(publishers(["ann"]), me: ["sessionId": sid, "trackName": "mic", "state": "reconnecting"]))
        await waitFor("the resume") { server.count("sfuResume") == 1 }
        XCTAssertEqual(sfu.sessionId, sid)
    }

    // MARK: - Steps 1, 13: leaving, the mesh, the line

    func testLeavingSendsSfuLeaveThenClosesAndASocketDropDoesNot() async throws {
        try await connectedSession()
        let sid = sfu.sessionId
        manager.suspend()  // alone past the grace
        XCTAssertEqual(server.last("sfuLeave")?["sessionId"] as? String, sid)
        XCTAssertNil(sfu.pc)
        XCTAssertTrue(manager.tournamentCompany(me: "me") || sfu.memberNames.isEmpty == false, "the roster stays")
        await waitFor("the audio session released") { releases == 1 }

        try await manager.initialize()
        await waitFor("a session again") { sfu.pulls["ann"] != nil }
        manager.shutdown()  // off the screen
        XCTAssertEqual(server.count("sfuLeave"), 2)
        XCTAssertEqual(sfu.status, .none)
        XCTAssertTrue(sfu.memberNames.isEmpty)
    }

    func testAMeshRoomOrASeatClosesTheSessionWithoutSfuLeave() async throws {
        try await connectedSession()
        manager.changeRoom(keepSfuFor: "T1")
        manager.meshRoomSeen()  // voicePeerList after a deploy onto a process with the flag off
        XCTAssertNil(sfu.pc)
        XCTAssertEqual(server.count("sfuLeave"), 0)
        XCTAssertEqual(sfu.status, .none)

        try await manager.initialize()
        manager.applySfuRoster(roster(publishers(["ann"])))
        await waitFor("again") { sfu.pulls["ann"] != nil }
        manager.changeRoom()  // tournamentGameAssignment: seated at the round's table
        XCTAssertNil(sfu.pc)
        XCTAssertEqual(server.count("sfuLeave"), 0)
        manager.applySfuRoster(roster(publishers(["ann"])))
        try await manager.initialize()
        await waitFor("again") { sfu.pulls["ann"] != nil }
        manager.sfuRoomGone(why: "tournamentLeft")
        XCTAssertNil(sfu.pc)
        XCTAssertEqual(server.count("sfuLeave"), 0)
    }

    func testAKeptSessionWithNoRosterEnds() async throws {
        try await connectedSession()
        manager.changeRoom(keepSfuFor: "T1")
        clock.advance(SfuVoice.awaitRosterLimit + 0.1)
        XCTAssertNil(sfu.pc)
    }

    func testWaitingAndOut() async throws {
        try await connectedSession()
        manager.applySfuRoster(roster([], status: "waiting", cap: 12))
        XCTAssertNil(sfu.pc, "in line: no voice")
        XCTAssertEqual(manager.sfuWaitingCap, 12)
        XCTAssertFalse(manager.tournamentCompany(me: "me"))
        XCTAssertEqual(TournamentVoice.fullNote(cap: 12), "Voice is full (12 people)")
        manager.applySfuRoster(roster(publishers(["ann"])))
        XCTAssertEqual(manager.sfuWaitingCap, nil)
        await waitFor("let in") { sfu.pulls["ann"] != nil }
        manager.applySfuRoster(roster([], status: "out"))
        XCTAssertNil(sfu.pc)
        XCTAssertEqual(server.count("sfuLeave"), 0, "out: no sfuLeave needed")
    }

    func testTheHandlerShowsTheLineOnTheLobbyOnly() {
        let app = AppState()
        let state = TournamentState()
        state.tournamentId = "T1"
        app.screen = .tournamentLobby
        let handler = TournamentSocketHandler(socket: SocketService.shared, tournamentState: state, gameState: GameState(),
                                              appState: app, safetyState: SafetyState(), voice: { [manager] in manager! })
        handler.handleSfuRoster(["tournamentId": "T1", "bootId": "b", "rev": 1, "status": "waiting", "cap": 100, "members": []])
        XCTAssertEqual(state.voiceFullCap, 100)
        handler.handleSfuRoster(["tournamentId": "T1", "bootId": "b", "rev": 2, "status": "admitted", "cap": 100, "members": [], "self": NSNull()])
        XCTAssertNil(state.voiceFullCap)
        app.screen = .mainRoom
        handler.handleSfuRoster(["tournamentId": "T1", "bootId": "b", "rev": 3, "status": "waiting", "cap": 100, "members": []])
        XCTAssertNil(state.voiceFullCap, "only on the tournament lobby screen")
    }

    // MARK: - Review of #435: the socket, a kept session, the stall detector, the BUNDLE tag

    private func reconnectingMe(_ sid: String) -> [String: Any] {
        ["sessionId": sid, "trackName": "mic", "state": "reconnecting"]
    }

    private func index(_ event: String) -> Int? { server.requests.firstIndex { $0.event == event } }

    /// A pull in flight when the socket went: its reply went to the old socket. The new socket's
    /// roster resumes at once (ahead of that pull's wait) and its 12 s timeout replaces nothing.
    func testARequestLostWithTheOldSocketDoesNotReplaceTheSession() async throws {
        try await connectedSession()
        let sid = try XCTUnwrap(sfu.sessionId)
        server.publishers["pub-bo"] = "bo"
        server.script["sfuPull"] = [.noReply]
        manager.applySfuMember(memberEvent("published", Self.member("bo", session: "pub-bo")))
        await waitFor("bo's pull sent") { server.count("sfuPull") == 2 }
        manager.changeRoom(keepSfuFor: "T1")
        manager.applySfuRoster(roster(publishers(["ann", "bo"]), me: reconnectingMe(sid)))
        try await manager.initialize()
        await waitFor("the resume and bo pulled") { server.count("sfuResume") == 1 && sfu.pulls["bo"] != nil && server.busy == 0 }
        XCTAssertEqual(server.count("sfuSession"), 1)
        clock.advance(12.1)
        await settle()
        await waitFor("idle") { server.busy == 0 }
        XCTAssertEqual(server.count("sfuResume"), 1, "the new socket's resume went out")
        XCTAssertEqual(server.count("sfuSession"), 1, "a signaling-only outage never makes a new session (step 11)")
        XCTAssertEqual(sfu.sessionId, sid)
        XCTAssertNotNil(sfu.pulls["ann"])
    }

    /// The same with the socket's own drop (SocketService): the waiting request answers at once,
    /// nothing is sent while the socket is down or before the room's roster, the resume goes
    /// first, then what was planned meanwhile.
    func testASocketDropAnswersTheWaitingRequestAndHoldsTheRestUntilTheResume() async throws {
        try await connectedSession()
        let sid = try XCTUnwrap(sfu.sessionId)
        server.publishers["pub-bo"] = "bo"
        server.script["sfuPull"] = [.noReply]
        manager.applySfuMember(memberEvent("published", Self.member("bo", session: "pub-bo")))
        await waitFor("bo's pull sent") { server.count("sfuPull") == 2 && sfu.inFlight == 1 }
        sfu.socketChanged(connected: false)
        XCTAssertEqual(sfu.inFlight, 0, "answered at once: its reply can never come")
        server.publishers["pub-cy"] = "cy"
        manager.applySfuMember(memberEvent("published", Self.member("cy", session: "pub-cy")))
        await settle()
        let sent = server.requests.count
        sfu.socketChanged(connected: true)
        await settle()
        XCTAssertEqual(server.requests.count, sent, "nothing into a dropped socket, nor before the room's roster")
        XCTAssertTrue(sfu.paused)
        clock.advance(12.1)
        await settle()
        XCTAssertEqual(server.count("sfuSession"), 1, "no client timeout for a request lost with the socket")
        manager.changeRoom(keepSfuFor: "T1")
        manager.applySfuRoster(roster(publishers(["ann", "bo", "cy"]), me: reconnectingMe(sid)))
        try await manager.initialize()
        await waitFor("everyone pulled") { sfu.pulls.count == 3 && server.busy == 0 }
        XCTAssertEqual(server.requests[sent].event, "sfuResume", "the resume first, at once")
        XCTAssertEqual(sfu.sessionId, sid)
        XCTAssertEqual(server.count("sfuSession"), 1)
        XCTAssertFalse(sfu.paused)
    }

    /// A recovery that comes due while the socket is down (or whose ICE restart went with it)
    /// sends its sfuIceRestart once the room has me back, on the same session.
    func testARecoveryDuringASocketDropRestartsIceAfterTheResume() async throws {
        try await connectedSession()
        let sid = try XCTUnwrap(sfu.sessionId)
        server.script["sfuIceRestart"] = [.noReply]
        sfu.simulateConnection(.disconnected)
        clock.advance(2.1)
        await waitFor("the restart sent") { server.count("sfuIceRestart") == 1 }
        sfu.socketChanged(connected: false)  // the same blip took the socket: its reply is lost
        await settle()
        XCTAssertEqual(server.count("sfuIceRestart"), 1, "not again into a dropped socket")
        sfu.socketChanged(connected: true)
        manager.changeRoom(keepSfuFor: "T1")
        manager.applySfuRoster(roster(publishers(["ann"]), me: reconnectingMe(sid)))
        await waitFor("the restart again") { server.count("sfuIceRestart") == 2 }
        XCTAssertLessThan(try XCTUnwrap(index("sfuResume")), server.requests.lastIndex { $0.event == "sfuIceRestart" }!,
                          "the resume first")
        sfu.simulateConnection(.connected)
        await waitFor("recovered") { !sfu.recovering && server.busy == 0 }
        XCTAssertEqual(sfu.sessionId, sid)
        XCTAssertEqual(server.count("sfuSession"), 1)
        XCTAssertEqual(sfu.recoveries.last?.hasPrefix("iceRestart ok"), true)
    }

    /// The server holds a pull of mine whose reply was lost: its `duplicate` names the mid,
    /// which is closed by force, and the track pulled again.
    func testADuplicateOnAMidIDoNotUseIsClosedByForceAndPulledAgain() async throws {
        server.script["sfuPull"] = [.trackErrors(["pub-ann": "duplicate:already pulled as mid 7"])]
        try await startIn(publishers(["ann"]))
        await waitFor("pulled again") { sfu.pulls["ann"] != nil && server.busy == 0 }
        let close = try XCTUnwrap(server.last("sfuClose"))
        XCTAssertEqual(close["mids"] as? [String], ["7"])
        XCTAssertEqual(close["force"] as? Bool, true)
        XCTAssertEqual(server.count("sfuPull"), 2)
        XCTAssertEqual(server.count("sfuSession"), 1)
        // a duplicate without a mid, or the second one, waits for the roster as before
        server.publishers["pub-bo"] = "bo"
        server.script["sfuPull"] = [.trackErrors(["pub-bo": "duplicate"])]
        manager.applySfuMember(memberEvent("published", Self.member("bo", session: "pub-bo")))
        await waitFor("bo refused") { server.count("sfuPull") == 3 && server.busy == 0 }
        await settle()
        XCTAssertNil(sfu.pulls["bo"])
        XCTAssertEqual(server.count("sfuClose"), 1)
    }

    /// A tournamentJoined keeps the session; the roster that follows lists nobody else (they
    /// left meanwhile): voice never starts again (no company), so the kept session ends after
    /// the grace with sfuLeave, and the audio session goes.
    func testAKeptSessionAloneAfterTheRoomChangeEnds() async throws {
        try await connectedSession()
        let sid = try XCTUnwrap(sfu.sessionId)
        manager.ensureStarted()
        manager.setCompany(true, from: .tournament)
        manager.changeRoom(keepSfuFor: "T1")
        manager.applySfuRoster(roster([], me: reconnectingMe(sid)))
        manager.setCompany(manager.tournamentCompany(me: "me"), from: .tournament)
        await waitFor("the resume") { server.count("sfuResume") == 1 && server.busy == 0 }
        clock.advance(VoiceCompany.grace - 0.5)
        await settle()
        XCTAssertNotNil(sfu.pc, "kept through the grace (someone may come back)")
        clock.advance(1)
        await settle()
        XCTAssertFalse(manager.isActive)
        XCTAssertNil(sfu.pc, "alone with voice not running: the kept PeerConnection ends")
        XCTAssertEqual(server.last("sfuLeave")?["sessionId"] as? String, sid, "step 13")
        await waitFor("the audio session released") { !manager.ownsAudioSession }
    }

    func testAKeptSessionIsKeptWhenVoiceStartsAgainWithinTheGrace() async throws {
        try await connectedSession()
        let sid = try XCTUnwrap(sfu.sessionId)
        manager.changeRoom(keepSfuFor: "T1")
        manager.applySfuRoster(roster([], me: reconnectingMe(sid)))
        await waitFor("the resume") { server.count("sfuResume") == 1 && server.busy == 0 }
        clock.advance(10)
        manager.applySfuMember(memberEvent("published", Self.member("ann", session: "pub-ann")))  // she is back
        try await manager.initialize()
        clock.advance(60)
        await settle()
        XCTAssertEqual(sfu.sessionId, sid)
        XCTAssertEqual(server.count("sfuLeave"), 0)
    }

    /// The only other member's phone is away (reconnecting): her silence is not my downlink
    /// stalling, so no ICE restart, however long it lasts.
    func testASilentPublisherIsNotADownlinkStall() async throws {
        try await connectedSession()
        sfu.noteInbound("ann", packets: 100)
        manager.applySfuMember(memberEvent("reconnecting", Self.member("ann", session: "pub-ann", state: "reconnecting")))
        await waitFor("idle") { server.busy == 0 }
        for _ in 0..<6 {
            clock.advance(10.5)
            sfu.noteInbound("ann", packets: 100)
            sfu.checkStall()
            await waitFor("idle") { server.busy == 0 && !sfu.recovering }
        }
        XCTAssertEqual(server.count("sfuIceRestart"), 0, "a reconnecting publisher's silence is expected")
        XCTAssertEqual(server.count("sfuSession"), 1)
    }

    /// A forced restart after which nothing comes back (ICE says connected; the publishers are
    /// silent) is not repeated every 10 s: 10, 20, 40 s apart, and 10 s again once packets came.
    func testTheStallDetectorBacksOffWhenARestartBringsNothingBack() {
        var d = SfuStallDetector()
        let t0 = Date(timeIntervalSince1970: 0)
        func at(_ s: TimeInterval) -> Date { t0.addingTimeInterval(s) }
        d.sample("ann", packets: 10, now: t0)
        var fires: [TimeInterval] = []
        for s in stride(from: 0.5, through: 120, by: 0.5) {
            d.sample("ann", packets: 10, now: at(s))
            if d.check(connected: true, pulls: ["ann"], now: at(s)) { fires.append(s) }
        }
        XCTAssertEqual(fires, [2, 12, 32, 72, 112], "10, then 20, then 40 s apart")
        d.sample("ann", packets: 50, now: at(121))  // packets again
        var later: [TimeInterval] = []
        for s in stride(from: 121.5, through: 160, by: 0.5) {
            d.sample("ann", packets: 50, now: at(s))
            if d.check(connected: true, pulls: ["ann"], now: at(s)) { later.append(s) }
        }
        XCTAssertEqual(later.first, 152, "silent again, fired once the last wait (40 s) was over")
        XCTAssertEqual(d.cooldown, SfuPolicy.stallCooldown, "a restart that helped: 10 s again")
    }

    /// A pull that never received a packet neither stalls nor keeps the others from stalling.
    func testAPullThatNeverReceivedIsLeftOutOfTheStallCheck() {
        var d = SfuStallDetector()
        let t0 = Date(timeIntervalSince1970: 0)
        d.sample("ann", packets: 10, now: t0)
        d.sample("bo", packets: 0, now: t0)
        XCTAssertTrue(d.check(connected: true, pulls: ["ann", "bo"], now: t0.addingTimeInterval(2.1)))
        var e = SfuStallDetector()
        e.sample("bo", packets: 0, now: t0)
        XCTAssertFalse(e.check(connected: true, pulls: ["bo"], now: t0.addingTimeInterval(30)), "nothing to judge")
    }

    /// Step 6: the pull on the BUNDLE-tag m-section (a muted listener's first pull is mid 0) is
    /// closed by force with its transceiver kept, the session kept, and later pulls work.
    func testTheBundleTagsPullIsClosedByForceAndTheSessionKept() async throws {
        try await startIn(publishers(["ann", "bo"]))
        await pulledAll(["ann", "bo"])
        let sid = sfu.sessionId
        let annMid = try XCTUnwrap(sfu.pulls["ann"]?.mid)
        let pc = try XCTUnwrap(sfu.pc)
        XCTAssertEqual(SfuVoice.bundleTag(pc), annMid, "the first pull is the bundle's tag")
        manager.applySfuMember(memberEvent("left", Self.member("ann", session: nil)))
        await waitFor("ann closed") { server.count("sfuClose") == 1 && server.busy == 0 && sfu.pulls["ann"] == nil }
        let close = try XCTUnwrap(server.last("sfuClose"))
        XCTAssertEqual(close["mids"] as? [String], [annMid])
        XCTAssertEqual(close["force"] as? Bool, true, "never a negotiated rejection of the BUNDLE tag")
        XCTAssertNil(close["offer"])
        let tx = try XCTUnwrap(pc.transceivers.first { $0.mid == annMid })
        XCTAssertFalse(tx.isStopped, "its m-section stays, idle")
        XCTAssertEqual(SfuVoice.bundleTag(pc), annMid)
        XCTAssertEqual(sfu.sessionId, sid)
        XCTAssertNotNil(sfu.pulls["bo"])
        XCTAssertNil(manager.peerInfos["sfu:ann"])
        // a newcomer is pulled on the same session, on another mid; bo leaving closes negotiated
        server.publishers["pub-cy"] = "cy"
        manager.applySfuMember(memberEvent("published", Self.member("cy", session: "pub-cy")))
        await waitFor("cy") { sfu.pulls["cy"] != nil && server.busy == 0 }
        XCTAssertNotEqual(sfu.pulls["cy"]?.mid, annMid)
        manager.applySfuMember(memberEvent("left", Self.member("bo", session: nil)))
        await waitFor("bo closed and its answer applied") {
            server.count("sfuClose") == 2 && server.busy == 0 && sfu.inFlight == 0 && sfu.pulls["bo"] == nil && sfu.pc?.signalingState == .stable
        }
        XCTAssertNotNil(server.last("sfuClose")?["offer"], "not the tag: negotiated")
        XCTAssertEqual(sfu.sessionId, sid)
        XCTAssertEqual(server.count("sfuSession"), 1)
    }

    func testTheBundleTagIsTheGroupsFirstMid() {
        XCTAssertEqual(SfuVoice.bundleTag(sdp: "v=0\r\na=group:BUNDLE 2 0 1\r\na=msid-semantic: WMS\r\n"), "2")
        XCTAssertNil(SfuVoice.bundleTag(sdp: "v=0\r\n"))
        XCTAssertNil(SfuVoice.bundleTag(sdp: nil))
    }

    /// A PeerConnection that was connected and reads `new` / `connecting` again (its transport
    /// gone under it) is recovered as a disconnect would be, never left silent.
    func testAConnectionBackToNewIsRecovered() async throws {
        try await connectedSession()
        sfu.simulateConnection(.new)
        clock.advance(1.9)
        await settle()
        XCTAssertEqual(server.count("sfuIceRestart"), 0)
        clock.advance(0.2)
        await waitFor("the restart") { server.count("sfuIceRestart") == 1 }
        sfu.simulateConnection(.connected)
        await waitFor("recovered") { !sfu.recovering }
    }

    /// A reply wait that spans a background (the app may have been suspended with its socket)
    /// ends as lost with the socket, never a new session; the pull is planned again.
    func testAReplyWaitAcrossABackgroundDoesNotReplaceTheSession() async throws {
        try await connectedSession()
        let sid = sfu.sessionId
        server.publishers["pub-bo"] = "bo"
        server.script["sfuPull"] = [.noReply]
        manager.applySfuMember(memberEvent("published", Self.member("bo", session: "pub-bo")))
        await waitFor("bo's pull sent") { server.count("sfuPull") == 2 }
        manager.handleBackground()
        clock.advance(20)
        manager.handleForeground()
        await waitFor("bo pulled again") { sfu.pulls["bo"] != nil && server.busy == 0 }
        XCTAssertEqual(sfu.sessionId, sid)
        XCTAssertEqual(server.count("sfuSession"), 1)
    }

    /// A renewal keeps the audio session for the next PeerConnection; if none is wanted by the
    /// time its sync runs (the only publisher left), the audio session goes.
    func testARenewalWithNoSessionWantedReleasesTheAudioSession() async throws {
        try await startIn(publishers(["ann"]))
        await pulledAll(["ann"])
        XCTAssertTrue(manager.ownsAudioSession)
        sfu.renewSession(why: "test")
        manager.applySfuMember(memberEvent("left", Self.member("ann", session: nil)))
        await waitFor("released") { releases == 1 }
        XCTAssertNil(sfu.pc)
        XCTAssertFalse(manager.ownsAudioSession)
    }

    /// A default-device change on the Mac (`VoiceChatManager.rebindAudioDevices`, MacVoiceAudio):
    /// the session is renewed, so its PeerConnection closes (no stream left: the audio module
    /// stops) and the new session pushes my track again and pulls everyone again (the module
    /// starts recording and playout again, on the default device of that moment). The track, its
    /// unmute and the audio session stay.
    func testADeviceRebindRenewsTheSessionSoTheAudioModuleStartsAgain() async throws {
        manager.shutdown()
        let device = SilentAudioDevice()
        let server = self.server!
        manager = VoiceChatManager.silent(configureAudioSession: { [weak self] in self?.claims += 1 },
                                          deactivateAudioSession: { [weak self] in self?.releases += 1 },
                                          audioDevice: device,
                                          sendSfu: { event, payload in server.receive(event, payload) },
                                          sfuClock: clock.hooks)
        server.deliver = { [weak manager] in manager?.sfu.handleReply($0) }
        try await startIn(publishers(["ann"]), unmuted: true)
        await waitFor("ready") { sfu.pulls["ann"] != nil && sfu.publishedTrackName != nil && server.busy == 0 }
        await waitFor("recording and playout") { device.recordingStarts > 0 && device.playoutStarts > 0 }
        let old = sfu.sessionId, track = manager.localTrackId
        let recordings = device.recordingStarts, playouts = device.playoutStarts
        let sessions = server.count("sfuSession"), pushes = server.count("sfuPush")

        manager.rebindAudioDevices()
        XCTAssertEqual(manager.audioRebinds, 1)
        await waitFor("the rebind ran") { manager.audioRebindsDone == 1 }
        await waitFor("a new session, pushed and pulled again") {
            sfu.sessionId != nil && sfu.sessionId != old && sfu.pulls["ann"] != nil && sfu.publishedTrackName != nil && server.busy == 0
        }
        XCTAssertEqual(server.count("sfuSession"), sessions + 1)
        XCTAssertEqual(server.count("sfuPush"), pushes + 1, "my track pushed again on the new session")
        await waitFor("the module recording and playing again") {
            device.recordingStarts > recordings && device.playoutStarts > playouts
        }
        XCTAssertEqual(manager.localTrackId, track, "the same track")
        XCTAssertEqual(manager.localTrackEnabled, true, "still unmuted")
        XCTAssertEqual(releases, 0, "the audio session is handed to the new session")
    }

    // MARK: - The manager: audio session, speaking poll at 20+

    func testTheAudioSessionIsTheSessionsPeerConnections() async throws {
        try await startIn([Self.member("ann", session: nil)])
        await settle()
        XCTAssertEqual(claims, 0, "no PeerConnection, no audio session")
        XCTAssertFalse(manager.ownsAudioSession)
        server.publishers["pub-ann"] = "ann"
        manager.applySfuMember(memberEvent("published", Self.member("ann", session: "pub-ann")))
        await pulledAll(["ann"])
        XCTAssertTrue(manager.ownsAudioSession)
        XCTAssertEqual(claims, 1)
        sfu.renewSession(why: "test")  // a new session closes the old PC and opens the next in one turn
        await waitFor("pulled again") { sfu.pulls["ann"] != nil }
        XCTAssertEqual(releases, 0, "not released around a replaced session")
        manager.sfuRoomGone(why: "test")
        await waitFor("released") { releases == 1 }
        XCTAssertFalse(manager.ownsAudioSession)
    }

    func testTheSpeakingPollAsksEachPulledReceiverAndSlowsPast8() async throws {
        let names = (0..<20).map { "m\($0)" }
        try await startIn(publishers(names), unmuted: true)
        await waitFor("20 pulls", timeout: 20) { sfu.pulls.count == 20 && sfu.publishedTrackName != nil && server.busy == 0 }
        await waitFor("the slower poll") { manager.speakingPollPeriod == SpeakingPoll.busyInterval }
        let before = manager.speakingStatsRequests
        try? await Task.sleep(nanoseconds: 700_000_000)
        let after = manager.speakingStatsRequests
        XCTAssertGreaterThanOrEqual(after.receiver - before.receiver, 20, "every pulled receiver asked")
        XCTAssertLessThanOrEqual(after.receiver - before.receiver, 20 * 5, "one request in flight each, every 200 ms")
        XCTAssertGreaterThan(after.sender, before.sender, "my level from the published sender")
        manager.applySfuRoster(roster(publishers(Array(names.prefix(5)))))
        await waitFor("15 closed") { sfu.pulls.count == 5 && server.busy == 0 }
        await waitFor("the faster poll") { manager.speakingPollPeriod == SpeakingPoll.baseInterval }
    }

    // MARK: - A tournament table's room

    private static let table = "00000000-0000-4000-8000-000000000002"  // the v2 fixtures' game

    private func carrier(_ fixture: String) throws -> [Any] {
        [["gameId": Self.table, "snapshot": try FixtureLoader.v2Snapshot(fixture)]]
    }

    private func settings(_ role: String) -> [String: Any] {
        ["gameId": Self.table, "host": NSNull(), "spectatorsCanTalk": true, "role": role, "canTalk": role != "none", "canChange": false]
    }

    /// The tournament and the table's handlers on this test's manager.
    @MainActor
    private struct App {
        let app = AppState(), tournament = TournamentState(), game = GameState()
        let tournaments: TournamentSocketHandler
        let games: GameSocketHandler
        init(_ m: VoiceChatManager) {
            tournaments = TournamentSocketHandler(socket: SocketService.shared, tournamentState: tournament, gameState: game,
                                                  appState: app, safetyState: SafetyState(), voice: { m })
            games = GameSocketHandler(socket: SocketService.shared, gameState: game, appState: app, voice: { m })
        }
        func joined() {
            tournaments.handleTournamentJoined(["tournamentId": "T1", "phase": "round_active", "players": [["username": "me"], ["username": "ann"]]])
        }
    }

    func testEachRoomHasItsOwnKey() async throws {
        try await connectedSession()
        let lobby = sfu.sessionId
        XCTAssertNil(manager.sfuTableGameId, "the lobby's room is no table's")
        // the table's roster: the lobby's session ends, with no sfuLeave, and a new one opens there
        manager.applySfuRoster(roster(publishers(["bo"]), game: "G1"))
        XCTAssertEqual(manager.sfuTableGameId, "G1")
        await waitFor("the table's session") { sfu.pulls["bo"] != nil && sfu.publishedTrackName != nil && server.busy == 0 }
        XCTAssertNotEqual(sfu.sessionId, lobby)
        XCTAssertEqual(Set(sfu.pulls.keys), ["bo"])
        XCTAssertEqual(server.count("sfuLeave"), 0)
        // the lobby's and another table's events are not this room's
        let sid = sfu.sessionId
        manager.applySfuMember(memberEvent("joined", Self.member("cy", session: nil)))
        manager.applySfuMember(memberEvent("joined", Self.member("cy", session: nil), game: "G2"))
        XCTAssertEqual(manager.sfuMemberNames, ["bo"])
        manager.applySfuRoster(roster([], status: "out"))
        manager.applySfuRoster(roster([], status: "out", game: "G2"))
        XCTAssertEqual(sfu.sessionId, sid, "a late out of a room I left leaves this one alone")
        XCTAssertEqual(sfu.status, .admitted)
        manager.applySfuMember(memberEvent("joined", Self.member("cy", session: nil), game: "G1"))
        XCTAssertEqual(manager.sfuMemberNames, ["bo", "cy"])
        manager.applySfuRoster(roster([], status: "out", game: "G1"))
        XCTAssertNil(sfu.pc)
        XCTAssertNil(manager.sfuTableGameId)
        XCTAssertEqual(server.count("sfuLeave"), 0)
    }

    /// A request of the old room still on its way when the new room's roster comes: its session
    /// is never the new room's.
    func testASessionAskedInTheOldRoomIsNotTheTables() async throws {
        try await manager.initialize()
        manager.applySfuRoster(roster(publishers(["ann"])))
        await waitFor("the ask") { server.count("sfuSession") == 1 }
        manager.applySfuRoster(roster(publishers(["bo"]), game: "G1"))
        await waitFor("the table's pull") { sfu.pulls["bo"] != nil && server.busy == 0 }
        XCTAssertEqual(server.count("sfuSession"), 2)
        XCTAssertNil(sfu.pulls["ann"])
    }

    func testTournamentJoinedEndsATablesSession() async throws {
        try await manager.initialize()
        manager.applySfuRoster(roster(publishers(["ann"]), game: "G1"))
        await waitFor("the table") { sfu.pulls["ann"] != nil && server.busy == 0 }
        manager.changeRoom(keepSfuFor: "T1")
        XCTAssertNil(sfu.pc, "the lobby's room is another one: nothing is kept for its roster")
        XCTAssertFalse(sfu.awaitingRoster)
        XCTAssertNil(sfu.room)
        XCTAssertEqual(server.count("sfuLeave"), 0)
    }

    func testTheHandlerTakesATablesRosterOnlyForTheTableOnScreen() {
        // an app launched into its seat holds no tournament state: the table's gameId decides
        let a = App(manager)
        a.game.apply(.local(.enterGameContext(gameId: "G1", tournamentId: "T1")))
        a.app.screen = .tournamentLobby
        a.tournaments.handleSfuRoster(rosterDict([Self.member("ann", session: nil)], game: "G1"))
        XCTAssertNil(manager.sfuTableGameId, "the table is not on screen")
        a.app.screen = .game
        a.tournaments.handleSfuRoster(rosterDict([Self.member("ann", session: nil)], game: "G2"))
        XCTAssertNil(manager.sfuTableGameId, "another table's")
        a.tournaments.handleSfuRoster(rosterDict([Self.member("ann", session: nil)], game: "G1"))
        XCTAssertEqual(manager.sfuTableGameId, "G1")
        XCTAssertEqual(manager.sfuMemberNames, ["ann"])
        // in line at a table: no line anywhere, and nobody to talk to
        a.tournaments.handleSfuRoster(rosterDict([], status: "waiting", game: "G1"))
        XCTAssertNil(a.tournament.voiceFullCap)
        XCTAssertEqual(manager.sfuTableGameId, "G1")
        XCTAssertEqual(manager.sfuMemberNames, [])
        // out goes through whatever is on screen
        a.app.screen = .mainRoom
        a.tournaments.handleSfuRoster(rosterDict([], status: "out", game: "G1"))
        XCTAssertNil(manager.sfuTableGameId)
        XCTAssertEqual(sfu.status, .out)
    }

    /// The first admitted roster closes the table's mesh calls; my mute and volume for a player go
    /// with their name to the SFU and back to the mesh.
    func testATablesRosterEndsItsMeshCallsAndMutesFollowTheName() async throws {
        try await manager.initialize()
        manager.connectToPeer("A", username: "ann")
        manager.noteAnnounced("A", username: "ann")
        XCTAssertNotNil(manager.signalingState(of: "A"))
        manager.togglePeerMute("A")
        manager.setPeerVolume("A", 0.4)
        manager.applySfuRoster(roster(publishers(["ann"]), game: "G1"))
        XCTAssertNil(manager.signalingState(of: "A"), "the mesh call ended")
        XCTAssertNil(manager.peerInfos["A"])
        await waitFor("her track") { sfu.pulls["ann"] != nil && server.busy == 0 }
        XCTAssertEqual(manager.remoteTrackEnabled("sfu:ann"), false, "still muted for me")
        XCTAssertEqual(manager.remoteTrackVolume("sfu:ann"), 0.4)
        XCTAssertEqual(manager.peerInfos.count, 1, "one row per player")
        // a player whose app needs the mesh: out, then the table's list
        manager.applySfuRoster(roster([], status: "out", game: "G1"))
        manager.meshRoomSeen()
        manager.connectToPeer("A2", username: "ann")
        XCTAssertNil(manager.peerInfos["sfu:ann"])
        XCTAssertEqual(manager.peerInfos["A2"]?.isMuted, true)
        XCTAssertEqual(manager.peerInfos["A2"]?.volume, 0.4)
        XCTAssertTrue(manager.isActive, "voice ran on through the switch")
        XCTAssertNil(sfu.room)
    }

    /// Lobby, a watched table, lobby (DESIGN section 6: nobody is muted on arrival): what I chose
    /// holds in every room, and a change made while watching holds back in the lobby.
    private func lobbyWatchLobby(unmutedInTheLobby: Bool, changeWhileWatching: Bool) async throws {
        manager.shutdown()
        makeManager(micAllowed: true)
        let a = App(manager)
        func showLobby() {  // TournamentLobbyView's onChange handlers
            if TournamentVoice.wantsVoice(a.tournament) { manager.ensureStarted() }
            manager.setCompany(manager.tournamentCompany(me: "me"), from: .tournament)
        }
        a.joined()
        a.tournaments.handleSfuRoster(rosterDict(publishers(["ann"])))
        showLobby()
        await waitFor("voice in the lobby") { manager.isActive && sfu.pulls["ann"] != nil && server.busy == 0 }
        XCTAssertTrue(manager.isSelfMuted, "the session's first start")
        if unmutedInTheLobby { await publish() }

        // out of the lobby's room, the table's full state, its roster, voiceSettings
        a.tournaments.handleSfuRoster(rosterDict([], status: "out"))
        a.games.handle(event: "spectatorJoined", payload: try carrier("spectator-mid-hand"))
        XCTAssertEqual(a.app.screen, .game)
        XCTAssertFalse(manager.isActive, "the lobby's voice ended")
        XCTAssertFalse(manager.gate.wanted, "watching starts nothing by itself")
        manager.setCompany(true, from: .table)
        await settle()
        XCTAssertFalse(manager.isActive)
        a.tournaments.handleSfuRoster(rosterDict(publishers(["bo"]), game: Self.table))
        VoiceSocketHandler.applyVoiceSettings(settings("spectator"), manager: manager, gameState: a.game, notify: { _ in })
        await waitFor("voice at the watched table") { manager.isActive && sfu.pulls["bo"] != nil && server.busy == 0 }
        // the lobby's onDisappear comes late
        TournamentVoice.lobbyGone(screen: a.app.screen, voice: manager)
        XCTAssertTrue(manager.isActive, "the table's voice is left alone")
        XCTAssertEqual(manager.isSelfMuted, !unmutedInTheLobby, "as it was in the lobby")
        if unmutedInTheLobby { await waitFor("heard at the table") { sfu.publishedTrackName != nil } }
        XCTAssertEqual(MicSpot.of(barControls: false, seatVoice: false, pureSpectator: a.game.isSpectator && !a.game.isLazy,
                                  spectatorVoice: manager.isActive && manager.settings?.role == .spectator, watching: false), .pill)
        if changeWhileWatching { manager.toggleSelfMute() }
        let muted = changeWhileWatching ? unmutedInTheLobby : !unmutedInTheLobby
        await waitFor("my choice") { manager.isSelfMuted == muted }

        // back in the lobby
        a.tournaments.handleSfuRoster(rosterDict([], status: "out", game: Self.table))
        a.joined()
        a.tournaments.handleSfuRoster(rosterDict(publishers(["ann"])))
        XCTAssertTrue(TournamentVoice.tableGone(screen: a.app.screen, tournament: a.tournament, voice: manager))
        showLobby()
        await waitFor("voice in the lobby again") { manager.isActive && sfu.pulls["ann"] != nil && server.busy == 0 }
        XCTAssertNil(manager.settings, "the table's role went with it")
        XCTAssertEqual(manager.isSelfMuted, muted, "the choice came back with me")
        XCTAssertEqual(server.count("sfuLeave"), 0)
    }

    func testAnUnmuteInTheLobbyHoldsAtAWatchedTableAndBack() async throws {
        try await lobbyWatchLobby(unmutedInTheLobby: true, changeWhileWatching: false)
    }

    func testAMuteInTheLobbyHoldsAtAWatchedTableAndBack() async throws {
        try await lobbyWatchLobby(unmutedInTheLobby: false, changeWhileWatching: false)
    }

    func testAnUnmuteWhileWatchingHoldsBackInTheLobby() async throws {
        try await lobbyWatchLobby(unmutedInTheLobby: false, changeWhileWatching: true)
    }

    func testAMuteWhileWatchingHoldsBackInTheLobby() async throws {
        try await lobbyWatchLobby(unmutedInTheLobby: true, changeWhileWatching: true)
    }

    /// Back to my own seat from the lobby while a bot plays it: rejoinSuccess wants voice, the
    /// table's voiceSettings (role spectator) wants it again: one start, one session.
    func testALazyWatchersVoiceStartsOnce() async throws {
        let a = App(manager)
        a.joined()
        let changes = manager.roomChanges
        a.games.handle(event: "rejoinSuccess", payload: try carrier("lazy-watcher"))
        XCTAssertEqual(manager.roomChanges, changes + 1, "the lobby's room ended")
        XCTAssertTrue(a.game.isLazy)
        XCTAssertTrue(manager.gate.wanted)
        a.tournaments.handleSfuRoster(rosterDict(publishers(["bo"]), game: Self.table))
        manager.setCompany(true, from: .table)
        VoiceSocketHandler.applyVoiceSettings(settings("spectator"), manager: manager, gameState: a.game, notify: { _ in })
        await waitFor("voice") { manager.isActive && sfu.pulls["bo"] != nil && server.busy == 0 }
        VoiceSocketHandler.applyVoiceSettings(settings("spectator"), manager: manager, gameState: a.game, notify: { _ in })
        await settle()
        XCTAssertEqual(server.count("sfuSession"), 1)
        XCTAssertEqual(sfu.counts["peerConnection"], 1)
        XCTAssertEqual(claims, 1)
    }

    /// A server with no watcher voice sends no roster and no voiceSettings: nothing starts.
    func testWatchingAtAnOlderServerStartsNothing() async throws {
        let a = App(manager)
        a.joined()
        manager.ensureStarted()
        manager.noteAnnounced("A", username: "ann")
        manager.setCompany(true, from: .tournament)
        await waitFor("voice in the lobby") { manager.isActive }
        a.games.handle(event: "spectatorJoined", payload: try carrier("spectator-mid-hand"))
        TournamentVoice.lobbyGone(screen: a.app.screen, voice: manager)
        manager.setCompany(true, from: .table)
        await settle()
        XCTAssertFalse(manager.isActive)
        XCTAssertNil(manager.settings)
    }

    /// The table went to the mesh with no place left for this watcher: voice ends, the pill says
    /// it is full, and a place later starts it again.
    func testAWatcherWithNoPlaceOnTheMeshStops() async throws {
        let a = App(manager)
        a.joined()
        a.games.handle(event: "spectatorJoined", payload: try carrier("spectator-mid-hand"))
        manager.setCompany(true, from: .table)
        a.tournaments.handleSfuRoster(rosterDict(publishers(["bo"]), game: Self.table))
        VoiceSocketHandler.applyVoiceSettings(settings("spectator"), manager: manager, gameState: a.game, notify: { _ in })
        await waitFor("voice") { sfu.pulls["bo"] != nil && server.busy == 0 }
        a.tournaments.handleSfuRoster(rosterDict([], status: "out", game: Self.table))
        var told: [String] = []
        VoiceSocketHandler.applyVoiceSettings(settings("none"), manager: manager, gameState: a.game, notify: { told.append($0) })
        XCTAssertEqual(told, [NoticeText.voiceFull])
        XCTAssertFalse(manager.isActive)
        XCTAssertEqual(manager.settings?.role, VoiceSettings.Role.none)
        VoiceSocketHandler.applyVoiceSettings(settings("spectator"), manager: manager, gameState: a.game, notify: { _ in })
        await waitFor("voice again") { manager.isActive }
    }

    /// A player's socket drops at the table: rejoinSuccess on the table screen changes no room, the
    /// roster that follows resumes the session; a server with no SFU room there any more and
    /// nobody to list says nothing, and the session ends.
    func testASeatsReconnectResumesTheTablesSession() async throws {
        let a = App(manager)
        a.app.screen = .game
        a.games.handle(event: "rejoinSuccess", payload: try carrier("tournament-game"))
        let game = try XCTUnwrap(a.game.gameId)
        manager.setCompany(true, from: .table)
        a.tournaments.handleSfuRoster(rosterDict(publishers(["ann"]), game: game))
        await waitFor("voice") { sfu.pulls["ann"] != nil && server.busy == 0 }
        let sid = try XCTUnwrap(sfu.sessionId)
        XCTAssertFalse(sfu.awaitingRoster, "no socket went: nothing waits")
        sfu.simulateConnection(.connected)

        sfu.socketChanged(connected: false)
        sfu.socketChanged(connected: true)
        a.games.handle(event: "rejoinSuccess", payload: try carrier("tournament-game"))
        XCTAssertTrue(manager.isActive, "the table's voice runs on")
        XCTAssertTrue(sfu.awaitingRoster)
        a.tournaments.handleSfuRoster(rosterDict(publishers(["ann"]), me: reconnectingMe(sid), game: game))
        await waitFor("the resume") { server.count("sfuResume") == 1 && server.busy == 0 }
        XCTAssertEqual(sfu.sessionId, sid)
        clock.advance(SfuVoice.awaitRosterLimit + 1)
        await settle()
        XCTAssertEqual(sfu.sessionId, sid, "the roster came: kept")

        sfu.socketChanged(connected: false)
        sfu.socketChanged(connected: true)
        a.games.handle(event: "rejoinSuccess", payload: try carrier("tournament-game"))
        clock.advance(SfuVoice.awaitRosterLimit + 1)
        XCTAssertNil(sfu.pc)
        XCTAssertNil(manager.sfuTableGameId)
    }

    /// A watcher's socket drops at a tournament's table: watching again keeps the table's session
    /// for the roster behind spectatorJoined, unmuted as before; another table's calls end.
    func testAWatchersReconnectResumesTheTablesSession() async throws {
        let a = App(manager)
        a.app.screen = .game
        a.games.handle(event: "spectatorJoined", payload: try carrier("spectator-mid-hand"))
        a.tournaments.handleSfuRoster(rosterDict(publishers(["ann"]), game: Self.table))
        manager.setCompany(true, from: .table)
        VoiceSocketHandler.applyVoiceSettings(settings("spectator"), manager: manager, gameState: a.game, notify: { _ in })
        await waitFor("voice") { sfu.pulls["ann"] != nil && server.busy == 0 }
        manager.unmute()
        await waitFor("the push") { server.count("sfuPush") == 1 && server.busy == 0 }
        let sid = try XCTUnwrap(sfu.sessionId)
        sfu.simulateConnection(.connected)

        sfu.socketChanged(connected: false)
        sfu.socketChanged(connected: true)
        manager.respectating(Self.table)
        XCTAssertTrue(manager.isActive, "the table's voice runs on")
        a.games.handle(event: "spectatorJoined", payload: try carrier("spectator-mid-hand"))
        XCTAssertTrue(sfu.awaitingRoster)
        a.tournaments.handleSfuRoster(rosterDict(publishers(["ann"]), me: reconnectingMe(sid), game: Self.table))
        VoiceSocketHandler.applyVoiceSettings(settings("spectator"), manager: manager, gameState: a.game, notify: { _ in })
        await waitFor("the resume") { server.count("sfuResume") == 1 && server.busy == 0 }
        XCTAssertEqual(sfu.sessionId, sid)
        XCTAssertFalse(manager.isSelfMuted, "still unmuted")

        sfu.socketChanged(connected: false)
        sfu.socketChanged(connected: true)
        manager.respectating("another")
        XCTAssertFalse(manager.isActive)
        XCTAssertNil(sfu.pc)
    }

    // MARK: - The upgrade gate ends voice with tournamentGameAssignment

    /// What `upgradeGate.js` sendVoiceEnd sends a gated app under its update screen: its handler
    /// here ends voice and also wants it (a real seat does), so nothing may start it again. After
    /// it the screen on show speaks as it does after every room change.
    private func upgradeGateEndsVoice(_ a: App, speak: () -> Void) async {
        XCTAssertTrue(manager.isActive)
        let screen = a.app.screen, asked = server.count("sfuSession")
        a.tournaments.handleGameAssignment(["gameId": "updateRequired", "tournamentId": "updateRequired", "roundNumber": 1])
        XCTAssertFalse(manager.isActive, "voice ended")
        XCTAssertNil(sfu.pc)
        XCTAssertTrue(manager.peerInfos.isEmpty)
        XCTAssertEqual(releases, claims, "the microphone is given back")
        XCTAssertEqual(a.app.screen, screen, "no navigation under the update screen")
        speak()
        XCTAssertNotEqual(manager.gate.company, true, "nobody is named")
        // any wait for a roster runs out, and a later render says the same
        clock.advance(SfuVoice.awaitRosterLimit + 1)
        speak()
        await settle()
        XCTAssertFalse(manager.isActive, "and does not start again")
        XCTAssertNil(sfu.pc)
        XCTAssertEqual(server.count("sfuSession"), asked)
        XCTAssertEqual(releases, claims)
    }

    /// GameContainerView's TableVoiceCompany.
    private func speakTable(_ a: App) {
        let g = a.game
        let sfuMembers = g.gameId != nil && g.gameId == manager.sfuTableGameId ? manager.sfuMemberNames : nil
        let spectators = VoiceCompany.spectatorsInVoice(gameId: g.gameId, casualVoiceGameId: manager.casualVoiceGameId)
        let noPlace = VoiceCompany.watchesWithoutVoice(isLazy: g.isLazy, settings: manager.settings)
        manager.setCompany(VoiceCompany.table(g.players, seats: g.table.seats, me: "me", spectators: spectators, sfuMembers: sfuMembers,
                                              noPlace: noPlace),
                           from: .table)
    }

    /// I watch a bot play my seat and the table goes to direct calls (an app that needs them sat
    /// down): the server's role none is not "voice is full". Voice stops at once and the seats'
    /// people do not start it again, until I am back at the seat.
    func testAWatchingOwnerHasNoVoiceAtAMeshTableUntilActive() async throws {
        let a = App(manager)
        a.app.screen = .game
        a.games.handle(event: "rejoinSuccess", payload: try carrier("lazy-watcher"))
        XCTAssertTrue(a.game.isLazy)
        let game = try XCTUnwrap(a.game.gameId)
        a.tournaments.handleSfuRoster(rosterDict(publishers(["ann"]), game: game))
        speakTable(a)
        await waitFor("voice") { sfu.pulls["ann"] != nil && server.busy == 0 }
        a.tournaments.handleSfuRoster(rosterDict([], status: "out", game: game))
        var none = settings("none")
        none["gameId"] = game
        VoiceSocketHandler.applyVoiceSettings(none, manager: manager, gameState: a.game,
                                              start: { _ in XCTFail("no place, no voice") },
                                              notify: { XCTFail("not full: \($0)") })
        XCTAssertFalse(manager.isActive, "voice stops at once: nobody hears me")
        XCTAssertTrue(manager.gate.wanted, "and stays wanted")
        speakTable(a)
        manager.gate.peerOffered()
        await settle()
        XCTAssertFalse(manager.isActive, "the seats' people do not start it")
        XCTAssertEqual(releases, claims, "the microphone is given back")
        // /active: the seat's own carrier; a mesh table no member watches sends no voiceSettings
        a.games.handle(event: "rejoinSuccess", payload: try carrier("tournament-game"))
        XCTAssertFalse(a.game.isLazy)
        speakTable(a)
        await waitFor("voice again") { manager.isActive }
    }

    func testTheUpgradeGatesVoiceEndAtAnSfuTable() async throws {
        let a = App(manager)
        a.app.screen = .game
        a.games.handle(event: "rejoinSuccess", payload: try carrier("tournament-game"))
        let game = try XCTUnwrap(a.game.gameId)
        a.tournaments.handleSfuRoster(rosterDict(publishers(["ann"]), game: game))
        speakTable(a)
        await waitFor("voice") { sfu.pulls["ann"] != nil && server.busy == 0 }
        manager.unmute()
        await waitFor("my track") { sfu.publishedTrackName != nil }
        await upgradeGateEndsVoice(a) { speakTable(a) }
        XCTAssertEqual(a.game.gameId, "updateRequired", "the table under the update screen is emptied")
        XCTAssertNil(manager.sfuTableGameId)
    }

    func testTheUpgradeGatesVoiceEndAtAMeshTable() async throws {
        let a = App(manager)
        a.app.screen = .game
        a.games.handle(event: "rejoinSuccess", payload: try carrier("tournament-game"))
        speakTable(a)
        XCTAssertEqual(manager.gate.company, true, "the seats name another human")
        await waitFor("voice") { manager.isActive }
        manager.noteAnnounced("A", username: "ann")
        manager.connectToPeer("A", username: "ann")
        await waitFor("the call") { manager.signalingState(of: "A") != nil }
        await upgradeGateEndsVoice(a) { speakTable(a) }
        XCTAssertNil(manager.signalingState(of: "A"))
    }

    func testTheUpgradeGatesVoiceEndInTheTournamentLobby() async throws {
        let a = App(manager)
        a.joined()
        func speak() { manager.setCompany(TournamentVoice.lobbyWord(manager, me: "me").company, from: .tournament) }
        manager.ensureStarted()
        a.tournaments.handleSfuRoster(rosterDict(publishers(["ann"])))
        speak()
        await waitFor("voice") { sfu.pulls["ann"] != nil && server.busy == 0 }
        await upgradeGateEndsVoice(a, speak: speak)
    }

    /// A dropped track says "stopped talking" when its row is already gone: the name comes from
    /// the row id, so the seat's glow goes off (GameSKScene.subscribeSpeaking).
    func testADroppedTracksSpeakerIsStillNamed() async throws {
        try await startIn(publishers(["ann"]))
        await pulledAll(["ann"])
        XCTAssertEqual(manager.speakerName("sfu:ann"), "ann")
        manager.applySfuRoster(roster([], status: "out"))
        XCTAssertNil(manager.peerInfos["sfu:ann"])
        XCTAssertEqual(manager.speakerName("sfu:ann"), "ann")
        XCTAssertNil(manager.speakerName("A"), "a mesh call's row id is a socket id")
    }

    func testTheVoicePanelsRows() {
        let rows = VoicePanelRows(peers: ["sfu:bo": "bo", "sfu:ann": "ann", "sfu:zed": "zed"], trackless: ["dee", "cy"],
                                  watching: ["zed", "dee", "gus"])
        XCTAssertEqual(rows.players, ["sfu:ann", "sfu:bo"])
        XCTAssertEqual(rows.tracklessPlayers, ["cy"])
        XCTAssertEqual(rows.watchers, ["sfu:zed"])
        XCTAssertEqual(rows.tracklessWatchers, ["dee"], "a silent watcher is under Watching, not among the players")
        XCTAssertEqual(rows.count, 5)
        XCTAssertFalse(VoicePanelRows(peers: ["a": "ann"], trackless: [], watching: []).hasWatchers)
        XCTAssertTrue(VoicePanelRows(peers: [:], trackless: ["dee"], watching: ["dee"]).hasWatchers)
    }
}
