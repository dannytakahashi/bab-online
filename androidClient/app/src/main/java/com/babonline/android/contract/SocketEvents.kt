package com.babonline.android.contract

import com.babonline.android.BuildConfig
import org.json.JSONArray
import org.json.JSONObject

/**
 * BAB Online Socket.IO wire event names matching `contract/src/c2s.js` and `contract/src/s2c.js`.
 */
object SocketEvents {
    object Client {
        // Session & Telemetry
        const val CLIENT_HELLO = "clientHello"
        const val RESTORE_SESSION = "restoreSession"
        const val CLIENT_ERROR = "clientError"

        // Auth
        const val SIGN_IN = "signIn"
        const val SIGN_UP = "signUp"
        const val CHANGE_PASSWORD = "changePassword"
        const val DELETE_ACCOUNT = "deleteAccount"

        // Safety
        const val REPORT_USER = "reportUser"
        const val BLOCK_USER = "blockUser"
        const val UNBLOCK_USER = "unblockUser"

        // Main Room
        const val JOIN_MAIN_ROOM = "joinMainRoom"
        const val MAIN_ROOM_CHAT = "mainRoomChat"
        const val CREATE_LOBBY = "createLobby"
        const val JOIN_LOBBY = "joinLobby"
        const val JOIN_AS_SPECTATOR = "joinAsSpectator"

        // Lobby
        const val LEAVE_LOBBY = "leaveLobby"
        const val LOBBY_CHAT = "lobbyChat"
        const val PLAYER_READY = "playerReady"
        const val PLAYER_UNREADY = "playerUnready"
        const val ADD_BOT = "addBot"
        const val REMOVE_BOT = "removeBot"
        const val RELEASE_LOBBY_HOLD = "releaseLobbyHold"
        const val SET_ROTATE_PARTNERS = "setRotatePartners"
        const val LOBBY_RETURN_SEEN = "lobbyReturnSeen"

        // Game
        const val DRAW = "draw"
        const val PLAYER_BID = "playerBid"
        const val PLAY_CARD = "playCard"
        const val CHAT_MESSAGE = "chatMessage"
        const val REJOIN_GAME = "rejoinGame"
        const val FORCE_RESIGN = "forceResign"
        const val WATCH_HAND = "watchHand"
        const val REQUEST_SNAPSHOT = "requestSnapshot"

        // Profile, Stats & Players
        const val GET_LEADERBOARD = "getLeaderboard"
        const val GET_RECORDS = "getRecords"
        const val GET_PROFILE = "getProfile"
        const val GET_PLAYER_PROFILE = "getPlayerProfile"
        const val UPDATE_PROFILE_PIC = "updateProfilePic"
        const val UPLOAD_PROFILE_PIC = "uploadProfilePic"
        const val SEARCH_PLAYERS = "searchPlayers"
        const val PLAYER_CARDS = "playerCards"
        const val GET_GAME_HISTORY = "getGameHistory"
        const val GET_GAME_DETAIL = "getGameDetail"

        // Tournament & Cut for a Buck
        const val CREATE_TOURNAMENT = "createTournament"
        const val JOIN_TOURNAMENT = "joinTournament"
        const val LEAVE_TOURNAMENT = "leaveTournament"
        const val TOURNAMENT_READY = "tournamentReady"
        const val TOURNAMENT_UNREADY = "tournamentUnready"
        const val SET_TOURNAMENT_ROUNDS = "setTournamentRounds"
        const val RENAME_TOURNAMENT = "renameTournament"
        const val BEGIN_TOURNAMENT = "beginTournament"
        const val BEGIN_NEXT_ROUND = "beginNextRound"
        const val TOURNAMENT_CHAT = "tournamentChat"
        const val SPECTATE_TOURNAMENT = "spectateTournament"
        const val SPECTATE_TOURNAMENT_GAME = "spectateTournamentGame"
        const val RETURN_TO_TOURNAMENT = "returnToTournament"
        const val CANCEL_TOURNAMENT = "cancelTournament"
        const val CUT_FOR_A_BUCK_DRAW = "cutForABuckDraw"

