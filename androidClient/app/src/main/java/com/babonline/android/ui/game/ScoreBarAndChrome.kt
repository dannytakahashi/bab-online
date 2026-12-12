package com.babonline.android.ui.game

import androidx.compose.foundation.BorderStroke
import androidx.compose.foundation.Canvas
import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.filled.ChevronRight
import androidx.compose.material.icons.filled.Visibility
import androidx.compose.material.icons.filled.WifiOff
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.drawscope.Stroke
import androidx.compose.ui.input.pointer.PointerEventPass
import androidx.compose.ui.input.pointer.pointerInput
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.semantics.clearAndSetSemantics
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.semantics.stateDescription
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import com.babonline.android.model.*
import com.babonline.android.store.VoiceUiState
import com.babonline.android.table.TakeBackStyle
import com.babonline.android.theme.BabPalette
import com.babonline.android.theme.BabRadius
import com.babonline.android.theme.seatAccentColor
import com.babonline.android.theme.suitColorOnDark
import com.babonline.android.ui.components.BabAvatar

@Composable
fun ScoreBar(
    table: TableState,
    onOpenScorecard: () -> Unit,
    modifier: Modifier = Modifier,
) {
    Surface(
        color = BabPalette.Surface1.copy(alpha = 0.92f),
        border = BorderStroke(1.dp, BabPalette.LineSubtle),
        modifier = modifier
            .fillMaxWidth()
            .clickable(onClick = onOpenScorecard),
    ) {
        if (table.mode == GameMode.GYB) {
            GybScoreBarContent(table)
        } else {
            ClassicScoreBarContent(table)
        }
    }
}

@Composable
private fun ClassicScoreBarContent(table: TableState) {
    val viewerPos = table.shoulderPosition ?: table.myPosition ?: 1
    val myTeam = Positions.teamOf(viewerPos)
    val leftTeam = myTeam
    val rightTeam = if (myTeam == 1) 2 else 1

    val partnerPos = Positions.partnerOf(viewerPos)
    val opp1Pos = (viewerPos % 4) + 1
    val opp2Pos = Positions.partnerOf(opp1Pos)

    val leftNames = pairNames(table, viewerPos, partnerPos)
    val rightNames = pairNames(table, opp1Pos, opp2Pos)
    val leftScore = if (leftTeam == 1) table.score.team1 else table.score.team2
    val rightScore = if (rightTeam == 1) table.score.team1 else table.score.team2
    val leftMult = if (leftTeam == 1) table.mults.team1 else table.mults.team2
    val rightMult = if (rightTeam == 1) table.mults.team1 else table.mults.team2
    val leftBidTotal = if (leftTeam == 1) table.teamBids?.team1 else table.teamBids?.team2
    val rightBidTotal = if (rightTeam == 1) table.teamBids?.team1 else table.teamBids?.team2
    val leftBidPair = pairBidsText(table, viewerPos, partnerPos)
    val rightBidPair = pairBidsText(table, opp1Pos, opp2Pos)
    val leftTricks = if (leftTeam == 1) table.tricks.team1 else table.tricks.team2
    val rightTricks = if (rightTeam == 1) table.tricks.team1 else table.tricks.team2
    val leftColor = if (leftTeam == 1) BabPalette.TeamA else BabPalette.TeamB
    val rightColor = if (rightTeam == 1) BabPalette.TeamA else BabPalette.TeamB

    Row(
        verticalAlignment = Alignment.CenterVertically,
        modifier = Modifier
            .fillMaxWidth()
            .windowInsetsPadding(WindowInsets.safeDrawing.only(WindowInsetsSides.Horizontal + WindowInsetsSides.Top))
            .padding(horizontal = 8.dp, vertical = 6.dp),
    ) {
        TeamScoreColumn(
            names = leftNames,
            score = leftScore,
            mult = leftMult,
            bidPair = leftBidPair,
            bidTotal = leftBidTotal,
            tricks = leftTricks,
            color = leftColor,
            modifier = Modifier.weight(1f),
        )

        CenterTrumpColumn(table = table, modifier = Modifier.width(104.dp))

        TeamScoreColumn(
            names = rightNames,
            score = rightScore,
            mult = rightMult,
            bidPair = rightBidPair,
            bidTotal = rightBidTotal,
            tricks = rightTricks,
            color = rightColor,
            modifier = Modifier.weight(1f),
        )
    }
}

