#if DEBUG
import Foundation
@preconcurrency import WebRTC

/// Live checks only (`-meshProbeFile <host path>`, a Debug build on a simulator; never in a
/// release): every second the mesh's calls as one JSON object written to that file, for a host
/// script to count the calls per remote player and whether each one receives audio
/// (docs/claude/voice.md "One call per player after a reconnect"). Each call: the socket id it
/// is keyed by, the player, its ICE / connection / signaling state and its receiver's
/// inbound-rtp packets and bytes.
///
/// Same room (docs/claude/voice.md "Same room"): `playback` (each player's remote track: `on`
/// plays, `off` turned down, `-` no track yet; `hand` when I muted the row myself), `sameRoom`
/// (the names VoiceChatManager turns down), `members` / `bootId` / `available` (SameRoomSync),
/// `timeline` (every change of `playback`, sampled every 50 ms, so a blip of one sample shows)
/// and `notices` (every Same room pill and info / error toast text that showed, in order).
@MainActor
enum MeshProbe {
    private static var timer: Timer?
    private static var sampler: Timer?
    private static var lastPlayback = ""
    private static var timeline: [[String: Any]] = []
    private static var notices: [[String: Any]] = []
    private static var lastNotice: Int?
    private static var lastToast: UUID?

    static func startIfAsked(_ manager: VoiceChatManager) {
        guard timer == nil, let path = UserDefaults.standard.string(forKey: "meshProbeFile"), !path.isEmpty else { return }
        timer = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { [weak manager] _ in
            MainActor.assumeIsolated {
                guard let manager else { return }
                write(manager, to: path)
            }
        }
        sampler = Timer.scheduledTimer(withTimeInterval: 0.05, repeats: true) { [weak manager] _ in
            MainActor.assumeIsolated {
                guard let manager else { return }
                sample(manager)
            }
        }
    }

    private static func playbackMap(_ manager: VoiceChatManager) -> [String: String] {
        manager.meshProbePlayback().mapValues { v in
            (v.enabled.map { $0 ? "on" : "off" } ?? "-") + (v.handMuted ? ",hand" : "")
        }
    }

    private static func sample(_ manager: VoiceChatManager) {
        let now = Date().timeIntervalSince1970
        let map = playbackMap(manager)
        let key = map.keys.sorted().map { "\($0)=\(map[$0]!)" }.joined(separator: ";")
        if key != lastPlayback {
            lastPlayback = key
            timeline.append(["t": now, "p": map])
            if timeline.count > 600 { timeline.removeFirst(timeline.count - 600) }
        }
        if let n = SameRoomNotices.shared.current, n.id != lastNotice {
            lastNotice = n.id
            notices.append(["t": now, "kind": "pill", "text": n.text, "primary": n.primary, "secondary": n.secondary ?? ""])
        }
        if let e = SocketService.shared.serverError, e.id != lastToast {
            lastToast = e.id
            notices.append(["t": now, "kind": e.kind == .info ? "info" : "error", "text": e.message])
        }
        if notices.count > 200 { notices.removeFirst(notices.count - 200) }
    }

    private static func write(_ manager: VoiceChatManager, to path: String) {
        let calls = manager.meshProbeCalls()
        let mine = SocketService.shared.socketId ?? "-"
        var rows: [[String: Any]] = []
        let group = DispatchGroup()
        let lock = NSLock()
        for call in calls {
            var row: [String: Any] = [
                "id": call.socketId, "user": call.username,
                "ice": call.connection.iceConnectionState.rawValue,
                "conn": call.connection.connectionState.rawValue,
                "sig": call.connection.signalingState.rawValue,
                "packets": 0, "bytes": 0,
            ]
            guard let receiver = call.connection.transceivers.first(where: { $0.mediaType == .audio })?.receiver,
                  call.connection.signalingState != .closed else {
                lock.lock(); rows.append(row); lock.unlock()
                continue
            }
            group.enter()
            call.connection.statistics(for: receiver) { report in
                if let c = SpeakingPoll.inboundCounters(report.statistics.values.map { ($0.type, $0.values) }) {
                    row["packets"] = c.packets
                    row["bytes"] = c.bytes
                }
                lock.lock(); rows.append(row); lock.unlock()
                group.leave()
            }
        }
        let active = manager.isActive
        let sync = SameRoomSync.shared
        let sameRoom: [String: Any] = ["playback": playbackMap(manager), "sameRoom": manager.sameRoom.sorted(),
                                       "members": sync.members.sorted(), "bootId": sync.state.bootId ?? "",
                                       "available": sync.available, "timeline": timeline, "notices": notices]
        group.notify(queue: .main) {
            let doc = sameRoom.merging(["t": Date().timeIntervalSince1970, "me": mine, "active": active, "calls": rows]) { $1 }
            guard let data = try? JSONSerialization.data(withJSONObject: doc, options: [.sortedKeys]) else { return }
            try? data.write(to: URL(fileURLWithPath: path), options: .atomic)
        }
    }
}
#endif