        // Voice (P2P WebRTC)
        const val VOICE_OFFER = "voiceOffer"
        const val VOICE_ANSWER = "voiceAnswer"
        const val VOICE_ICE_CANDIDATE = "voiceIceCandidate"
        const val GET_VOICE_ICE_SERVERS = "getVoiceIceServers"

        // Voice: Same room (cap sameRoom; docs/claude/voice.md "Same room")
        const val GET_VOICE_SAME_ROOM = "getVoiceSameRoom"
        const val SET_VOICE_SAME_ROOM = "setVoiceSameRoom"

        // Voice SFU (Cloudflare Calls, tournament room)
        const val SFU_SESSION = "sfuSession"
        const val SFU_PUSH = "sfuPush"
        const val SFU_PULL = "sfuPull"
        const val SFU_RENEGOTIATE = "sfuRenegotiate"
        const val SFU_CLOSE = "sfuClose"
        const val SFU_ICE_RESTART = "sfuIceRestart"
        const val SFU_RESUME = "sfuResume"
        const val SFU_LEAVE = "sfuLeave"

        // Game notifications (push; cap newGamePush)
        const val SET_PUSH_DEVICE = "setPushDevice"
        const val TEST_PUSH = "testPush"

        // Admin
        const val ADMIN_REQUEST = "adminRequest"
    }

    object Server {
        // Auth & System
        const val SIGN_IN_RESPONSE = "signInResponse"
        const val SIGN_UP_RESPONSE = "signUpResponse"
        const val RESTORE_SESSION_RESPONSE = "restoreSessionResponse"
        const val FORCE_LOGOUT = "forceLogout"
        const val SESSION_SUPERSEDED = "sessionSuperseded"
        const val DELETE_ACCOUNT_RESPONSE = "deleteAccountResponse"
        const val CHANGE_PASSWORD_RESPONSE = "changePasswordResponse"
        const val UPDATE_REQUIRED = "updateRequired"
        const val SERVER_SHUTDOWN = "serverShutdown"
        const val SERVER_ERROR = "serverError"

        // Safety
        const val REPORT_USER_RESPONSE = "reportUserResponse"
        const val BLOCK_LIST_UPDATED = "blockListUpdated"

        // Main Room
        const val MAIN_ROOM_JOINED = "mainRoomJoined"
        const val MAIN_ROOM_MESSAGE = "mainRoomMessage"
        const val MAIN_ROOM_PLAYER_JOINED = "mainRoomPlayerJoined"
        const val MAIN_ROOM_PLAYER_LEFT = "mainRoomPlayerLeft"
        const val LOBBIES_UPDATED = "lobbiesUpdated"

        // Lobby
        const val LOBBY_CREATED = "lobbyCreated"
        const val LOBBY_RETURN = "lobbyReturn"
        const val LOBBY_PLAYER_JOINED = "lobbyPlayerJoined"
        const val LOBBY_PLAYER_LEFT = "lobbyPlayerLeft"
        const val PLAYER_READY_UPDATE = "playerReadyUpdate"
        const val LOBBY_MESSAGE = "lobbyMessage"
        const val LEFT_LOBBY = "leftLobby"
        const val ALL_PLAYERS_READY = "allPlayersReady"

        // Game & Draw
        const val START_DRAW = "startDraw"
        const val YOU_DREW = "youDrew"
        const val PLAYER_DREW = "playerDrew"
        const val POSITION_UPDATE = "positionUpdate"
        const val TEAMS_ANNOUNCED = "teamsAnnounced"
        const val CREATE_UI = "createUI"
        const val GAME_START = "gameStart"
        const val BID_RECEIVED = "bidReceived"
        const val DONE_BIDDING = "doneBidding"
        const val UPDATE_TURN = "updateTurn"
        const val RAINBOW = "rainbow"
        const val DESTROY_HANDS = "destroyHands"
        const val CARD_PLAYED = "cardPlayed"
        const val TRICK_COMPLETE = "trickComplete"
        const val HAND_COMPLETE = "handComplete"
        const val GAME_END = "gameEnd"
        const val ABORT_GAME = "abortGame"
        const val LEFT_GAME = "leftGame"
        const val CHAT_MESSAGE = "chatMessage"
        const val GAME_LOG_ENTRY = "gameLogEntry"

