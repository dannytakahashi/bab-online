import Foundation
import AVFoundation
import Combine
import Network
// WebRTC's ObjC types aren't annotated Sendable; its objects are thread-safe.
@preconcurrency import WebRTC

/// Manages WebRTC peer-to-peer voice chat.
/// Full-mesh topology: one RTCPeerConnection per human peer.
/// Server only relays signaling messages (SDP offers/answers, ICE candidates).
///
/// ICE servers (1.2, V1_REMOVALS "iOS TURN"): asked from the server
/// (`IceServerStore`: getVoiceIceServers -> voiceIceServers, Cloudflare TURN
/// credentials or the public STUN pair) at every voice start and awaited
/// before the first peer connection, at most 4 s, else
/// STUN. A TURN answer is reused for the session and refreshed 30 min before
/// it expires (`setConfiguration` on the open connections); a STUN answer is
/// asked again on every voice start and restart. A connection that fails (or
/// is not up within 20 s) gets ONE restart (`VoiceRecovery`: the lower socket
/// id offers again, the other waits 15 s), then the peer shows "voice
/// unavailable". Credentials are never logged or persisted.
///
/// All state lives on the main actor. WebRTC calls its completion handlers and
/// delegate methods on its own signaling thread, so every such callback hops back
/// to main (`DispatchQueue.main.async`) before touching manager state.
@MainActor
final class VoiceChatManager: ObservableObject {
    static let shared = VoiceChatManager()

    // MARK: - Published State

    @Published var isActive = false
    /// The app run's first voice session starts muted (owner 2026-11-18: "by default the mic
    /// should be muted and you can click to unmute / activate mic"); the first unmute asks for
    /// the microphone. A later session follows the last choice by hand (`sessionUnmuted`).
    @Published var isSelfMuted = true
    /// The microphone was refused: voice listens only (headphones; a tap asks again).
    @Published var micPermissionDenied = false
    @Published var isSelfSpeaking = false
    @Published var speakingPeers = Set<String>()  // socket IDs currently speaking
    @Published var peerInfos: [String: PeerInfo] = [:]  // socketId → info

    /// Combine subject for SpriteKit to subscribe to speaking changes.
    /// Emits (socketId, isSpeaking) — socketId is "self" for local user.
    let speakingChangedSubject = PassthroughSubject<(String, Bool), Never>()

    // MARK: - Peer Info

    struct PeerInfo {
        let username: String
        var isMuted: Bool = false
        /// The connection failed after its one restart (a later offer from the peer retries).
        var isUnavailable: Bool = false
        /// My volume for this player (`VoiceVolume`: 0...2, 1 = as sent).
        var volume: Double = VoiceVolume.normal
    }

    /// The volumes set in the voice panel, by username: a player who comes back on a new
    /// socket (a reconnect, the next game) keeps theirs while the app runs.
    private var savedVolumes: [String: Double] = [:]
    /// The per-person mutes, by username (1.2.2 (12)): kept across any re-created call (a
    /// restart, a reconnect on a new socket) while the app runs.
    private var savedMutes: [String: Bool] = [:]
    /// Same room (docs/claude/voice.md "Same room"; `SameRoomSync`): the people sitting in my
    /// physical room, by username, whose tracks are turned off here (their voice reaches me
    /// through the air). Never written into `savedMutes` or a row's `isMuted`, so leaving the
    /// group gives back what I set by hand. Kept across `suspend()`, `changeRoom` and
    /// `shutdown()` (SameRoomSync's group governs); cleared at sign-out (`forgetVolumes`).
    @Published private(set) var sameRoom: Set<String> = []

    // MARK: - Muted start (build 16; docs/claude/voice.md "Spectator voice", iOS client)

    /// Listening only: the microphone was refused (headphones; a tap asks again). Before the
    /// first unmute the mic is not allowed yet either, but that is muted, not listen-only.
    var isListenOnly: Bool { micPermissionDenied }
    /// This session's first unmute got the microphone (asked again in each session: iOS
    /// answers at once, with no prompt, once the person has answered it).
    private var micGranted = false
    /// The person's own mute choice for this app run (owner 2026-11-19: "once you unmute in a
    /// session it should stay unmuted"): true after an unmute by hand that got the mic, false
    /// again after a mute by hand. In memory only, so a relaunch starts muted. Every later voice
    /// start (play again's lobby, a new lobby or table, voice back after company returns, a
    /// reconnect) starts unmuted while it holds and the microphone is already allowed
    /// (`Hooks.recordPermissionGranted`: no prompt at a start); else muted, as the first start.
    /// One person's: a sign-out forgets it (`forgetSessionMute`).
    private(set) var sessionUnmuted = false
    /// The game's voice settings for this socket (voiceSettings: a casual game, a tournament
    /// table with voice watchers), nil elsewhere. Only the role is acted on (spectators always
    /// may talk since 2026-11-18).
    @Published var settings: VoiceSettings?
    /// The game whose voice room this socket was told of (any voiceSettings for it). Only such a
    /// table has admitted spectators into voice (a lobby-born casual game,
    /// server/voice/gameVoice.js; a tournament table members watch, server/voice/tableVoice.js),
    /// so only there do its watchers count as company (`VoiceCompany.table(_:me:spectators:)`).
    /// Kept through a shutdown or suspend (unlike `settings`); the table compares it with its own
    /// gameId.
    @Published var casualVoiceGameId: String?
    /// The first unmute's microphone prompt is up.
    @Published private(set) var micRequestInFlight = false
    /// The unmute that asked for the mic still wants to talk when the prompt answers (a mute
    /// meanwhile wins).
    private var unmuteAfterPrompt = false

    /// What the manager talks to outside itself, replaced by the unit tests (two managers
    /// negotiating real WebRTC offers in-process, a permission prompt held open). The tests'
    /// hooks never touch AVAudioSession (`BABOnlineTests/Support/SilentVoice.swift`).
    struct Hooks {
        /// Asked on the first unmute only, never at a voice start.
        var requestRecordPermission: @MainActor () async -> Bool
        /// Whether the microphone is already allowed (read at a start, never prompts): an
        /// unmuted start (`sessionUnmuted`) needs it.
        var recordPermissionGranted: @MainActor () -> Bool = { false }
        /// The first call's audio session (`claimAudioSession`, iOS 1.2.6: never at the start).
        var configureAudioSession: @MainActor () throws -> Void
        /// The last call closed, or shutdown(): drop our activation (WebRTC drops its own when its audio unit stops; the
        /// mic indicator goes; the category is kept).
        var deactivateAudioSession: @MainActor () -> Void
        var sendOffer: @MainActor (_ target: String, _ offer: RTCSessionDescription, _ username: String?) -> Void
        var sendAnswer: @MainActor (_ target: String, _ answer: RTCSessionDescription) -> Void
        /// An info toast (a refused microphone).
        var notify: @MainActor (_ message: String) -> Void = { _ in }
        /// This app's socket id now (a call signaled from an earlier socket is dead: the
        /// server told the peer that socket left).
        var socketId: @MainActor () -> String? = { nil }
        /// A trickled ICE candidate (the tests wire two managers' candidates to each other).
        var sendIceCandidate: @MainActor (_ target: String, _ candidate: RTCIceCandidate) -> Void = {
            VoiceEmitter.sendIceCandidate(targetSocketId: $0, candidate: $1)
        }
        /// A c2s sfu* request (the SFU transport, `SfuVoice`; the tests' fake SFU server).
        var sendSfu: @MainActor (_ event: String, _ payload: [String: Any]) -> Void = {
            SocketService.shared.emit($0, $1)
        }

        static let live = Hooks(
            requestRecordPermission: { await AVAudioApplication.requestRecordPermission() },
            recordPermissionGranted: { AVAudioApplication.shared.recordPermission == .granted },
            // iOS (VoiceAudioSession): through RTCAudioSession, loudspeaker by default (WebRTC's
            // own configuration carries the same options), with a route safety net while active
            configureAudioSession: { try VoiceAudio.routing.activate() },
            deactivateAudioSession: { VoiceAudio.routing.deactivate() },
            sendOffer: { VoiceEmitter.sendOffer(targetSocketId: $0, offer: $1, username: $2) },
            sendAnswer: { VoiceEmitter.sendAnswer(targetSocketId: $0, answer: $1) },
            notify: { SocketService.shared.serverError = ServerErrorNotice(message: $0, kind: .info) },
            socketId: { SocketService.shared.socketId })
    }
    private let hooks: Hooks

    // MARK: - Private State

    /// The RTCConfiguration for `ice` (nil: the STUN pair).
    nonisolated static func rtcConfiguration(_ ice: IceConfig?) -> RTCConfiguration {
        let config = RTCConfiguration()
        config.iceServers = (ice?.servers ?? IcePolicy.stunServers).map {
            RTCIceServer(urlStrings: $0.urls, username: $0.username, credential: $0.credential)
        }
        config.sdpSemantics = .unifiedPlan
        return config
    }

    /// The session's ICE servers (asked from the server; never persisted).
    let iceStore: IceServerStore
    private var recovery = VoiceRecovery()
    private var connectTimers: [String: DispatchWorkItem] = [:]
    private var restartTimers: [String: DispatchWorkItem] = [:]
    private var iceRefresh: DispatchWorkItem?

    private static let speakingThreshold: Float = 0.005
    private static let speakingHoldMs: TimeInterval = SpeakingPoll.hold

    private let factory: RTCPeerConnectionFactory

    /// nil (the app): WebRTC's own audio device module on iOS (the VoiceProcessingIO audio unit on
    /// RTCAudioSession), `MacVoiceDevice` on macOS. The unit tests pass a silent `RTCAudioDevice`: under XCTest the real
    /// unit initialising against the simulator's audio HAL on a busy Mac aborted the whole
    /// run ("Initialize: RPC timeout. Apparently deadlocked."; docs/claude/voice.md, Tests).
    private static func makeFactory(audioDevice: RTCAudioDevice?) -> RTCPeerConnectionFactory {
        RTCInitializeSSL()
        let encoderFactory = RTCDefaultVideoEncoderFactory()
        let decoderFactory = RTCDefaultVideoDecoderFactory()
        guard let audioDevice else {
            // Before the default module exists: its audio unit applies WebRTC's configuration
            // when a call starts playout (without this: no .defaultToSpeaker, the earpiece)
            VoiceAudio.installWebRTCConfiguration()
            // ...and before it makes its VoiceProcessingIO unit: that unit ducks the table
            // sounds as little as iOS allows (iOS 1.2.6, VoiceDucking; VoiceAudio.installDucking)
            VoiceAudio.installDucking()
            #if os(macOS)
            // the Mac: Apple's voice processing through the app's own audio device (owner
            // 2026-12-07, echo from built-in speakers; MacVoiceIOPlan), unless the defaults
            // keep WebRTC's macOS module ("macVoiceModule" = "webrtc")
            if MacVoiceIOPlan.usesDevice() {
                return RTCPeerConnectionFactory(encoderFactory: encoderFactory, decoderFactory: decoderFactory,
                                                audioDevice: MacVoiceDevice.shared)
            }
            #endif
            return RTCPeerConnectionFactory(encoderFactory: encoderFactory, decoderFactory: decoderFactory)
        }
        return RTCPeerConnectionFactory(encoderFactory: encoderFactory, decoderFactory: decoderFactory, audioDevice: audioDevice)
    }

