package com.babonline.android.table

import androidx.compose.animation.core.*
import androidx.compose.foundation.BorderStroke
import androidx.compose.foundation.Canvas
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.filled.Lightbulb
import androidx.compose.material.icons.filled.School
import androidx.compose.material.icons.filled.Visibility
import androidx.compose.material3.Icon
import androidx.compose.material3.Surface
import androidx.compose.material3.Text
import androidx.compose.runtime.*
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.alpha
import androidx.compose.ui.draw.clip
import androidx.compose.ui.draw.rotate
import androidx.compose.ui.draw.scale
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.graphics.Brush
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.graphicsLayer
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.semantics.LiveRegionMode
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.clearAndSetSemantics
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.liveRegion
import androidx.compose.ui.semantics.role
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.semantics.stateDescription
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.IntOffset
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import androidx.compose.ui.zIndex
import com.babonline.android.model.*
import com.babonline.android.rules.BidRules
import com.babonline.android.rules.CardLegality
import com.babonline.android.store.VoiceUiState
import com.babonline.android.theme.BabPalette
import com.babonline.android.theme.BabRadius
import com.babonline.android.theme.seatAccentColor
import com.babonline.android.ui.components.BabAvatar
import com.babonline.android.ui.components.BundledAssetImage
import kotlinx.coroutines.delay
import kotlin.math.roundToInt

/**
 * Interactive native Jetpack Compose card table rendering BAB Online's felt, seats,
 * opponent card-back fans, bid bubbles, trick cluster, trick history, visual effects,
 * seat chat bubbles, and two-tap fanned hand.
 */