@Composable
private fun TeamScoreColumn(
    names: String,
    score: Int,
    mult: Int,
    bidPair: String?,
    bidTotal: Int?,
    tricks: Int,
    color: androidx.compose.ui.graphics.Color,
    modifier: Modifier = Modifier,
) {
    val boreBadge = when (mult) {
        2 -> "B"
        4 -> "2B"
        8 -> "3B"
        16 -> "4B"
        else -> null
    }
    Column(
        horizontalAlignment = Alignment.CenterHorizontally,
        verticalArrangement = Arrangement.spacedBy(1.dp),
        modifier = modifier.padding(horizontal = 2.dp),
    ) {
        Text(
            text = names.ifEmpty { " " },
            color = BabPalette.TextDim,
            fontSize = 11.sp,
            maxLines = 1,
            overflow = TextOverflow.Ellipsis,
        )
        Row(
            verticalAlignment = Alignment.CenterVertically,
            horizontalArrangement = Arrangement.spacedBy(4.dp),
        ) {
            // Invisible mirror badge keeps the score digit dead-center when a bore badge is shown
            if (boreBadge != null) {
                Text(
                    text = boreBadge,
                    color = androidx.compose.ui.graphics.Color.Transparent,
                    fontSize = 10.sp,
                    fontWeight = FontWeight.Bold,
                    modifier = Modifier.padding(horizontal = 3.dp),
                )
            }
            Text(
                text = "$score",
                color = color,
                fontSize = 20.sp,
                fontWeight = FontWeight.ExtraBold,
                maxLines = 1,
            )
            if (boreBadge != null) {
                Surface(color = BabPalette.Warning.copy(alpha = 0.22f), shape = RoundedCornerShape(4.dp)) {
                    Text(
                        text = boreBadge,
                        color = BabPalette.Warning,
                        fontSize = 10.sp,
                        fontWeight = FontWeight.Bold,
                        modifier = Modifier.padding(horizontal = 4.dp, vertical = 1.dp),
                    )
                }
            }
        }
        // D10: Bullseye target icon before the bids (matching ios-trick-mid-lead3.png / ios-bidding-mid.png)
        Row(
            verticalAlignment = Alignment.CenterVertically,
            horizontalArrangement = Arrangement.spacedBy(4.dp),
        ) {
            if (bidPair != null) {
                Canvas(
                    modifier = Modifier
                        .size(12.dp)
                        .clearAndSetSemantics {},
                ) {
                    val stroke = Stroke(width = 1.1.dp.toPx())
                    val rOuter = size.minDimension / 2f - 0.6.dp.toPx()
                    drawCircle(color = BabPalette.TextSecondary, radius = rOuter, style = stroke)
                    drawCircle(color = BabPalette.TextSecondary, radius = rOuter * 0.56f, style = stroke)
                    drawCircle(color = BabPalette.TextSecondary, radius = rOuter * 0.22f)
                }
            }
            val tricksLine = buildString {
                if (bidPair != null) {
                    append(bidPair)
                    append("  ")
                }
                append("Tricks: ")
                append(tricks)
                if (bidTotal != null) {
                    append("/")
                    append(bidTotal)
                }
            }
            Text(
                text = tricksLine,
                color = BabPalette.TextSecondary,
                fontSize = 11.sp,
                fontWeight = FontWeight.Medium,
                maxLines = 1,
                overflow = TextOverflow.Ellipsis,
            )
        }
    }
}

