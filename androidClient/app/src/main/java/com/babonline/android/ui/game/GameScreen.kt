package com.babonline.android.ui.game

import androidx.activity.compose.BackHandler
import androidx.compose.foundation.BorderStroke
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.filled.Chat
import androidx.compose.material.icons.automirrored.filled.ExitToApp
import androidx.compose.material.icons.filled.Close
import androidx.compose.material.icons.filled.Lightbulb
import androidx.compose.material.icons.filled.School
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.layout.onSizeChanged
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.platform.LocalLayoutDirection
import androidx.compose.ui.semantics.LiveRegionMode
import androidx.compose.ui.semantics.clearAndSetSemantics
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.liveRegion
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import androidx.compose.ui.zIndex
import com.babonline.android.model.*
import com.babonline.android.store.LeaveKind
import com.babonline.android.store.LeaveOutcomeCalculator
import com.babonline.android.store.VoiceUiState
import com.babonline.android.table.CardTableSurface
import com.babonline.android.table.TableLayoutSolver
import com.babonline.android.theme.BabPalette
import com.babonline.android.theme.BabRadius

@Composable
fun GameScreen(
    table: TableState,
    myUsername: String?,
    blockedUsers: Set<String>,
    hasPlayAgainLobby: Boolean,
    tournamentCut: CutForABuckState? = null,
    soundEnabled: Boolean,
    voice: VoiceUiState,
    onDrawCard: () -> Unit,
    onSubmitBid: (String) -> Unit,
    onPlayCard: (Card) -> Unit,
    onIllegalCardTap: (String) -> Unit,
    onAskHelp: () -> Unit,
    onToggleTutorial: (Boolean) -> Unit,
    onDismissHint: () -> Unit,
    onDismissTip: () -> Unit,
    onSendChat: (String) -> Unit,
    onLeaveGame: () -> Unit,
    onReturnFromGameEnd: () -> Unit,
    onForceResign: (Int) -> Unit,
    onDismissIdleOffer: (Int) -> Unit,
    onWatchHand: (Int?) -> Unit,
    onToggleSound: () -> Unit,
    onToggleVoiceMute: () -> Unit,
    onOpenVoicePanel: () -> Unit,
    onInspectUser: (String) -> Unit,
    onReportUser: (String, String?) -> Unit,
    onBlockUser: (String) -> Unit,
    onRetrySnapshot: () -> Unit,
    onVerifyLeaveOutcome: () -> Unit = {},
    onLogOpenChanged: (Boolean) -> Unit,
    onEffectDone: (Long) -> Unit,
    onBubbleExpired: (Long) -> Unit,
) {
    var logDrawerOpen by remember { mutableStateOf(false) }
    var scorecardOpen by remember { mutableStateOf(false) }
    var leaveDialogOpen by remember { mutableStateOf(false) }
    var tutorialConfirmOpen by remember { mutableStateOf(false) }

    // Auto-close sliding log drawer when game ends so Back isn't swallowed by a hidden drawer (`table-6`).
    LaunchedEffect(table.phase) {
        if (table.phase == GamePhase.ENDED) {
            logDrawerOpen = false
        }
    }

    // Request a verifying snapshot whenever Leave is open and UNSURE (including if partner goes /lazy or a snapshot resets verification, r3-tests-6).
    val currentLeaveOutcome = remember(table, myUsername) {
        LeaveOutcomeCalculator.compute(table, myUsername, verified = table.leaveOutcomeVerified)
    }
    LaunchedEffect(leaveDialogOpen, currentLeaveOutcome.kind, table.leaveOutcomeVerified) {
        if (leaveDialogOpen && !table.leaveOutcomeVerified && currentLeaveOutcome.kind == LeaveKind.UNSURE) {
            onVerifyLeaveOutcome()
        }
    }

    BackHandler {
        when {
            logDrawerOpen -> logDrawerOpen = false
            table.phase == GamePhase.ENDED -> onReturnFromGameEnd()
            else -> leaveDialogOpen = true
        }
    }

    BoxWithConstraints(modifier = Modifier.fillMaxSize().background(BabPalette.FeltEdge)) {
        val density = LocalDensity.current
        val layoutDir = LocalLayoutDirection.current
        val totalWidthDp = maxWidth.value
        val totalHeightDp = maxHeight.value
        val dockLog = TableLayoutSolver.shouldDockLog(totalWidthDp, totalHeightDp)
        val tableWidthDp = if (dockLog) totalWidthDp - 320f else totalWidthDp

        var measuredScoreBarHeightDp by remember { mutableFloatStateOf(0f) }
        val statusTopDp = with(density) { WindowInsets.statusBars.getTop(density).toDp().value }
        val navBottomDp = with(density) { WindowInsets.navigationBars.getBottom(density).toDp().value }
        val cutoutLeftDp = with(density) { WindowInsets.displayCutout.getLeft(density, layoutDir).toDp().value }
        val cutoutRightDp = with(density) { WindowInsets.displayCutout.getRight(density, layoutDir).toDp().value }
        val navLeftDp = with(density) { WindowInsets.navigationBars.getLeft(density, layoutDir).toDp().value }
        val navRightDp = with(density) { WindowInsets.navigationBars.getRight(density, layoutDir).toDp().value }
        val leftSafeDp = maxOf(cutoutLeftDp, navLeftDp)
        val rightSafeDp = maxOf(cutoutRightDp, navRightDp)
        val effectiveScoreBarDp = if (measuredScoreBarHeightDp > 0f) measuredScoreBarHeightDp else (statusTopDp + 72f)

        LaunchedEffect(logDrawerOpen, dockLog) {
            onLogOpenChanged(logDrawerOpen || dockLog)
        }

        val isPlainSpectator = table.isPureSpectator && table.shoulderPosition == null
        val layout = remember(tableWidthDp, totalHeightDp, table.mode, effectiveScoreBarDp, statusTopDp, navBottomDp, leftSafeDp, rightSafeDp, isPlainSpectator) {
            TableLayoutSolver.compute(
                paneWidthDp = tableWidthDp,
                paneHeightDp = totalHeightDp,
                mode = table.mode,
                scoreBarHeightDp = effectiveScoreBarDp,
                topInsetDp = statusTopDp,
                bottomInsetDp = navBottomDp,
                leftInsetDp = leftSafeDp,
                rightInsetDp = rightSafeDp,
                isPlainSpectator = isPlainSpectator,
            )
        }

        val fullModalCoveringTable = (table.phase == GamePhase.ENDED && table.gameEnd != null) || table.unreadableReason != null

        Row(modifier = Modifier.fillMaxSize()) {
            // Table Pane
            Box(modifier = Modifier.weight(1f).fillMaxHeight()) {
                // Underlying table + chrome (clear all descendant semantics when GameEnd or UnreadableTable modal covers it, r4-ui-3)
                Box(
                    modifier = Modifier
                        .fillMaxSize()
                        .then(if (fullModalCoveringTable) Modifier.clearAndSetSemantics {} else Modifier),
                ) {
                val showPlayHelpBulb = table.myTurnToPlay && table.mode == GameMode.CLASSIC
                // 1. Interactive felt + seats + tricks + flat hand (D1-D5, D7, D8)
                CardTableSurface(
                    table = table,
                    layout = layout,
                    voice = voice,
                    onPlayCard = onPlayCard,
                    onIllegalCardTap = onIllegalCardTap,
                    onTapSeat = { pos ->
                        if (table.isPureSpectator && table.tournamentId == null) {
                            onWatchHand(pos)
                        } else {
                            table.seats[pos]?.let { s -> onInspectUser(s.ownerName) }
                        }
                    },
                    onToggleVoiceMute = onToggleVoiceMute,
                    onOpenVoicePanel = onOpenVoicePanel,
                    showPlayHelpBulb = showPlayHelpBulb,
                    onEffectDone = onEffectDone,
                    onBubbleExpired = onBubbleExpired,
                )

                // 2. Top Score Bar (measured dynamically so top seat and corner chrome never overlap)
                ScoreBar(
                    table = table,
                    onOpenScorecard = { scorecardOpen = true },
                    modifier = Modifier
                        .align(Alignment.TopCenter)
                        .onSizeChanged { size ->
                            measuredScoreBarHeightDp = with(density) { size.height.toDp().value }
                        }
                        .zIndex(300f),
                )

                // 3. Top-left Exit pill + Spectator badge + Last Trick preview
                var showLastTrick by remember { mutableStateOf(false) }
                val lastTrick = table.trickHistory.lastOrNull()
                LaunchedEffect(table.handNo, table.phase) {
                    if (table.phase != GamePhase.PLAYING) showLastTrick = false
                }
                val chromeTopDp = (effectiveScoreBarDp + 8f).dp
                Column(
                    verticalArrangement = Arrangement.spacedBy(6.dp),
                    modifier = Modifier
                        .align(Alignment.TopStart)
                        .padding(top = chromeTopDp, start = (leftSafeDp + 10f).dp)
                        .zIndex(310f),
                ) {
                    Row(
                        verticalAlignment = Alignment.CenterVertically,
                        horizontalArrangement = Arrangement.spacedBy(8.dp),
                    ) {
                        if (table.phase != GamePhase.ENDED) {
                            Surface(
                                onClick = { leaveDialogOpen = true },
                                color = BabPalette.Surface1.copy(alpha = 0.85f),
                                shape = RoundedCornerShape(BabRadius.pill),
                                border = BorderStroke(1.dp, BabPalette.LineStrong),
                            ) {
                                Row(
                                    verticalAlignment = Alignment.CenterVertically,
                                    horizontalArrangement = Arrangement.spacedBy(4.dp),
                                    modifier = Modifier.padding(horizontal = 10.dp, vertical = 6.dp),
                                ) {
                                    Icon(Icons.AutoMirrored.Filled.ExitToApp, null, tint = BabPalette.TextPrimary, modifier = Modifier.size(16.dp))
                                    Text("Exit", color = BabPalette.TextPrimary, fontSize = 12.sp, fontWeight = FontWeight.SemiBold)
                                }
                            }
                        }

                        SpectatorBadgeChip(
                            table = table,
                            voice = voice,
                            myUsername = myUsername,
                            onInspectUser = onInspectUser,
                        )

                        // Put "Last trick" beside Exit in wide landscape AND short 360x640 portrait (r5-table-9)
                        // using compact padding on <= 380dp widths so it also clears the partner's Dealer chip (r6-table-7).
                        val compactShortPortrait = !layout.isCompactHeight && totalHeightDp <= 680f
                        val lastTrickBesideExit = (layout.isCompactHeight && !layout.isCompactWidth) || compactShortPortrait
                        if (lastTrickBesideExit && lastTrick != null && table.phase == GamePhase.PLAYING) {
                            val ultraTight = compactShortPortrait && tableWidthDp <= 380f
                            Surface(
                                onClick = { showLastTrick = !showLastTrick },
                                color = BabPalette.Surface1.copy(alpha = 0.85f),
                                shape = RoundedCornerShape(BabRadius.pill),
                                border = BorderStroke(1.dp, if (showLastTrick) BabPalette.Gold else BabPalette.LineSubtle),
                            ) {
                                Text(
                                    text = if (ultraTight) "Last" else "Last trick",
                                    color = if (showLastTrick) BabPalette.Gold else BabPalette.TextSecondary,
                                    fontSize = if (ultraTight) 10.sp else 11.sp,
                                    fontWeight = FontWeight.SemiBold,
                                    modifier = Modifier.padding(
                                        horizontal = if (ultraTight) 7.dp else 10.dp,
                                        vertical = 5.dp,
                                    ),
                                )
                            }
                        }
                    }

                    val lastTrickBesideExitBelow = (layout.isCompactHeight && !layout.isCompactWidth) ||
                        (!layout.isCompactHeight && totalHeightDp <= 680f)
                    if (!lastTrickBesideExitBelow && lastTrick != null && table.phase == GamePhase.PLAYING) {
                        Surface(
                            onClick = { showLastTrick = !showLastTrick },
                            color = BabPalette.Surface1.copy(alpha = 0.85f),
                            shape = RoundedCornerShape(BabRadius.pill),
                            border = BorderStroke(1.dp, if (showLastTrick) BabPalette.Gold else BabPalette.LineSubtle),
                        ) {
                            Text(
                                text = "Last trick",
                                color = if (showLastTrick) BabPalette.Gold else BabPalette.TextSecondary,
                                fontSize = if (layout.isCompactHeight) 10.sp else 11.sp,
                                fontWeight = FontWeight.SemiBold,
                                modifier = Modifier.padding(horizontal = 9.dp, vertical = if (layout.isCompactHeight) 3.dp else 4.dp),
                            )
                        }
                    }
                    if (showLastTrick && lastTrick != null && table.phase == GamePhase.PLAYING) {
                        LastTrickPopup(
                            trick = lastTrick,
                            seats = table.seats,
                            seatCount = table.seatCount,
                        )
                    }
                }

                // 4. D6: Top-right controls — Chat (Game Log) FIRST, then Tutorial cap below it.
                // Voice mic now lives in MySeatRow (D4) for seated players; voice-enabled pure spectators keep it here.
                val useHorizontalControls = layout.isCompactHeight && !layout.isCompactWidth
                val narrowSplitScreen = layout.isCompactHeight && layout.isCompactWidth
                val ctrlBtnSize = when {
                    narrowSplitScreen -> 36.dp
                    layout.isCompactHeight -> 40.dp
                    else -> 44.dp
                }
                val ctrlIconSize = if (narrowSplitScreen) 18.dp else 20.dp

                val chatLogButton: @Composable () -> Unit = {
                    if (!dockLog) {
                        Box {
                            Surface(
                                onClick = { logDrawerOpen = !logDrawerOpen },
                                color = BabPalette.Surface1.copy(alpha = 0.88f),
                                shape = CircleShape,
                                border = BorderStroke(1.dp, BabPalette.LineStrong),
                                modifier = Modifier.size(ctrlBtnSize),
                            ) {
                                Box(contentAlignment = Alignment.Center) {
                                    Icon(
                                        imageVector = if (logDrawerOpen) Icons.Default.Close else Icons.AutoMirrored.Filled.Chat,
                                        contentDescription = "Game Log",
                                        tint = BabPalette.TextPrimary,
                                        modifier = Modifier.size(ctrlIconSize),
                                    )
                                }
                            }
                            if (table.unreadLogCount > 0 && !logDrawerOpen) {
                                Box(
                                    contentAlignment = Alignment.Center,
                                    modifier = Modifier
                                        .align(Alignment.TopEnd)
                                        .size(18.dp)
                                        .clip(CircleShape)
                                        .background(BabPalette.DangerSolid),
                                ) {
                                    Text(
                                        text = if (table.unreadLogCount > 9) "9+" else "${table.unreadLogCount}",
                                        color = BabPalette.TextPrimary,
                                        fontSize = 10.sp,
                                        fontWeight = FontWeight.Bold,
                                    )
                                }
                            }
                        }
                    }
                }

                val tutorialCapButton: @Composable () -> Unit = {
                    if (!table.isPureSpectator && table.mode == GameMode.CLASSIC && table.phase != GamePhase.ENDED) {
                        val tutOn = table.assistState.tutorial
                        Surface(
                            onClick = {
                                if (tutOn) {
                                    onToggleTutorial(false)
                                } else if (table.assistState.assisted || table.hasNativeBot) {
                                    onToggleTutorial(true)
                                } else {
                                    tutorialConfirmOpen = true
                                }
                            },
                            color = BabPalette.Surface1.copy(alpha = 0.88f),
                            shape = CircleShape,
                            border = BorderStroke(if (tutOn) 2.dp else 1.dp, if (tutOn) BabPalette.Primary else BabPalette.LineStrong),
                            modifier = Modifier.size(ctrlBtnSize),
                        ) {
                            Box(contentAlignment = Alignment.Center) {
                                Icon(
                                    Icons.Default.School,
                                    contentDescription = if (tutOn) "Tutorial On" else "Turn on Tutorial",
                                    tint = if (tutOn) BabPalette.Primary else BabPalette.TextSecondary,
                                    modifier = Modifier.size(ctrlIconSize),
                                )
                            }
                        }
                    }
                }

                val spectatorVoiceButton: @Composable () -> Unit = {
                    if (voice.isActive && table.isPureSpectator) {
                        VoiceMuteButton(
                            voice = voice,
                            onToggleMute = onToggleVoiceMute,
                            onLongPressOpenPanel = onOpenVoicePanel,
                        )
                    }
                }

                if (useHorizontalControls) {
                    Row(
                        verticalAlignment = Alignment.CenterVertically,
                        horizontalArrangement = Arrangement.spacedBy(8.dp),
                        modifier = Modifier
                            .align(Alignment.TopEnd)
                            .padding(top = chromeTopDp, end = (rightSafeDp + 10f).dp)
                            .zIndex(310f),
                    ) {
                        if (showPlayHelpBulb) {
                            Surface(
                                onClick = onAskHelp,
                                color = BabPalette.Surface2,
                                shape = CircleShape,
                                border = BorderStroke(1.dp, BabPalette.Gold.copy(alpha = 0.75f)),
                                modifier = Modifier.size(40.dp),
                            ) {
                                Box(contentAlignment = Alignment.Center) {
                                    Icon(Icons.Default.Lightbulb, contentDescription = "Ask a bot for advice", tint = BabPalette.Gold, modifier = Modifier.size(20.dp))
                                }
                            }
                        }
                        spectatorVoiceButton()
                        tutorialCapButton()
                        chatLogButton()
                    }
                } else {
                    Column(
                        horizontalAlignment = Alignment.End,
                        verticalArrangement = Arrangement.spacedBy(if (narrowSplitScreen) 4.dp else 8.dp),
                        modifier = Modifier
                            .align(Alignment.TopEnd)
                            .padding(top = chromeTopDp, end = (rightSafeDp + 10f).dp)
                            .zIndex(310f),
                    ) {
                        chatLogButton()
                        tutorialCapButton()
                        spectatorVoiceButton()
                    }
                }

                // 5. Floating /help lightbulb during play turn (bottom-right above hand, beside fixed MySeatRow slot, r5-sheets-9)
                if (showPlayHelpBulb && !useHorizontalControls) {
                    Surface(
                        onClick = onAskHelp,
                        color = BabPalette.Surface2,
                        shape = CircleShape,
                        border = BorderStroke(1.dp, BabPalette.Gold.copy(alpha = 0.75f)),
                        shadowElevation = 6.dp,
                        modifier = Modifier
                            .align(Alignment.BottomEnd)
                            .padding(end = (rightSafeDp + 14f).dp, bottom = (navBottomDp + layout.handCardHeight + 16f).dp)
                            .size(42.dp)
                            .zIndex(320f),
                    ) {
                        Box(contentAlignment = Alignment.Center) {
                            Icon(Icons.Default.Lightbulb, contentDescription = "Ask a bot for advice", tint = BabPalette.Gold, modifier = Modifier.size(22.dp))
                        }
                    }
                }

                // 5b. Dedicated TalkBack live-region announcer (F12, M7, r6-table-3):
                // Only announces NEW log lines (so playing a card never re-reads the previous trick),
                // and combines fresh trick-win lines with "Your turn to play" so winning a trick is never dropped!
                var lastAnnouncedLogId by remember(table.gameId) { mutableStateOf<Long?>(null) }
                val latestLog = table.log.lastOrNull()
                val isFreshLog = latestLog != null && latestLog.id != lastAnnouncedLogId
                val lastTableEventLine = remember(
                    latestLog?.id,
                    isFreshLog,
                    table.log.size,
                    table.myTurnToBid,
                    table.myTurnToPlay,
                    table.bidClock,
                ) {
                    val freshLogText = if (isFreshLog && latestLog != null) {
                        when (latestLog.type) {
                            "score" -> table.log.takeLastWhile { it.type == "score" }.joinToString(". ") { it.message }
                            "bid", "trick" -> latestLog.message
                            else -> null
                        }
                    } else null
                    val turnPrompt = when {
                        table.myTurnToBid && table.bidClock != null -> "Your turn to bid, bid clock running"
                        table.myTurnToBid -> "Your turn to bid"
                        table.myTurnToPlay -> "Your turn to play"
                        else -> null
                    }
                    when {
                        freshLogText != null && turnPrompt != null -> "$freshLogText. $turnPrompt"
                        turnPrompt != null -> turnPrompt
                        freshLogText != null -> freshLogText
                        else -> ""
                    }
                }
                LaunchedEffect(latestLog?.id) {
                    if (latestLog != null) lastAnnouncedLogId = latestLog.id
                }
                if (lastTableEventLine.isNotEmpty()) {
                    Box(
                        modifier = Modifier
                            .size(1.dp)
                            .semantics {
                                liveRegion = LiveRegionMode.Polite
                                contentDescription = lastTableEventLine
                            },
                    )
                }

                // 6. Disconnect / Idle Banner
                DisconnectBannerOverlay(
                    table = table,
                    onForceResign = onForceResign,
                    onDismissIdleOffer = onDismissIdleOffer,
                    modifier = Modifier
                        .align(Alignment.TopCenter)
                        .padding(top = (effectiveScoreBarDp + 56f).dp)
                        .zIndex(330f),
                )

                // 7. Bid Overlay (my bid turn [including pending submit] OR over-the-shoulder watched seat's bid turn)
                val showMyBid = table.showMyBidSheet
                val showWatchedBid = table.isPureSpectator &&
                    table.shoulderPosition != null &&
                    table.phase == GamePhase.BIDDING &&
                    table.currentTurn == table.shoulderPosition
                val anyBidVisible = showMyBid || showWatchedBid

                if (anyBidVisible) {
                    BidOverlay(
                        table = table,
                        readOnlyWatchedName = if (showWatchedBid) table.seats[table.shoulderPosition]?.ownerName ?: "Player" else null,
                        isCompactHeight = layout.isCompactHeight,
                        onSubmitBid = onSubmitBid,
                        onAskHelp = onAskHelp,
                        modifier = Modifier
                            .align(Alignment.BottomCenter)
                            // Use explicit navBottomDp + leftSafeDp/rightSafeDp so 3-button landscape nav bar is never counted twice (r5-sheets-9)
                            .padding(
                                top = chromeTopDp,
                                start = leftSafeDp.dp,
                                end = rightSafeDp.dp,
                                bottom = (navBottomDp + layout.handCardHeight + (if (layout.isCompactHeight) 6f else 12f)).dp,
                            )
                            .zIndex(350f),
                    )
                }

                // 8. Assist & Tutorial floating cards — never cover BidOverlay (r4-table-3), top controls (r4-table-4),
                // side bid bubbles (r5-sheets-4), center trick cards (r5-table-5), or MySeatRow/bulb/hand/partner plate!
                val usableW = (tableWidthDp - leftSafeDp - rightSafeDp).coerceAtLeast(200f)
                val bidActualW = minOf(usableW - 24f, 360f * layout.zoom)
                val rightDockAvail = (usableW - bidActualW) / 2f - 12f
                val assistSideDock = layout.isCompactHeight && anyBidVisible && rightDockAvail >= 164f
                // Portrait & landscape playing (r5-table-5, r6-table-4): strictly bound below trick cluster (no 100dp floor climbing over trick!)
                val trickClearBottomY = layout.trickClusterCenter.y + layout.trickCardHeight * 0.45f
                val portraitPlayingClearH = (layout.stripTopDp - trickClearBottomY - 10f).coerceAtLeast(52f)
                val landscapePlayingClearH = (layout.stripTopDp - layout.topPlateBottomDp - 10f).coerceAtLeast(52f)
                val portraitBiddingTopDp = effectiveScoreBarDp + 60f
                val portraitBiddingMaxH = (layout.bidBandRect.top - portraitBiddingTopDp - 8f).coerceAtLeast(84f)
                val landscapeBiddingMaxH = (layout.bidBandRect.top - effectiveScoreBarDp - 14f).coerceAtLeast(64f)

                val assistModifier = when {
                    assistSideDock -> {
                        val sideW = rightDockAvail.coerceIn(164f, 240f)
                        Modifier
                            .align(Alignment.CenterEnd)
                            .padding(top = chromeTopDp + 44.dp, end = (rightSafeDp + 8f).dp, bottom = (navBottomDp + 8f).dp)
                            .widthIn(max = sideW.dp)
                            .zIndex(360f)
                    }
                    layout.isCompactHeight && anyBidVisible -> {
                        // Narrow landscape (e.g. 640x360, r4-table-3): dock cleanly above BidOverlay, clear of Exit/Chat
                        Modifier
                            .align(Alignment.TopCenter)
                            .padding(
                                top = chromeTopDp + 4.dp,
                                start = (leftSafeDp + 72f).dp,
                                end = (rightSafeDp + 72f).dp,
                            )
                            .heightIn(max = landscapeBiddingMaxH.dp)
                            .zIndex(360f)
                    }
                    !layout.isCompactHeight && anyBidVisible -> {
                        // Portrait with BidOverlay (r4-table-4, r5-sheets-4): below Exit/Chat, narrowed to leave side bid bubbles visible
                        Modifier
                            .align(Alignment.TopCenter)
                            .padding(
                                top = portraitBiddingTopDp.dp,
                                start = (leftSafeDp + 58f).dp,
                                end = (rightSafeDp + 58f).dp,
                            )
                            .heightIn(max = portraitBiddingMaxH.dp)
                            .zIndex(360f)
                    }
                    layout.isCompactHeight -> {
                        // Landscape playing (r4-table-5): sit strictly below partner plate and above MySeatRow/hand
                        Modifier
                            .align(Alignment.TopCenter)
                            .padding(
                                top = (layout.topPlateBottomDp + 4f).dp,
                                start = (leftSafeDp + 76f).dp,
                                end = (rightSafeDp + 76f).dp,
                            )
                            .heightIn(max = landscapePlayingClearH.dp)
                            .zIndex(360f)
                    }
                    else -> {
                        // Portrait playing (r4-table-5, r5-table-5): strictly above MySeatRow/bulb/hand & below center trick cards
                        Modifier
                            .align(Alignment.BottomCenter)
                            .padding(bottom = (navBottomDp + layout.handCardHeight + 70f).dp)
                            .heightIn(max = portraitPlayingClearH.dp)
                            .zIndex(360f)
                    }
                }
                AssistColumnOverlay(
                    table = table,
                    onDismissHint = onDismissHint,
                    onDismissTip = onDismissTip,
                    modifier = assistModifier,
                )

                // 9. Spectator / Lazy bottom pill
                // In compact landscape, anchor cleanly at BottomCenter right above the hand (6dp) so "Watching" never covers the left
                // seat (r6-table-2) and "/lazy" never climbs up into the center trick (r6-table-9)!
                if (table.isPureSpectator || table.isLazy) {
                    val hasHandBelow = table.displayedHand.isNotEmpty()
                    val pillBottomDp = when {
                        hasHandBelow && layout.isCompactHeight -> navBottomDp + layout.handCardHeight + 6f
                        hasHandBelow -> navBottomDp + layout.handCardHeight + 66f
                        else -> navBottomDp + 16f
                    }
                    val pillModifier = Modifier
                        .align(Alignment.BottomCenter)
                        .padding(
                            start = leftSafeDp.dp,
                            end = rightSafeDp.dp,
                            bottom = pillBottomDp.dp,
                        )
                        .zIndex(345f)
                    BottomSpectatorOrLazyPill(
                        table = table,
                        voice = voice,
                        onTableView = { onWatchHand(null) },
                        onGoActive = { onSendChat("/active") },
                        onInspectUser = onInspectUser,
                        modifier = pillModifier,
                    )
                }

                // 10. Draw Phase Overlay
                if (table.phase == GamePhase.DRAWING) {
                    DrawPhaseOverlay(
                        table = table,
                        onDrawCard = onDrawCard,
                        modifier = Modifier.zIndex(400f),
                    )
                }
                } // end underlying table + chrome box (hidden from TalkBack behind GameEnd/UnreadableTable)

                // 11. Game End Overlay (always above chrome, score bar, banners, and pills)
                if (table.phase == GamePhase.ENDED && table.gameEnd != null) {
                    GameEndOverlay(
                        table = table,
                        hasPlayAgainLobby = hasPlayAgainLobby,
                        onReturn = onReturnFromGameEnd,
                        tournamentCut = tournamentCut,
                        myUsername = myUsername.orEmpty(),
                        modifier = Modifier.zIndex(600f),
                    )
                }

                // 12. Sliding Game Log Drawer (phone / compact)
                if (!dockLog && logDrawerOpen) {
                    Box(
                        modifier = Modifier
                            .fillMaxSize()
                            .background(BabPalette.Scrim.copy(alpha = 0.45f))
                            .zIndex(500f),
                    ) {
                        Box(
                            modifier = Modifier
                                .fillMaxSize()
                                .clickable { logDrawerOpen = false },
                        )
                        GameLogPanel(
                            table = table,
                            blockedUsers = blockedUsers,
                            myUsername = myUsername,
                            soundEnabled = soundEnabled,
                            showCloseButton = true,
                            onToggleSound = onToggleSound,
                            onClose = { logDrawerOpen = false },
                            onSendChat = onSendChat,
                            onInspectUser = onInspectUser,
                            onReportUser = onReportUser,
                            onBlockUser = onBlockUser,
                            modifier = Modifier
                                .align(Alignment.CenterEnd)
                                .width((totalWidthDp * 0.82f).coerceAtMost(330f).dp),
                        )
                    }
                }

                // 13. Unreadable table error modal (always topmost over draw/bid/chrome)
                if (table.unreadableReason != null) {
                    UnreadableTableOverlay(
                        reason = table.unreadableReason,
                        retrying = table.snapshotRetryCount in 1..2 && table.unreadableReason.startsWith("Reloading"),
                        onRetry = onRetrySnapshot,
                        onLeave = onLeaveGame,
                        modifier = Modifier.zIndex(650f),
                    )
                }
            }

            // Docked right Game Log panel on wide tablets / unfolded foldables
            if (dockLog) {
                GameLogPanel(
                    table = table,
                    blockedUsers = blockedUsers,
                    myUsername = myUsername,
                    soundEnabled = soundEnabled,
                    showCloseButton = false,
                    onToggleSound = onToggleSound,
                    onClose = {},
                    onSendChat = onSendChat,
                    onInspectUser = onInspectUser,
                    onReportUser = onReportUser,
                    onBlockUser = onBlockUser,
                    modifier = Modifier.width(320.dp),
                )
            }
        }
    }

    if (scorecardOpen) {
        ScorecardSheet(table = table, onDismiss = { scorecardOpen = false })
    }

    if (leaveDialogOpen) {
        val outcome = LeaveOutcomeCalculator.compute(table, myUsername, verified = table.leaveOutcomeVerified)
        AlertDialog(
            onDismissRequest = { leaveDialogOpen = false },
            containerColor = BabPalette.Surface1,
            title = { Text(outcome.title, color = BabPalette.TextPrimary) },
            text = { Text(outcome.message, color = BabPalette.TextSecondary) },
            confirmButton = {
                Button(
                    onClick = {
                        leaveDialogOpen = false
                        onLeaveGame()
                    },
                    colors = ButtonDefaults.buttonColors(
                        containerColor = if (outcome.isDestructive) BabPalette.DangerSolid else BabPalette.Primary,
                        contentColor = if (outcome.isDestructive) BabPalette.TextPrimary else BabPalette.TextOnPrimary,
                    ),
                ) {
                    Text(outcome.confirmLabel, fontWeight = FontWeight.Bold)
                }
            },
            dismissButton = {
                TextButton(onClick = { leaveDialogOpen = false }) {
                    Text("Stay", color = BabPalette.TextSecondary)
                }
            },
        )
    }

    if (tutorialConfirmOpen) {
        AlertDialog(
            onDismissRequest = { tutorialConfirmOpen = false },
            containerColor = BabPalette.Surface1,
            title = { Text("Turn on the tutorial?", color = BabPalette.TextPrimary) },
            text = {
                Text(
                    "You'll get live rule tips and bot advice during the hand. Because it uses bot advice, a win in this game will count in your bot-assisted stats rather than the human leaderboard.",
                    color = BabPalette.TextSecondary,
                )
            },
            confirmButton = {
                Button(
                    onClick = {
                        tutorialConfirmOpen = false
                        onToggleTutorial(true)
                    },
                    colors = ButtonDefaults.buttonColors(containerColor = BabPalette.Primary, contentColor = BabPalette.TextOnPrimary),
                ) {
                    Text("Turn On", fontWeight = FontWeight.Bold)
                }
            },
            dismissButton = {
                TextButton(onClick = { tutorialConfirmOpen = false }) { Text("Cancel", color = BabPalette.TextSecondary) }
            },
        )
    }
}
