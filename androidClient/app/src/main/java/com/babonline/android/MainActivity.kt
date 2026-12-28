package com.babonline.android

import android.Manifest
import android.content.Intent
import android.net.Uri
import android.os.Build
import android.os.Bundle
import androidx.activity.ComponentActivity
import androidx.activity.SystemBarStyle
import androidx.activity.compose.setContent
import androidx.activity.enableEdgeToEdge
import androidx.activity.result.PickVisualMediaRequest
import androidx.activity.result.contract.ActivityResultContracts
import androidx.compose.animation.Crossfade
import androidx.compose.animation.core.tween
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.material3.AlertDialog
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.runtime.*
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.ui.ExperimentalComposeUiApi
import androidx.compose.ui.Modifier
import androidx.compose.ui.focus.focusProperties
import androidx.compose.ui.platform.LocalLayoutDirection
import androidx.compose.ui.platform.LocalSoftwareKeyboardController
import androidx.compose.ui.semantics.clearAndSetSemantics
import androidx.compose.ui.unit.LayoutDirection
import com.babonline.android.model.GamePhase
import com.babonline.android.network.ServerConfig
import com.babonline.android.network.SocketService
import com.babonline.android.platform.AvatarHelper
import com.babonline.android.platform.CredentialStore
import com.babonline.android.platform.HapticManager
import com.babonline.android.platform.SoundManager
import com.babonline.android.push.NewGameTapRouter
import com.babonline.android.push.PushConfig
import com.babonline.android.store.AppScreen
import com.babonline.android.store.BabAppStore
import com.babonline.android.table.CardBitmapCache
import com.babonline.android.theme.BabPalette
import com.babonline.android.theme.BabTheme
import com.babonline.android.ui.admin.AdminPanelSheet
import com.babonline.android.ui.auth.RegisterScreen
import com.babonline.android.ui.auth.SignInScreen
import com.babonline.android.ui.components.BabSplashOverlay
import com.babonline.android.ui.components.BlockConfirmDialog
import com.babonline.android.ui.components.GlobalFloatingOverlays
import com.babonline.android.ui.components.ReportUserDialog
import com.babonline.android.ui.components.UpdateRequiredScreen
import com.babonline.android.ui.game.GameScreen
import com.babonline.android.ui.game.VoicePanelSheet
import com.babonline.android.ui.lobby.GameLobbyScreen
import com.babonline.android.ui.mainroom.MainRoomScreen
import com.babonline.android.ui.profile.GameHistorySheet
import com.babonline.android.ui.profile.PlayerProfileSheet
import com.babonline.android.ui.profile.PlayersSheet
import com.babonline.android.ui.profile.SettingsScreen
import com.babonline.android.ui.profile.StatsSheet
import com.babonline.android.ui.tournament.TournamentLobbyScreen
import com.babonline.android.voice.VoiceChatManager
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext

class MainActivity : ComponentActivity() {
    private val app: BabApplication get() = application as BabApplication
    private lateinit var store: BabAppStore
    private lateinit var credentials: CredentialStore
    private lateinit var sound: SoundManager
    private lateinit var haptics: HapticManager
    private lateinit var socketService: SocketService
    private lateinit var voiceManager: VoiceChatManager

    private val micPermLauncher = registerForActivityResult(ActivityResultContracts.RequestPermission()) { granted ->
        // Delivered under the update screen too: voice was shut down, so it only stops waiting for the answer.
        voiceManager.onMicPermissionResult(granted)
    }

    private val notificationPermLauncher = registerForActivityResult(ActivityResultContracts.RequestPermission()) { granted ->
        if (store.connection.value.updateRequired != null) return@registerForActivityResult
        if (granted && PushConfig.hasNotificationPermission(applicationContext)) {
            app.pushController.enableAfterPermissionGranted()
        } else {
            app.pushController.onPermissionDenied()
        }
    }