@Composable
private fun GybScoreBarContent(table: TableState) {
    val startPos = table.myPosition ?: 1
    val ordered = listOf(startPos, (startPos % 3) + 1, ((startPos + 1) % 3) + 1)
    Row(
        verticalAlignment = Alignment.CenterVertically,
        modifier = Modifier
            .fillMaxWidth()
            .windowInsetsPadding(WindowInsets.safeDrawing.only(WindowInsetsSides.Horizontal + WindowInsetsSides.Top))
            .padding(horizontal = 8.dp, vertical = 6.dp),
    ) {
        ordered.forEach { pos ->
            val seat = table.seats[pos]
            val score = table.gybScores.getOrElse(pos - 1) { 0 }
            val color = seatAccentColor(pos, GameMode.GYB)
            val isMe = pos == table.myPosition
            Column(
                horizontalAlignment = Alignment.CenterHorizontally,
                modifier = Modifier.weight(1f),
            ) {
                Text(
                    text = seat?.ownerName ?: "P$pos",
                    color = if (isMe) BabPalette.TextPrimary else BabPalette.TextDim,
                    fontSize = 11.sp,
                    fontWeight = if (isMe) FontWeight.Bold else FontWeight.Normal,
                    maxLines = 1,
                    overflow = TextOverflow.Ellipsis,
                )
                Text("$score", color = color, fontSize = 18.sp, fontWeight = FontWeight.ExtraBold)
                Text(
                    text = "B ${seat?.bid ?: "-"} · W ${seat?.tricksWon ?: 0}",
                    color = BabPalette.TextSecondary,
                    fontSize = 10.sp,
                )
            }
        }
        CenterTrumpColumn(table = table, modifier = Modifier.width(82.dp))
    }
}

@Composable
private fun CenterTrumpColumn(table: TableState, modifier: Modifier = Modifier) {
    Column(
        horizontalAlignment = Alignment.CenterHorizontally,
        verticalArrangement = Arrangement.spacedBy(2.dp),
        modifier = modifier,
    ) {
        val trump = table.trump
        if (trump != null) {
            val label = when {
                trump.isHiJoker -> "HI Joker"
                trump.isLoJoker -> "LO Joker"
                else -> "${trump.rank.display}${trump.suit.textSymbol}"
            }
            Row(
                verticalAlignment = Alignment.CenterVertically,
                horizontalArrangement = Arrangement.spacedBy(3.dp),
            ) {
                Text("Trump:", color = BabPalette.TextDim, fontSize = 11.sp, maxLines = 1)
                Text(
                    text = label,
                    color = suitColorOnDark(trump.suit),
                    fontSize = 14.sp,
                    fontWeight = FontWeight.ExtraBold,
                    maxLines = 1,
                )
            }
        } else {
            Text("—", color = BabPalette.TextDim, fontSize = 14.sp)
        }
        Row(verticalAlignment = Alignment.CenterVertically) {
            Text(
                text = "Hand ${table.handSize}",
                color = BabPalette.TextDim,
                fontSize = 11.sp,
                fontWeight = FontWeight.SemiBold,
            )
            Icon(Icons.Default.ChevronRight, null, tint = BabPalette.TextDim, modifier = Modifier.size(14.dp))
        }
    }
}

private fun pairNames(table: TableState, pA: Int, pB: Int): String {
    val nA = table.seats[pA]?.ownerName?.take(10) ?: return ""
    val nB = table.seats[pB]?.ownerName?.take(10) ?: return ""
    return "$nA/$nB"
}

private fun pairBidsText(table: TableState, pA: Int, pB: Int): String? {
    val bA = table.seats[pA]?.bid
    val bB = table.seats[pB]?.bid
    if (bA == null && bB == null) return null
    return "${bA ?: "-"}/${bB ?: "-"}"
}

