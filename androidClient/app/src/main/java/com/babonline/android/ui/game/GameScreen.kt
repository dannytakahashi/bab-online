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
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.hideFromAccessibility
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
                // Underlying table + chrome (hidden from TalkBack when GameEnd or UnreadableTable modal covers it, r4-ui-3)
                Box(
                    modifier = Modifier
                        .fillMaxSize()
                        .then(if (fullModalCoveringTable) Modifier.semantics { hideFromAccessibility() } else Modifier),
                ) {
                // 1. Interactive felt + seats + tricks + fanned hand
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

                        // In compact landscape, place "Last trick" beside Exit so it never sits on the left player's avatar (r3-table-4).
                        if (layout.isCompactHeight && lastTrick != null && table.phase == GamePhase.PLAYING) {
                            Surface(
                                onClick = { showLastTrick = !showLastTrick },
                                color = BabPalette.Surface1.copy(alpha = 0.85f),
                                shape = RoundedCornerShape(BabRadius.pill),
                                border = BorderStroke(1.dp, if (showLastTrick) BabPalette.Gold else BabPalette.LineSubtle),
                            ) {
                                Text(
                                    text = "Last trick",
                                    color = if (showLastTrick) BabPalette.Gold else BabPalette.TextSecondary,
                                    fontSize = 11.sp,
                                    fontWeight = FontWeight.SemiBold,
                                    modifier = Modifier.padding(horizontal = 10.dp, vertical = 5.dp),
                                )
                            }
                        }
                    }

                    if (!layout.isCompactHeight && lastTrick != null && table.phase == GamePhase.PLAYING) {
                        Surface(
                            onClick = { showLastTrick = !showLastTrick },
                            color = BabPalette.Surface1.copy(alpha = 0.85f),
                            shape = RoundedCornerShape(BabRadius.pill),
                            border = BorderStroke(1.dp, if (showLastTrick) BabPalette.Gold else BabPalette.LineSubtle),
                        ) {
                            Text(
                                text = "Last trick",
                                color = if (showLastTrick) BabPalette.Gold else BabPalette.TextSecondary,
                                fontSize = 11.sp,
                                fontWeight = FontWeight.SemiBold,
                                modifier = Modifier.padding(horizontal = 10.dp, vertical = 4.dp),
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

                // 4. Top-right controls (Game Log, Voice Mic, Tutorial Cap, and landscape /help bulb)
                // Only use a horizontal row on wide landscape phones (!isCompactWidth), never in narrow portrait split-screen (r3-table-5).
                val useHorizontalControls = layout.isCompactHeight && !layout.isCompactWidth
                val showPlayHelpBulb = table.myTurnToPlay && table.mode == GameMode.CLASSIC
                val rightControlsContent: @Composable () -> Unit = {
                    if (showPlayHelpBulb && useHorizontalControls) {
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
                            modifier = Modifier.size(if (layout.isCompactHeight) 40.dp else 44.dp),
                        ) {
                            Box(contentAlignment = Alignment.Center) {
                                Icon(
                                    Icons.Default.School,
                                    contentDescription = if (tutOn) "Tutorial On" else "Turn on Tutorial",
                                    tint = if (tutOn) BabPalette.Primary else BabPalette.TextSecondary,
                                    modifier = Modifier.size(20.dp),
                                )
                            }
                        }
                    }

                    if (voice.isActive) {
                        VoiceMuteButton(
                            voice = voice,
                            onToggleMute = onToggleVoiceMute,
                            onLongPressOpenPanel = onOpenVoicePanel,
                        )
                    }

                    if (!dockLog) {
                        Box {
                            Surface(
                                onClick = { logDrawerOpen = !logDrawerOpen },
                                color = BabPalette.Surface1.copy(alpha = 0.88f),
                                shape = CircleShape,
                                border = BorderStroke(1.dp, BabPalette.LineStrong),
                                modifier = Modifier.size(if (layout.isCompactHeight) 40.dp else 44.dp),
                            ) {
                                Box(contentAlignment = Alignment.Center) {
                                    Icon(
                                        imageVector = if (logDrawerOpen) Icons.Default.Close else Icons.AutoMirrored.Filled.Chat,
                                        contentDescription = "Game Log",
                                        tint = BabPalette.TextPrimary,
                                        modifier = Modifier.size(20.dp),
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

                if (useHorizontalControls) {
                    Row(
                        verticalAlignment = Alignment.CenterVertically,
                        horizontalArrangement = Arrangement.spacedBy(8.dp),
                        modifier = Modifier
                            .align(Alignment.TopEnd)
                            .padding(top = chromeTopDp, end = (rightSafeDp + 10f).dp)
                            .zIndex(310f),
                    ) {
                        rightControlsContent()
                    }
                } else {
                    Column(
                        horizontalAlignment = Alignment.End,
                        verticalArrangement = Arrangement.spacedBy(8.dp),
                        modifier = Modifier
                            .align(Alignment.TopEnd)
                            .padding(top = chromeTopDp, end = (rightSafeDp + 10f).dp)
                            .zIndex(310f),
                    ) {
                        rightControlsContent()
                    }
                }

                // 5. Floating /help lightbulb during play turn (when not in wide landscape horizontal bar)
                if (showPlayHelpBulb && !useHorizontalControls) {
                    Surface(
                        onClick = onAskHelp,
                        color = BabPalette.Surface2,
                        shape = CircleShape,
                        border = BorderStroke(1.dp, BabPalette.Gold.copy(alpha = 0.75f)),
                        shadowElevation = 6.dp,
                        modifier = Modifier
                            .align(Alignment.BottomEnd)
                            .navigationBarsPadding()
                            .padding(end = (rightSafeDp + 14f).dp, bottom = (layout.handCardHeight + 22f).dp)
                            .size(42.dp)
                            .zIndex(320f),
                    ) {
                        Box(contentAlignment = Alignment.Center) {
                            Icon(Icons.Default.Lightbulb, contentDescription = "Ask a bot for advice", tint = BabPalette.Gold, modifier = Modifier.size(22.dp))
                        }
                    }
                }

                // 5b. Dedicated TalkBack live-region announcer combining multi-line hand results & rapid bid+turn updates (F12)
                val lastTableEventLine = remember(table.log.lastOrNull()?.id, table.log.size, table.myTurnToBid, table.bidClock) {
                    val last = table.log.lastOrNull()
                    val trailingScores = if (last?.type == "score") {
                        table.log.takeLastWhile { it.type == "score" }.joinToString(". ") { it.message }
                    } else null
                    val turnPrompt = when {
                        table.myTurnToBid && table.bidClock != null -> "Your turn to bid, bid clock running"
                        table.myTurnToBid -> "Your turn to bid"
                        else -> null
                    }
                    when {
                        turnPrompt != null && last?.type == "bid" -> "${last.message}. $turnPrompt"
                        turnPrompt != null -> turnPrompt
                        trailingScores != null -> trailingScores
                        last != null && (last.type == "bid" || last.type == "trick") -> last.message
                        else -> ""
                    }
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
                        onSubmitBid = onSubmitBid,
                        onAskHelp = onAskHelp,
                        modifier = Modifier
                            .align(Alignment.BottomCenter)
                            .navigationBarsPadding()
                            .padding(
                                top = chromeTopDp,
                                bottom = (layout.handCardHeight + (if (layout.isCompactHeight) 6f else 16f)).dp,
                            )
                            .zIndex(350f),
                    )
                }

                // 8. Assist & Tutorial floating cards — never cover BidOverlay (r3-table-1) or center trick cards!
                val assistSideDock = layout.isCompactHeight && anyBidVisible && tableWidthDp >= 580f
                val portraitTrickClearH = (
                    (layout.paneHeight - layout.bottomSafeDp - layout.handCardHeight - 14f) -
                        (layout.trickClusterCenter.y + layout.trickCardHeight * 0.96f)
                    ).coerceAtLeast(108f)
                val assistModifier = when {
                    assistSideDock -> {
                        val sideW = ((tableWidthDp - 376f) / 2f).coerceIn(176f, 250f)
                        Modifier
                            .align(Alignment.CenterEnd)
                            .navigationBarsPadding()
                            .padding(top = chromeTopDp + 40.dp, end = (rightSafeDp + 8f).dp, bottom = 8.dp)
                            .widthIn(max = sideW.dp)
                            .zIndex(360f)
                    }
                    !layout.isCompactHeight && anyBidVisible -> {
                        // Portrait with BidOverlay (or watched read-only bid sheet): dock above bid sheet at TopCenter
                        Modifier
                            .align(Alignment.TopCenter)
                            .padding(top = chromeTopDp + 4.dp, start = 12.dp, end = 12.dp)
                            .zIndex(360f)
                    }
                    layout.isCompactHeight -> {
                        // Landscape playing: dock cleanly at TopCenter below score bar
                        Modifier
                            .align(Alignment.TopCenter)
                            .navigationBarsPadding()
                            .padding(top = chromeTopDp + 4.dp, bottom = (layout.handCardHeight + 10f).dp)
                            .zIndex(360f)
                    }
                    else -> {
                        // Portrait playing: sit strictly in the band between bottom trick card and player's hand
                        Modifier
                            .align(Alignment.BottomCenter)
                            .navigationBarsPadding()
                            .padding(bottom = (layout.handCardHeight + 10f).dp)
                            .heightIn(max = portraitTrickClearH.dp)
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
                if (table.isPureSpectator || table.isLazy) {
                    BottomSpectatorOrLazyPill(
                        table = table,
                        voice = voice,
                        onTableView = { onWatchHand(null) },
                        onGoActive = { onSendChat("/active") },
                        onInspectUser = onInspectUser,
                        modifier = Modifier
                            .align(Alignment.BottomCenter)
                            .navigationBarsPadding()
                            .padding(bottom = if (table.displayedHand.isNotEmpty()) (layout.handCardHeight + 62f).dp else 16.dp)
                            .zIndex(345f),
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