    private var localAudioTrack: RTCAudioTrack?
    private var peers: [String: PeerState] = [:]  // socketId → connection state
    /// One call per player: the socket id each player was last announced on (voicePeerList,
    /// voicePeerJoined, their offer); a call only ever moves toward it, never back to an older one.
    private var latestId: [String: String] = [:]
    private var localUsername: String?

    // Speaking detection
    private var speakingTimer: Timer?
    /// The running timer's period (SpeakingPoll.interval for the call count; 0 when stopped).
    private(set) var speakingPollPeriod: TimeInterval = 0
    /// Calls whose stats request has not answered yet: one at a time each, so a slow answer
    /// (19 calls on a busy phone) never piles requests up.
    private var speakingStatsInFlight = Set<String>()
    /// For tests: the stats requests sent, per receiver / per sender (never a whole report).
    private(set) var speakingStatsRequests = (receiver: 0, sender: 0)
    private var speakingLastActive: [String: Date] = [:]  // socketId|"self" → last above-threshold time
    private var speakingStates: [String: Bool] = [:]

    // Buffered events (arrive before init completes, or while voice is not running: no other
    // human was here yet, VoiceGate)
    private var pendingPeers: [(socketId: String, username: String)] = []
    private var pendingOffers: [(fromSocketId: String, offer: RTCSessionDescription, username: String)] = []
    /// The trickled ICE candidates of a buffered offer, by peer (at most
    /// `maxPendingCandidates` each), added right after that offer when voice starts: a
    /// newcomer's offer that beats our start connects with its candidates, not only by
    /// peer-reflexive ones or the 20 s restart.
    private var pendingCandidates: [String: [RTCIceCandidate]] = [:]
    static let maxPendingCandidates = 100

    // Background handling: the app is in the background (the mic stays off, also for a
    // track made then: a voiceSettings during the ~30 s keep-alive). App state, not the
    // session's, so shutdown() leaves it.
    private(set) var isBackgrounded = false

    private struct PeerState {
        let connection: RTCPeerConnection
        let username: String
        /// This app's socket the call was signaled from (a reconnect makes it stale; a call
        /// moved to the player's new socket id counts as this socket's, `rekeyPeer`).
        var viaSocketId: String?
        var remoteTrack: RTCAudioTrack?
    }

    // Constraints
    private let mediaConstraints = RTCMediaConstraints(
        mandatoryConstraints: nil,
        optionalConstraints: ["DtlsSrtpKeyAgreement": "true"]
    )

    private let offerAnswerConstraints = RTCMediaConstraints(
        mandatoryConstraints: [
            "OfferToReceiveAudio": "true",
            "OfferToReceiveVideo": "false"
        ],
        optionalConstraints: nil
    )

    /// Bumped by every shutdown(), so a start that was in flight does not finish after it.
    private var startGeneration = 0
    /// Between the mic being ready and the ICE servers answering: peers and offers are buffered.
    private var awaitingIce = false

    /// No voice alone (owner 2026-11-19; VoiceCompany.swift): the screens say they want voice
    /// (`ensureStarted`) and who is here (`setCompany`); the gate starts the session only while
    /// another human is here and suspends it `VoiceCompany.grace` after the last one left.
    private(set) var gate: VoiceGate!
    /// The `startGeneration` of a gate start still on its way through `initialize` (a Task):
    /// not started twice. A shutdown or suspend bumps the generation, so that start no longer
    /// counts (it gives up) and the next arrival starts afresh.
    private var pendingStart: Int?
    private var startPending: Bool { pendingStart == startGeneration }
    /// The app's manager (WebRTC's own audio module) never starts under XCTest; the tests'
    /// silent managers do.
    private let startsUnderXCTest: Bool