@Composable
fun SpectatorBadgeChip(
    table: TableState,
    voice: VoiceUiState,
    myUsername: String?,
    onInspectUser: (String) -> Unit,
    modifier: Modifier = Modifier,
) {
    if (table.spectatorCount <= 0) return
    var expanded by remember { mutableStateOf(false) }
    val countText = if (table.spectatorCount > 99) "99+" else "${table.spectatorCount}"

    Box(modifier = modifier) {
        Surface(
            onClick = { expanded = true },
            color = BabPalette.Surface2.copy(alpha = 0.88f),
            shape = RoundedCornerShape(BabRadius.pill),
            border = BorderStroke(
                width = if (voice.anySpectatorSpeaking) 2.dp else 1.dp,
                color = if (voice.anySpectatorSpeaking) BabPalette.Success else BabPalette.TeamA.copy(alpha = 0.6f),
            ),
        ) {
            Row(
                verticalAlignment = Alignment.CenterVertically,
                horizontalArrangement = Arrangement.spacedBy(5.dp),
                modifier = Modifier.padding(horizontal = 10.dp, vertical = 6.dp),
            ) {
                Icon(Icons.Default.Visibility, contentDescription = "Spectators", tint = BabPalette.TeamA, modifier = Modifier.size(14.dp))
                Text(countText, color = BabPalette.TextPrimary, fontSize = 12.sp, fontWeight = FontWeight.Bold)
            }
        }

        DropdownMenu(
            expanded = expanded,
            onDismissRequest = { expanded = false },
            containerColor = BabPalette.Surface2,
        ) {
            val speaking = voice.peers.filter { it.isSpeaking }.map { it.username.lowercase() }.toSet()
            table.spectators.take(50).forEach { sp ->
                val isSelf = myUsername != null && sp.username.equals(myUsername, ignoreCase = true)
                val watchedName = sp.shoulder?.let { table.seats[it]?.ownerName }
                val label = buildString {
                    append(sp.username)
                    if (isSelf) append(" (you)")
                    if (watchedName != null) append(" · watching $watchedName")
                }
                DropdownMenuItem(
                    text = {
                        Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                            BabAvatar(
                                username = sp.username,
                                stockPic = sp.stockPic,
                                avatarUrl = sp.avatarUrl,
                                size = 24.dp,
                                ringColor = if (sp.username.lowercase() in speaking) BabPalette.Success else null,
                            )
                            Text(label, color = BabPalette.TextPrimary, fontSize = 13.sp)
                        }
                    },
                    onClick = {
                        expanded = false
                        onInspectUser(sp.username)
                    },
                )
            }
            if (table.spectatorCount > 50) {
                DropdownMenuItem(
                    text = { Text("and ${table.spectatorCount - 50} more", color = BabPalette.TextDim, fontSize = 12.sp) },
                    onClick = {},
                    enabled = false,
                )
            }
        }
    }
}

const val TAKE_BACK_LABEL = "Take back control"
const val TAKE_BACK_CAPTION = "A bot is playing for you."

/**
 * At my seat while a bot plays it ([TableState.showTakeBackControl]): a real button that sends `/active`,
 * exactly as typing it. [busy]: sent, waiting for the seat to turn human (disabled, with a spinner).
 * [style]: the line "A bot is playing for you." over or beside the button, or the button alone, which then
 * says the line to TalkBack. Placed by [com.babonline.android.table.TableChromeLayout.takeBackSlot].
 */
@Composable
fun TakeBackControlBar(
    busy: Boolean,
    style: TakeBackStyle,
    onTakeBack: () -> Unit,
    modifier: Modifier = Modifier,
) {
    val caption: @Composable (Modifier) -> Unit = { m ->
        Text(
            text = TAKE_BACK_CAPTION,
            color = BabPalette.TextPrimary,
            fontSize = 12.sp,
            lineHeight = 14.sp,
            maxLines = 2,
            overflow = TextOverflow.Ellipsis,
            textAlign = TextAlign.Center,
            modifier = m,
        )
    }
    val button: @Composable () -> Unit = {
        Button(
            onClick = onTakeBack,
            enabled = !busy,
            colors = ButtonDefaults.buttonColors(
                containerColor = BabPalette.Success,
                contentColor = BabPalette.FeltEdge,
                disabledContainerColor = BabPalette.Success.copy(alpha = 0.55f),
                disabledContentColor = BabPalette.FeltEdge,
            ),
            contentPadding = PaddingValues(horizontal = 14.dp, vertical = 4.dp),
            modifier = Modifier
                .testTag("take_back_button")
                .semantics {
                    if (style == TakeBackStyle.BUTTON) contentDescription = "$TAKE_BACK_LABEL. $TAKE_BACK_CAPTION"
                    if (busy) stateDescription = "Sending"
                },
        ) {
            if (busy) {
                CircularProgressIndicator(
                    color = BabPalette.FeltEdge,
                    strokeWidth = 2.dp,
                    modifier = Modifier.size(14.dp),
                )
                Spacer(Modifier.width(6.dp))
            }
            Text(TAKE_BACK_LABEL, fontSize = 13.sp, fontWeight = FontWeight.Bold, textAlign = TextAlign.Center)
        }
    }
    Surface(
        color = BabPalette.Surface1.copy(alpha = 0.94f),
        shape = RoundedCornerShape(if (style == TakeBackStyle.STACKED) BabRadius.lg else BabRadius.pill),
        border = BorderStroke(1.dp, BabPalette.Success),
        modifier = modifier.testTag("take_back_bar"),
    ) {
        when (style) {
            TakeBackStyle.STACKED -> Column(
                horizontalAlignment = Alignment.CenterHorizontally,
                modifier = Modifier.padding(start = 6.dp, end = 6.dp, top = 6.dp),
            ) {
                caption(Modifier.padding(horizontal = 6.dp))
                button()
            }
            TakeBackStyle.INLINE -> Row(
                verticalAlignment = Alignment.CenterVertically,
                horizontalArrangement = Arrangement.spacedBy(8.dp),
                modifier = Modifier.padding(start = 12.dp, end = 2.dp),
            ) {
                caption(Modifier.weight(1f, fill = false))
                button()
            }
            TakeBackStyle.BUTTON -> Box(modifier = Modifier.padding(horizontal = 2.dp)) { button() }
        }
    }
}

