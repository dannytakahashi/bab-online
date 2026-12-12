import XCTest
@preconcurrency import WebRTC
@testable import BAB_Online

/// Same room on a mesh call (docs/claude/voice.md "Same room"): the remote track of a person in
/// my room is off, my per-person mute and saved mutes are never written, and leaving the group
/// gives back the manual choice. Two silent managers negotiate a real call in-process (as
/// MutedStartVoiceTests); heard / not heard on flowing audio is OneCallPerPlayerTests'.
@MainActor
final class SameRoomVoiceTests: XCTestCase {
    private var managers: [VoiceChatManager] = []
    private var offers: [RTCSessionDescription] = []
    private var answers: [RTCSessionDescription] = []

    override func tearDown() async throws {
        for m in managers { m.shutdown() }
        managers = []
    }

    private func make(offers: Bool) -> VoiceChatManager {
        let m = VoiceChatManager.silent(sendOffer: { [weak self] _, sdp, _ in if offers { self?.offers.append(sdp) } },
                                        sendAnswer: { [weak self] _, sdp in if !offers { self?.answers.append(sdp) } })
        managers.append(m)
        return m
    }

    private func waitUntil(_ what: String, timeout: TimeInterval = 10, _ condition: () -> Bool) async throws {
        let end = Date().addingTimeInterval(timeout)
        while !condition() {
            if Date() > end { return XCTFail("timed out: \(what)") }
            try await Task.sleep(nanoseconds: 20_000_000)
        }
    }

    /// amy (A) offers to bob (B); each holds the other's remote track.
    private func call(amyName: String = "amy") async throws -> (amy: VoiceChatManager, bob: VoiceChatManager) {
        let amy = make(offers: true), bob = make(offers: false)
        try await amy.initialize()
        try await bob.initialize()
        amy.connectToPeer("B", username: "bob")
        try await waitUntil("amy's offer") { offers.count == 1 }
        bob.handleOffer(fromSocketId: "A", offer: offers[0], username: amyName)
        try await waitUntil("bob's answer") { answers.count == 1 }
        amy.handleAnswer(fromSocketId: "B", answer: answers[0])
        try await waitUntil("both tracks") { amy.hasRemoteTrack("B") && bob.hasRemoteTrack("A") }
        try await waitUntil("tracks applied") { amy.remoteTrackEnabled("B") == true && bob.remoteTrackEnabled("A") == true }
        return (amy, bob)
    }

    /// A player whose account name is "Unknown" (legal: no reserved name) is turned down too.
    func testAPlayerNamedUnknownIsTurnedDown() async throws {
        let (_, bob) = try await call(amyName: "Unknown")
        XCTAssertEqual(bob.peerInfos["A"]?.username, "Unknown")
        bob.setSameRoom(["Unknown"])
        XCTAssertEqual(bob.remoteTrackEnabled("A"), false)
        bob.setSameRoom([])
        XCTAssertEqual(bob.remoteTrackEnabled("A"), true)
    }

    func testAGroupedPersonsTrackIsOffAndTheManualChoiceComesBack() async throws {
        let (amy, bob) = try await call()
        bob.setSameRoom(["amy"])
        XCTAssertEqual(bob.remoteTrackEnabled("A"), false)
        XCTAssertEqual(amy.remoteTrackEnabled("B"), true, "only bob's playback")
        XCTAssertTrue(bob.isSameRoom("amy"))
        XCTAssertEqual(bob.peerInfos["A"]?.isMuted, false, "never the manual mute")
        XCTAssertNil(bob.savedMute(for: "amy"), "never a saved mute")

        bob.unmutePeer("A")
        XCTAssertEqual(bob.remoteTrackEnabled("A"), false, "an unmute by hand never plays a person in my room")
        bob.mutePeer("A")
        bob.setSameRoom([])
        XCTAssertEqual(bob.remoteTrackEnabled("A"), false, "muted by hand stays muted")
        bob.unmutePeer("A")
        XCTAssertEqual(bob.remoteTrackEnabled("A"), true)

        bob.setSameRoom(["amy"])
        XCTAssertEqual(bob.remoteTrackEnabled("A"), false)
        bob.setSameRoom([])
        XCTAssertEqual(bob.remoteTrackEnabled("A"), true, "unmuted: plays again at its volume")
    }

    /// Same room outlives the session (a suspend, a shutdown, the next room): a new call with
    /// that person starts off; sign-out (forgetVolumes) forgets it.
    func testTheGroupOutlivesTheSessionAndGoesAtSignOut() async throws {
        let bob = make(offers: false)
        bob.setSameRoom(["amy"])
        bob.shutdown()
        XCTAssertEqual(bob.sameRoom, ["amy"])
        let amy = make(offers: true)
        try await amy.initialize()
        try await bob.initialize()
        amy.connectToPeer("B", username: "bob")
        try await waitUntil("amy's offer") { offers.count == 1 }
        bob.handleOffer(fromSocketId: "A", offer: offers[0], username: "amy")
        try await waitUntil("bob's answer") { answers.count == 1 }
        amy.handleAnswer(fromSocketId: "B", answer: answers[0])
        try await waitUntil("bob has amy's track") { bob.hasRemoteTrack("A") }
        try await Task.sleep(nanoseconds: 100_000_000)
        XCTAssertEqual(bob.remoteTrackEnabled("A"), false, "the new track arrives off")
        bob.forgetVolumes()
        XCTAssertEqual(bob.sameRoom, [])
        XCTAssertEqual(bob.remoteTrackEnabled("A"), true)
    }
}