    private val photoPickerLauncher = registerForActivityResult(ActivityResultContracts.PickVisualMedia()) { uri ->
        if (store.connection.value.updateRequired != null) return@registerForActivityResult
        if (uri != null) {
            app.appScope.launch {
                store.updateProfile { it.copy(picSaving = true, picNotice = "Processing photo…") }
                val dataUrl = withContext(Dispatchers.Default) {
                    AvatarHelper.encodeCustomProfilePic(applicationContext, uri)
                }
                if (dataUrl != null) {
                    socketService.uploadCustomAvatar(dataUrl)
                } else {
                    store.updateProfile { it.copy(picSaving = false, picNotice = "Could not process selected photo.") }
                }
            }
        }
    }

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        enableEdgeToEdge(
            statusBarStyle = SystemBarStyle.dark(android.graphics.Color.TRANSPARENT),
            navigationBarStyle = SystemBarStyle.dark(android.graphics.Color.TRANSPARENT),
        )

        // Debug serverURL launch extra (e.g. `adb shell am start ... --es serverURL http://10.0.2.2:3000`)
        var urlChanged = false
        if (BuildConfig.DEBUG) {
            intent?.getStringExtra("serverURL")?.takeIf { it.isNotBlank() }?.let {
                if (ServerConfig.overrideUrl != it) {
                    ServerConfig.overrideUrl = it
                    urlChanged = true
                }
            }
        }
        val skipSplash = BuildConfig.DEBUG && intent?.getBooleanExtra("skipSplash", false) == true

        store = app.store
        credentials = app.credentials
        sound = app.sound
        haptics = app.haptics
        socketService = app.socketService
        voiceManager = app.voiceManager
        app.attachMicPermissionRequester(this) {
            val mayAsk = store.connection.value.updateRequired == null
            if (mayAsk) micPermLauncher.launch(Manifest.permission.RECORD_AUDIO)
            mayAsk
        }
        app.attachNotificationPermissionRequester(this) {
            val mayAsk = store.connection.value.updateRequired == null && Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU
            if (mayAsk) notificationPermLauncher.launch(Manifest.permission.POST_NOTIFICATIONS)
            mayAsk
        }
        if (BuildConfig.DEBUG) {
            intent?.getStringExtra("pushToken")?.takeIf { it.isNotBlank() }?.let {
                app.setDebugPushTokenOverride(it)
            }
        }
        app.ensureConnected(forceNewServerUrl = urlChanged)
        if (savedInstanceState == null) {
            handleLaunchNotificationIntent(intent)
        }

        val savedUsername = credentials.loadSavedUsername().orEmpty()