/** The pure spectator's pill: whose hand they watch, with Table view, or how to watch one. */
@Composable
fun BottomSpectatorPill(
    table: TableState,
    voice: VoiceUiState,
    onTableView: () -> Unit,
    onInspectUser: (String) -> Unit,
    compact: Boolean = false,
    modifier: Modifier = Modifier,
) {
    when {
        table.isPureSpectator && table.shoulderPosition != null -> {
            val watchedSeat = table.seats[table.shoulderPosition]
            Surface(
                color = BabPalette.Surface1.copy(alpha = 0.94f),
                shape = RoundedCornerShape(BabRadius.pill),
                border = BorderStroke(1.dp, BabPalette.TeamA.copy(alpha = 0.7f)),
                modifier = modifier,
            ) {
                Row(
                    verticalAlignment = Alignment.CenterVertically,
                    horizontalArrangement = Arrangement.spacedBy(8.dp),
                    modifier = Modifier.padding(start = 10.dp, end = 6.dp, top = if (compact) 0.dp else 5.dp, bottom = if (compact) 0.dp else 5.dp),
                ) {
                    if (watchedSeat != null) {
                        BabAvatar(
                            username = watchedSeat.username,
                            stockPic = watchedSeat.stockPic,
                            avatarUrl = watchedSeat.avatarUrl,
                            isBot = watchedSeat.isBot,
                            size = 24.dp,
                            modifier = Modifier.clickable { onInspectUser(watchedSeat.ownerName) },
                        )
                    }
                    val whose = "${watchedSeat?.ownerName ?: "seat ${table.shoulderPosition}"}'s hand"
                    Text(
                        text = if (compact) whose else "Watching $whose",
                        color = BabPalette.TextPrimary,
                        fontSize = 12.sp,
                        fontWeight = FontWeight.SemiBold,
                        maxLines = if (compact) 1 else Int.MAX_VALUE,
                        overflow = TextOverflow.Ellipsis,
                        // The button keeps its width; a long name gives way
                        modifier = Modifier.weight(1f, fill = false),
                    )
                    TextButton(
                        onClick = onTableView,
                        contentPadding = PaddingValues(horizontal = 8.dp, vertical = 2.dp),
                    ) {
                        Text("Table view", color = BabPalette.TeamA, fontSize = 12.sp, fontWeight = FontWeight.Bold)
                    }
                }
            }
        }
        table.isPureSpectator -> {
            val label = when {
                voice.voiceFullNotice != null -> "Spectating • Voice full"
                table.tournamentId != null -> "Spectating tournament table"
                else -> "Spectating • Tap any seat to watch their hand"
            }
            Surface(
                color = BabPalette.Surface1.copy(alpha = 0.90f),
                shape = RoundedCornerShape(BabRadius.pill),
                border = BorderStroke(1.dp, BabPalette.LineStrong),
                modifier = modifier,
            ) {
                Text(
                    text = label,
                    color = BabPalette.TextSecondary,
                    fontSize = 12.sp,
                    modifier = Modifier.padding(horizontal = 14.dp, vertical = 8.dp),
                )
            }
        }
    }
}