    /// `hooks` / `iceStore` / `audioDevice`: the unit tests' (the app has one manager,
    /// `shared`, with the defaults). `after`: the gate's grace timer (tests run it by hand).
    /// `sfuClock`: the SFU transport's clock and timers (tests run them by hand).
    init(hooks: Hooks = .live, iceStore: IceServerStore? = nil, audioDevice: RTCAudioDevice? = nil,
         after: ((TimeInterval, @escaping @MainActor () -> Void) -> Void)? = nil,
         sfuClock: (now: @MainActor () -> Date, after: @MainActor (TimeInterval, @escaping @MainActor () -> Void) -> Void)? = nil,
         sfuIceServers: [String]? = nil) {
        self.hooks = hooks
        self.factory = Self.makeFactory(audioDevice: audioDevice)
        self.iceStore = iceStore ?? IceServerStore(emit: { VoiceEmitter.getIceServers($0) })
        self.startsUnderXCTest = audioDevice != nil
        var sfuHooks = SfuVoice.Hooks(send: hooks.sendSfu)
        if let sfuClock {
            sfuHooks.now = sfuClock.now
            sfuHooks.after = sfuClock.after
        }
        if let sfuIceServers { sfuHooks.iceServers = sfuIceServers }
        #if DEBUG
        sfuHooks.rewriteRemote = SfuRelay.rewriter()
        #endif
        self.sfu = SfuVoice(factory: factory, hooks: sfuHooks)
        self.iceStore.onChange = { [weak self] config in self?.applyIce(config) }
        let isRunning: @MainActor () -> Bool = { [weak self] in self.map { $0.isActive || $0.startPending } ?? false }
        let start: @MainActor () -> Void = { [weak self] in self?.startFromGate() }
        let suspend: @MainActor () -> Void = { [weak self] in self?.suspend() }
        if let after {
            gate = VoiceGate(isRunning: isRunning, start: start, suspend: suspend, after: after)
        } else {
            gate = VoiceGate(isRunning: isRunning, start: start, suspend: suspend)
        }
        sfu.owner = self
        // the app's manager (WebRTC's own audio module): the network for the SFU's recovery
        // (step 9) and sfuLeave when the app is terminated (step 13); never in the unit tests
        if audioDevice == nil, ProcessInfo.processInfo.environment["XCTestConfigurationFilePath"] == nil {
            startPathMonitor()
            #if DEBUG
            MeshProbe.startIfAsked(self)  // live checks only (-meshProbeFile <path>)
            #endif
            // the socket's state (step 8: no sfu* request sent into a dropped socket; one sent
            // before a drop answers at once and is redone after the room's roster)
            socketObserver = SocketService.shared.$isConnected
                .removeDuplicates()
                .receive(on: DispatchQueue.main)
                .sink { [weak self] up in MainActor.assumeIsolated { self?.sfu.socketChanged(connected: up) } }
            terminateObserver = NotificationCenter.default.addObserver(forName: AppPresence.willTerminateNotification, object: nil,
                                                                       queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.appWillTerminate() }
            }
            #if os(macOS)
            // a new default input or output device mid-call: the local track is made again
            MacVoiceAudio.shared.follow(self)
            #endif
        }
    }

    // MARK: - The SFU transport (a tournament's rooms with VOICE_SFU=tournament; SfuVoice)

    /// The Cloudflare SFU transport of a tournament's lobby and tables (docs/claude/voice.md "SFU voice,
    /// iOS"): one RTCPeerConnection per session instead of one per peer. Its pulled tracks are
    /// rows keyed `sfu:<username>` in `peerInfos` (the voice panel, mute, volume, speaking).
    let sfu: SfuVoice
    /// The pulled tracks by row id (`sfuId`).
    private var sfuTracks: [String: RTCAudioTrack] = [:]
    /// The SFU room's members (company for the tournament lobby, step 2), republished on every
    /// roster change so the lobby's onChange sees it.
    @Published private(set) var sfuMemberNames: [String] = []
    /// The game whose table's SFU room holds me (`SfuVoice.tableGameId`), nil in the lobby's room or
    /// a mesh: at that table the room's members are the company, not its seats and watchers.
    @Published private(set) var sfuTableGameId: String?
    /// The SFU room's members with no pulled track (they never unmuted): the voice panel lists
    /// them too, with only their name and Same room.
    var sfuMembersWithoutTrack: [String] { sfuMemberNames.filter { peerInfos[Self.sfuId($0)] == nil } }
    /// The SFU room's line ("Voice is full (N people)"): the server's cap while waiting (0 when it
    /// sent none), else nil.
    @Published private(set) var sfuWaitingCap: Int?
    private var pathMonitor: NWPathMonitor?
    private var terminateObserver: NSObjectProtocol?
    private var socketObserver: AnyCancellable?
    /// For the live probe: each pulled track's packets / bytes and my own bytes sent.
    private(set) var sfuInbound: [String: (packets: Int, bytes: Int)] = [:]
    private(set) var sfuBytesSent = 0

    /// The row id of a pulled track (never a socket id: those have no colon).
    nonisolated static func sfuId(_ username: String) -> String { "sfu:\(username)" }

    /// Who a speaking event is about. A dropped SFU track's row is gone by the time its "stopped
    /// talking" is read (a main-queue turn later), so its name comes from the row id: otherwise
    /// the seat of someone who left while talking would keep its glow.
    func speakerName(_ id: String) -> String? {
        peerInfos[id]?.username ?? (id.hasPrefix("sfu:") ? String(id.dropFirst(4)) : nil)
    }

    /// sfuRoster (step 1: this room is an SFU room). Admitted at a table: that table's mesh calls
    /// and buffered signals end (it was a mesh before, or an offer came first).
    func applySfuRoster(_ roster: SfuRoster) {
        sfu.applyRoster(roster)
        if roster.gameId != nil, roster.status == .admitted { closeMeshCalls() }
    }

    private func closeMeshCalls() {
        pendingPeers.removeAll()
        pendingOffers.removeAll()
        pendingCandidates.removeAll()
        latestId.removeAll()
        tournamentPeers = [:]
        // a call given up on keeps only its row
        for id in Set(peers.keys).union(peerInfos.keys) where !id.hasPrefix("sfu:") { closePeer(id) }
    }

    /// A restore watches this game again on a new socket: the old socket's calls are dead and voice
    /// starts over with the voiceSettings that follow. An SFU session of this table is kept: the
    /// roster behind spectatorJoined resumes it (`tableRejoined`), with no gap.
    func respectating(_ gameId: String) {
        if sfu.needsRoster, sfu.room?.gameId == gameId { return }
        shutdown()
    }

    /// rejoinSuccess or spectatorJoined with the table on screen: after a socket drop its SFU session waits for the
    /// roster that follows (step 11), at most `SfuVoice.awaitRosterLimit`: a server that has no
    /// SFU room for this table any more, and nobody to list, says nothing.
    func tableRejoined() {
        guard sfu.needsRoster, let room = sfu.room, room.gameId != nil else { return }
        sfu.awaitRoster(for: room)
    }

    /// sfuMember.
    func applySfuMember(_ event: SfuMemberEvent) {
        sfu.applyMember(event)
    }

    /// A mesh event in the tournament room (voicePeerList / voicePeerJoined / tournamentVoiceStatus):
    /// the room is a mesh; a held SFU session closes first, with no sfuLeave (step 1: a deploy
    /// onto a process with the flag off).
    func meshRoomSeen() {
        guard sfu.holdsSession || sfu.status != .none else { return }
        sfu.meshOrGone(why: "the room is a mesh")
    }

    /// tournamentLeft, the main room: no SFU room any more (no sfuLeave).
    func sfuRoomGone(why: String) {
        sfu.meshOrGone(why: why)
    }

    private func startPathMonitor() {
        let monitor = NWPathMonitor()
        monitor.pathUpdateHandler = { [weak self] path in
            let satisfied = path.status == .satisfied
            let signature = path.availableInterfaces.first.map { "\($0.name)" } ?? "none"
            DispatchQueue.main.async {
                MainActor.assumeIsolated { self?.sfu.networkPath(satisfied: satisfied, signature: signature) }
            }
        }
        monitor.start(queue: DispatchQueue(label: "bab.voice.path"))
        pathMonitor = monitor
    }

    /// The app is being terminated: sfuLeave (best effort) and the PeerConnection closed, so the
    /// room drops my track at once instead of after the reconnect grace (step 13). Also run by
    /// the macOS app delegate's applicationShouldTerminate, before it replies (a second run finds
    /// no session and does nothing).
    func appWillTerminate() {
        guard sfu.holdsSession else { return }
        sfu.leave(why: "app terminating")
        // give the socket a moment to write the sfuLeave
        RunLoop.main.run(until: Date().addingTimeInterval(0.3))
    }

    // MARK: - Lifecycle

    /// Start voice chat, muted, with no microphone prompt (owner 2026-11-18). The audio session
    /// and the calls play everyone else at once. Every call carries the local audio track from
    /// its first offer or answer, DISABLED (WebRTC sends silence for a disabled track, the mute
    /// muted players have always used), so the first unmute (`unmute()`) only asks for the mic
    /// and enables the track: no new offer, nothing re-created.
    ///
    /// Never a sending transceiver without a track: WebRTC starts an audio send stream with no
    /// source and feeds it the audio device's capture unmuted (seen 2026-11-18 on the simulator:
    /// a web peer's inbound audio energy rose while this side showed muted with no track), and
    /// never the old recvonly listen-only calls, which would need a re-offer at the unmute.
    func initialize() async throws {
        guard !isActive, !Self.voiceDisabled else { return }
        let generation = startGeneration

        // ICE servers (re-asked on every start unless TURN is reusable)
        let username = SocketService.shared.authState?.username
        let iceReady = Task { @MainActor in await self.iceStore.ensure(username: username) }

        // No audio session yet (iOS 1.2.6): voice's playAndRecord / voiceChat session is set
        // at the first call (`claimAudioSession`, before its offer or answer), so a session
        // with nobody to talk to never changes how the table sounds play (owner 2026-11-24: in
        // a tournament nobody had voice and the card sounds were "very quiet")

        localUsername = SocketService.shared.authState?.username

        isActive = true
        // the app run's first session starts muted; after an unmute by hand (and no mute by
        // hand since) a later one starts unmuted when the mic is already allowed (owner
        // 2026-11-19); the same session carries its choice on as before (lobby into its game,
        // an extra into watching, play again's return)
        let resume = sessionUnmuted && hooks.recordPermissionGranted()
        isSelfMuted = !resume
        micPermissionDenied = false
        micGranted = resume
        unmuteAfterPrompt = false
        // the track every call carries, disabled until an unmute the microphone was allowed for
        // (enabled from the start for a resumed unmute; off while in the background)
        createLocalTrack()
        if resume { localAudioTrack?.isEnabled = !isBackgrounded }

        // Start speaking detection (main run loop, since we're on the main actor)
        startSpeakingDetection()

        // The SFU room (if this is one): the pulls a kept session holds are rows again, and the
        // plan runs (lazy: a session only when someone publishes, or at once when unmuted)
        sfu.voiceStarted()

        // The first peer connection waits for the ICE servers (<= IcePolicy.fetchTimeout, else STUN)
        awaitingIce = true
        let ice = await iceReady.value
        awaitingIce = false
        guard isActive, generation == startGeneration else { return }
        if iceRefresh == nil { applyIce(ice) }  // a reused TURN answer: arm its refresh

        // Flush buffered events
        flushPendingEvents()

        print("[Voice] Initialized (\(isSelfMuted ? "muted" : "unmuted, as this session's last choice")), username: \(localUsername ?? "nil")")
    }

    /// The Mac's default input or output device changed while voice runs (MacVoiceAudio): every
    /// call is made again, so WebRTC's audio device module opens the new default devices.
    ///
    /// The module (AudioDeviceMac) takes the default device when it initializes recording and
    /// playout, never follows a later default change, and stops for good when its device goes
    /// ("Capture device is not alive (probably removed)"); the ObjC API has no device control,
    /// and a new track on the same senders changes nothing there (its source is not a device).
    /// What does: with no audio stream left the voice engine stops the module's recording and
    /// playout, and the next call's streams initialize them again on the default device of that
    /// moment. So every mesh call is closed and offered again at once (`connectToPeer(again:)`,
    /// the failed call's restart: the peer's `handleOffer` replaces its side; rows, mutes and
    /// volumes stay), and the SFU session is renewed (`renewSession`: pushes again if I publish,
    /// pulls everyone again). Calls marked unavailable stay closed. Voice not running: nothing.
    func rebindAudioDevices() {
        guard isActive else { return }
        audioRebinds += 1
        let generation = startGeneration
        print("[Voice] Default audio device changed: making every call again on the new devices")
        Task { @MainActor in
            // the restart's ICE servers (a TURN answer may have run out), as a failed call's restart
            _ = await self.iceStore.ensure(username: self.localUsername)
            guard self.isActive, generation == self.startGeneration else { return }
            let calls = self.peers
                .filter { self.peerInfos[$0.key]?.isUnavailable != true && $0.value.connection.signalingState != .closed }
                .map { (socketId: $0.key, username: $0.value.username) }
                .sorted { $0.socketId < $1.socketId }
            // every stream closes in this turn (the module stops), then the calls are made again
            for call in calls { self.closePeer(call.socketId, keepRecovery: true) }
            if self.sfu.holdsSession { self.sfu.renewSession(why: "audio device change") }
            for call in calls { self.connectToPeer(call.socketId, username: call.username, again: true) }
            self.audioRebindsDone += 1
        }
    }

    /// For tests: how often a device change asked for the calls to be made again
    /// (`rebindAudioDevices`), and how many of those made them.
    private(set) var audioRebinds = 0
    private(set) var audioRebindsDone = 0
    /// For tests: the local track's id (nil: voice off).
    var localTrackId: String? { localAudioTrack?.trackId }

    /// Made at the start, disabled: an allowed unmute enables it. Making it asks for nothing.
    private func createLocalTrack() {
        let audioSource = factory.audioSource(with: mediaConstraints)
        let audioTrack = factory.audioTrack(with: audioSource, trackId: "audio0")
        audioTrack.isEnabled = false
        localAudioTrack = audioTrack
        // a session kept across a room change sends this track from now on (no renegotiation)
        sfu.localTrackReplaced(audioTrack)
    }

    /// Every live audio transceiver of a call (one per call: ours, or the offer's).
    private static func audioTransceivers(_ pc: RTCPeerConnection) -> [RTCRtpTransceiver] {
        pc.transceivers.filter { $0.mediaType == .audio && !$0.isStopped }
    }

    /// This screen wants voice (idempotent): the game lobby, game entry as a seat, rejoin
    /// (21.14), a voice spectator. It starts while another human is here (`setCompany`; owner
    /// 2026-11-19, no voice alone), else when one arrives. Peers and offers that arrive before
    /// it runs are buffered and connected once active. The app's manager never starts under XCTest.
    func ensureStarted() {
        gate.want()
    }

    /// The screen on show says who is here (VoiceCompany.lobby / .table; nil: not known yet).
    func setCompany(_ company: Bool?, from source: VoiceGate.Source) {
        gate.setCompany(company, from: source)
    }

    /// That screen went away.
    func clearCompany(from source: VoiceGate.Source) {
        gate.clearCompany(from: source)
    }

    /// The gate's start: muted, like every start.
    private func startFromGate() {
        guard !isActive, !startPending, !Self.voiceDisabled else { return }
        if !startsUnderXCTest, ProcessInfo.processInfo.environment["XCTestConfigurationFilePath"] != nil { return }
        let generation = startGeneration
        pendingStart = generation
        Task { @MainActor in
            defer { if self.pendingStart == generation { self.pendingStart = nil } }
            // a shutdown or suspend before this ran: no start
            guard self.startGeneration == generation else { return }
            do {
                try await self.initialize()
            } catch {
                print("[Voice] Start failed: \(error.localizedDescription)")
            }
        }
    }

    /// No microphone (no permission prompt, no audio session) in Debug fixture
    /// mode (`-uiFixture`, item 26) or in an Xcode preview, on every start path
    /// (game entry, rejoin, the game and tournament lobbies).
    /// The macOS app has voice as iOS has (Mac PR3: WebRTC's macOS audio module, MacVoiceAudio).
    static var voiceDisabled: Bool {
        #if DEBUG
        return UIFixture.isActive || ProcessInfo.processInfo.environment["XCODE_RUNNING_FOR_PREVIEWS"] == "1"
        #else
        return false
        #endif
    }

    /// Shut down all voice connections and clean up: the screen no longer wants voice.
    func shutdown() {
        gate.release()
        // off the room's screen: sfuLeave, then the PeerConnection (step 13), and the room goes
        sfu.leave(why: "voice stopped")
        sfu.forgetRoom()
        teardown(keepSettings: false)
    }

    /// A voice room change in a tournament (iOS 1.2.6, TournamentVoice: the tournament room to
    /// a round's table at tournamentGameAssignment, to a watched one at spectatorJoined
    /// (`enterWatch`), back at tournamentJoined): every call and
    /// buffered signal of the old room ends now, in the socket's event order, so the new room's
    /// announcements that follow are kept; the screens' company words go (the new room's screen
    /// says who is there). Still wanted: the new screen's voice starts with its company.
    ///
    /// `keepSfuFor`: the tournament of a tournamentJoined. A session held in that tournament's
    /// lobby room survives the change (a socket reconnect, the lobby drawn again: the roster that
    /// follows says resume it, step 11; a mesh event closes it). Anything else, a table's session
    /// too, ends with no sfuLeave (the server took me out of that room).
    func changeRoom(keepSfuFor tournamentId: String? = nil) {
        print("[Voice] Room change: the old room's calls end")
        if let tournamentId, sfu.holdsSession {
            sfu.awaitRoster(for: SfuRoomKey(tournamentId: tournamentId, gameId: nil))
        } else {
            sfu.meshOrGone(why: "room change")
        }
        teardown(keepSettings: false)
        tournamentPeers = [:]
        gate.forgetCompany()
        roomChanges &+= 1
    }

    /// Off the tournament lobby to watch a table (spectatorJoined): the lobby's room ends as at
    /// every room change, and nothing wants voice until the table's voiceSettings admit me
    /// (`VoiceSocketHandler.applyVoiceSettings`; a server without watcher voice sends none). The
    /// session mute stays as it is.
    func enterWatch() {
        changeRoom()
        gate.release()
    }

    /// Counts the room changes: the tournament lobby's onChange key (`TournamentVoice.lobbyWord`)
    /// and the table's (`TableVoiceCompany`) report the room's company again after each one, even
    /// when it reads the same.
    @Published private(set) var roomChanges = 0

    /// Who the server announced to this socket in the tournament room, by socket id (voicePeerList
    /// and voicePeerJoined add, voicePeerLeft removes, a room change clears): that room's
    /// company (`VoiceCompany.tournament(announced:me:)`). The table's announcements land here
    /// too and go at the next room change; only the tournament lobby reads it.
    @Published private(set) var tournamentPeers: [String: String] = [:]

    /// voicePeerList / voicePeerJoined.
    func noteAnnounced(_ socketId: String, username: String) {
        tournamentPeers[socketId] = username
    }

    /// The tournament room has another human for me.
    func tournamentCompany(me: String?) -> Bool {
        // the mesh's announced peers, or the SFU room's members (step 2: another member listed)
        VoiceCompany.tournament(announced: Array(tournamentPeers.values) + sfuMemberNames, me: me)
    }

    /// The last other human left and the grace ran out (VoiceGate): the session ends (no audio
    /// session, no calls), still wanted, and this table's voice settings stay, so the next
    /// arrival starts it again (muted, or unmuted after an unmute by hand: `sessionUnmuted`).
    func suspend() {
        print("[Voice] Alone: voice stops")
        // still in the SFU room (its roster says who comes back): sfuLeave, then the PeerConnection
        sfu.leave(why: "alone")
        teardown(keepSettings: true)
    }

    private func teardown(keepSettings: Bool) {
        startGeneration &+= 1  // an initialize() still awaiting the permission prompt gives up
        // buffered signals and the game's settings go whether or not voice ever started
        // (before 1.2.2 (12) an inactive shutdown returned first and the buffers grew forever)
        pendingPeers.removeAll()
        pendingOffers.removeAll()
        pendingCandidates.removeAll()
        micRequestInFlight = false
        unmuteAfterPrompt = false
        micGranted = false
        if !keepSettings { settings = nil }
        guard isActive else { return }
        isActive = false
        awaitingIce = false

        // Stop speaking detection
        speakingTimer?.invalidate()
        speakingTimer = nil
        speakingPollPeriod = 0
        speakingStatsInFlight.removeAll()

        // Close all peer connections
        for (socketId, peer) in peers {
            peer.connection.close()
            print("[Voice] Closed peer: \(socketId)")
        }
        peers.removeAll()
        connectTimers.values.forEach { $0.cancel() }
        connectTimers.removeAll()
        restartTimers.values.forEach { $0.cancel() }
        restartTimers.removeAll()
        iceRefresh?.cancel()
        iceRefresh = nil
        recovery.reset()
        iceStore.reset()

        // Stop local audio
        localAudioTrack?.isEnabled = false
        localAudioTrack = nil

        // Deactivate audio session to remove mic indicator (only if a call ever claimed it; a
        // kept SFU session still holds it, for the roster that follows)
        if sfu.pc == nil { releaseAudioSession() }
        sfuTracks.removeAll()
        sfuInbound.removeAll()

        // Clear state
        latestId.removeAll()
        speakingLastActive.removeAll()
        speakingStates.removeAll()
        pendingPeers.removeAll()
        pendingOffers.removeAll()
        pendingCandidates.removeAll()
        localUsername = nil

        isSelfMuted = true
        micPermissionDenied = false
        isSelfSpeaking = false
        speakingPeers.removeAll()
        peerInfos.removeAll()

        print("[Voice] Shutdown complete")
    }

    // MARK: - Peer Connection Management

    /// Create a peer connection and send an offer (initiator side).
    /// Called when we receive voicePeerList — we initiate to existing peers.
    func connectToPeer(_ socketId: String, username: String) {
        connectToPeer(socketId, username: username, again: false)
    }

    /// `again`: a re-offer or restart of a call (no announcement of the player).
    private func connectToPeer(_ socketId: String, username: String, again: Bool) {
        guard isActive, !awaitingIce else {
            print("[Voice] Buffering connectToPeer \(socketId) \(username)")
            pendingPeers.append((socketId: socketId, username: username))
            return
        }

        if peers[socketId] != nil {
            guard isStaleCall(socketId) else {
                print("[Voice] Already connected to \(socketId)")
                return
            }
            // The server lists a peer whose call is dead: signaled from this app's previous
            // socket (a reconnect that kept voice running: the server told the peer the old
            // socket left, and it waits for the new socket's offer, as after /active from the
            // watch view), failed or given up on. A new call, with a fresh recovery count
            print("[Voice] Replacing a dead call to \(socketId)")
            closePeer(socketId)
        }

        // One call per player: a call to this player on an older socket id (they reconnected: a
        // deploy's hand-off or a blip drops every socket at once, so nobody was told the old ones
        // left, and the calls kept their media) is moved to the new id while its audio still
        // flows (no gap, no offer: the other end does the same at its voicePeerJoined), else
        // closed and a new call offered
        if !again { noteLatest(username, socketId) }
        if otherCall(of: username, besides: socketId) != nil {
            adoptCall(username, to: socketId, verify: true) { [weak self] adopted in
                // answered meanwhile (the player's own offer), or stopped
                guard let self, !adopted, self.isActive, !self.awaitingIce, self.peers[socketId] == nil else { return }
                self.offer(to: socketId, username: username)
            }
            return
        }
        offer(to: socketId, username: username)
    }

    /// A new call to this peer, and its offer.
    private func offer(to socketId: String, username: String) {
        print("[Voice] connectToPeer \(socketId) \(username)")

        let pc = createPeerConnection(socketId: socketId, username: username)

        // The local track (made at the start, disabled while muted): an ordinary sendrecv offer
        if let track = localAudioTrack {
            pc.add(track, streamIds: ["stream0"])
        }

        // Create and send offer
        pc.offer(for: offerAnswerConstraints) { [weak self] sdp, error in
            guard let sdp = sdp else {
                print("[Voice] Failed to create offer: \(error?.localizedDescription ?? "unknown")")
                return
            }

            pc.setLocalDescription(sdp) { error in
                if let error {
                    print("[Voice] Failed to set local description: \(error.localizedDescription)")
                    return
                }

                DispatchQueue.main.async {
                    guard let self else { return }
                    self.hooks.sendOffer(socketId, sdp, self.localUsername)
                }
            }
        }
    }

    /// Handle an incoming offer from a peer (responder side).
    func handleOffer(fromSocketId: String, offer: RTCSessionDescription, username: String) {
        guard isActive, !awaitingIce else {
            print("[Voice] Buffering handleOffer \(fromSocketId) \(username)")
            // a newer offer from the same peer replaces the older one (and its candidates)
            if pendingOffers.contains(where: { $0.fromSocketId == fromSocketId }) {
                pendingOffers.removeAll { $0.fromSocketId == fromSocketId }
                pendingCandidates[fromSocketId] = nil
            }
            pendingOffers.append((fromSocketId: fromSocketId, offer: offer, username: username))
            // a table before its seating: the offerer is company, answer it now (VoiceGate)
            if !isActive, !startPending { gate.peerOffered() }
            return
        }

        print("[Voice] handleOffer from \(fromSocketId) \(username)")

        // One call per player: an offer is a new call from this player, so a call to them on an
        // older socket id goes (my mute and volume of them carry by name)
        noteLatest(username, fromSocketId)
        replaceOtherCalls(of: username, besides: fromSocketId)

        // If we already have a connection, close it and recreate (a restart keeps its count;
        // the peer is trying again, so it is no longer "unavailable"). An older build's
        // listen-only re-offer arrives this way too (a replacement offer): mute and volume are kept.
        if peers[fromSocketId] != nil {
            closePeer(fromSocketId, keepRecovery: true)
        }
        recovery.offered(fromSocketId)
        restartTimers.removeValue(forKey: fromSocketId)?.cancel()

        let pc = createPeerConnection(socketId: fromSocketId, username: username)

        // Add local audio track (matched to the offer's audio when it is set)
        if let track = localAudioTrack {
            pc.add(track, streamIds: ["stream0"])
        }

        let answerConstraints = offerAnswerConstraints
        let sendAnswer = hooks.sendAnswer
        pc.setRemoteDescription(offer) { error in
            if let error {
                print("[Voice] Failed to set remote description: \(error.localizedDescription)")
                return
            }
            pc.answer(for: answerConstraints) { sdp, error in
                guard let sdp = sdp else {
                    print("[Voice] Failed to create answer: \(error?.localizedDescription ?? "unknown")")
                    return
                }

                pc.setLocalDescription(sdp) { error in
                    if let error {
                        print("[Voice] Failed to set local answer: \(error.localizedDescription)")
                        return
                    }

                    DispatchQueue.main.async {
                        sendAnswer(fromSocketId, sdp)
                    }
                }
            }
        }
    }

    /// Handle an incoming answer from a peer.
    func handleAnswer(fromSocketId: String, answer: RTCSessionDescription) {
        guard let peer = peers[fromSocketId] else {
            print("[Voice] handleAnswer: no peer for \(fromSocketId)")
            return
        }

        print("[Voice] handleAnswer from \(fromSocketId)")
        let pc = peer.connection
        pc.setRemoteDescription(answer) { error in
            if let error {
                print("[Voice] Failed to set remote answer: \(error.localizedDescription)")
            }
        }
    }

    /// Handle an incoming ICE candidate.
    func handleIceCandidate(fromSocketId: String, candidate: RTCIceCandidate) {
        guard let peer = peers[fromSocketId] else {
            // a buffered offer's candidate: kept until that offer is answered at the start
            if pendingOffers.contains(where: { $0.fromSocketId == fromSocketId }),
               pendingCandidates[fromSocketId, default: []].count < Self.maxPendingCandidates {
                pendingCandidates[fromSocketId, default: []].append(candidate)
            }
            return
        }

        peer.connection.add(candidate) { error in
            if let error {
                print("[Voice] Failed to add ICE candidate: \(error.localizedDescription)")
            }
        }
    }

    // MARK: - One call per player (docs/claude/voice.md "One call per player after a reconnect")

    /// A call is moved to a player's new socket id only while its inbound audio packets grow over
    /// this long (owner 2026-11-27: after a deploy during a game "the voices sounded strange,
    /// like there was maybe an echo": every player had a second call to every other).
    static let flowSample: TimeInterval = 0.6
    /// A moved call is checked again this much later; silent then, it is offered again.
    static let rekeyVerify: TimeInterval = 4
    /// A call whose inbound audio did not grow over `flowSample` (the player sends none: a muted
    /// web tab with a suspended AudioContext, an older muted web build, a spectator) is still
    /// kept when its transport hears the other end within this long: ICE consent pings and their
    /// answers (every 2.5 s on the selected pair) and RTCP. A closed far end sends none of them.
    static let livenessSample: TimeInterval = 3
    private static let livenessStep: TimeInterval = 0.4

    /// voicePeerJoined: a player came (back) on `socketId`; they offer (the listed side does). A
    /// call to the same player on an older socket id of theirs (a deploy's hand-off, or a blip
    /// that dropped every socket at once: nobody was told the old socket left) is moved to the
    /// new id while its audio still flows, as their side does at its voicePeerList, so the pair
    /// keeps ONE call with no gap; a silent one is closed (their offer makes the new call).
    func peerJoined(_ socketId: String, username: String) {
        guard isActive else { return }
        noteLatest(username, socketId)
        guard peers[socketId] == nil, otherCall(of: username, besides: socketId) != nil else { return }
        adoptCall(username, to: socketId, verify: false) { _ in }
    }

    /// The player was announced on `socketId` (their newest socket).
    private func noteLatest(_ username: String, _ socketId: String) {
        guard !username.isEmpty, username != "Unknown", username != localUsername else { return }
        latestId[username] = socketId
    }

    /// A newer socket of this player than `socketId` was announced: its own check decides.
    private func superseded(_ username: String, _ socketId: String) -> Bool {
        guard let latest = latestId[username] else { return false }
        return latest != socketId
    }

    /// The socket id of another call to this player (not `socketId`).
    private func otherCall(of username: String, besides socketId: String) -> String? {
        guard !username.isEmpty, username != "Unknown", username != localUsername else { return nil }
        return peers.first { $0.key != socketId && $0.value.username == username }?.key
    }

    /// Close every call to this player but the one on `socketId`.
    private func replaceOtherCalls(of username: String, besides socketId: String) {
        while let id = otherCall(of: username, besides: socketId) {
            print("[Voice] One call per player: \(username) is now \(socketId), closing the call to \(id)")
            tournamentPeers[id] = nil
            closePeer(id)
        }
    }

    /// The player is now on `socketId` and a call to them sits on an older id: moved there when
    /// its audio still flows (`done(true)`), else closed (`done(false)`: the caller makes or waits
    /// for the new call). True too when the new id got its call meanwhile (their offer).
    /// `verify`: the moved call is checked again `rekeyVerify` later and offered again if silent.
    private func adoptCall(_ username: String, to socketId: String, verify: Bool, round: Int = 0,
                           done: @escaping @MainActor (Bool) -> Void) {
        guard round < 4 else {
            replaceOtherCalls(of: username, besides: socketId)
            return done(peers[socketId] != nil)
        }
        guard let oldId = otherCall(of: username, besides: socketId), let pc = peers[oldId]?.connection else {
            done(peers[socketId] != nil)
            return
        }
        isFlowing(pc) { [weak self] flowing in
            guard let self else { return }
            guard self.isActive else { return done(true) }
            // a newer socket of theirs was announced meanwhile (two reconnects in a row): that
            // announcement's own check moves or replaces the call, never this older id
            if self.superseded(username, socketId) { return done(true) }
            if self.peers[socketId] != nil {
                self.replaceOtherCalls(of: username, besides: socketId)
                return done(true)
            }
            // moved or closed meanwhile (a concurrent list or offer for this player): look again
            guard self.peers[oldId]?.connection === pc else {
                return self.adoptCall(username, to: socketId, verify: verify, round: round + 1, done: done)
            }
            if flowing {
                self.rekeyPeer(from: oldId, to: socketId)
                // any further stale call to them goes
                self.replaceOtherCalls(of: username, besides: socketId)
                if verify { self.verifyMovedCall(socketId, pc) }
                return done(true)
            }
            self.replaceOtherCalls(of: username, besides: socketId)
            done(false)
        }
    }

    /// Is this call up and still hearing the other end? Its inbound audio packets grow over
    /// `flowSample`, or (a player who sends no audio: a muted web tab with a suspended
    /// AudioContext, an older muted web build, a spectator) its transport receives anything
    /// (consent pings, their answers, RTCP) within `livenessSample`.
    private func isFlowing(_ pc: RTCPeerConnection, _ done: @escaping @MainActor (Bool) -> Void) {
        guard pc.signalingState != .closed, Self.isUp(pc.iceConnectionState) else { return done(false) }
        Self.callCounters(pc) { before in
            guard before.packets != nil || before.transport != nil else { return done(false) }
            DispatchQueue.main.asyncAfter(deadline: .now() + Self.flowSample) {
                MainActor.assumeIsolated { Self.checkFlow(pc, since: before, waited: Self.flowSample, done) }
            }
        }
    }

    /// One reading of `isFlowing`: grown since `before`, else read again `livenessStep` later
    /// until `livenessSample` (transport receipts only; no transport stats: not alive).
    private static func checkFlow(_ pc: RTCPeerConnection, since before: (packets: Int?, transport: Int?),
                                  waited: TimeInterval, _ done: @escaping @MainActor (Bool) -> Void) {
        guard pc.signalingState != .closed else { return done(false) }
        callCounters(pc) { now in
            if let p = now.packets, p > (before.packets ?? 0) { return done(true) }
            guard let t = now.transport else { return done(false) }
            if let b = before.transport, t > b { return done(true) }
            guard waited < livenessSample else { return done(false) }
            DispatchQueue.main.asyncAfter(deadline: .now() + livenessStep) {
                MainActor.assumeIsolated { checkFlow(pc, since: before, waited: waited + livenessStep, done) }
            }
        }
    }

    /// What a call received so far: its audio packets (nil with no inbound stream yet) and its
    /// transport's receipts (the succeeded candidate pairs' bytes, STUN requests and responses;
    /// nil with none). The whole report: a player who never sent audio has no inbound-rtp for a
    /// receiver's report to start from.
    private static func callCounters(_ pc: RTCPeerConnection,
                                     _ done: @escaping @MainActor ((packets: Int?, transport: Int?)) -> Void) {
        pc.statistics { report in
            let stats = report.statistics.values.map { ($0.type, $0.values) }
            let counters = (packets: SpeakingPoll.inboundCounters(stats)?.packets,
                            transport: SpeakingPoll.transportReceipts(stats))
            DispatchQueue.main.async { MainActor.assumeIsolated { done(counters) } }
        }
    }

    /// A moved call still silent `rekeyVerify` later is offered again (a new call on the new id).
    private func verifyMovedCall(_ socketId: String, _ pc: RTCPeerConnection) {
        DispatchQueue.main.asyncAfter(deadline: .now() + Self.rekeyVerify) { [weak self] in
            MainActor.assumeIsolated {
                guard let self, self.isActive, self.peers[socketId]?.connection === pc else { return }
                self.isFlowing(pc) { [weak self] flowing in
                    guard let self, !flowing, self.isActive, let peer = self.peers[socketId], peer.connection === pc else { return }
                    // the player was announced on a newer socket since, or holds another call: that
                    // announcement decides (never a call back on an older id)
                    guard !self.superseded(peer.username, socketId),
                          self.otherCall(of: peer.username, besides: socketId) == nil else { return }
                    print("[Voice] The call moved to \(socketId) is silent: a new call")
                    self.closePeer(socketId, keepRecovery: true)
                    self.connectToPeer(socketId, username: peer.username, again: true)
                }
            }
        }
    }

    /// Move a call to the player's new socket id: the same RTCPeerConnection, remote track, row
    /// (mute, volume), speaking state; from now on its signaling (ICE candidates, a restart) goes
    /// to the new id and it counts as made from this app's current socket.
    private func rekeyPeer(from oldId: String, to newId: String) {
        guard var peer = peers[oldId], peers[newId] == nil else { return }
        print("[Voice] One call per player: the call to \(peer.username) moves from \(oldId) to \(newId)")
        connectTimers.removeValue(forKey: oldId)?.cancel()
        restartTimers.removeValue(forKey: oldId)?.cancel()
        recovery.closed(oldId, keepRecovery: false)
        peers[oldId] = nil
        peer.viaSocketId = hooks.socketId()
        peers[newId] = peer
        // the call's delegate (its ICE candidates, ICE states, tracks) reports the new id from now
        // on: reached through the connection (a string-literal associated-object key is bridged to
        // a new pointer per use, so a lookup by it found nothing and the call kept the old id)
        (peer.connection.delegate as? PeerConnectionDelegate)?.socketId = newId
        if let info = peerInfos.removeValue(forKey: oldId) { peerInfos[newId] = info }
        if let last = speakingLastActive.removeValue(forKey: oldId) { speakingLastActive[newId] = last }
        speakingStatsInFlight.remove(oldId)
        tournamentPeers[oldId] = nil
        if let speaking = speakingStates.removeValue(forKey: oldId) {
            speakingStates[newId] = speaking
            if speaking {
                speakingPeers.remove(oldId)
                speakingPeers.insert(newId)
                speakingChangedSubject.send((oldId, false))
                speakingChangedSubject.send((newId, true))
            }
        }
    }

    /// For tests: the calls this manager holds, by socket id.
    var callIds: [String] { peers.keys.sorted() }
    /// For tests: the connection of the call with this peer.
    func connection(of socketId: String) -> RTCPeerConnection? { peers[socketId]?.connection }

    /// Remove a peer connection (peer left), and whatever it sent that is still buffered.
    func removePeer(_ socketId: String) {
        tournamentPeers[socketId] = nil
        pendingPeers.removeAll { $0.socketId == socketId }
        pendingOffers.removeAll { $0.fromSocketId == socketId }
        pendingCandidates[socketId] = nil
        closePeer(socketId)
    }

    // MARK: - Mute Controls

    /// The mic button, M-less: mute, or unmute (the first unmute asks for the microphone). A
    /// tap while that prompt is up is a mute, and it wins over the unmute that asked.
    func toggleSelfMute() {
        if isSelfMuted && !micRequestInFlight { unmute() } else { mute() }
    }

    /// Mute by hand (the only caller is the person: `toggleSelfMute`, the tests); it holds for
    /// the later starts of this app run too (`sessionUnmuted`).
    func mute() {
        unmuteAfterPrompt = false
        isSelfMuted = true
        sessionUnmuted = false
        localAudioTrack?.isEnabled = false
    }

    /// Talk: with the mic already allowed this session, enable the track at once (off while in
    /// the background; the foreground turns it on). Otherwise ask for it first (the session's
    /// first unmute, or again after a refusal: the person may have allowed it in Settings
    /// since). Allowed: the track every call already carries is enabled, no renegotiation.
    /// Refused: muted and listen-only, with the toast.
    func unmute() {
        guard isActive else {
            isSelfMuted = false  // voice is not running (fixture buttons): nothing to send
            return
        }
        if micGranted {
            unmuteAfterPrompt = false
            isSelfMuted = false
            sessionUnmuted = true
            localAudioTrack?.isEnabled = !isBackgrounded
            sfu.publishWanted()  // the SFU room: the first unmute pushes (step 4)
            return
        }
        unmuteAfterPrompt = true
        guard !micRequestInFlight else { return }
        micRequestInFlight = true
        let generation = startGeneration
        Task { @MainActor in
            let granted = await self.hooks.requestRecordPermission()
            self.micRequestInFlight = false
            // shutdown() meanwhile (the person left): no mic for a session that is gone
            guard self.isActive, generation == self.startGeneration else { return }
            guard granted else {
                self.unmuteAfterPrompt = false
                self.micPermissionDenied = true
                self.hooks.notify(VoiceCopy.micDenied)
                print("[Voice] Mic refused: listening only")
                return
            }
            self.micPermissionDenied = false
            self.micGranted = true
            print("[Voice] Mic allowed")
            #if os(macOS)
            // the app's Mac device opens the microphone only once it is allowed
            if self.startsUnderXCTest == false { MacVoiceDevice.shared.microphoneAllowed() }
            #endif
            if self.unmuteAfterPrompt {
                self.unmuteAfterPrompt = false
                self.isSelfMuted = false
                self.sessionUnmuted = true
                self.localAudioTrack?.isEnabled = !self.isBackgrounded
                self.sfu.publishWanted()  // the SFU room: the first unmute pushes (step 4)
            }
        }
    }

    /// Mute a specific peer's remote audio.
    func mutePeer(_ socketId: String) {
        peerInfos[socketId]?.isMuted = true
        if let name = peerInfos[socketId]?.username { savedMutes[name] = true }
        remoteAudioTrack(socketId)?.isEnabled = false
    }

    /// Does this row's track play: not muted by hand and not sitting in my room.
    private func plays(_ info: PeerInfo) -> Bool {
        !(info.isMuted || sameRoom.contains(info.username))
    }

    /// Same room's people (`SameRoomSync`): every call's and pulled track's playback follows.
    func setSameRoom(_ names: Set<String>) {
        guard names != sameRoom else { return }
        sameRoom = names
        applySameRoom()
    }

    /// Every remote track (mesh calls and SFU pulls) plays by `plays`.
    private func applySameRoom() {
        for (id, info) in peerInfos {
            remoteAudioTrack(id)?.isEnabled = plays(info)
        }
    }

    /// For tests and the panel: is this person turned down as sitting in my room?
    func isSameRoom(_ username: String) -> Bool { sameRoom.contains(username) }

    /// A row's remote track: a mesh call's, or a track the SFU session pulls.
    private func remoteAudioTrack(_ id: String) -> RTCAudioTrack? {
        peers[id]?.remoteTrack ?? sfuTracks[id]
    }

    /// Unmute a specific peer's remote audio.
    func unmutePeer(_ socketId: String) {
        peerInfos[socketId]?.isMuted = false
        if let name = peerInfos[socketId]?.username { savedMutes[name] = false }
        // a person sitting in my room stays off (Same room)
        if let info = peerInfos[socketId] { remoteAudioTrack(socketId)?.isEnabled = plays(info) }
    }

    /// The app drops its identity (Sign Out, forceLogout, a deleted account, a failed session
    /// restore): the unmute by hand was that person's, so whoever signs in next in this app run
    /// starts muted (as the first start) and never inherits a live mic. The current call, if
    /// any, keeps its state (the screens that run voice are gone by then).
    func forgetSessionMute() {
        sessionUnmuted = false
    }

    /// Sign-out: the next account on this device starts every player at 100%, unmuted.
    func forgetVolumes() {
        savedVolumes.removeAll()
        savedMutes.removeAll()
        setSameRoom([])
    }

    /// For tests: the volume a new track for this player would take.
    func savedVolume(for username: String) -> Double? { savedVolumes[username] }
    /// For tests: the mute a new call with this player would take.
    func savedMute(for username: String) -> Bool? { savedMutes[username] }
    /// For tests: peers and offers buffered until voice is up.
    var bufferedCount: Int { pendingPeers.count + pendingOffers.count }
    /// For tests: the ICE candidates buffered with this peer's offer.
    func bufferedCandidates(from socketId: String) -> Int { pendingCandidates[socketId]?.count ?? 0 }
    /// For tests: the signaling state of the call with this peer.
    func signalingState(of socketId: String) -> RTCSignalingState? { peers[socketId]?.connection.signalingState }
    /// For tests: the local track: nil (voice off), or whether it sends.
    var localTrackEnabled: Bool? { localAudioTrack?.isEnabled }
    #if DEBUG
    /// UI fixtures (`-uiSameRoomTrackless YES`): SFU room members with no pulled track.
    func seedSfuMembersFixture(_ names: [String]) { sfuMemberNames = names.sorted() }
    /// The live probe's view of the mesh (`Debug/MeshProbe.swift`): every call, keyed as stored.
    func meshProbeCalls() -> [(socketId: String, username: String, connection: RTCPeerConnection)] {
        peers.map { (socketId: $0.key, username: $0.value.username, connection: $0.value.connection) }
    }
    /// The live probe's view of playback: each remote track (mesh call or SFU pull) by player,
    /// whether it plays (`isEnabled`; nil: no track yet) and whether I muted that row by hand.
    func meshProbePlayback() -> [String: (enabled: Bool?, handMuted: Bool)] {
        var out: [String: (enabled: Bool?, handMuted: Bool)] = [:]
        for (id, info) in peerInfos { out[info.username] = (remoteAudioTrack(id)?.isEnabled, info.isMuted) }
        return out
    }
    #endif
    /// For tests: the call with this peer carries the local track on its audio sender.
    func sendsMic(to socketId: String) -> Bool {
        guard let pc = peers[socketId]?.connection, let track = localAudioTrack else { return false }
        return Self.audioTransceivers(pc).contains { $0.sender.track?.trackId == track.trackId }
    }
    /// For tests: audio senders that may send with no track (WebRTC would feed such a send
    /// stream the capture, unmuted): must always be 0.
    func trackLessAudioSenders(_ socketId: String) -> Int {
        guard let pc = peers[socketId]?.connection else { return 0 }
        return Self.audioTransceivers(pc).filter {
            $0.sender.track == nil && ($0.direction == .sendRecv || $0.direction == .sendOnly)
        }.count
    }
    /// For tests: the call's audio transceivers' directions.
    func audioDirections(of socketId: String) -> [RTCRtpTransceiverDirection] {
        peers[socketId].map { Self.audioTransceivers($0.connection).map(\.direction) } ?? []
    }
    /// For tests: the peer's audio reached us as a track (didAdd stream).
    func hasRemoteTrack(_ socketId: String) -> Bool { peers[socketId]?.remoteTrack != nil }

    /// My volume for one player, 0 to 2 (200%), as the web's per-peer slider. The gain is the
    /// remote track's source volume (WebRTC: 0...10, 1 = unity), so above 1 boosts a quiet
    /// player; mute stays the track's `isEnabled`, so unmuting returns to this level.
    /// 0% is silent: WebRTC scales the player's decoded audio by this gain, so 0 plays nothing
    /// (measured on real calls, `VoiceVolumeSilenceTests`; the same as a disabled track).
    func setPeerVolume(_ socketId: String, _ volume: Double) {
        let level = VoiceVolume.clamp(volume)
        guard var info = peerInfos[socketId], info.volume != level else { return }
        info.volume = level
        peerInfos[socketId] = info
        savedVolumes[info.username] = level
        remoteAudioTrack(socketId)?.source.volume = level
    }

    /// For tests: whether this peer's remote track plays (nil: no track yet).
    func remoteTrackEnabled(_ socketId: String) -> Bool? { remoteAudioTrack(socketId)?.isEnabled }
    /// For tests: this peer's remote track's source gain (nil: no track yet).
    func remoteTrackVolume(_ socketId: String) -> Double? { remoteAudioTrack(socketId)?.source.volume }
    /// The delegate's trickled candidate, through the hooks.
    fileprivate func sendIceCandidate(_ target: String, _ candidate: RTCIceCandidate) {
        hooks.sendIceCandidate(target, candidate)
    }

    /// For tests: this peer's remote track itself (`VoiceVolumeSilenceTests` sets it by hand).
    func remoteTrack(_ socketId: String) -> RTCAudioTrack? { peers[socketId]?.remoteTrack }

    /// Toggle a peer's mute state.
    func togglePeerMute(_ socketId: String) {
        if peerInfos[socketId]?.isMuted == true {
            unmutePeer(socketId)
        } else {
            mutePeer(socketId)
        }
    }

    // MARK: - Background Handling

    /// Call when app enters background — mute mic for privacy.
    func handleBackground() {
        isBackgrounded = true
        sfu.backgrounded()
        guard isActive else { return }
        localAudioTrack?.isEnabled = false
    }

    /// Call when app returns to foreground — restore mic state (the self-mute, which cannot
    /// change in the background, also covers a track made there).
    func handleForeground() {
        isBackgrounded = false
        sfu.foregrounded()
        guard isActive else { return }
        localAudioTrack?.isEnabled = !isSelfMuted
        // a call whose activation was refused (in the background, during a cellular call)
        if !peers.isEmpty || sfu.pc != nil { activateAudioSessionIfNeeded() }
    }

    // MARK: - Private Helpers

    private func createPeerConnection(socketId: String, username: String) -> RTCPeerConnection {
        // the first call takes the audio session (before its offer / answer can start playout)
        claimAudioSession()
        let pc = factory.peerConnection(with: Self.rtcConfiguration(iceStore.current), constraints: mediaConstraints, delegate: nil)!

        let delegate = PeerConnectionDelegate(manager: self, socketId: socketId)
        pc.delegate = delegate
        // Store delegate to keep it alive (stored on the peer state, referenced via associated object)
        objc_setAssociatedObject(pc, "delegate", delegate, .OBJC_ASSOCIATION_RETAIN_NONATOMIC)

        peers[socketId] = PeerState(connection: pc, username: username, viaSocketId: hooks.socketId())
        // this socket's row (a replaced call), else my mute of this person on any socket
        let muted = peerInfos[socketId]?.isMuted ?? savedMutes[username] ?? false
        let volume = peerInfos[socketId]?.volume ?? savedVolumes[username] ?? VoiceVolume.normal
        peerInfos[socketId] = PeerInfo(username: username, isMuted: muted, volume: volume)
        armConnectTimer(socketId, pc)

        return pc
    }

    /// keepRecovery: the connection is replaced by its restart (keeps the restart count and
    /// the peer's row); otherwise the peer left.
    private func closePeer(_ socketId: String, keepRecovery: Bool = false) {
        connectTimers.removeValue(forKey: socketId)?.cancel()
        restartTimers.removeValue(forKey: socketId)?.cancel()
        recovery.closed(socketId, keepRecovery: keepRecovery)
        guard let peer = peers.removeValue(forKey: socketId) else {
            if !keepRecovery { peerInfos.removeValue(forKey: socketId) }
            return
        }
        peer.connection.close()
        speakingLastActive.removeValue(forKey: socketId)
        speakingStates.removeValue(forKey: socketId)
        // a closed call may never answer its stats request: ask again freely (mine too: it may
        // have been this call's sender)
        speakingStatsInFlight.remove(socketId)
        speakingStatsInFlight.remove("self")

        // the speaking glow goes off while the peer's username is still known (seat by username)
        speakingPeers.remove(socketId)
        speakingChangedSubject.send((socketId, false))
        if !keepRecovery { peerInfos.removeValue(forKey: socketId) }

        print("[Voice] Closed peer: \(socketId)")
        // the last call gone: the sounds get their ambient session back (checked a turn later:
        // a restart or a replaced offer closes and makes a call in the same turn)
        if peers.isEmpty { scheduleAudioSessionRelease() }
    }

    // MARK: - The audio session (claimed by calls, iOS 1.2.6)

    /// Voice holds its audio session (playAndRecord / voiceChat through `VoiceAudioSession`)
    /// only while it has a call: claimed when the first peer connection is made, released when
    /// the last one closes and at shutdown. A session that runs with nobody to talk to (a
    /// tournament table whose peers were never announced, everyone else's voice unavailable,
    /// the 30 s grace) leaves the audio session alone, so the table sounds and the bid tune keep
    /// playing on `.ambient` exactly as without voice (`SoundPlayer` reads this, not `isActive`).
    /// Before 1.2.6 the session was set at every voice start, and the sounds played through
    /// voice's session from then on, which the owner heard as "very quiet" on an iPhone
    /// (2026-11-24, a tournament where nobody had voice).
    @Published private(set) var ownsAudioSession = false
    /// Our activation went through (the hooks' configure did not throw): the loudspeaker
    /// configuration and the route safety net run (`VoiceAudioSession.activate`).
    private var audioSessionActivated = false
    /// Bumped by each claim, so a release scheduled before it does nothing.
    private var audioClaims = 0

    private func claimAudioSession() {
        audioClaims &+= 1
        // set before the hooks run: SoundPlayer leaves the session alone from here on (WebRTC
        // configures it for the call's playout with the same values even if this throws)
        ownsAudioSession = true
        activateAudioSessionIfNeeded()
    }

    /// Our activation, until it goes through. It can be refused (an offer during a cellular
    /// call: insufficient priority; in the seconds after a background), and then the call ran
    /// without the loudspeaker safety net until every call closed (review 2026-11-24). Tried
    /// at each claim (a new call or a restart's) and at the foreground while a call runs.
    private func activateAudioSessionIfNeeded() {
        guard ownsAudioSession, !audioSessionActivated else { return }
        do {
            try hooks.configureAudioSession()
            audioSessionActivated = true
        } catch {
            print("[Voice] Audio session not set: \(error.localizedDescription)")
        }
    }

    private func scheduleAudioSessionRelease() {
        let claims = audioClaims
        DispatchQueue.main.async { [weak self] in
            MainActor.assumeIsolated {
                guard let self, self.audioClaims == claims, self.peers.isEmpty, self.sfu.pc == nil else { return }
                self.releaseAudioSession()
            }
        }
    }

    private func releaseAudioSession() {
        guard ownsAudioSession else { return }
        ownsAudioSession = false
        audioSessionActivated = false
        hooks.deactivateAudioSession()
    }

    // MARK: - ICE servers and recovery

    /// New ICE servers: onto the open connections (a TURN refresh needs it), then the next refresh.
    private func applyIce(_ config: IceConfig) {
        let rtc = Self.rtcConfiguration(config)
        for peer in peers.values where peer.connection.signalingState != .closed {
            if !peer.connection.setConfiguration(rtc) {
                print("[Voice] setConfiguration refused")
            }
        }
        iceRefresh?.cancel()
        iceRefresh = nil
        guard isActive, let delay = IcePolicy.refreshDelay(config, now: Date()) else { return }
        let item = DispatchWorkItem { [weak self] in
            MainActor.assumeIsolated {
                guard let self, self.isActive else { return }
                Task { @MainActor in _ = await self.iceStore.fetch(username: self.localUsername) }
            }
        }
        iceRefresh = item
        DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: item)
    }

    /// No connection within IcePolicy.connectTimeout counts as a failure (it may never report one).
    private func armConnectTimer(_ socketId: String, _ pc: RTCPeerConnection) {
        connectTimers.removeValue(forKey: socketId)?.cancel()
        let item = DispatchWorkItem { [weak self, weak pc] in
            MainActor.assumeIsolated {
                guard let self, let pc, self.peers[socketId]?.connection === pc else { return }
                self.connectTimers[socketId] = nil
                guard pc.signalingState != .closed, !Self.isUp(pc.iceConnectionState) else { return }
                print("[Voice] connection to \(socketId) not up after \(Int(IcePolicy.connectTimeout)) s")
                self.peerFailed(socketId)
            }
        }
        connectTimers[socketId] = item
        DispatchQueue.main.asyncAfter(deadline: .now() + IcePolicy.connectTimeout, execute: item)
    }

    static func isUp(_ state: RTCIceConnectionState) -> Bool { state == .connected || state == .completed }

    /// From the delegate (on main): connected clears any failure, failed starts recovery.
    func iceStateChanged(_ socketId: String, _ pc: RTCPeerConnection, _ state: RTCIceConnectionState) {
        guard peers[socketId]?.connection === pc else { return }  // a replaced connection
        if Self.isUp(state) {
            connectTimers.removeValue(forKey: socketId)?.cancel()
            restartTimers.removeValue(forKey: socketId)?.cancel()
            recovery.connected(socketId)
            peerInfos[socketId]?.isUnavailable = false
        } else if state == .failed {
            peerFailed(socketId)
        }
    }

    private func peerFailed(_ socketId: String) {
        guard isActive, let peer = peers[socketId] else { return }
        switch recovery.failed(socketId, myId: hooks.socketId() ?? "") {
        case .none:
            break
        case .restartAsOfferer:
            print("[Voice] connection to \(socketId) failed: restarting once")
            let username = peer.username
            Task { @MainActor in
                _ = await self.iceStore.ensure(username: self.localUsername)
                guard self.isActive, self.peers[socketId]?.connection === peer.connection else { return }
                self.closePeer(socketId, keepRecovery: true)
                self.connectToPeer(socketId, username: username, again: true)
            }
        case .waitForRestart:
            print("[Voice] connection to \(socketId) failed: waiting for its restart")
            Task { @MainActor in _ = await self.iceStore.ensure(username: self.localUsername) }
            let item = DispatchWorkItem { [weak self] in
                MainActor.assumeIsolated {
                    guard let self else { return }
                    self.restartTimers[socketId] = nil
                    if self.recovery.waitExpired(socketId) == .markUnavailable { self.markUnavailable(socketId) }
                }
            }
            restartTimers[socketId] = item
            DispatchQueue.main.asyncAfter(deadline: .now() + IcePolicy.restartWait, execute: item)
        case .markUnavailable:
            markUnavailable(socketId)
        }
    }

    /// The call with `socketId` is dead for good, so a voicePeerList naming it makes a new one:
    /// signaled from another socket of this app, or failed, closed or marked unavailable. A
    /// call being set up on this socket is kept.
    private func isStaleCall(_ socketId: String) -> Bool {
        guard let peer = peers[socketId] else { return false }
        if peer.viaSocketId != hooks.socketId() { return true }
        if peerInfos[socketId]?.isUnavailable == true { return true }
        return peer.connection.connectionState == .failed || peer.connection.connectionState == .closed
            || peer.connection.signalingState == .closed
    }

    /// Voice unavailable for this peer: the connection closes, its row stays (marked).
    private func markUnavailable(_ socketId: String) {
        print("[Voice] voice unavailable for \(socketId)")
        connectTimers.removeValue(forKey: socketId)?.cancel()
        if let peer = peers[socketId], peer.connection.signalingState != .closed { peer.connection.close() }
        peerInfos[socketId]?.isUnavailable = true
        if speakingStates[socketId] == true {
            speakingStates[socketId] = false
            speakingPeers.remove(socketId)
            speakingChangedSubject.send((socketId, false))
        }
    }

    private func flushPendingEvents() {
        let offerPeerIds = Set(pendingOffers.map { $0.fromSocketId })
        let bufferedPeers = pendingPeers
        let bufferedOffers = pendingOffers
        let bufferedCandidates = pendingCandidates
        pendingPeers.removeAll()
        pendingOffers.removeAll()
        pendingCandidates.removeAll()

        print("[Voice] Flushing \(bufferedOffers.count) offers, \(bufferedPeers.count) peers")

        for offer in bufferedOffers {
            handleOffer(fromSocketId: offer.fromSocketId, offer: offer.offer, username: offer.username)
            // right after the offer: WebRTC chains each add behind the remote description
            for candidate in bufferedCandidates[offer.fromSocketId] ?? [] {
                handleIceCandidate(fromSocketId: offer.fromSocketId, candidate: candidate)
            }
        }
        for peer in bufferedPeers {
            if !offerPeerIds.contains(peer.socketId) {
                connectToPeer(peer.socketId, username: peer.username)
            }
        }
    }

    // MARK: - Speaking Detection

    /// Starts (or restarts) the poll at the period for `calls` calls (SpeakingPoll: 100 ms up to
    /// 8 calls, 200 ms past 8, so 19 calls cost about what 9 did before).
    private func startSpeakingDetection(calls: Int = 0) {
        speakingTimer?.invalidate()
        let period = SpeakingPoll.interval(calls: calls)
        speakingPollPeriod = period
        speakingTimer = Timer.scheduledTimer(withTimeInterval: period, repeats: true) { [weak self] _ in
            // Scheduled from the main actor, so the timer fires on the main run loop
            MainActor.assumeIsolated {
                self?.pollSpeakingLevels()
            }
        }
    }

    /// Each call's audio level from its own receiver's stats (iOS 1.2.7, the tournament room of
    /// up to 20: `statistics(for: receiver)` returns that receiver's inbound-rtp and what it
    /// references, a few objects, where the whole report has every candidate pair, codec and
    /// transport of the call, ten times a second for each of up to 19 calls), and mine from the
    /// first call's sender (its outbound-rtp and media-source). The period follows the call count.
    private func pollSpeakingLevels() {
        // the mesh's calls plus the SFU session's pulled tracks (one receiver each: one PC with N
        // receivers costs the poll what N calls did, and slows past 8 the same way)
        let sfuReceivers = sfu.pulledReceivers
        let calls = peers.count + sfuReceivers.count
        let period = SpeakingPoll.interval(calls: calls)
        if period != speakingPollPeriod {
            startSpeakingDetection(calls: calls)
        }
        pollSfuLevels(sfuReceivers)
        for (socketId, peer) in peers where !speakingStatsInFlight.contains(socketId) {
            // a call with no live audio transceiver yet (still negotiating): nothing to read
            guard let receiver = Self.audioTransceivers(peer.connection).first?.receiver else { continue }
            speakingStatsInFlight.insert(socketId)
            speakingStatsRequests.receiver += 1
            peer.connection.statistics(for: receiver) { [weak self] report in
                let level = SpeakingPoll.inboundLevel(report.statistics.values.map { ($0.type, $0.values) })
                DispatchQueue.main.async {
                    self?.speakingStatsInFlight.remove(socketId)
                    self?.updateSpeakingState(id: socketId, level: level)
                }
            }
        }

        // My own level: the first call's sender (every call sends the one local track), or the
        // SFU session's published sender
        if let track = localAudioTrack, track.isEnabled {
            if peers.isEmpty, let sender = sfu.localSender, let pc = sfu.pc {
                pollSfuSelf(pc, sender)
                return
            }
            guard !speakingStatsInFlight.contains("self"),
                  let (_, firstPeer) = peers.min(by: { $0.key < $1.key }),
                  let sender = Self.audioTransceivers(firstPeer.connection).first?.sender else { return }
            speakingStatsInFlight.insert("self")
            speakingStatsRequests.sender += 1
            firstPeer.connection.statistics(for: sender) { [weak self] report in
                let level = SpeakingPoll.outboundLevel(report.statistics.values.map { ($0.type, $0.values) })
                DispatchQueue.main.async {
                    self?.speakingStatsInFlight.remove("self")
                    self?.updateSpeakingState(id: "self", level: level)
                }
            }
        } else {
            // Muted — not speaking
            updateSpeakingState(id: "self", level: 0)
        }
    }

    /// Each pulled track's level from its own receiver (the per-receiver path of 1.2.7, one
    /// request in flight each), which also feeds the SFU's downlink stall detector (step 10).
    private func pollSfuLevels(_ receivers: [(username: String, receiver: RTCRtpReceiver)]) {
        guard let pc = sfu.pc else { return }
        sfu.checkStall()
        for (username, receiver) in receivers {
            let id = Self.sfuId(username)
            guard !speakingStatsInFlight.contains(id) else { continue }
            speakingStatsInFlight.insert(id)
            speakingStatsRequests.receiver += 1
            pc.statistics(for: receiver) { [weak self] report in
                let stats = report.statistics.values.map { ($0.type, $0.values) }
                let level = SpeakingPoll.inboundLevel(stats)
                let received = SpeakingPoll.inboundCounters(stats)
                DispatchQueue.main.async {
                    MainActor.assumeIsolated {
                        guard let self else { return }
                        self.speakingStatsInFlight.remove(id)
                        guard self.sfuTracks[id] != nil else { return }
                        if let received {
                            self.sfuInbound[username] = received
                            self.sfu.noteInbound(username, packets: received.packets)
                        }
                        self.updateSpeakingState(id: id, level: level)
                    }
                }
            }
        }
    }

    private func pollSfuSelf(_ pc: RTCPeerConnection, _ sender: RTCRtpSender) {
        guard !speakingStatsInFlight.contains("self") else { return }
        speakingStatsInFlight.insert("self")
        speakingStatsRequests.sender += 1
        pc.statistics(for: sender) { [weak self] report in
            let stats = report.statistics.values.map { ($0.type, $0.values) }
            let level = SpeakingPoll.outboundLevel(stats)
            let sent = SpeakingPoll.outboundBytes(stats)
            DispatchQueue.main.async {
                MainActor.assumeIsolated {
                    guard let self else { return }
                    self.speakingStatsInFlight.remove("self")
                    if let sent { self.sfuBytesSent = sent }
                    self.updateSpeakingState(id: "self", level: level)
                }
            }
        }
    }

    private func updateSpeakingState(id: String, level: Float) {
        // Stats arrive asynchronously; drop results for a peer closed in the meantime
        guard id == "self" || peers[id] != nil || sfuTracks[id] != nil else { return }
        let now = Date()
        if level > Self.speakingThreshold {
            speakingLastActive[id] = now
        }

        let wasSpeaking = speakingStates[id] ?? false
        let lastActive = speakingLastActive[id] ?? .distantPast
        let isSpeaking = now.timeIntervalSince(lastActive) < Self.speakingHoldMs

        if isSpeaking != wasSpeaking {
            speakingStates[id] = isSpeaking

            if id == "self" {
                isSelfSpeaking = isSpeaking
            } else {
                if isSpeaking {
                    speakingPeers.insert(id)
                } else {
                    speakingPeers.remove(id)
                }
            }
            speakingChangedSubject.send((id, isSpeaking))
        }
    }

    // MARK: - Internal (for PeerConnectionDelegate)

    func setRemoteTrack(_ track: RTCAudioTrack, for socketId: String) {
        peers[socketId]?.remoteTrack = track
        // a new track (first connect, a restart, a replacement offer) takes this player's
        // mute, Same room and volume (it arrives off: PeerConnectionDelegate)
        if let info = peerInfos[socketId] {
            track.isEnabled = plays(info)
            track.source.volume = info.volume
        } else {
            // no row yet (createPeerConnection sets both together): Same room still applies
            track.isEnabled = !sameRoom.contains(peers[socketId]?.username ?? "")
        }
    }

    // MARK: - Errors

    enum VoiceError: Error {
        case micPermissionDenied
    }
}