        setContent {
            CompositionLocalProvider(LocalLayoutDirection provides LayoutDirection.Ltr) {
                BabTheme {
                    BabAppRoot(
                        store = store,
                        socketService = socketService,
                        voiceManager = voiceManager,
                        sound = sound,
                        haptics = haptics,
                        credentials = credentials,
                        initialUsername = savedUsername,
                        skipSplash = skipSplash,
                        onPickPhoto = {
                            if (store.connection.value.updateRequired == null) {
                                photoPickerLauncher.launch(PickVisualMediaRequest(ActivityResultContracts.PickVisualMedia.ImageOnly))
                            }
                        },
                        onToggleNewGamePush = { turnOn -> app.onToggleNewGamePush(turnOn) },
                        onSendTestNotification = { app.pushController.sendTestNotification() },
                        onOpenNotificationSettings = { openNotificationSettings() },
                        onOpenStoreForUpdate = { safeUrl -> openStoreForUpdate(safeUrl) },
                        pushAskShows = app.pushAskController.shows,
                        onPushAskTurnOn = { app.pushAskController.onTurnOn() },
                        onPushAskNotNow = { app.pushAskController.onNotNow() },
                        onGameResultsShown = { app.pushAskController.onGameResultsShown() },
                        onMainRoomListObserved = { inMainRoom, isSessionReady, isListEmpty ->
                            app.pushAskController.onMainRoomListObserved(inMainRoom, isSessionReady, isListEmpty)
                        },
                    )
                }
            }
        }
    }

    /**
     * Upgrade Gate rule 2: open Google Play via `market://details?id=<packageName>` (`com.android.vending`) first,
     * then fall back to the allowlisted https Play URL in a browser, returning `false` if neither is available
     * so [UpdateRequiredScreen] displays the link as selectable text.
     */
    private fun openStoreForUpdate(safeUrl: String): Boolean {
        val marketIntent = Intent(Intent.ACTION_VIEW, Uri.parse("market://details?id=$packageName")).apply {
            setPackage("com.android.vending")
        }
        if (runCatching { startActivity(marketIntent) }.isSuccess) return true
        val webIntent = Intent(Intent.ACTION_VIEW, Uri.parse(safeUrl))
        return runCatching { startActivity(webIntent) }.isSuccess
    }

    private fun openNotificationSettings() {
        val primary = PushConfig.buildNotificationSettingsIntent(packageName)
        if (runCatching { startActivity(primary) }.isFailure) {
            runCatching { startActivity(PushConfig.buildAppDetailsFallbackIntent(packageName)) }
        }
    }

    private fun handleLaunchNotificationIntent(launchIntent: Intent?) {
        if (launchIntent == null) return
        if ((launchIntent.flags and Intent.FLAG_ACTIVITY_LAUNCHED_FROM_HISTORY) != 0) return
        val kind = launchIntent.getStringExtra(NewGameTapRouter.EXTRA_KIND)
        if (kind == NewGameTapRouter.KIND_TEST) {
            // Test notification taps only open the app (never join a lobby).
            launchIntent.removeExtra(NewGameTapRouter.EXTRA_KIND)
            return
        }
        val lobbyId = launchIntent.getStringExtra(NewGameTapRouter.EXTRA_LOBBY_ID)
        val host = launchIntent.getStringExtra(NewGameTapRouter.EXTRA_HOST)
        if (socketService.onNewGameNotificationTap(kind, lobbyId, host)) {
            launchIntent.removeExtra(NewGameTapRouter.EXTRA_KIND)
            launchIntent.removeExtra(NewGameTapRouter.EXTRA_LOBBY_ID)
            launchIntent.removeExtra(NewGameTapRouter.EXTRA_HOST)
        }
    }

    override fun onResume() {
        super.onResume()
        app.pushController.refreshAvailabilityAndPermission()
    }

    override fun onNewIntent(intent: Intent) {
        super.onNewIntent(intent)
        setIntent(intent)
        if (BuildConfig.DEBUG) {
            intent.getStringExtra("serverURL")?.takeIf { it.isNotBlank() }?.let { url ->
                if (ServerConfig.overrideUrl != url) {
                    ServerConfig.overrideUrl = url
                    app.ensureConnected(forceNewServerUrl = true)
                }
            }
            intent.getStringExtra("pushToken")?.takeIf { it.isNotBlank() }?.let {
                app.setDebugPushTokenOverride(it)
            }
        }
        handleLaunchNotificationIntent(intent)
    }

    override fun onDestroy() {
        app.detachMicPermissionRequester(this)
        app.detachNotificationPermissionRequester(this)
        if (isFinishing && !isChangingConfigurations) {
            app.voiceManager.sfu.leave("activity finishing")
        }
        super.onDestroy()
    }
}

