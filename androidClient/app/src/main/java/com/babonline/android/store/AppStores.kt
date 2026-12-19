package com.babonline.android.store

import com.babonline.android.model.*
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.flow.asStateFlow
import kotlinx.coroutines.flow.update
import java.util.concurrent.atomic.AtomicLong

data class AuthUiState(
    val username: String? = null,
    val isSignedIn: Boolean = false,
    val isAdmin: Boolean = false,
    val isLoading: Boolean = false,
    val errorMessage: String? = null,
    val restoreRetrying: Boolean = false,
    val passwordResetNotice: String? = null,
    val changePasswordBusy: Boolean = false,
    val changePasswordResult: String? = null,
    val changePasswordSuccess: Boolean? = null,
    val deleteAccountBusy: Boolean = false,
    val deleteAccountError: String? = null,
)

data class MainRoomUiState(
    val lobbies: List<LobbySummary> = emptyList(),
    val inProgressGames: List<InProgressGame> = emptyList(),
    val tournaments: List<TournamentSummary> = emptyList(),
    val onlineCount: Int = 0,
    val onlineUsers: List<String> = emptyList(),
    val messages: List<ChatLine> = emptyList(),
    val draftChat: String = "",
)

data class ToastAction(
    val label: String,
    val onClick: () -> Unit,
)

data class ToastNotice(
    val id: Long,
    val message: String,
    val isError: Boolean = true,
    val action: ToastAction? = null,
    val createdAtMs: Long = System.currentTimeMillis(),
)

data class UpdateRequiredNotice(
    val message: String,
    val url: String,
    val versionCode: Int = com.babonline.android.BuildConfig.VERSION_CODE,
) {
    companion object {
        const val DEFAULT_MESSAGE = "Update required. Please update BAB Online in Google Play."
        const val ALLOWED_URL_PREFIX = "https://play.google.com/store/apps/details?id="
        const val DEFAULT_URL = "${ALLOWED_URL_PREFIX}com.babonline.android"
        const val MAX_MESSAGE_LENGTH = 500

        /**
         * Sanitizes untrusted server `updateRequired` fields (Upgrade Gate rules 2 & 3):
         * - Missing, JSON null, or blank message -> [DEFAULT_MESSAGE]; trimmed, <= 500 chars.
         * - URL accepted ONLY if it starts with [ALLOWED_URL_PREFIX]; otherwise [DEFAULT_URL].
         */
        fun sanitize(
            rawMessage: Any?,
            rawUrl: Any?,
            versionCode: Int = com.babonline.android.BuildConfig.VERSION_CODE,
        ): UpdateRequiredNotice {
            val cleanMessage = (rawMessage as? String)
                ?.trim()
                ?.takeIf { it.isNotEmpty() }
                ?.take(MAX_MESSAGE_LENGTH)
                ?: DEFAULT_MESSAGE
            val cleanUrl = (rawUrl as? String)
                ?.trim()
                ?.takeIf { it.startsWith(ALLOWED_URL_PREFIX) && it.length > ALLOWED_URL_PREFIX.length }
                ?: DEFAULT_URL
            return UpdateRequiredNotice(
                message = cleanMessage,
                url = cleanUrl,
                versionCode = versionCode,
            )
        }
    }
}

data class ConnectionUiState(
    val isConnected: Boolean = false,
    val isSessionReady: Boolean = false,
    val isForegroundProbing: Boolean = false,
    val serverShuttingDown: Boolean = false,
    val justReconnected: Boolean = false,
    val updateRequired: UpdateRequiredNotice? = null,
) {
    val canSendMainRoomActions: Boolean
        get() = isConnected && isSessionReady && !isForegroundProbing
}

data class SafetyUiState(
    val blockedUsers: Set<String> = emptySet(),
    val feedbackMessage: String? = null,
)