/// The voice panel's per-player volume: 0 to 200% in 5% steps, 100% as sent (web
/// VoiceChatManager.setPeerVolume clamps to the same 0...2).
enum VoiceVolume {
    static let range: ClosedRange<Double> = 0...2
    static let normal: Double = 1
    static let step: Double = 0.05

    static func clamp(_ volume: Double) -> Double {
        guard volume.isFinite else { return normal }
        return min(range.upperBound, max(range.lowerBound, volume))
    }

    /// "100%"
    static func percentText(_ volume: Double) -> String { "\(Int((clamp(volume) * 100).rounded()))%" }
}

// MARK: - RTCPeerConnectionDelegate

private class PeerConnectionDelegate: NSObject, RTCPeerConnectionDelegate {
    weak var manager: VoiceChatManager?
    /// The peer's socket id: changed on the main actor when the call moves to the player's new
    /// socket (`rekeyPeer`), read by WebRTC's callbacks on its signaling thread.
    private let lock = NSLock()
    private var _socketId: String
    var socketId: String {
        get { lock.lock(); defer { lock.unlock() }; return _socketId }
        set { lock.lock(); _socketId = newValue; lock.unlock() }
    }

    init(manager: VoiceChatManager, socketId: String) {
        self.manager = manager
        self._socketId = socketId
    }