        // Presence, Reconnect & Snapshots
        const val REJOIN_SUCCESS = "rejoinSuccess"
        const val RESTORE_PLAYER_STATE = "restorePlayerState"
        const val SPECTATOR_JOINED = "spectatorJoined"
        const val ACTION_REJECTED = "actionRejected"
        const val STATE_SNAPSHOT = "stateSnapshot"
        const val REJOIN_FAILED = "rejoinFailed"
        const val PLAYER_DISCONNECTED = "playerDisconnected"
        const val PLAYER_RECONNECTED = "playerReconnected"
        const val RESIGNATION_AVAILABLE = "resignationAvailable"
        const val PLAYER_RESIGNED = "playerResigned"
        const val PLAYER_LAZY_MODE = "playerLazyMode"
        const val PLAYER_ACTIVE_MODE = "playerActiveMode"
        const val SPECTATORS_UPDATED = "spectatorsUpdated"
        const val BID_CLOCK = "bidClock"
        const val SEAT_LEFT = "seatLeft"
        const val WATCH_HAND_REFUSED = "watchHandRefused"
        const val ASSIST_HINT = "assistHint"
        const val ASSIST_STATE = "assistState"

        // Profile, Stats & Badges
        const val PROFILE_RESPONSE = "profileResponse"
        const val PLAYER_PROFILE_RESPONSE = "playerProfileResponse"
        const val PROFILE_PIC_UPDATE_RESPONSE = "profilePicUpdateResponse"
        const val PROFILE_PIC_UPLOAD_RESPONSE = "profilePicUploadResponse"
        const val SEARCH_PLAYERS_RESPONSE = "searchPlayersResponse"
        const val PLAYER_CARDS_RESPONSE = "playerCardsResponse"
        const val LEADERBOARD_RESPONSE = "leaderboardResponse"
        const val RECORDS_RESPONSE = "recordsResponse"
        const val BADGES_AWARDED = "badgesAwarded"
        const val GAME_HISTORY_RESPONSE = "gameHistoryResponse"
        const val GAME_DETAIL_RESPONSE = "gameDetailResponse"

        // Tournament & Cut for a Buck
        const val TOURNAMENT_CREATED = "tournamentCreated"
        const val TOURNAMENT_JOINED = "tournamentJoined"
        const val TOURNAMENT_PLAYER_JOINED = "tournamentPlayerJoined"
        const val TOURNAMENT_PLAYER_LEFT = "tournamentPlayerLeft"
        const val TOURNAMENT_READY_UPDATE = "tournamentReadyUpdate"
        const val TOURNAMENT_SETTINGS_UPDATED = "tournamentSettingsUpdated"
        const val TOURNAMENT_MESSAGE = "tournamentMessage"
        const val TOURNAMENT_ROUND_START = "tournamentRoundStart"
        const val TOURNAMENT_GAMES = "tournamentGames"
        const val TOURNAMENT_GAME_ASSIGNMENT = "tournamentGameAssignment"
        const val TOURNAMENT_GAME_COMPLETE = "tournamentGameComplete"
        const val TOURNAMENT_ROUND_COMPLETE = "tournamentRoundComplete"
        const val TOURNAMENT_COMPLETE = "tournamentComplete"
        const val TOURNAMENT_LEFT = "tournamentLeft"
        const val TOURNAMENT_CANCELLED = "tournamentCancelled"
        const val CUT_FOR_A_BUCK_START = "cutForABuckStart"
        const val CUT_FOR_A_BUCK_ROUND = "cutForABuckRound"
        const val CUT_FOR_A_BUCK_DREW = "cutForABuckDrew"
        const val CUT_FOR_A_BUCK_LEFT = "cutForABuckLeft"
        const val CUT_FOR_A_BUCK_REVEAL = "cutForABuckReveal"
        const val CUT_FOR_A_BUCK_WINNER = "cutForABuckWinner"

