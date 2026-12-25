import Foundation
import WebRTC

/// Handles incoming voice signaling events from the server.
/// Delegates all processing to VoiceChatManager.shared (main-actor isolated,
/// so each call hops to the main queue).
final class VoiceSocketHandler {
    private let socket: SocketService
    private let gameState: GameState

    init(socket: SocketService, gameState: GameState) {
        self.socket = socket
        self.gameState = gameState
    }

    /// The table part of voicePeerLeft (also driven by the replay tests): the
    /// room form carries seq, and the table's gate must see it.
    @MainActor
    static func routeTable(_ data: [Any], to store: GameState) {
        guard let dict = data.first as? [String: Any], dict["seq"] != nil else { return }
        store.apply(serverEvent: SocketEvents.Server.voicePeerLeft, payload: data)
    }

    /// Same room (docs/claude/voice.md "Same room"; also driven by the unit tests): s2c
    /// voiceSameRoom and voiceSameRoomHint, private and unsequenced, only to this app's cap.
    @MainActor
    static func routeSameRoom(_ event: String, _ data: [Any], to sync: SameRoomSync) {
        switch event {
        case SocketEvents.Server.voiceSameRoom:
            sync.receive(data.first)
        case SocketEvents.Server.voiceSameRoomHint:
            guard let dict = data.first as? [String: Any], let username = dict["username"] as? String else { return }
            sync.receiveHint(username)
        default:
            break
        }
    }

    /// The voice room's people changed: Same room asks for its group again (voicePeerList,
    /// voicePeerJoined, sfuRoster; sfuMember through `SameRoomSync.sfuMember`).
    @MainActor
    static func sameRoomSync() {
        SameRoomSync.shared.sync()
    }