    func peerConnection(_ peerConnection: RTCPeerConnection, didChange stateChanged: RTCSignalingState) {
        print("[Voice] Peer \(socketId) signaling: \(stateChanged.rawValue)")
    }

    func peerConnection(_ peerConnection: RTCPeerConnection, didAdd stream: RTCMediaStream) {
        print("[Voice] Peer \(socketId) added stream with \(stream.audioTracks.count) audio tracks")
        if let audioTrack = stream.audioTracks.first {
            // off until the main actor applies this player's mute and Same room
            // (setRemoteTrack): enabled here, a muted or same-room player's every (re)connect
            // played a few milliseconds
            audioTrack.isEnabled = false
            DispatchQueue.main.async { [weak self] in
                guard let self, let manager = self.manager else { return }
                manager.setRemoteTrack(audioTrack, for: self.socketId)
            }
        }
    }

    func peerConnection(_ peerConnection: RTCPeerConnection, didRemove stream: RTCMediaStream) {}

    func peerConnectionShouldNegotiate(_ peerConnection: RTCPeerConnection) {}

    func peerConnection(_ peerConnection: RTCPeerConnection, didChange newState: RTCIceConnectionState) {
        print("[Voice] Peer \(socketId) ICE: \(newState.rawValue)")
        let id = socketId
        DispatchQueue.main.async { [weak self, weak peerConnection] in
            guard let self, let pc = peerConnection else { return }
            self.manager?.iceStateChanged(id, pc, newState)
        }
    }