@Composable
fun CardTableSurface(
    table: TableState,
    layout: ComputedTableLayout,
    voice: VoiceUiState,
    onPlayCard: (Card) -> Unit,
    onIllegalCardTap: (String) -> Unit,
    onTapSeat: (Int) -> Unit,
    onEffectDone: (Long) -> Unit,
    onBubbleExpired: (Long) -> Unit,
    modifier: Modifier = Modifier,
) {
    val viewerPos = table.effectiveViewerPosition
    val seatCount = table.seatCount
    val backColor = CardBackColor.forHandNumber(table.handNo)
    val speakingUsers = remember(voice.peers) {
        voice.peers.filter { it.isSpeaking }.map { it.username.lowercase() }.toSet()
    }

    // Two-tap selection state (resets on deal/turn/trick changes)
    var liftedCardId by remember(table.dealSeq, table.trickNumber, table.myTurnToPlay) {
        mutableStateOf<String?>(null)
    }

    Box(modifier = modifier.fillMaxSize()) {
        // 1. Felt radial lamp gradient
        Canvas(modifier = Modifier.fillMaxSize().background(BabPalette.FeltEdge)) {
            val center = Offset(size.width * 0.50f, size.height * 0.48f)
            val radius = maxOf(size.width * 0.75f, size.height * 0.70f)
            drawRect(
                brush = Brush.radialGradient(
                    0.0f to BabPalette.FeltLight.copy(alpha = 0.95f),
                    0.46f to BabPalette.FeltBase.copy(alpha = 0.98f),
                    0.78f to BabPalette.FeltDeep,
                    1.0f to BabPalette.FeltEdge,
                    center = center,
                    radius = radius,
                )
            )
        }

        // 2. Opponent seats (LEFT, TOP [classic only], RIGHT, plus BOTTOM in plain spectator table view)
        val showBottomAsSeatPlate = table.isPureSpectator && table.shoulderPosition == null
        val opponentSlots = listOfNotNull(
            RelativeSeat.LEFT,
            if (table.mode == GameMode.CLASSIC) RelativeSeat.TOP else null,
            RelativeSeat.RIGHT,
            if (showBottomAsSeatPlate) RelativeSeat.BOTTOM else null,
        )
        for (slot in opponentSlots) {
            val pos = Positions.positionForRelativeSeat(slot, viewerPos, seatCount) ?: continue
            val seat = table.seats[pos] ?: continue
            val rawPt = layout.seatPositions[slot] ?: continue
            val compactHorizontal = layout.isCompactHeight && (slot == RelativeSeat.TOP || slot == RelativeSeat.BOTTOM)
            val plateWidth = if (compactHorizontal) 156f else 112f
            val ptX = rawPt.x - plateWidth / 2f
            val ptY = when {
                slot == RelativeSeat.BOTTOM -> layout.spectatorBottomPlateTopDp
                compactHorizontal -> rawPt.y - layout.avatarDiameter / 2f - 4f
                else -> rawPt.y - layout.avatarDiameter / 2f - 10f
            }
            val isTurn = table.currentTurn == pos && (table.phase == GamePhase.BIDDING || table.phase == GamePhase.PLAYING)
            val isSpeaking = seat.username.lowercase() in speakingUsers || (seat.ownerUsername?.lowercase() in speakingUsers)
            val watchersHere = table.spectators.count { it.shoulder == pos }

            OpponentSeatPlate(
                seat = seat,
                slot = slot,
                mode = table.mode,
                isDealer = table.dealer == pos,
                isTurn = isTurn,
                isSpeaking = isSpeaking,
                isBiddingPhase = table.phase == GamePhase.BIDDING,
                compactHorizontal = compactHorizontal,
                backColor = backColor,
                avatarSizeDp = layout.avatarDiameter,
                watchersCount = watchersHere,
                onClick = { onTapSeat(pos) },
                modifier = Modifier
                    .offset(
                        x = ptX.dp,
                        y = ptY.dp,
                    )
                    .zIndex(50f)
                    .testTag("seat_plate_$pos"),
            )
        }

        // 3. Trick History mini-piles (bottom-left of trick cluster)
        if (table.trickHistory.isNotEmpty() && table.phase == GamePhase.PLAYING) {
            val pileY = if (layout.isCompactHeight) {
                // Anchor near bottom-left in compact landscape so left seat's bid pill never collides with trick piles (r3-table-4).
                (layout.paneHeight - layout.bottomSafeDp - 56f)
                    .coerceAtLeast((layout.seatPositions[RelativeSeat.LEFT]?.y ?: layout.trickClusterCenter.y) + layout.avatarDiameter / 2f + 46f)
            } else {
                layout.trickClusterCenter.y + layout.trickCardHeight * 0.72f
            }
            TrickHistoryPiles(
                table = table,
                modifier = Modifier
                    .offset(
                        x = 12.dp,
                        y = pileY.dp,
                    )
                    .zIndex(20f),
            )
        }

        // 4. Current trick cards in center cluster (including local provisional play until server confirms)
        val provisionalCard = table.provisionalPlayCard
        val trickCardsToRender = buildList {
            for (played in table.currentTrick) add(played to false)
            if (provisionalCard != null && table.myPosition != null) {
                add(com.babonline.android.rules.PlayedCardEntry(table.myPosition, provisionalCard) to true)
            }
        }
        for ((idx, pair) in trickCardsToRender.withIndex()) {
            val (played, isProvisional) = pair
            key("trick_${table.trickNumber}_${played.position}_${played.card.id}") {
                val slot = Positions.relativeSeat(played.position, viewerPos, seatCount)
                val targetPt = layout.trickSlots[slot] ?: layout.trickClusterCenter
                val originPt = layout.seatPositions[slot] ?: layout.trickClusterCenter

                var arrived by remember { mutableStateOf(false) }
                LaunchedEffect(Unit) { arrived = true }

                val animX = animateFloatAsState(
                    targetValue = if (arrived) targetPt.x else originPt.x,
                    animationSpec = tween(250, easing = FastOutSlowInEasing),
                    label = "trickX_${played.position}",
                )
                val animY = animateFloatAsState(
                    targetValue = if (arrived) targetPt.y else originPt.y,
                    animationSpec = tween(250, easing = FastOutSlowInEasing),
                    label = "trickY_${played.position}",
                )
                val playerOwner = table.ownerName(played.position)
                val desc = if (isProvisional) {
                    "${played.card.spokenName}, sending your play"
                } else {
                    "${played.card.spokenName}, played by $playerOwner"
                }

                PlayingCardView(
                    card = played.card,
                    cornerRadius = 6.dp,
                    elevation = 6.dp,
                    contentDescriptionOverride = desc,
                    modifier = Modifier
                        .offset {
                            IntOffset(
                                ((animX.value - layout.trickCardWidth / 2f) * density).roundToInt(),
                                ((animY.value - layout.trickCardHeight / 2f) * density).roundToInt(),
                            )
                        }
                        .size(width = layout.trickCardWidth.dp, height = layout.trickCardHeight.dp)
                        .graphicsLayer { alpha = if (isProvisional) 0.86f else 1f }
                        .zIndex(30f + idx),
                )
            }
        }

        // 5. My seat (or over-the-shoulder watched seat) bid bubble & pips bar above the bottom hand
        val bottomSeatPos = table.myPosition ?: table.shoulderPosition
        val hideStripForBidOverlay = table.showMyBidSheet ||
            (table.isPureSpectator && table.shoulderPosition != null && table.phase == GamePhase.BIDDING && table.currentTurn == table.shoulderPosition)
        if (bottomSeatPos != null && !hideStripForBidOverlay && (table.phase == GamePhase.BIDDING || table.phase == GamePhase.PLAYING)) {
            val bottomSeat = table.seats[bottomSeatPos]
            if (bottomSeat != null) {
                val isSendingPlay = !table.isPureSpectator && table.pending?.action == "play"
                MySeatStatusStrip(
                    seat = bottomSeat,
                    mode = table.mode,
                    isDealer = table.dealer == bottomSeatPos,
                    isTurn = (table.myTurnToBid || table.myTurnToPlay) ||
                        (table.isPureSpectator && table.currentTurn == bottomSeatPos),
                    isSendingPlay = isSendingPlay,
                    isWatchedShoulder = table.isPureSpectator,
                    overrideHsi = if (table.isPureSpectator) table.shoulderHsi else null,
                    modifier = Modifier
                        .align(Alignment.TopCenter)
                        .offset(y = layout.stripTopDp.dp)
                        .zIndex(60f),
                )
            }
        }

        // 6. Interactive fanned hand (or over-the-shoulder watched hand)
        val displayedHand = table.displayedHandForRender
        if (displayedHand.isNotEmpty() && (table.phase == GamePhase.BIDDING || table.phase == GamePhase.PLAYING)) {
            val leadCard = table.currentTrick.firstOrNull()?.card
            val leadPos = table.leadPosition ?: table.currentTrick.firstOrNull()?.position
            val canTapToPlay = table.myTurnToPlay && !table.isPureSpectator
            val suggestedCard = table.activeHint?.suggestedCard

            val stepDp = TableLayoutSolver.computeHandStep(displayedHand.size, layout.handCardWidth, layout.paneWidth)
            val totalW = layout.handCardWidth + stepDp * (displayedHand.size - 1)
            val startX = (layout.paneWidth - totalW) / 2f

            for ((index, card) in displayedHand.withIndex()) {
                key(card.id) {
                    val legality = if (canTapToPlay && table.myPosition != null) {
                        CardLegality.canPlayCard(
                            card = card,
                            hand = displayedHand,
                            leadCard = leadCard,
                            trump = table.trump,
                            trumpBroken = table.trumpBroken,
                            isLeading = table.currentTrick.isEmpty(),
                            leadPosition = leadPos,
                            playerPosition = table.myPosition,
                            seatCount = seatCount,
                        )
                    } else {
                        com.babonline.android.rules.LegalityResult(true)
                    }

                    val isLifted = liftedCardId == card.id && canTapToPlay && legality.legal
                    val liftOffset = animateFloatAsState(
                        targetValue = if (isLifted) -layout.cardLiftDp else 0f,
                        animationSpec = tween(150, easing = FastOutSlowInEasing),
                        label = "lift_${card.id}",
                    )
                    val centerFrac = if (displayedHand.size > 1) {
                        (index.toFloat() / (displayedHand.size - 1)) * 2f - 1f
                    } else 0f
                    val angle = centerFrac * (displayedHand.size.coerceAtMost(10) * 0.7f)
                    val arcDrop = (centerFrac * centerFrac) * 8f

                    val xDp = startX + stepDp * index
                    val baseYDp = layout.handCenterY - layout.handCardHeight / 2f + arcDrop
                    val isSuggested = suggestedCard == card
                    val spokenDesc = buildString {
                        append(card.spokenName)
                        if (isSuggested) append(", suggested")
                    }
                    val spokenState = when {
                        table.pending?.action == "play" -> "Your card is on its way"
                        table.isPureSpectator -> null
                        table.phase == GamePhase.BIDDING -> "Bid first"
                        table.stage == SnapshotStage.TRICK_RESOLVING -> "Waiting for next trick"
                        !canTapToPlay -> "Wait for your turn"
                        !legality.legal -> "Cannot be played: ${legality.reason ?: "illegal play"}"
                        isLifted -> "Selected, tap again to play"
                        else -> "Playable"
                    }

                    PlayingCardView(
                        card = card,
                        dimmed = canTapToPlay && !legality.legal,
                        suggested = isSuggested,
                        cornerRadius = 8.dp,
                        elevation = if (isLifted) 12.dp else 4.dp,
                        contentDescriptionOverride = null,
                        modifier = Modifier
                            .offset {
                                IntOffset(
                                    (xDp * density).roundToInt(),
                                    ((baseYDp + liftOffset.value) * density).roundToInt(),
                                )
                            }
                            .size(width = layout.handCardWidth.dp, height = layout.handCardHeight.dp)
                            .rotate(angle)
                            .zIndex(if (isLifted) 140f else 100f + index)
                            .semantics {
                                contentDescription = spokenDesc
                                if (spokenState != null) stateDescription = spokenState
                                if (canTapToPlay) role = Role.Button
                            }
                            .clickable(enabled = canTapToPlay) {
                                if (!legality.legal) {
                                    onIllegalCardTap(legality.reason ?: "Illegal play")
                                } else if (liftedCardId == card.id) {
                                    liftedCardId = null
                                    onPlayCard(card)
                                } else {
                                    liftedCardId = card.id
                                }
                            },
                    )
                }
            }
        }

        // 7. Special Effects (Bore, Over-Trump, Rainbow, Trick Sweep)
        for (effect in table.effects) {
            key(effect.id) {
                TableEffectOverlay(
                    effect = effect,
                    layout = layout,
                    viewerPos = viewerPos,
                    seatCount = seatCount,
                    onFinished = { onEffectDone(effect.id) },
                )
            }
        }

        // 8. Ephemeral Chat Bubbles over the felt
        for (bubble in table.chatBubbles) {
            key(bubble.id) {
                LaunchedEffect(bubble.id) {
                    delay(4_500L)
                    onBubbleExpired(bubble.id)
                }
                val anchor = if (bubble.isSpectator || bubble.position == null) {
                    TablePoint(layout.paneWidth / 2f, layout.handCenterY - layout.handCardHeight / 2f - 68f)
                } else {
                    val slot = Positions.relativeSeat(bubble.position, viewerPos, seatCount)
                    layout.seatPositions[slot] ?: layout.trickClusterCenter
                }
                Surface(
                    color = if (bubble.isSpectator) BabPalette.FeltLight.copy(alpha = 0.95f) else BabPalette.TextPrimary.copy(alpha = 0.93f),
                    shape = RoundedCornerShape(14.dp),
                    shadowElevation = 6.dp,
                    modifier = Modifier
                        .offset(
                            x = (anchor.x - 90f).coerceIn(12f, layout.paneWidth - 192f).dp,
                            y = (anchor.y - 46f).coerceIn(80f, layout.paneHeight - 120f).dp,
                        )
                        .widthIn(max = 180.dp)
                        .zIndex(290f),
                ) {
                    Text(
                        text = if (bubble.isSpectator) "${bubble.username}: ${bubble.message}" else bubble.message,
                        color = if (bubble.isSpectator) BabPalette.TextPrimary else BabPalette.TextOnLight,
                        fontSize = 12.sp,
                        fontWeight = FontWeight.Medium,
                        maxLines = 3,
                        overflow = TextOverflow.Ellipsis,
                        modifier = Modifier.padding(horizontal = 10.dp, vertical = 6.dp),
                    )
                }
            }
        }
    }
}