@OptIn(ExperimentalComposeUiApi::class)
@Composable
private fun BabAppRoot(
    store: BabAppStore,
    socketService: SocketService,
    voiceManager: VoiceChatManager,
    sound: SoundManager,
    haptics: HapticManager,
    credentials: CredentialStore,
    initialUsername: String,
    skipSplash: Boolean,
    onPickPhoto: () -> Unit,
    onToggleNewGamePush: (Boolean) -> Unit,
    onSendTestNotification: () -> Unit,
    onOpenNotificationSettings: () -> Unit,
    onOpenStoreForUpdate: (String) -> Boolean,
    pushAskShows: kotlinx.coroutines.flow.StateFlow<Boolean>,
    onPushAskTurnOn: () -> Unit,
    onPushAskNotNow: () -> Unit,
    onGameResultsShown: () -> Unit,
    onMainRoomListObserved: (inMainRoom: Boolean, isSessionReady: Boolean, isListEmpty: Boolean) -> Unit,
) {
    val screen by store.screen.collectAsState()
    val auth by store.auth.collectAsState()
    val connection by store.connection.collectAsState()
    val mainRoom by store.mainRoom.collectAsState()
    val lobby by store.lobby.collectAsState()
    val tournament by store.tournament.collectAsState()
    val table by store.table.collectAsState()
    val safety by store.safety.collectAsState()
    val profile by store.profile.collectAsState()
    val admin by store.admin.collectAsState()
    val voice by store.voice.collectAsState()
    val soundPrefs by store.soundPrefs.collectAsState()
    val pushState by store.push.collectAsState()
    val showPushAsk by pushAskShows.collectAsState()
    val gameHistory by store.gameHistory.state.collectAsState()
    val toast by store.toast.collectAsState()
    val badgeQueue by store.badgeQueue.collectAsState()
    val sameRoomNotices by store.sameRoomNotices.collectAsState()
    val restartAlert by store.restartAlert.collectAsState()

    var splashDone by remember { mutableStateOf(skipSplash) }
    var statsSheetOpen by remember { mutableStateOf(false) }
    var playersSheetOpen by remember { mutableStateOf(false) }
    var settingsSheetOpen by rememberSaveable { mutableStateOf(false) }
    var gameHistorySheetOpen by remember { mutableStateOf(false) }
    var voicePanelOpen by remember { mutableStateOf(false) }
    var reportTarget by remember { mutableStateOf<Pair<String, String?>?>(null) }
    var blockTarget by remember { mutableStateOf<String?>(null) }

    // Prewarm procedural 4-color card deck off main thread once entering a game/lobby;
    // dismiss modal sheets whenever entering GAME or signing out (e.g., Delete Account / forceLogout).
    LaunchedEffect(screen, auth.isSignedIn) {
        if (screen == AppScreen.GAME ||
            screen == AppScreen.GAME_LOBBY ||
            screen == AppScreen.TOURNAMENT_LOBBY ||
            !auth.isSignedIn
        ) {
            statsSheetOpen = false
            playersSheetOpen = false
            settingsSheetOpen = false
            voicePanelOpen = false
            reportTarget = null
            blockTarget = null
            if (gameHistorySheetOpen) {
                gameHistorySheetOpen = false
                store.gameHistory.close()
            }
        }
        // Last: it suspends until the deck is drawn, and the sheets must close at once
        if (screen == AppScreen.GAME_LOBBY || screen == AppScreen.TOURNAMENT_LOBBY || screen == AppScreen.GAME) {
            CardBitmapCache.prewarmAll()
        }
    }

    val keyboardController = LocalSoftwareKeyboardController.current

    // Upgrade Gate rules 1 & 10: when updateRequired is set, close IME and reset every sheet/dialog
    // so nothing shows over or comes back after the update screen.
    val isUpdateGated = connection.updateRequired != null
    LaunchedEffect(isUpdateGated) {
        if (isUpdateGated) {
            keyboardController?.hide()
            statsSheetOpen = false
            playersSheetOpen = false
            settingsSheetOpen = false
            voicePanelOpen = false
            reportTarget = null
            blockTarget = null
            if (gameHistorySheetOpen) {
                gameHistorySheetOpen = false
                store.gameHistory.close()
            }
            store.updateAdmin { it.copy(isOpen = false) }
            store.updateProfile { it.copy(viewedProfileUsername = null, viewedProfileError = null) }
            store.clearNonUpdateAlerts()
        }
    }

    val gameResultsShowing = !isUpdateGated && screen == AppScreen.GAME && table.phase == GamePhase.ENDED && table.gameEnd != null
    LaunchedEffect(gameResultsShowing) {
        if (gameResultsShowing) {
            onGameResultsShown()
        }
    }

    val inMainRoom = !isUpdateGated && screen == AppScreen.MAIN_ROOM
    val mainRoomEmpty = mainRoom.lobbies.isEmpty() && mainRoom.inProgressGames.isEmpty() && mainRoom.tournaments.isEmpty()
    LaunchedEffect(
        inMainRoom,
        connection.isSessionReady,
        mainRoom.lobbies,
        mainRoom.inProgressGames,
        mainRoom.tournaments,
    ) {
        onMainRoomListObserved(inMainRoom, connection.isSessionReady, mainRoomEmpty)
    }

    // Upgrade Gate rule 1: compose ONLY the full-screen opaque UpdateRequiredScreen (no Crossfade,
    // sheets, dialogs, splash, or competing BackHandlers behind or above it).
    connection.updateRequired?.let { req ->
        UpdateRequiredScreen(
            req = req,
            onOpenStore = { onOpenStoreForUpdate(req.url) },
        )
        return
    }

    Box(modifier = Modifier.fillMaxSize()) {
        Crossfade(
            targetState = screen,
            animationSpec = tween(260),
            label = "screenSwap",
            // Clear all descendant semantics & block hardware-keyboard focus behind full-screen Settings or Game History sheet (r4-ui-3, r6-rest-2).
            modifier = if (settingsSheetOpen || gameHistorySheetOpen) {
                Modifier
                    .clearAndSetSemantics {}
                    .focusProperties {
                        canFocus = false
                        onEnter = { cancelFocusChange() }
                    }
            } else {
                Modifier
            },
        ) { currentScreen ->
            when (currentScreen) {
                AppScreen.SIGN_IN -> SignInScreen(
                    auth = auth,
                    isConnected = connection.isConnected,
                    initialUsername = initialUsername,
                    onSignIn = { u, p -> socketService.signIn(u, p) },
                    onGoToRegister = {
                        store.updateAuth { it.copy(errorMessage = null) }
                        store.setScreen(AppScreen.REGISTER)
                    },
                )

                AppScreen.REGISTER -> RegisterScreen(
                    auth = auth,
                    isConnected = connection.isConnected,
                    onRegister = { u, p -> socketService.signUp(u, p) },
                    onBackToSignIn = {
                        store.updateAuth { it.copy(errorMessage = null) }
                        store.setScreen(AppScreen.SIGN_IN)
                    },
                )

                AppScreen.MAIN_ROOM -> MainRoomScreen(
                    state = mainRoom,
                    myUsername = auth.username,
                    isAdmin = auth.isAdmin,
                    canSendActions = connection.canSendMainRoomActions,
                    blockedUsers = safety.blockedUsers,
                    showPushAsk = showPushAsk,
                    onPushAskTurnOn = onPushAskTurnOn,
                    onPushAskNotNow = onPushAskNotNow,
                    onCreateLobby = { mode -> socketService.createLobby(mode = mode) },
                    onCreateTournament = { socketService.createTournament() },
                    onJoinLobby = { socketService.joinLobby(it) },
                    onSpectateGame = { socketService.joinAsSpectator(it) },
                    onJoinTournament = { socketService.joinTournament(it, seat = true) },
                    onSpectateTournament = { socketService.spectateTournament(it) },
                    onSendChat = { socketService.sendMainRoomChat(it) },
                    onDraftChange = { d -> store.updateMainRoom { it.copy(draftChat = d) } },
                    onOpenStats = {
                        statsSheetOpen = true
                        socketService.fetchLeaderboard()
                        socketService.fetchRecords()
                    },
                    onOpenPlayers = {
                        playersSheetOpen = true
                        socketService.fetchPlayerCards(mainRoom.onlineUsers)
                    },
                    onOpenSettings = {
                        settingsSheetOpen = true
                        socketService.fetchOwnProfile()
                    },
                    onOpenAdmin = { store.updateAdmin { it.copy(isOpen = true) } },
                    onInspectUser = { socketService.fetchPlayerProfile(it) },
                    onReportUser = { u, ctx -> reportTarget = u to ctx },
                    onBlockUser = { blockTarget = it },
                )

                AppScreen.GAME_LOBBY -> GameLobbyScreen(
                    lobby = lobby,
                    myUsername = auth.username,
                    canSendActions = connection.canSendMainRoomActions,
                    blockedUsers = safety.blockedUsers,
                    voice = voice,
                    onLeave = { socketService.leaveLobby() },
                    onToggleReady = { socketService.setLobbyReady(it) },
                    onAddBot = { socketService.addBot() },
                    onRemoveBot = { socketService.removeBot(it) },
                    onReleaseHold = { socketService.releaseLobbyHold(it) },
                    onToggleRotatePartners = { socketService.setRotatePartners(it) },
                    onSendChat = { socketService.sendLobbyChat(it) },
                    onToggleVoiceMute = { voiceManager.toggleSelfMute() },
                    onOpenVoicePanel = { voicePanelOpen = true },
                    onInspectUser = { socketService.fetchPlayerProfile(it) },
                    onReportUser = { u, ctx -> reportTarget = u to ctx },
                    onBlockUser = { blockTarget = it },
                )

                AppScreen.TOURNAMENT_LOBBY -> TournamentLobbyScreen(
                    tournament = tournament,
                    myUsername = auth.username,
                    canSendActions = connection.canSendMainRoomActions,
                    blockedUsers = safety.blockedUsers,
                    voice = voice,
                    onLeave = { socketService.leaveTournament() },
                    onCancelTournament = { socketService.cancelTournament() },
                    onToggleReady = { socketService.setTournamentReady(it) },
                    onSetRounds = { socketService.setTournamentRounds(it) },
                    onRename = { socketService.renameTournament(it) },
                    onBegin = { socketService.beginTournament() },
                    onBeginNextRound = { socketService.beginNextRound() },
                    onJoinTournament = {
                        val tid = tournament.tournamentId
                        if (!tid.isNullOrEmpty()) socketService.joinTournament(tid, seat = true)
                    },
                    onSpectateGame = { socketService.spectateTournamentGame(it) },
                    onCutDraw = { r, slot -> socketService.cutForABuckDraw(r, slot) },
                    onSendChat = { socketService.sendTournamentChat(it) },
                    onToggleVoiceMute = { voiceManager.toggleSelfMute() },
                    onOpenVoicePanel = { voicePanelOpen = true },
                    onInspectUser = { socketService.fetchPlayerProfile(it) },
                    onReportUser = { u, ctx -> reportTarget = u to ctx },
                    onBlockUser = { blockTarget = it },
                )

                AppScreen.GAME -> GameScreen(
                    table = table,
                    myUsername = auth.username,
                    blockedUsers = safety.blockedUsers,
                    hasPlayAgainLobby = lobby.returnFromGameId != null && lobby.returnFromGameId == table.gameId,
                    tournamentCut = if (table.tournamentId != null && table.tournamentId == tournament.tournamentId) tournament.cut else null,
                    soundEnabled = soundPrefs.soundEnabled,
                    voice = voice,
                    onDrawCard = { socketService.drawCard() },
                    onSubmitBid = { socketService.submitBid(it) },
                    onPlayCard = { socketService.playCard(it) },
                    onIllegalCardTap = { reason ->
                        haptics.warning()
                        store.showToast(reason, isError = true)
                    },
                    onAskHelp = { socketService.askHelp() },
                    onToggleTutorial = { socketService.toggleTutorial(it) },
                    onDismissHint = { store.updateTable { it.copy(activeHint = null) } },
                    onDismissTip = { store.updateTable { it.copy(activeTip = null) } },
                    onSendChat = { socketService.sendGameChat(it) },
                    onTakeBackControl = { socketService.takeBackControl() },
                    onLeaveGame = { socketService.leaveGame() },
                    onReturnFromGameEnd = { socketService.returnFromGameEnd() },
                    onForceResign = { socketService.forceResign(it) },
                    onDismissIdleOffer = { socketService.dismissDisconnectOffer(it) },
                    onWatchHand = { socketService.watchHand(it) },
                    onToggleSound = {
                        val next = !soundPrefs.soundEnabled
                        credentials.saveSoundEnabled(next)
                        store.updateSoundPrefs { it.copy(soundEnabled = next) }
                        sound.onPrefsUpdated(next, soundPrefs.volume, table.bidClock)
                    },
                    onToggleVoiceMute = { voiceManager.toggleSelfMute() },
                    onOpenVoicePanel = { voicePanelOpen = true },
                    onInspectUser = { socketService.fetchPlayerProfile(it) },
                    onReportUser = { u, ctx -> reportTarget = u to ctx },
                    onBlockUser = { blockTarget = it },
                    onRetrySnapshot = { socketService.emitRequestSnapshot("manual") },
                    onVerifyLeaveOutcome = { socketService.requestLeaveVerificationSnapshot() },
                    onLogOpenChanged = { open ->
                        socketService.isGameLogOpen = open
                        if (open) store.updateTable { it.copy(unreadLogCount = 0) }
                    },
                    onEffectDone = { id ->
                        store.updateTable { it.copy(effects = it.effects.filterNot { e -> e.id == id }) }
                    },
                    onBubbleExpired = { id ->
                        store.updateTable { it.copy(chatBubbles = it.chatBubbles.filterNot { b -> b.id == id }) }
                    },
                )
            }
        }

        // Full-screen in-window Settings screen (composed before GameHistorySheet so Game History's BackHandler wins when open)
        if (settingsSheetOpen) {
            SettingsScreen(
                auth = auth,
                profileState = profile,
                soundPrefs = soundPrefs,
                pushState = pushState,
                blockedUsers = safety.blockedUsers,
                onSelectScope = { socketService.setStatsScope(it) },
                onPickPhoto = onPickPhoto,
                onSelectStockAvatar = { socketService.updateStockAvatar(it) },
                onUpdateSoundEnabled = { enabled ->
                    credentials.saveSoundEnabled(enabled)
                    store.updateSoundPrefs { it.copy(soundEnabled = enabled) }
                    sound.onPrefsUpdated(enabled, soundPrefs.volume, table.bidClock)
                },
                onUpdateVolume = { vol ->
                    credentials.saveSoundVolume(vol)
                    store.updateSoundPrefs { it.copy(volume = vol) }
                    sound.onPrefsUpdated(soundPrefs.soundEnabled, vol, table.bidClock)
                },
                onUpdateVibrateOnTurn = { vib ->
                    credentials.saveVibrateOnTurn(vib)
                    haptics.vibrateOnTurn = vib
                    store.updateSoundPrefs { it.copy(vibrateOnTurn = vib) }
                },
                onToggleNewGamePush = onToggleNewGamePush,
                onSendTestNotification = onSendTestNotification,
                onOpenNotificationSettings = onOpenNotificationSettings,
                onChangePassword = { cur, next -> socketService.changePassword(cur, next) },
                onUnblockUser = { socketService.unblockUser(it) },
                onDeleteAccount = { socketService.deleteAccount(it) },
                onSignOut = { socketService.signOut() },
                onOpenGameHistory = {
                    gameHistorySheetOpen = true
                    store.gameHistory.open()
                },
                onDismiss = { settingsSheetOpen = false },
                modifier = if (gameHistorySheetOpen) {
                    Modifier
                        .clearAndSetSemantics {}
                        .focusProperties {
                            canFocus = false
                            onEnter = { cancelFocusChange() }
                        }
                } else {
                    Modifier
                },
            )
        }

        // Global Toasts, Reconnection Pill, Badge Earned Toast, Update Required
        GlobalFloatingOverlays(
            connection = connection,
            isSignedIn = auth.isSignedIn,
            restoreRetrying = auth.restoreRetrying,
            toast = toast,
            badgeBatch = badgeQueue.firstOrNull(),
            onDismissToast = { store.clearToast(it) },
            onDismissBadge = { store.dismissCurrentBadgeToast() },
            sameRoomNotice = sameRoomNotices.firstOrNull(),
            onSameRoomAction = { id, index -> store.pressSameRoomNotice(id, index) },
            onSameRoomExpired = { id -> store.expireSameRoomNotice(id) },
            sameRoomNoticeInVoicePanel = voicePanelOpen,
        )

        // In-window Game History sheet (lives in the Activity window so BackHandler steps back on Android 16 / API 36)
        if (gameHistorySheetOpen) {
            GameHistorySheet(
                historyState = gameHistory,
                onRequestList = { store.gameHistory.requestList() },
                onRequestMore = { retry -> store.gameHistory.requestMore(retry) },
                onOpenDetail = { store.gameHistory.openDetail(it) },
                onRequestDetail = { store.gameHistory.requestDetail(it) },
                onDismiss = {
                    gameHistorySheetOpen = false
                    store.gameHistory.close()
                },
            )
        }

        // Boot Splash
        if (!splashDone) {
            BabSplashOverlay(onFinished = { splashDone = true })
        }
    }

    // Modal Sheets
    if (statsSheetOpen) {
        StatsSheet(
            profileState = profile,
            myUsername = auth.username,
            onSelectScope = { socketService.setStatsScope(it) },
            onRefresh = {
                socketService.fetchLeaderboard()
                socketService.fetchRecords()
            },
            onInspectUser = { socketService.fetchPlayerProfile(it) },
            onDismiss = { statsSheetOpen = false },
        )
    }

    if (playersSheetOpen) {
        PlayersSheet(
            onlineUsers = mainRoom.onlineUsers,
            myUsername = auth.username,
            profileState = profile,
            onSearch = { socketService.searchPlayers(it) },
            onInspectUser = { socketService.fetchPlayerProfile(it) },
            onDismiss = { playersSheetOpen = false },
        )
    }

    if (profile.viewedProfileUsername != null) {
        PlayerProfileSheet(
            profileState = profile,
            myUsername = auth.username,
            blockedUsers = safety.blockedUsers,
            onSelectScope = { socketService.setStatsScope(it) },
            onReport = { u -> reportTarget = u to null },
            onToggleBlock = { u, currentlyBlocked ->
                if (currentlyBlocked) socketService.unblockUser(u)
                else blockTarget = u
            },
            onDismiss = { store.updateProfile { it.copy(viewedProfileUsername = null, viewedProfileError = null) } },
        )
    }

    if (voicePanelOpen) {
        VoicePanelSheet(
            voice = voice,
            onDismiss = { voicePanelOpen = false },
            onToggleSelfMute = { voiceManager.toggleSelfMute() },
            onResumeAudioFocus = { voiceManager.resumeAudioFocus() },
            onTogglePeerMute = { voiceManager.togglePeerMute(it) },
            onSetPeerVolume = { u, v -> voiceManager.setPeerVolume(u, v) },
            onToggleSameRoom = { socketService.sameRoom.toggle(it) },
            sameRoomNotice = sameRoomNotices.firstOrNull(),
            onSameRoomAction = { id, index -> store.pressSameRoomNotice(id, index) },
        )
    }

    if (admin.isOpen && auth.isAdmin) {
        AdminPanelSheet(
            adminState = admin,
            socketService = socketService,
            myUsername = auth.username,
            onDismiss = { store.updateAdmin { it.copy(isOpen = false) } },
        )
    }

    // Dialogs
    reportTarget?.let { (user, ctx) ->
        ReportUserDialog(
            username = user,
            contextText = ctx,
            onDismiss = { reportTarget = null },
            onSubmit = { reason ->
                reportTarget = null
                socketService.reportUser(user, reason, ctx)
            },
        )
    }

    blockTarget?.let { user ->
        BlockConfirmDialog(
            username = user,
            onDismiss = { blockTarget = null },
            onConfirm = {
                blockTarget = null
                socketService.blockUser(user)
            },
        )
    }

    if (splashDone && !safety.feedbackMessage.isNullOrBlank()) {
        AlertDialog(
            onDismissRequest = { store.updateSafety { it.copy(feedbackMessage = null) } },
            containerColor = BabPalette.Surface1,
            title = { Text("Safety", color = BabPalette.TextPrimary) },
            text = { Text(safety.feedbackMessage!!, color = BabPalette.TextSecondary) },
            confirmButton = {
                TextButton(onClick = { store.updateSafety { it.copy(feedbackMessage = null) } }) {
                    Text("OK", color = BabPalette.Primary)
                }
            },
        )
    }

    if (splashDone && !auth.passwordResetNotice.isNullOrBlank()) {
        AlertDialog(
            onDismissRequest = { store.updateAuth { it.copy(passwordResetNotice = null) } },
            containerColor = BabPalette.Surface1,
            title = { Text("Password Reset", color = BabPalette.TextPrimary) },
            text = { Text(auth.passwordResetNotice!!, color = BabPalette.TextSecondary) },
            confirmButton = {
                TextButton(onClick = { store.updateAuth { it.copy(passwordResetNotice = null) } }) {
                    Text("OK", color = BabPalette.Primary)
                }
            },
        )
    }

    if (splashDone && !restartAlert.isNullOrBlank()) {
        AlertDialog(
            onDismissRequest = { store.setRestartAlert(null) },
            containerColor = BabPalette.Surface1,
            title = { Text("Server Restarted", color = BabPalette.Warning) },
            text = { Text(restartAlert!!, color = BabPalette.TextSecondary) },
            confirmButton = {
                TextButton(onClick = { store.setRestartAlert(null) }) {
                    Text("OK", color = BabPalette.Primary)
                }
            },
        )
    }
}