    func peerConnection(_ peerConnection: RTCPeerConnection, didChange newState: RTCIceGatheringState) {}

    func peerConnection(_ peerConnection: RTCPeerConnection, didGenerate candidate: RTCIceCandidate) {
        // WebRTC calls this on its signaling thread: emit from main like every other voice emit
        let target = socketId
        weak let manager = self.manager
        Task { @MainActor in manager?.sendIceCandidate(target, candidate) }
    }

    func peerConnection(_ peerConnection: RTCPeerConnection, didRemove candidates: [RTCIceCandidate]) {}

    func peerConnection(_ peerConnection: RTCPeerConnection, didOpen dataChannel: RTCDataChannel) {}
}

// MARK: - SfuVoiceOwner

extension VoiceChatManager: SfuVoiceOwner {
    var sfuVoiceRunning: Bool { isActive }
    var sfuVoiceStarting: Bool { startPending }
    var sfuWantsToPublish: Bool { isActive && !isSelfMuted && micGranted }
    var sfuLocalTrack: RTCAudioTrack? { localAudioTrack }

    /// The session's PeerConnection takes the audio session as a call does (iOS 1.2.6: claimed
    /// by the first connection, before its offer or answer can start playout).
    func sfuPeerConnectionOpened() {
        claimAudioSession()
    }