        // Voice (P2P WebRTC)
        const val VOICE_OFFER = "voiceOffer"
        const val VOICE_ANSWER = "voiceAnswer"
        const val VOICE_ICE_CANDIDATE = "voiceIceCandidate"
        const val VOICE_PEER_LIST = "voicePeerList"
        const val VOICE_PEER_JOINED = "voicePeerJoined"
        const val VOICE_PEER_LEFT = "voicePeerLeft"
        const val VOICE_SETTINGS = "voiceSettings"
        const val VOICE_ICE_SERVERS = "voiceIceServers"
        const val TOURNAMENT_VOICE_STATUS = "tournamentVoiceStatus"

        // Voice: Same room (private, unsequenced; cap sameRoom)
        const val VOICE_SAME_ROOM = "voiceSameRoom"
        const val VOICE_SAME_ROOM_HINT = "voiceSameRoomHint"

        // Voice SFU (Cloudflare Calls, tournament room)
        const val SFU_REPLY = "sfuReply"
        const val SFU_ROSTER = "sfuRoster"
        const val SFU_MEMBER = "sfuMember"

        // Game notifications (push; private, unsequenced)
        const val PUSH_DEVICE = "pushDevice"
        const val TEST_PUSH_RESULT = "testPushResult"

        // Admin
        const val ADMIN_RESPONSE = "adminResponse"
    }

    /**
     * Room broadcasts that carry a monotonic `seq` number when broadcast to the game room.
     * Note: some events also have private unsequenced variants (when `seq` is absent, SeqGate passes them directly).
     */
    val SEQ_EVENTS: Set<String> = setOf(
        Server.ABORT_GAME,
        Server.BID_RECEIVED,
        Server.CARD_PLAYED,
        Server.CHAT_MESSAGE,
        Server.CREATE_UI,
        Server.DESTROY_HANDS,
        Server.DONE_BIDDING,
        Server.GAME_END,
        Server.GAME_LOG_ENTRY,
        Server.GAME_START,
        Server.HAND_COMPLETE,
        Server.PLAYER_ACTIVE_MODE,
        Server.PLAYER_DISCONNECTED,
        Server.PLAYER_DREW,
        Server.PLAYER_LAZY_MODE,
        Server.PLAYER_RECONNECTED,
        Server.PLAYER_RESIGNED,
        Server.POSITION_UPDATE,
        Server.RAINBOW,
        Server.RESIGNATION_AVAILABLE,
        Server.SPECTATOR_JOINED,
        Server.START_DRAW,
        Server.TEAMS_ANNOUNCED,
        Server.TRICK_COMPLETE,
        Server.UPDATE_TURN,
        Server.VOICE_PEER_LEFT,
    )

    /**
     * Capabilities advertised by the Android client (matches iOS `ClientHello.caps`).
     */
    val CLIENT_CAPS: List<String> = listOf(
        "avatarUrl",
        "casualSpectators",
        "playAgain",
        "assist",
        "tutorial",
        "shoulderView",
        "tournamentVoice",
        "tournamentPairings",
        "tournamentVoiceStatus",
        "badges",
        "cutForABuck",
        "getYourBid",
        "rotatePartners",
        "sfuVoice",
        "sfuTables",
        "sameRoom",
        "newGamePush",
        "lateJoin",
    )

    fun buildClientHelloPayload(
        version: String = BuildConfig.VERSION_NAME,
        build: String = BuildConfig.VERSION_CODE.toString(),
        caps: List<String> = CLIENT_CAPS,
    ): JSONObject = JSONObject().apply {
        put("client", "android")
        put("version", version)
        put("build", build)
        put("caps", JSONArray(caps))
    }
}