@Composable
private fun TurnGlowRing(avatarSizeDp: Float) {
    val infinite = rememberInfiniteTransition(label = "turnPulse")
    val glowAlpha = infinite.animateFloat(
        initialValue = 0.22f,
        targetValue = 0.55f,
        animationSpec = infiniteRepeatable(
            animation = tween(durationMillis = 800, easing = FastOutSlowInEasing),
            repeatMode = RepeatMode.Reverse,
        ),
        label = "turnGlowAlpha",
    )
    Box(
        modifier = Modifier
            .size((avatarSizeDp + 14f).dp)
            .graphicsLayer { alpha = glowAlpha.value }
            .clip(CircleShape)
            .background(BabPalette.Gold),
    )
}

@Composable
private fun OpponentSeatPlate(
    seat: SeatInfo,
    slot: RelativeSeat,
    mode: GameMode,
    isDealer: Boolean,
    isTurn: Boolean,
    isSpeaking: Boolean,
    isBiddingPhase: Boolean,
    compactHorizontal: Boolean = false,
    backColor: CardBackColor,
    avatarSizeDp: Float,
    watchersCount: Int,
    onClick: () -> Unit,
    modifier: Modifier = Modifier,
) {
    val accent = seatAccentColor(seat.position, mode)
    val seatSpoken = buildString {
        append(seat.ownerName)
        if (isDealer) append(", dealer")
        if (isTurn) append(", current turn")
        seat.bid?.let { b ->
            if (isBiddingPhase) append(", bid $b") else append(", ${seat.tricksWon} of $b tricks")
        }
        if (seat.cardsInHand > 0) append(", ${seat.cardsInHand} cards")
        if (seat.isDisconnected) append(", disconnected")
    }
    if (compactHorizontal) {
        Row(
            verticalAlignment = Alignment.CenterVertically,
            horizontalArrangement = Arrangement.spacedBy(6.dp),
            modifier = modifier
                .width(156.dp)
                .semantics(mergeDescendants = true) {
                    contentDescription = seatSpoken
                    role = Role.Button
                }
                .clickable(onClick = onClick),
        ) {
            Box(contentAlignment = Alignment.Center) {
                if (isTurn) TurnGlowRing(avatarSizeDp = avatarSizeDp)
                if (isSpeaking) {
                    Box(
                        modifier = Modifier
                            .size((avatarSizeDp + 8f).dp)
                            .clip(CircleShape)
                            .border(2.dp, BabPalette.Success, CircleShape),
                    )
                }
                BabAvatar(
                    username = seat.username,
                    stockPic = seat.stockPic,
                    avatarUrl = seat.avatarUrl,
                    isBot = seat.isBot,
                    size = avatarSizeDp.dp,
                    ringColor = accent,
                    ringWidth = 2.dp,
                )
                if (isDealer) {
                    Box(
                        contentAlignment = Alignment.Center,
                        modifier = Modifier
                            .align(Alignment.TopEnd)
                            .offset(x = 6.dp, y = (-3).dp)
                            .size(16.dp)
                            .clip(CircleShape)
                            .background(BabPalette.Gold)
                            .border(1.dp, BabPalette.Surface0, CircleShape),
                    ) {
                        BundledAssetImage("avatars/frog.webp", "Dealer", modifier = Modifier.size(13.dp))
                    }
                }
                if (seat.askedHelp || seat.tutorial) {
                    Box(
                        contentAlignment = Alignment.Center,
                        modifier = Modifier
                            .align(Alignment.BottomStart)
                            .offset(x = (-5).dp, y = 3.dp)
                            .size(16.dp)
                            .clip(CircleShape)
                            .background(BabPalette.Surface0.copy(alpha = 0.92f))
                            .border(1.dp, BabPalette.LineStrong, CircleShape),
                    ) {
                        Icon(
                            imageVector = if (seat.askedHelp) Icons.Default.Lightbulb else Icons.Default.School,
                            contentDescription = if (seat.askedHelp) "Asked for help" else "Tutorial active",
                            tint = if (seat.askedHelp) BabPalette.Gold else BabPalette.Primary,
                            modifier = Modifier.size(10.dp),
                        )
                    }
                }
                if (watchersCount > 0) {
                    Surface(
                        color = BabPalette.Surface0.copy(alpha = 0.9f),
                        shape = RoundedCornerShape(BabRadius.pill),
                        border = BorderStroke(1.dp, BabPalette.TeamA.copy(alpha = 0.7f)),
                        modifier = Modifier
                            .align(Alignment.TopStart)
                            .offset(x = (-6).dp, y = (-4).dp),
                    ) {
                        Row(
                            verticalAlignment = Alignment.CenterVertically,
                            horizontalArrangement = Arrangement.spacedBy(2.dp),
                            modifier = Modifier.padding(horizontal = 4.dp, vertical = 1.dp),
                        ) {
                            Icon(Icons.Default.Visibility, null, tint = BabPalette.TeamA, modifier = Modifier.size(9.dp))
                            if (watchersCount > 1) {
                                Text("$watchersCount", color = BabPalette.TextPrimary, fontSize = 8.sp, fontWeight = FontWeight.Bold)
                            }
                        }
                    }
                }
            }
            Column(verticalArrangement = Arrangement.spacedBy(2.dp), modifier = Modifier.weight(1f)) {
                Surface(
                    color = BabPalette.Surface2.copy(alpha = 0.88f),
                    shape = RoundedCornerShape(6.dp),
                    border = BorderStroke(1.dp, if (seat.isDisconnected) BabPalette.Warning else BabPalette.LineSubtle),
                ) {
                    Text(
                        text = seat.username,
                        color = if (seat.isDisconnected) BabPalette.Warning else BabPalette.TextPrimary,
                        fontSize = 10.sp,
                        fontWeight = FontWeight.SemiBold,
                        maxLines = 1,
                        overflow = TextOverflow.Ellipsis,
                        modifier = Modifier.padding(horizontal = 5.dp, vertical = 1.dp),
                    )
                }
                if (seat.bid != null || (!isBiddingPhase && seat.tricksWon > 0)) {
                    val isBore = BidRules.isBore(seat.bid)
                    Surface(
                        color = BabPalette.Surface2.copy(alpha = 0.90f),
                        shape = RoundedCornerShape(BabRadius.pill),
                        border = BorderStroke(1.dp, if (isBore) BabPalette.DangerSolid else BabPalette.Primary.copy(alpha = 0.7f)),
                    ) {
                        Text(
                            text = if (isBiddingPhase) "Bid ${seat.bid}" else "${seat.tricksWon}/${seat.bid ?: "-"}",
                            color = if (isBore) BabPalette.Warning else BabPalette.TextPrimary,
                            fontSize = 10.sp,
                            fontWeight = FontWeight.Bold,
                            modifier = Modifier.padding(horizontal = 6.dp, vertical = 1.dp),
                        )
                    }
                }
            }
        }
        return
    }
    Column(
        horizontalAlignment = Alignment.CenterHorizontally,
        modifier = modifier
            .width(112.dp)
            .semantics(mergeDescendants = true) {
                contentDescription = seatSpoken
                role = Role.Button
            }
            .clickable(onClick = onClick),
    ) {
        Box(contentAlignment = Alignment.Center) {
            // Turn gold glow behind avatar (only animates while this seat is on turn)
            if (isTurn) {
                TurnGlowRing(avatarSizeDp = avatarSizeDp)
            }
            // Speaking green ring
            if (isSpeaking) {
                Box(
                    modifier = Modifier
                        .size((avatarSizeDp + 10f).dp)
                        .clip(CircleShape)
                        .border(2.5.dp, BabPalette.Success, CircleShape),
                )
            }

            BabAvatar(
                username = seat.username,
                stockPic = seat.stockPic,
                avatarUrl = seat.avatarUrl,
                isBot = seat.isBot,
                size = avatarSizeDp.dp,
                ringColor = accent,
                ringWidth = 2.dp,
            )

            // Dealer frog badge
            if (isDealer) {
                Box(
                    contentAlignment = Alignment.Center,
                    modifier = Modifier
                        .align(Alignment.TopEnd)
                        .offset(x = 8.dp, y = (-4).dp)
                        .size(22.dp)
                        .clip(CircleShape)
                        .background(BabPalette.Gold)
                        .border(1.dp, BabPalette.Surface0, CircleShape),
                ) {
                    BundledAssetImage(
                        assetPath = "avatars/frog.webp",
                        contentDescription = "Dealer",
                        modifier = Modifier.size(18.dp),
                    )
                }
            }

            // /help or /tutorial badge on avatar
            if (seat.askedHelp || seat.tutorial) {
                Box(
                    contentAlignment = Alignment.Center,
                    modifier = Modifier
                        .align(Alignment.BottomStart)
                        .offset(x = (-6).dp, y = 4.dp)
                        .size(20.dp)
                        .clip(CircleShape)
                        .background(BabPalette.Surface0.copy(alpha = 0.92f))
                        .border(1.dp, BabPalette.LineStrong, CircleShape),
                ) {
                    Icon(
                        imageVector = if (seat.askedHelp) Icons.Default.Lightbulb else Icons.Default.School,
                        contentDescription = if (seat.askedHelp) "Asked for help" else "Tutorial active",
                        tint = if (seat.askedHelp) BabPalette.Gold else BabPalette.Primary,
                        modifier = Modifier.size(12.dp),
                    )
                }
            }

            // Watcher count eye chip
            if (watchersCount > 0) {
                Surface(
                    color = BabPalette.Surface0.copy(alpha = 0.9f),
                    shape = RoundedCornerShape(BabRadius.pill),
                    border = BorderStroke(1.dp, BabPalette.TeamA.copy(alpha = 0.7f)),
                    modifier = Modifier
                        .align(Alignment.TopStart)
                        .offset(x = (-8).dp, y = (-6).dp),
                ) {
                    Row(
                        verticalAlignment = Alignment.CenterVertically,
                        horizontalArrangement = Arrangement.spacedBy(2.dp),
                        modifier = Modifier.padding(horizontal = 5.dp, vertical = 1.dp),
                    ) {
                        Icon(Icons.Default.Visibility, null, tint = BabPalette.TeamA, modifier = Modifier.size(10.dp))
                        if (watchersCount > 1) {
                            Text("$watchersCount", color = BabPalette.TextPrimary, fontSize = 9.sp, fontWeight = FontWeight.Bold)
                        }
                    }
                }
            }
        }

        Spacer(Modifier.height(3.dp))

        // Nameplate
        Surface(
            color = BabPalette.Surface2.copy(alpha = 0.88f),
            shape = RoundedCornerShape(6.dp),
            border = BorderStroke(1.dp, if (seat.isDisconnected) BabPalette.Warning else BabPalette.LineSubtle),
        ) {
            Text(
                text = seat.username,
                color = if (seat.isDisconnected) BabPalette.Warning else BabPalette.TextPrimary,
                fontSize = 11.sp,
                fontWeight = FontWeight.SemiBold,
                maxLines = 1,
                overflow = TextOverflow.Ellipsis,
                modifier = Modifier.padding(horizontal = 6.dp, vertical = 2.dp),
            )
        }

        // Bid bubble & trick pips
        if (seat.bid != null || (!isBiddingPhase && seat.tricksWon > 0)) {
            Spacer(Modifier.height(3.dp))
            val isBore = BidRules.isBore(seat.bid)
            Surface(
                color = BabPalette.Surface2.copy(alpha = 0.90f),
                shape = RoundedCornerShape(BabRadius.pill),
                border = BorderStroke(1.dp, if (isBore) BabPalette.DangerSolid else BabPalette.Primary.copy(alpha = 0.7f)),
            ) {
                Text(
                    text = if (isBiddingPhase) {
                        "Bid ${seat.bid}"
                    } else {
                        "${seat.tricksWon}/${seat.bid ?: "-"}"
                    },
                    color = if (isBore) BabPalette.Warning else BabPalette.TextPrimary,
                    fontSize = 11.sp,
                    fontWeight = FontWeight.Bold,
                    modifier = Modifier.padding(horizontal = 7.dp, vertical = 2.dp),
                )
            }
        }

        // Mini opponent card-back fan (TOP seat, plus BOTTOM seat in plain spectator view)
        if (seat.cardsInHand > 0 && (slot == RelativeSeat.TOP || slot == RelativeSeat.BOTTOM)) {
            Spacer(Modifier.height(2.dp))
            val count = seat.cardsInHand.coerceAtMost(10)
            Box(
                modifier = Modifier
                    .height(22.dp)
                    .width((count * 7 + 16).dp)
                    .clearAndSetSemantics {},
            ) {
                for (i in 0 until count) {
                    CardBackView(
                        color = backColor,
                        cornerRadius = 2.dp,
                        elevation = 1.dp,
                        smallHint = true,
                        decorative = true,
                        modifier = Modifier
                            .offset(x = (i * 7).dp)
                            .size(width = 15.dp, height = 21.dp),
                    )
                }
            }
        }
    }
}