@Composable
fun DisconnectBannerOverlay(
    table: TableState,
    onForceResign: (Int) -> Unit,
    onDismissIdleOffer: (Int) -> Unit,
    modifier: Modifier = Modifier,
) {
    val disconnectedSeats = table.seats.values.filter { it.isDisconnected && !it.offeredResign }
    // Only seated/lazy holders (never pure spectators) see "Replace with Bot" resignation offers.
    val visibleOffers = if (table.isPureSpectator) emptyList() else table.disconnectOffers
    if (disconnectedSeats.isEmpty() && visibleOffers.isEmpty()) return

    Column(
        verticalArrangement = Arrangement.spacedBy(6.dp),
        modifier = modifier
            .widthIn(max = 420.dp)
            .padding(horizontal = 12.dp),
    ) {
        disconnectedSeats.forEach { seat ->
            Surface(
                color = BabPalette.DangerSolid,
                shape = RoundedCornerShape(BabRadius.md),
            ) {
                Row(
                    verticalAlignment = Alignment.CenterVertically,
                    horizontalArrangement = Arrangement.spacedBy(8.dp),
                    modifier = Modifier.fillMaxWidth().padding(horizontal = 12.dp, vertical = 8.dp),
                ) {
                    Icon(Icons.Default.WifiOff, null, tint = BabPalette.TextPrimary, modifier = Modifier.size(16.dp))
                    Text(
                        "${seat.ownerName} disconnected — waiting for reconnection…",
                        color = BabPalette.TextPrimary,
                        fontSize = 12.sp,
                        fontWeight = FontWeight.SemiBold,
                    )
                }
            }
        }

        visibleOffers.forEach { offer ->
            Surface(
                color = BabPalette.Surface1.copy(alpha = 0.96f),
                shape = RoundedCornerShape(BabRadius.md),
                border = BorderStroke(1.dp, BabPalette.Warning),
            ) {
                Row(
                    verticalAlignment = Alignment.CenterVertically,
                    horizontalArrangement = Arrangement.spacedBy(8.dp),
                    modifier = Modifier.fillMaxWidth().padding(horizontal = 12.dp, vertical = 8.dp),
                ) {
                    Text(
                        text = if (offer.idle) "${offer.username} is idle" else "${offer.username} disconnected",
                        color = BabPalette.TextPrimary,
                        fontSize = 13.sp,
                        fontWeight = FontWeight.SemiBold,
                        modifier = Modifier.weight(1f),
                    )
                    if (offer.idle) {
                        TextButton(onClick = { onDismissIdleOffer(offer.position) }) {
                            Text("Wait", color = BabPalette.TextSecondary, fontSize = 12.sp)
                        }
                    }
                    Button(
                        onClick = { onForceResign(offer.position) },
                        colors = ButtonDefaults.buttonColors(
                            containerColor = BabPalette.DangerSolid,
                            contentColor = BabPalette.TextPrimary,
                        ),
                        contentPadding = PaddingValues(horizontal = 10.dp, vertical = 4.dp),
                    ) {
                        Text("Replace with Bot", fontSize = 12.sp, fontWeight = FontWeight.Bold)
                    }
                }
            }
        }
    }
}

@Composable
fun UnreadableTableOverlay(
    reason: String,
    retrying: Boolean,
    onRetry: () -> Unit,
    onLeave: () -> Unit,
    modifier: Modifier = Modifier,
) {
    Box(
        modifier = modifier
            .fillMaxSize()
            .background(BabPalette.Scrim)
            // Listen in Final pass without consuming so child Retry/Leave buttons handle finger movement (B2)
            // while blocking taps behind the scrim and keeping TalkBack un-merged (r3-social-1).
            .pointerInput(Unit) {
                awaitPointerEventScope {
                    while (true) {
                        awaitPointerEvent(PointerEventPass.Final)
                    }
                }
            },
        contentAlignment = Alignment.Center,
    ) {
        Surface(
            color = BabPalette.Surface1,
            shape = RoundedCornerShape(BabRadius.lg),
            border = BorderStroke(1.dp, BabPalette.LineStrong),
            modifier = Modifier.padding(24.dp).widthIn(max = 360.dp),
        ) {
            Column(
                horizontalAlignment = Alignment.CenterHorizontally,
                verticalArrangement = Arrangement.spacedBy(12.dp),
                modifier = Modifier.padding(24.dp),
            ) {
                if (retrying) {
                    CircularProgressIndicator(color = BabPalette.Primary)
                    Text("Reloading the table…", color = BabPalette.TextPrimary, fontWeight = FontWeight.SemiBold)
                } else {
                    Text("Table Sync Error", style = MaterialTheme.typography.titleLarge, color = BabPalette.Warning)
                    Text(reason, color = BabPalette.TextSecondary, fontSize = 14.sp)
                    Row(horizontalArrangement = Arrangement.spacedBy(10.dp)) {
                        OutlinedButton(onClick = onLeave) { Text("Leave Game", color = BabPalette.TextPrimary) }
                        Button(
                            onClick = onRetry,
                            colors = ButtonDefaults.buttonColors(containerColor = BabPalette.Primary, contentColor = BabPalette.TextOnPrimary),
                        ) {
                            Text("Retry", fontWeight = FontWeight.Bold)
                        }
                    }
                }
            }
        }
    }
}