    /// Released a main-queue turn later when no call or SFU PeerConnection is left (a new session
    /// closes the old PeerConnection and opens the next in one turn).
    func sfuPeerConnectionClosed() {
        // a closed PeerConnection may never answer my own level's request: ask again freely
        speakingStatsInFlight.remove("self")
        if peers.isEmpty { scheduleAudioSessionRelease() }
    }

    func sfuTrackPulled(_ username: String, _ track: RTCAudioTrack) {
        let id = Self.sfuId(username)
        sfuTracks[id] = track
        let muted = peerInfos[id]?.isMuted ?? savedMutes[username] ?? false
        let volume = peerInfos[id]?.volume ?? savedVolumes[username] ?? VoiceVolume.normal
        let info = PeerInfo(username: username, isMuted: muted, volume: volume)
        peerInfos[id] = info
        track.isEnabled = plays(info)
        track.source.volume = volume
    }

    func sfuTrackDropped(_ username: String) {
        let id = Self.sfuId(username)
        sfuTracks[id] = nil
        sfuInbound[username] = nil
        speakingStatsInFlight.remove(id)
        speakingLastActive.removeValue(forKey: id)
        if speakingStates.removeValue(forKey: id) == true || speakingPeers.contains(id) {
            speakingPeers.remove(id)
            speakingChangedSubject.send((id, false))
        }
        peerInfos.removeValue(forKey: id)
    }

    func sfuRoomChanged() {
        let names = sfu.memberNames.sorted()
        if names != sfuMemberNames { sfuMemberNames = names }
        let table = sfu.tableGameId
        if table != sfuTableGameId { sfuTableGameId = table }
        let cap: Int? = sfu.isWaiting ? (sfu.waitingCap ?? 0) : nil
        if cap != sfuWaitingCap { sfuWaitingCap = cap }
    }

    /// For tests: a pulled track by username.
    func sfuTrack(_ username: String) -> RTCAudioTrack? { sfuTracks[Self.sfuId(username)] }
}