@Composable
private fun MySeatStatusStrip(
    seat: SeatInfo,
    mode: GameMode,
    isDealer: Boolean,
    isTurn: Boolean,
    isSendingPlay: Boolean = false,
    isWatchedShoulder: Boolean = false,
    overrideHsi: Double? = null,
    modifier: Modifier = Modifier,
) {
    val accent = seatAccentColor(seat.position, mode)
    val displayHsi = overrideHsi ?: seat.hsi
    val statusText = when {
        isSendingPlay -> "Your card is on its way…"
        isTurn && !isWatchedShoulder -> "Your turn"
        isTurn && isWatchedShoulder -> "${seat.ownerName}'s turn"
        else -> seat.ownerName
    }
    Surface(
        color = BabPalette.Surface2.copy(alpha = 0.88f),
        shape = RoundedCornerShape(BabRadius.pill),
        border = BorderStroke(1.dp, if (isTurn) BabPalette.Gold else accent.copy(alpha = 0.6f)),
        modifier = modifier.semantics {
            liveRegion = LiveRegionMode.Polite
        },
    ) {
        Row(
            verticalAlignment = Alignment.CenterVertically,
            horizontalArrangement = Arrangement.spacedBy(8.dp),
            modifier = Modifier.padding(horizontal = 12.dp, vertical = 4.dp),
        ) {
            if (isDealer) {
                BundledAssetImage("avatars/frog.webp", "Dealer", modifier = Modifier.size(16.dp))
            }
            Text(
                text = statusText,
                color = if (isTurn) BabPalette.Gold else BabPalette.TextPrimary,
                fontSize = 12.sp,
                fontWeight = FontWeight.Bold,
            )
            seat.bid?.let { b ->
                Text("Bid $b", color = BabPalette.TextSecondary, fontSize = 12.sp, fontWeight = FontWeight.SemiBold)
            }
            Text("Won ${seat.tricksWon}", color = accent, fontSize = 12.sp, fontWeight = FontWeight.SemiBold)
            displayHsi?.let { h ->
                Text("HSI ${h.roundToInt()}", color = BabPalette.TextDim, fontSize = 11.sp)
            }
        }
    }
}