data class ProfileUiState(
    val scope: StatsScope = StatsScope.DEFAULT,
    val ownProfile: PlayerProfileData? = null,
    val ownProfileLoading: Boolean = false,
    val ownProfileError: String? = null,
    val viewedProfile: PlayerProfileData? = null,
    val viewedProfileUsername: String? = null,
    val viewedProfileLoading: Boolean = false,
    val viewedProfileError: String? = null,
    val picSaving: Boolean = false,
    val picNotice: String? = null,
    val leaderboard: List<LeaderboardRow> = emptyList(),
    val leaderboardLoading: Boolean = false,
    val leaderboardError: String? = null,
    val leaderboardRateLimited: Boolean = false,
    val records: List<PeriodRecords> = emptyList(),
    val recordsTotalGames: Int? = null,
    val recordsPeriodGames: Map<String, Int> = emptyMap(),
    val recordsLoading: Boolean = false,
    val recordsError: String? = null,
    val recordsRateLimited: Boolean = false,
    val searchQuery: String = "",
    val searchResults: List<PlayerSearchRow> = emptyList(),
    val searchLoading: Boolean = false,
    val searchError: String? = null,
    val searchRateLimited: Boolean = false,
    val onlineCards: Map<String, PlayerSearchRow> = emptyMap(),
)

data class AdminUiState(
    val isOpen: Boolean = false,
    val busyCount: Int = 0,
    val statusLine: String? = null,
    val players: List<AdminPlayerRow> = emptyList(),
    val playersTotal: Int = 0,
    val reports: List<AdminReportRow> = emptyList(),
    val admins: List<AdminPlayerRow> = emptyList(),
    val audit: List<AdminAuditRow> = emptyList(),
    val auditHasMore: Boolean = false,
    val mergePlan: AdminMergePlan? = null,
    val lookalikes: List<List<String>> = emptyList(),
    val resetLink: AdminResetLink? = null,
)

data class VoicePeerUi(
    val socketId: String,
    val username: String,
    val isSpectator: Boolean = false,
    val isSpeaking: Boolean = false,
    val isMuted: Boolean = false,
    val volume: Float = 1.0f,
    val isUnavailable: Boolean = false,
    /** Same room: this person is turned down here as sitting in my physical room (docs/claude/voice.md). */
    val isSameRoom: Boolean = false,
    /** false: their app cannot turn me down (the old-client line); null: not known. */
    val sameRoomCapable: Boolean? = null,
    /** The row shows the Same room button (the server answered for this room and knows this person). */
    val sameRoomButton: Boolean = false,
)

data class VoiceUiState(
    val isActive: Boolean = false,
    val isSelfMuted: Boolean = true,
    val isListenOnly: Boolean = false,
    val isSelfSpeaking: Boolean = false,
    val isFocusLost: Boolean = false,
    val peers: List<VoicePeerUi> = emptyList(),
    val voiceFullNotice: String? = null,
    val voiceFullHint: String? = null,
    val tournamentSfuNotice: String? = null,
    /** A voiceSameRoom came for this room: the panel's rows get the Same room button. */
    val sameRoomAvailable: Boolean = false,
) {
    val anySpectatorSpeaking: Boolean get() = peers.any { it.isSpectator && it.isSpeaking }
}

/** A button on a Same room notice. */
data class SameRoomNoticeAction(
    val label: String,
    val primary: Boolean = false,
    val onClick: () -> Unit,
)

/**
 * Same room's two-button pill (the note "Mom marked you as in the same room." [Undo], the hint "You and Dad look
 * like you're on the same Wi-Fi. Sitting together?" [Same room] [No thanks]): global, one at a time, the rest
 * queued; it hides by itself after [durationMs] ([onTimeout] runs then) or after one of its buttons.
 */
data class SameRoomNotice(
    val id: Long,
    val key: String,
    val text: String,
    val actions: List<SameRoomNoticeAction>,
    val durationMs: Long = NOTE_MS,
    val onTimeout: (() -> Unit)? = null,
) {
    companion object {
        const val NOTE_MS = 10_000L
        const val HINT_MS = 30_000L
    }
}

data class SoundPrefsState(
    val soundEnabled: Boolean = true,
    val volume: Float = 0.35f,
    val vibrateOnTurn: Boolean = true,
)

data class PushUiState(
    val isAvailable: Boolean = false,
    val enabled: Boolean = false,
    val busy: Boolean = false,
    val permissionDenied: Boolean = false,
    val currentToken: String? = null,
    val lastRegisteredToken: String? = null,
    val lastAckOn: Boolean? = null,
    val serverCanTest: Boolean = false,
    val testBusy: Boolean = false,
    val testResultMessage: String? = null,
    val testResultIsSent: Boolean = false,
    val testResultNeedsSettings: Boolean = false,
    val testResultSeq: Long = 0L,
)

