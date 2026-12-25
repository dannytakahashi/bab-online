import Foundation

/// Who the voice panel lists (the iOS sheet and the Mac popover), in order: the players, then
/// "Watching". A row is a call or a pulled SFU track (its id in `VoiceChatManager.peerInfos`); an
/// SFU member with no track (never unmuted) has only a name, listed for Same room once the server
/// answered. A name on the table's spectator list goes under "Watching" either way.
struct VoicePanelRows: Equatable {
    var players: [String]
    var tracklessPlayers: [String]
    var watchers: [String]
    var tracklessWatchers: [String]

    init(peers: [String: String], trackless: [String], watching: Set<String>) {
        let ids = peers.keys.sorted()
        players = ids.filter { !watching.contains(peers[$0] ?? "") }
        watchers = ids.filter { watching.contains(peers[$0] ?? "") }
        tracklessPlayers = trackless.filter { !watching.contains($0) }.sorted()
        tracklessWatchers = trackless.filter { watching.contains($0) }.sorted()
    }

    var hasWatchers: Bool { !watchers.isEmpty || !tracklessWatchers.isEmpty }
    var count: Int { players.count + tracklessPlayers.count + watchers.count + tracklessWatchers.count }
}

extension VoiceChatManager {
    @MainActor
    func panelRows(watching: Set<String>, sameRoom available: Bool) -> VoicePanelRows {
        VoicePanelRows(peers: peerInfos.mapValues(\.username), trackless: available ? sfuMembersWithoutTrack : [], watching: watching)
    }
}