@Composable
private fun TrickHistoryPiles(
    table: TableState,
    modifier: Modifier = Modifier,
) {
    Surface(
        color = BabPalette.Surface1.copy(alpha = 0.78f),
        shape = RoundedCornerShape(8.dp),
        border = BorderStroke(1.dp, BabPalette.LineSubtle),
        modifier = modifier,
    ) {
        if (table.mode == GameMode.GYB) {
            Column(modifier = Modifier.padding(6.dp), verticalArrangement = Arrangement.spacedBy(3.dp)) {
                for (pos in 1..3) {
                    val won = table.seats[pos]?.tricksWon ?: 0
                    val bid = table.seats[pos]?.bid?.toIntOrNull()
                    val color = seatAccentColor(pos, GameMode.GYB)
                    Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(3.dp)) {
                        Text(
                            com.babonline.android.ui.game.shortDisplayName(table.ownerName(pos), 4),
                            color = color,
                            fontSize = 9.sp,
                            fontWeight = FontWeight.Bold,
                            maxLines = 1,
                            overflow = TextOverflow.Ellipsis,
                            modifier = Modifier.width(38.dp),
                        )
                        val pips = maxOf(won, bid ?: 0).coerceAtMost(13)
                        for (i in 0 until pips) {
                            val filled = i < won
                            val over = bid != null && i >= bid && filled
                            Box(
                                modifier = Modifier
                                    .size(width = 7.dp, height = 10.dp)
                                    .clip(RoundedCornerShape(2.dp))
                                    .background(
                                        when {
                                            over -> BabPalette.Gold
                                            filled -> color
                                            else -> BabPalette.Surface3
                                        }
                                    )
                            )
                        }
                    }
                }
            }
        } else {
            val anchorPos = table.shoulderPosition ?: table.myPosition
            val firstTeam = anchorPos?.let { Positions.teamOf(it) } ?: 1
            val secondTeam = if (firstTeam == 1) 2 else 1
            val firstWon = if (firstTeam == 1) table.tricks.team1 else table.tricks.team2
            val firstBid = if (firstTeam == 1) table.teamBids?.team1 ?: 0 else table.teamBids?.team2 ?: 0
            val secondWon = if (secondTeam == 1) table.tricks.team1 else table.tricks.team2
            val secondBid = if (secondTeam == 1) table.teamBids?.team1 ?: 0 else table.teamBids?.team2 ?: 0

            val pA1 = if (firstTeam == 1) 1 else 2
            val pA2 = if (firstTeam == 1) 3 else 4
            val pB1 = if (secondTeam == 1) 1 else 2
            val pB2 = if (secondTeam == 1) 3 else 4
            val firstLabel = "${com.babonline.android.ui.game.shortDisplayName(table.ownerName(pA1), 3)}/${com.babonline.android.ui.game.shortDisplayName(table.ownerName(pA2), 3)}"
            val secondLabel = "${com.babonline.android.ui.game.shortDisplayName(table.ownerName(pB1), 3)}/${com.babonline.android.ui.game.shortDisplayName(table.ownerName(pB2), 3)}"

            Column(modifier = Modifier.padding(6.dp), verticalArrangement = Arrangement.spacedBy(4.dp)) {
                TeamPileRow(firstLabel, firstWon, firstBid, if (firstTeam == 1) BabPalette.TeamA else BabPalette.TeamB)
                TeamPileRow(secondLabel, secondWon, secondBid, if (secondTeam == 1) BabPalette.TeamA else BabPalette.TeamB)
            }
        }
    }
}