/**
 * Central state holder for the entire BAB Online Android app.
 */
class BabAppStore {
    private val toastIdGen = AtomicLong(1L)

    private val _screen = MutableStateFlow(AppScreen.SIGN_IN)
    val screen: StateFlow<AppScreen> = _screen.asStateFlow()

    private val _auth = MutableStateFlow(AuthUiState())
    val auth: StateFlow<AuthUiState> = _auth.asStateFlow()

    private val _connection = MutableStateFlow(ConnectionUiState())
    val connection: StateFlow<ConnectionUiState> = _connection.asStateFlow()

    private val _mainRoom = MutableStateFlow(MainRoomUiState())
    val mainRoom: StateFlow<MainRoomUiState> = _mainRoom.asStateFlow()

    private val _lobby = MutableStateFlow(LobbyState())
    val lobby: StateFlow<LobbyState> = _lobby.asStateFlow()

    private val _tournament = MutableStateFlow(TournamentState())
    val tournament: StateFlow<TournamentState> = _tournament.asStateFlow()

    private val _table = MutableStateFlow(TableState())
    val table: StateFlow<TableState> = _table.asStateFlow()

    private val _safety = MutableStateFlow(SafetyUiState())
    val safety: StateFlow<SafetyUiState> = _safety.asStateFlow()

    private val _profile = MutableStateFlow(ProfileUiState())
    val profile: StateFlow<ProfileUiState> = _profile.asStateFlow()

    private val _admin = MutableStateFlow(AdminUiState())
    val admin: StateFlow<AdminUiState> = _admin.asStateFlow()

    private val _voice = MutableStateFlow(VoiceUiState())
    val voice: StateFlow<VoiceUiState> = _voice.asStateFlow()

    val gameHistory = GameHistoryStore()

    private val _soundPrefs = MutableStateFlow(SoundPrefsState())
    val soundPrefs: StateFlow<SoundPrefsState> = _soundPrefs.asStateFlow()

    private val _push = MutableStateFlow(PushUiState())
    val push: StateFlow<PushUiState> = _push.asStateFlow()

    private val _toast = MutableStateFlow<ToastNotice?>(null)
    val toast: StateFlow<ToastNotice?> = _toast.asStateFlow()

    private val _badgeQueue = MutableStateFlow<List<List<EarnedBadge>>>(emptyList())
    val badgeQueue: StateFlow<List<List<EarnedBadge>>> = _badgeQueue.asStateFlow()
    private val seenBadgeIds = mutableSetOf<String>()

    private val _sameRoomNotices = MutableStateFlow<List<SameRoomNotice>>(emptyList())

    /** Same room's notices: the first shows (GlobalFloatingOverlays), the rest wait. */
    val sameRoomNotices: StateFlow<List<SameRoomNotice>> = _sameRoomNotices.asStateFlow()

    private val _restartAlert = MutableStateFlow<String?>(null)
    val restartAlert: StateFlow<String?> = _restartAlert.asStateFlow()

    fun setScreen(next: AppScreen) {
        if (_screen.value != next) {
            if (next != AppScreen.MAIN_ROOM && _admin.value.isOpen) {
                _admin.update { it.copy(isOpen = false) }
            }
            if (next == AppScreen.GAME || next == AppScreen.SIGN_IN || next == AppScreen.REGISTER) {
                _profile.update {
                    it.copy(
                        viewedProfileUsername = null,
                        viewedProfile = null,
                        viewedProfileLoading = false,
                        viewedProfileError = null,
                    )
                }
            }
            _screen.value = next
        }
    }

    fun updateAuth(transform: (AuthUiState) -> AuthUiState) = _auth.update(transform)
    fun updateConnection(transform: (ConnectionUiState) -> ConnectionUiState) = _connection.update(transform)
    fun updateMainRoom(transform: (MainRoomUiState) -> MainRoomUiState) = _mainRoom.update(transform)
    fun updateLobby(transform: (LobbyState) -> LobbyState) = _lobby.update(transform)
    fun updateTournament(transform: (TournamentState) -> TournamentState) = _tournament.update(transform)
    fun updateTable(transform: (TableState) -> TableState) = _table.update(transform)
    fun updateSafety(transform: (SafetyUiState) -> SafetyUiState) = _safety.update(transform)
    fun updateProfile(transform: (ProfileUiState) -> ProfileUiState) = _profile.update(transform)
    fun updateAdmin(transform: (AdminUiState) -> AdminUiState) = _admin.update(transform)
    fun updateVoice(transform: (VoiceUiState) -> VoiceUiState) = _voice.update(transform)
    fun updateSoundPrefs(transform: (SoundPrefsState) -> SoundPrefsState) = _soundPrefs.update(transform)
    fun updatePush(transform: (PushUiState) -> PushUiState) = _push.update(transform)