    func register() {
        DispatchQueue.main.async { SameRoomSync.shared.observeVoice(.shared) }
        for event in [SocketEvents.Server.voiceSameRoom, SocketEvents.Server.voiceSameRoomHint] {
            socket.on(event) { data, _ in
                DispatchQueue.main.async { Self.routeSameRoom(event, data, to: .shared) }
            }
        }

        // Peer list — server tells us which humans are already in voice
        socket.on(SocketEvents.Server.voicePeerList) { data, _ in
            // only a mesh room lists peers: a held SFU session ends first (SFU step 1: a deploy
            // onto a process with the flag off), before the mesh's calls
            DispatchQueue.main.async {
                VoiceChatManager.shared.meshRoomSeen()
                Self.sameRoomSync()
            }
            guard let dict = data.first as? [String: Any],
                  let peers = dict["peers"] as? [[String: Any]] else { return }

            for peer in peers {
                guard let socketId = peer["socketId"] as? String,
                      let username = peer["username"] as? String else { continue }
                DispatchQueue.main.async {
                    VoiceChatManager.shared.noteAnnounced(socketId, username: username)
                    VoiceChatManager.shared.connectToPeer(socketId, username: username)
                }
            }
        }

        // New peer joined: they offer (they got voicePeerList); in the tournament room it is
        // company (iOS 1.2.6, TournamentVoice), so this side's voice starts to answer
        socket.on(SocketEvents.Server.voicePeerJoined) { data, _ in
            guard let dict = data.first as? [String: Any],
                  let socketId = dict["socketId"] as? String,
                  let username = dict["username"] as? String else { return }
            print("[Voice] Peer joined: \(socketId) \(username)")
            DispatchQueue.main.async {
                VoiceChatManager.shared.meshRoomSeen()
                VoiceChatManager.shared.noteAnnounced(socketId, username: username)
                // one call per player: a call to them on an older socket id moves here or closes
                VoiceChatManager.shared.peerJoined(socketId, username: username)
                Self.sameRoomSync()
            }
        }

        // Peer left
        socket.on(SocketEvents.Server.voicePeerLeft) { [gameState] data, _ in
            guard let dict = data.first as? [String: Any],
                  let socketId = dict["socketId"] as? String else { return }
            DispatchQueue.main.async {
                Self.routeTable(data, to: gameState)
                VoiceChatManager.shared.removePeer(socketId)
            }
        }

        // A game's voice settings for this socket (1.2.2 (12): spectator voice, at a casual game
        // and at a tournament table with voice watchers; the role is what this build reads)
        socket.on(SocketEvents.Server.voiceSettings) { [gameState] data, _ in
            guard let dict = data.first as? [String: Any] else { return }
            DispatchQueue.main.async {
                Self.applyVoiceSettings(dict, manager: .shared, gameState: gameState)
            }
        }

        // ICE servers for this session (the answer to getVoiceIceServers; credentials stay in memory)
        socket.on(SocketEvents.Server.voiceIceServers) { data, _ in
            guard let dict = data.first as? [String: Any] else { return }
            DispatchQueue.main.async {
                VoiceChatManager.shared.iceStore.handleReply(dict)
            }
        }

        // SDP offer from a peer
        socket.on(SocketEvents.Server.voiceOffer) { data, _ in
            guard let dict = data.first as? [String: Any],
                  let fromSocketId = dict["fromSocketId"] as? String,
                  let offerDict = dict["offer"] as? [String: Any],
                  let sdpString = offerDict["sdp"] as? String,
                  let typeString = offerDict["type"] as? String,
                  let sdpType = RTCSdpType(from: typeString) else { return }

            let username = dict["username"] as? String ?? "Unknown"
            let sdp = RTCSessionDescription(type: sdpType, sdp: sdpString)
            DispatchQueue.main.async {
                VoiceChatManager.shared.handleOffer(fromSocketId: fromSocketId, offer: sdp, username: username)
            }
        }

        // SDP answer from a peer
        socket.on(SocketEvents.Server.voiceAnswer) { data, _ in
            guard let dict = data.first as? [String: Any],
                  let fromSocketId = dict["fromSocketId"] as? String,
                  let answerDict = dict["answer"] as? [String: Any],
                  let sdpString = answerDict["sdp"] as? String,
                  let typeString = answerDict["type"] as? String,
                  let sdpType = RTCSdpType(from: typeString) else { return }

            let sdp = RTCSessionDescription(type: sdpType, sdp: sdpString)
            DispatchQueue.main.async {
                VoiceChatManager.shared.handleAnswer(fromSocketId: fromSocketId, answer: sdp)
            }
        }

        // A tournament's rooms on the Cloudflare SFU (VOICE_SFU=tournament; SfuVoice): sfuRoster is
        // TournamentSocketHandler's (the waiting note); a member's record and the replies here
        socket.on(SocketEvents.Server.sfuMember) { data, _ in
            guard let event = SfuMemberEvent.from(data.first) else { return }
            DispatchQueue.main.async {
                VoiceChatManager.shared.applySfuMember(event)
                guard VoiceChatManager.shared.sfu.room == event.room else { return }  // a room left meanwhile
                SameRoomSync.shared.sfuMember(event: event.event, username: event.member.username)
            }
        }
        socket.on(SocketEvents.Server.sfuReply) { data, _ in
            guard let dict = data.first as? [String: Any] else { return }
            DispatchQueue.main.async { VoiceChatManager.shared.sfu.handleReply(dict) }
        }

        // ICE candidate from a peer
        socket.on(SocketEvents.Server.voiceIceCandidate) { data, _ in
            guard let dict = data.first as? [String: Any],
                  let fromSocketId = dict["fromSocketId"] as? String,
                  let candidateDict = dict["candidate"] as? [String: Any],
                  let candidateString = candidateDict["candidate"] as? String,
                  let sdpMLineIndex = candidateDict["sdpMLineIndex"] as? Int32 else { return }

            let sdpMid = candidateDict["sdpMid"] as? String
            let candidate = RTCIceCandidate(sdp: candidateString, sdpMLineIndex: sdpMLineIndex, sdpMid: sdpMid)
            DispatchQueue.main.async {
                VoiceChatManager.shared.handleIceCandidate(fromSocketId: fromSocketId, candidate: candidate)
            }
        }
    }
}