@Composable
private fun TeamPileRow(label: String, won: Int, bid: Int, teamColor: Color) {
    val pips = maxOf(won, bid).coerceAtMost(13)
    Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(3.dp)) {
        Text(label, color = teamColor, fontSize = 9.sp, fontWeight = FontWeight.Bold, maxLines = 1, overflow = TextOverflow.Ellipsis, modifier = Modifier.width(56.dp))
        for (i in 0 until pips) {
            val filled = i < won
            val over = filled && i >= bid
            Box(
                modifier = Modifier
                    .size(width = 8.dp, height = 12.dp)
                    .clip(RoundedCornerShape(2.dp))
                    .background(
                        when {
                            over -> BabPalette.Gold
                            filled -> teamColor
                            else -> BabPalette.Surface3
                        }
                    )
            )
        }
    }
}

@Composable
private fun TableEffectOverlay(
    effect: TableVisualEffect,
    layout: ComputedTableLayout,
    viewerPos: Int,
    seatCount: Int,
    onFinished: () -> Unit,
) {
    when (effect) {
        is TableVisualEffect.Bore -> {
            val asset = when (effect.level) {
                "2B" -> "images/2b.png"
                "3B" -> "images/3b.png"
                "4B" -> "images/4b.png"
                else -> "images/b.png"
            }
            AnimatedSpritePopup(
                assetPath = asset,
                desc = "${effect.level} Bore",
                center = layout.trickClusterCenter,
                sizeDp = 110f,
                holdMs = 1500L,
                onFinished = onFinished,
            )
        }
        is TableVisualEffect.OverTrump -> {
            AnimatedSpritePopup(
                assetPath = "images/ot.png",
                desc = "Over Trump",
                center = TablePoint(layout.trickClusterCenter.x - 42f, layout.trickClusterCenter.y - 46f),
                sizeDp = 96f,
                holdMs = 1500L,
                onFinished = onFinished,
            )
        }
        is TableVisualEffect.Rainbow -> {
            val slot = Positions.relativeSeat(effect.position, viewerPos, seatCount)
            val center = layout.seatPositions[slot] ?: layout.trickClusterCenter
            AnimatedSpritePopup(
                assetPath = "images/rainbow1.png",
                desc = "Rainbow",
                center = center,
                sizeDp = 92f,
                holdMs = 2000L,
                onFinished = onFinished,
            )
        }
        is TableVisualEffect.TrickSweep -> {
            val slot = Positions.relativeSeat(effect.winnerPosition, viewerPos, seatCount)
            val dest = layout.seatPositions[slot] ?: layout.trickClusterCenter
            val progress = remember { Animatable(0f) }
            LaunchedEffect(effect.id) {
                try {
                    progress.animateTo(1f, tween(380, easing = FastOutLinearInEasing))
                } finally {
                    onFinished()
                }
            }
            val t = progress.value
            val scale = 1f - 0.5f * t
            val alpha = 1f - t
            for (entry in effect.cards) {
                val fromSlot = Positions.relativeSeat(entry.position, viewerPos, seatCount)
                val from = layout.trickSlots[fromSlot] ?: layout.trickClusterCenter
                val curX = from.x + (dest.x - from.x) * t
                val curY = from.y + (dest.y - from.y) * t
                PlayingCardView(
                    card = entry.card,
                    modifier = Modifier
                        .offset {
                            IntOffset(
                                ((curX - layout.trickCardWidth / 2f) * density).roundToInt(),
                                ((curY - layout.trickCardHeight / 2f) * density).roundToInt(),
                            )
                        }
                        .size(layout.trickCardWidth.dp, layout.trickCardHeight.dp)
                        .scale(scale)
                        .alpha(alpha)
                        .zIndex(210f),
                )
            }
        }
    }
}

@Composable
internal fun AnimatedSpritePopup(
    assetPath: String,
    desc: String,
    center: TablePoint,
    sizeDp: Float,
    holdMs: Long,
    onFinished: () -> Unit,
) {
    val scale = remember { Animatable(0.4f) }
    val alpha = remember { Animatable(0f) }
    // Drive scale and alpha in separate Animatables without cross-mutating alpha (M2: avoids MutatorMutex
    // cancellation under MotionDurationScale == 0 or slow frames), and guarantee onFinished() via finally.
    LaunchedEffect(assetPath, center) {
        scale.animateTo(1.15f, tween(300, easing = FastOutSlowInEasing))
    }
    LaunchedEffect(assetPath, holdMs) {
        try {
            alpha.animateTo(1f, tween(260))
            delay(holdMs)
            alpha.animateTo(0f, tween(450))
        } finally {
            onFinished()
        }
    }
    BundledAssetImage(
        assetPath = assetPath,
        contentDescription = desc,
        modifier = Modifier
            .offset(x = (center.x - sizeDp / 2f).dp, y = (center.y - sizeDp / 2f).dp)
            .size(sizeDp.dp)
            .scale(scale.value)
            .alpha(alpha.value)
            .zIndex(250f),
    )
}