    fun showToast(message: String, isError: Boolean = true, action: ToastAction? = null) {
        if (_connection.value.updateRequired != null) return
        _toast.value = ToastNotice(id = toastIdGen.getAndIncrement(), message = message, isError = isError, action = action)
    }

    fun clearToast(id: Long? = null) {
        if (id == null || _toast.value?.id == id) {
            _toast.value = null
        }
    }

    fun enqueueBadges(badges: List<EarnedBadge>) {
        if (_connection.value.updateRequired != null) return
        val fresh = badges.filter { seenBadgeIds.add(it.id) }
        if (fresh.isEmpty()) return
        _badgeQueue.update { q -> (q + listOf(fresh)).take(8) }
    }

    fun dismissCurrentBadgeToast() {
        _badgeQueue.update { q -> if (q.isEmpty()) q else q.drop(1) }
    }

    /** Queue a Same room notice (never under the update screen). */
    fun showSameRoomNotice(
        key: String,
        text: String,
        actions: List<SameRoomNoticeAction>,
        durationMs: Long = SameRoomNotice.NOTE_MS,
        onTimeout: (() -> Unit)? = null,
    ) {
        if (_connection.value.updateRequired != null) return
        val notice = SameRoomNotice(toastIdGen.getAndIncrement(), key, text, actions, durationMs, onTimeout)
        _sameRoomNotices.update { q -> (q + notice).takeLast(8) }
    }

    /** Drop the notices (shown and queued) a predicate picks; no onTimeout. */
    fun dropSameRoomNotices(pick: (SameRoomNotice) -> Boolean = { true }) {
        _sameRoomNotices.update { q -> q.filterNot(pick) }
    }

    /** One of the notice's buttons: the notice goes, then its action runs once. */
    fun pressSameRoomNotice(id: Long, actionIndex: Int) {
        val notice = _sameRoomNotices.value.firstOrNull { it.id == id } ?: return
        _sameRoomNotices.update { q -> q.filterNot { it.id == id } }
        notice.actions.getOrNull(actionIndex)?.onClick?.invoke()
    }

    /** The shown notice's time ran out: it goes, and its onTimeout runs. */
    fun expireSameRoomNotice(id: Long) {
        val notice = _sameRoomNotices.value.firstOrNull { it.id == id } ?: return
        _sameRoomNotices.update { q -> q.filterNot { it.id == id } }
        notice.onTimeout?.invoke()
    }

    fun setRestartAlert(message: String?) {
        if (message != null && _connection.value.updateRequired != null) return
        _restartAlert.value = message
    }

    /** Clears all non-update alerts, banners, toasts, and queued prompts (Upgrade Gate rule 10). */
    fun clearNonUpdateAlerts() {
        _toast.value = null
        _badgeQueue.value = emptyList()
        _sameRoomNotices.value = emptyList()
        _restartAlert.value = null
        _safety.update { it.copy(feedbackMessage = null) }
        _auth.update { it.copy(isLoading = false, errorMessage = null, passwordResetNotice = null, restoreRetrying = false) }
    }

    fun resetForSignOut() {
        _auth.value = AuthUiState()
        _lobby.value = LobbyState()
        _tournament.value = TournamentState()
        _table.value = TableState()
        _safety.value = SafetyUiState()
        _admin.value = AdminUiState()
        _profile.update {
            it.copy(
                ownProfile = null,
                ownProfileLoading = false,
                viewedProfile = null,
                viewedProfileUsername = null,
                viewedProfileLoading = false,
                viewedProfileError = null,
                picSaving = false,
                picNotice = null,
                searchQuery = "",
                searchResults = emptyList(),
                searchLoading = false,
                searchError = null,
                searchRateLimited = false,
            )
        }
        _voice.value = VoiceUiState()
        _sameRoomNotices.value = emptyList()
        gameHistory.close()
        _screen.value = AppScreen.SIGN_IN
    }
}