/**
 * Pure helper mapping play-order trick cards (starting at [lead]) to `(position, card)` pairs.
 */
fun lastTrickEntriesInPlayOrder(trick: SnapshotTrickHistoryEntry, seatCount: Int): List<Pair<Int, Card>> {
    val lead = trick.lead.coerceIn(1, seatCount)
    return trick.cards.mapIndexed { idx, card ->
        val pos = ((lead - 1 + idx) % seatCount) + 1
        pos to card
    }
}

/**
 * Unicode-safe short name formatter for compact trick-pile and Last Trick labels (`table-4`):
 * preserves a leading bot badge ("🤖") + readable name letters and never cuts inside a UTF-16 surrogate pair.
 */
fun shortDisplayName(raw: String, maxLetters: Int): String {
    val trimmed = raw.trim()
    if (trimmed.isEmpty()) return ""
    val botPrefix = "\uD83E\uDD16"
    val (prefix, body) = if (trimmed.startsWith(botPrefix)) {
        botPrefix to trimmed.removePrefix(botPrefix).trimStart()
    } else {
        "" to trimmed
    }
    val sb = StringBuilder(prefix)
    var i = 0
    var count = 0
    while (i < body.length && count < maxLetters) {
        val cp = body.codePointAt(i)
        sb.appendCodePoint(cp)
        i += Character.charCount(cp)
        count += 1
    }
    return sb.toString()
}

@Composable
fun LastTrickPopup(
    trick: SnapshotTrickHistoryEntry,
    seats: Map<Int, SeatInfo>,
    seatCount: Int,
) {
    Surface(
        color = BabPalette.Surface1.copy(alpha = 0.95f),
        shape = RoundedCornerShape(BabRadius.md),
        border = BorderStroke(1.dp, BabPalette.LineStrong),
        shadowElevation = 6.dp,
    ) {
        Row(
            horizontalArrangement = Arrangement.spacedBy(8.dp),
            verticalAlignment = Alignment.CenterVertically,
            modifier = Modifier.padding(horizontal = 10.dp, vertical = 7.dp),
        ) {
            lastTrickEntriesInPlayOrder(trick, seatCount).forEach { (pos, card) ->
                val won = trick.winner == pos
                val led = trick.lead == pos
                val rawName = seats[pos]?.ownerName ?: "P$pos"
                val name = shortDisplayName(rawName, 8)
                val label = if (card.isJoker) "${card.rank.display}\u2605" else "${card.rank.display}${card.suit.textSymbol}"
                val ink = if (card.isJoker) BabPalette.TextPrimary else suitColorOnDark(card.suit)
                Column(horizontalAlignment = Alignment.CenterHorizontally, verticalArrangement = Arrangement.spacedBy(2.dp)) {
                    Text(
                        text = if (led) "▸$name" else name,
                        color = if (won) BabPalette.Gold else BabPalette.TextDim,
                        fontSize = 10.sp,
                        maxLines = 1,
                        overflow = TextOverflow.Ellipsis,
                    )
                    Surface(
                        color = BabPalette.Surface2,
                        shape = RoundedCornerShape(5.dp),
                        border = BorderStroke(if (won) 1.5.dp else 1.dp, if (won) BabPalette.Gold else BabPalette.LineSubtle),
                    ) {
                        Text(
                            text = label,
                            color = ink,
                            fontSize = 12.sp,
                            fontWeight = FontWeight.Bold,
                            modifier = Modifier.padding(horizontal = 6.dp, vertical = 2.dp),
                        )
                    }
                }
            }
        }
    }
}
