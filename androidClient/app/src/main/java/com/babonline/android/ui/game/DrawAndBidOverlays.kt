package com.babonline.android.ui.game

import android.os.SystemClock
import androidx.compose.animation.core.*
import androidx.compose.foundation.BorderStroke
import androidx.compose.foundation.Canvas
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.verticalScroll
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.filled.Lightbulb
import androidx.compose.material.icons.filled.Timer
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.alpha
import androidx.compose.ui.draw.clip
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.role
import androidx.compose.ui.semantics.selected
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.semantics.stateDescription
import androidx.compose.ui.text.font.FontFamily
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.text.style.TextDecoration
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import com.babonline.android.model.*
import com.babonline.android.rules.BidRules
import com.babonline.android.table.CardBackView
import com.babonline.android.table.PlayingCardView
import com.babonline.android.theme.BabPalette
import com.babonline.android.theme.BabRadius
import com.babonline.android.theme.seatAccentColor
import kotlinx.coroutines.delay
import java.util.Locale
import kotlin.math.ceil
import kotlin.math.roundToInt

@Composable
fun DrawPhaseOverlay(
    table: TableState,
    onDrawCard: () -> Unit,
    modifier: Modifier = Modifier,
) {
    val draw = table.draw
    val pulse = rememberInfiniteTransition(label = "drawPulse")
    val pulseAlpha by pulse.animateFloat(
        initialValue = 0.55f,
        targetValue = 1.0f,
        animationSpec = infiniteRepeatable(tween(750), RepeatMode.Reverse),
        label = "pulseAlpha",
    )

    Box(
        modifier = modifier
            .fillMaxSize()
            .background(BabPalette.Scrim),
        contentAlignment = Alignment.Center,
    ) {
        Column(
            horizontalAlignment = Alignment.CenterHorizontally,
            verticalArrangement = Arrangement.spacedBy(16.dp),
            modifier = Modifier
                .fillMaxWidth()
                .widthIn(max = 460.dp)
                .verticalScroll(rememberScrollState())
                .padding(20.dp),
        ) {
            val title = when {
                table.mode == GameMode.GYB -> "Draw for First Deal"
                draw.plannedTeams != null && draw.isRotatePartners -> "Rotate Partners — Draw for First Deal"
                draw.plannedTeams != null -> "Tournament Draw for First Deal"
                else -> "Draw for Teams & Deal"
            }
            Text(title, color = BabPalette.TextPrimary, fontSize = 20.sp, fontWeight = FontWeight.Bold, textAlign = TextAlign.Center)

            if (draw.plannedTeams != null && draw.plannedTeams.size >= 2) {
                val t1 = draw.plannedTeams[0].joinToString(" & ") { it.username }
                val t2 = draw.plannedTeams[1].joinToString(" & ") { it.username }
                Text("$t1 vs $t2", color = BabPalette.Gold, fontSize = 14.sp, fontWeight = FontWeight.SemiBold, textAlign = TextAlign.Center)
            }

            Text(
                text = if (table.mode == GameMode.GYB) {
                    "Highest card deals. Everyone plays for themselves."
                } else if (draw.plannedTeams != null) {
                    "Teams are set. Highest card chooses the first dealer."
                } else {
                    "Two highest cards team up; highest card deals first."
                },
                color = BabPalette.TextSecondary,
                fontSize = 13.sp,
                textAlign = TextAlign.Center,
            )

            // Pre-draw interactive stacked deck for seated players who haven't drawn yet
            if (!table.isPureSpectator && !draw.hasDrawn && draw.announcedTeam1 == null) {
                Spacer(Modifier.height(6.dp))
                Column(
                    horizontalAlignment = Alignment.CenterHorizontally,
                    verticalArrangement = Arrangement.spacedBy(10.dp),
                    modifier = Modifier
                        .clip(RoundedCornerShape(BabRadius.lg))
                        .clickable(onClick = onDrawCard)
                        .padding(12.dp),
                ) {
                    Box(
                        contentAlignment = Alignment.Center,
                        modifier = Modifier.size(width = 128.dp, height = 180.dp),
                    ) {
                        CardBackView(CardBackColor.RED, modifier = Modifier.offset((-6).dp, (-4).dp).size(104.dp, 150.dp))
                        CardBackView(CardBackColor.RED, modifier = Modifier.offset((-3).dp, (-2).dp).size(104.dp, 150.dp))
                        CardBackView(CardBackColor.RED, modifier = Modifier.size(104.dp, 150.dp))
                    }
                    Text(
                        text = "Tap Deck to Draw",
                        color = BabPalette.Gold,
                        fontSize = 16.sp,
                        fontWeight = FontWeight.Bold,
                        modifier = Modifier.alpha(pulseAlpha),
                    )
                }
            }

            // Drawn cards row
            if (draw.drawn.isNotEmpty() || draw.hasDrawn || table.isPureSpectator) {
                Row(
                    horizontalArrangement = Arrangement.spacedBy(10.dp, Alignment.CenterHorizontally),
                    modifier = Modifier.fillMaxWidth(),
                ) {
                    val slots = table.seatCount
                    for (idx in 0 until slots) {
                        val entry = draw.drawn.getOrNull(idx)
                        Column(
                            horizontalAlignment = Alignment.CenterHorizontally,
                            verticalArrangement = Arrangement.spacedBy(6.dp),
                            modifier = Modifier.weight(1f),
                        ) {
                            if (entry != null) {
                                PlayingCardView(
                                    card = entry.card,
                                    cornerRadius = 6.dp,
                                    modifier = Modifier.size(width = 68.dp, height = 98.dp),
                                )
                                Text(
                                    text = entry.username,
                                    color = BabPalette.TextPrimary,
                                    fontSize = 12.sp,
                                    fontWeight = FontWeight.SemiBold,
                                    maxLines = 1,
                                    overflow = TextOverflow.Ellipsis,
                                )
                            } else {
                                Box(
                                    contentAlignment = Alignment.Center,
                                    modifier = Modifier
                                        .size(width = 68.dp, height = 98.dp)
                                        .clip(RoundedCornerShape(6.dp))
                                        .background(BabPalette.Surface2.copy(alpha = 0.5f))
                                        .border(1.dp, BabPalette.LineStrong, RoundedCornerShape(6.dp)),
                                ) {
                                    Text("?", color = BabPalette.TextDim, fontSize = 22.sp, fontWeight = FontWeight.Bold)
                                }
                                Text("Waiting…", color = BabPalette.TextDim, fontSize = 11.sp)
                            }
                        }
                    }
                }
            }

            // Teams Announced Banner
            if (draw.announcedTeam1 != null && draw.announcedTeam2 != null) {
                Surface(
                    color = BabPalette.Surface1,
                    shape = RoundedCornerShape(BabRadius.lg),
                    border = BorderStroke(1.dp, BabPalette.LineStrong),
                    modifier = Modifier.fillMaxWidth(),
                ) {
                    Row(
                        verticalAlignment = Alignment.CenterVertically,
                        horizontalArrangement = Arrangement.spacedBy(12.dp),
                        modifier = Modifier.padding(16.dp),
                    ) {
                        TeamAnnounceBox(draw.announcedTeam1, BabPalette.TeamA, Modifier.weight(1f))
                        Text("vs", color = BabPalette.TextDim, fontWeight = FontWeight.Bold, fontSize = 14.sp)
                        TeamAnnounceBox(draw.announcedTeam2, BabPalette.TeamB, Modifier.weight(1f))
                    }
                }
            }
        }
    }
}

@Composable
private fun TeamAnnounceBox(
    members: List<String>,
    color: Color,
    modifier: Modifier = Modifier,
) {
    Column(horizontalAlignment = Alignment.CenterHorizontally, modifier = modifier) {
        Box(
            modifier = Modifier
                .fillMaxWidth()
                .height(4.dp)
                .clip(RoundedCornerShape(2.dp))
                .background(color),
        )
        Spacer(Modifier.height(6.dp))
        members.forEach { name ->
            Text(name, color = BabPalette.TextPrimary, fontSize = 14.sp, fontWeight = FontWeight.SemiBold, maxLines = 1, overflow = TextOverflow.Ellipsis)
        }
    }
}

@Composable
fun BidOverlay(
    table: TableState,
    readOnlyWatchedName: String? = null,
    isCompactHeight: Boolean = false,
    onSubmitBid: (String) -> Unit,
    onAskHelp: () -> Unit,
    modifier: Modifier = Modifier,
) {
    val maxBid = table.handSize
    val isReadOnly = readOnlyWatchedName != null
    val activePos = if (isReadOnly) table.shoulderPosition ?: 1 else table.myPosition ?: 1

    var selectedBid by remember(table.dealSeq, table.currentTurn) { mutableStateOf<String?>(null) }

    // Monotonic countdown for bid clock (0.75s UI safety margin ahead of server deadline)
    val clock = table.bidClock?.takeIf { it.position == activePos }
    var remainingSec by remember(clock) { mutableStateOf<Int?>(null) }
    LaunchedEffect(clock) {
        if (clock == null) {
            remainingSec = null
            return@LaunchedEffect
        }
        while (true) {
            val leftMs = (clock.deadlineElapsedMs - 750L) - SystemClock.elapsedRealtime()
            val sec = ceil(leftMs / 1000.0).toInt().coerceAtLeast(0)
            remainingSec = sec
            if (sec <= 0) break
            delay(200L)
        }
    }
    val timedOut = remainingSec == 0
    val isSubmitting = table.pending?.action == "bid"

    val forbiddenBid = BidRules.gybForbiddenBid(
        handSize = maxBid,
        existingBidsByPosition = table.bidsByPosition,
        myPosition = activePos,
        mode = table.mode,
    )
    val availableBores = BidRules.availableBores(table.bidsByPosition.values, table.mode)
    val suggestedBid = table.activeHint?.suggestedBid
    val myHsi = if (isReadOnly) table.shoulderHsi else table.seats[activePos]?.hsi

    // D9 (r5-sheets-2): Segmented bid strip above the grid — MY TEAM FIRST, each team capped at handSize,
    // and NO unsent selected bid (only confirmed bids placed so far; matches iOS BidMeter).
    val bidSegments: List<Color> = remember(table.bidsByPosition, table.mode, maxBid, activePos) {
        buildList {
            if (table.mode == GameMode.CLASSIC) {
                val myTeam = Positions.teamOf(activePos)
                val oppTeam = if (myTeam == 1) 2 else 1
                val myColor = if (myTeam == 1) BabPalette.TeamA else BabPalette.TeamB
                val oppColor = if (oppTeam == 1) BabPalette.TeamA else BabPalette.TeamB
                var mySum = 0
                var oppSum = 0
                for (pos in 1..table.seatCount) {
                    val rawBid = table.bidsByPosition[pos] ?: continue
                    val count = if (BidRules.isBore(rawBid)) maxBid else (rawBid.toIntOrNull() ?: 0)
                    if (Positions.teamOf(pos) == myTeam) mySum += count else oppSum += count
                }
                repeat(mySum.coerceIn(0, maxBid)) { add(myColor) }
                repeat(oppSum.coerceIn(0, maxBid)) { add(oppColor) }
            } else {
                // GYB: activePos first, then turn order, each seat capped at maxBid
                val order = (0 until table.seatCount).map { ((activePos - 1 + it) % table.seatCount) + 1 }
                for (pos in order) {
                    val rawBid = table.bidsByPosition[pos] ?: continue
                    val count = if (BidRules.isBore(rawBid)) maxBid else (rawBid.toIntOrNull() ?: 0)
                    val segColor = seatAccentColor(pos, table.mode)
                    repeat(count.coerceIn(0, maxBid)) { add(segColor) }
                }
            }
        }
    }

    val showBulb = !isReadOnly && table.mode == GameMode.CLASSIC
    val cellHeightDp = if (isCompactHeight) 32.dp else 40.dp
    val gridGapDp = if (isCompactHeight) 4.dp else 6.dp
    val colGapDp = if (isCompactHeight) 5.dp else 8.dp
    val cardPadV = if (isCompactHeight) 7.dp else 10.dp

    Column(
        verticalArrangement = Arrangement.spacedBy(if (isCompactHeight) 3.dp else 6.dp),
        modifier = modifier.widthIn(max = 380.dp).fillMaxWidth().padding(horizontal = 12.dp),
    ) {
        // D9 (portrait): /help lightbulb floats above top-left corner, bid clock above top-right.
        // M10 (compact landscape 360dp): move bulb & clock inline inside the sheet so Submit is never pushed off-screen!
        if (!isCompactHeight && (showBulb || remainingSec != null)) {
            Row(
                verticalAlignment = Alignment.CenterVertically,
                modifier = Modifier.fillMaxWidth().padding(horizontal = 6.dp),
            ) {
                if (showBulb) {
                    Surface(
                        onClick = onAskHelp,
                        color = BabPalette.Surface2,
                        shape = CircleShape,
                        border = BorderStroke(1.dp, BabPalette.Gold.copy(alpha = 0.75f)),
                        shadowElevation = 4.dp,
                        modifier = Modifier.size(40.dp),
                    ) {
                        Box(contentAlignment = Alignment.Center) {
                            Icon(Icons.Default.Lightbulb, contentDescription = "Ask a bot for advice", tint = BabPalette.Gold, modifier = Modifier.size(20.dp))
                        }
                    }
                }
                Spacer(Modifier.weight(1f))
                if (remainingSec != null) {
                    BidClockPill(sec = remainingSec!!)
                }
            }
        }

        Surface(
            color = BabPalette.Surface1.copy(alpha = 0.96f),
            shape = RoundedCornerShape(BabRadius.lg),
            border = BorderStroke(1.dp, BabPalette.LineStrong),
            shadowElevation = 10.dp,
            modifier = Modifier.fillMaxWidth(),
        ) {
            Column(
                verticalArrangement = Arrangement.spacedBy(colGapDp),
                modifier = Modifier
                    .verticalScroll(rememberScrollState())
                    .padding(horizontal = 12.dp, vertical = cardPadV),
            ) {
                // D9: Thin segmented strip along the top edge (plus inline clock on compact landscape for M10)
                val totalSlots = maxOf(maxBid, bidSegments.size).coerceIn(1, 24)
                Row(
                    verticalAlignment = Alignment.CenterVertically,
                    horizontalArrangement = Arrangement.spacedBy(6.dp),
                    modifier = Modifier.fillMaxWidth(),
                ) {
                    Row(
                        horizontalArrangement = Arrangement.spacedBy(3.dp),
                        modifier = Modifier.weight(1f).padding(horizontal = if (isCompactHeight) 2.dp else 6.dp),
                    ) {
                        for (i in 0 until totalSlots) {
                            val color = bidSegments.getOrNull(i)
                            val isOverbid = i >= maxBid && color != null
                            Box(
                                modifier = Modifier
                                    .weight(1f)
                                    .height(if (isCompactHeight) 5.dp else 6.dp)
                                    .clip(RoundedCornerShape(3.dp))
                                    .then(
                                        when {
                                            isOverbid -> Modifier.border(1.5.dp, color!!, RoundedCornerShape(3.dp))
                                            color != null -> Modifier.background(color)
                                            else -> Modifier.background(BabPalette.Surface3.copy(alpha = 0.55f))
                                        }
                                    ),
                            )
                        }
                    }
                    if (isCompactHeight && remainingSec != null) {
                        BidClockPill(sec = remainingSec!!, compact = true)
                    }
                }

                // Watchers still see who is bidding in read-only mode
                if (isReadOnly) {
                    Text(
                        text = "$readOnlyWatchedName is bidding",
                        color = BabPalette.Gold,
                        fontSize = 13.sp,
                        fontWeight = FontWeight.Bold,
                        textAlign = TextAlign.Center,
                        modifier = Modifier.fillMaxWidth(),
                    )
                }

                // Number grid 0..maxBid in rows of 7
                val numbers = (0..maxBid).toList()
                val rows = numbers.chunked(7)
                Column(
                    verticalArrangement = Arrangement.spacedBy(gridGapDp),
                    modifier = Modifier.alpha(if (timedOut) 0.45f else 1f),
                ) {
                    rows.forEach { rowNums ->
                        Row(
                            horizontalArrangement = Arrangement.spacedBy(6.dp),
                            modifier = Modifier.fillMaxWidth(),
                        ) {
                            rowNums.forEach { n ->
                                val label = n.toString()
                                val isForbidden = forbiddenBid == n
                                val isSelected = selectedBid == label && !isReadOnly
                                val isSuggested = suggestedBid == label

                                BidGridCell(
                                    label = label,
                                    selected = isSelected,
                                    suggested = isSuggested,
                                    forbidden = isForbidden,
                                    enabled = !isReadOnly && !isForbidden && !timedOut && !isSubmitting,
                                    cellHeight = cellHeightDp,
                                    onClick = { selectedBid = label },
                                    modifier = Modifier.weight(1f),
                                )
                            }
                            repeat(7 - rowNums.size) {
                                Spacer(Modifier.weight(1f))
                            }
                        }
                    }
                }

                // D9 & M10 & r5-sheets-8: Bottom row — [inline compact bulb] | Bore chip(s) or "Forbidden Bid: N" | centered HSI | Submit CTA
                Row(
                    verticalAlignment = Alignment.CenterVertically,
                    horizontalArrangement = Arrangement.spacedBy(6.dp),
                    modifier = Modifier.fillMaxWidth(),
                ) {
                    if (isCompactHeight && showBulb) {
                        Surface(
                            onClick = onAskHelp,
                            color = BabPalette.Surface2,
                            shape = CircleShape,
                            border = BorderStroke(1.dp, BabPalette.Gold.copy(alpha = 0.75f)),
                            modifier = Modifier.size(34.dp),
                        ) {
                            Box(contentAlignment = Alignment.Center) {
                                Icon(Icons.Default.Lightbulb, contentDescription = "Ask a bot for advice", tint = BabPalette.Gold, modifier = Modifier.size(18.dp))
                            }
                        }
                    }
                    if (table.mode == GameMode.GYB && forbiddenBid != null) {
                        Text(
                            text = "Forbidden Bid: $forbiddenBid",
                            color = BabPalette.DangerText,
                            fontSize = 12.sp,
                            fontWeight = FontWeight.SemiBold,
                        )
                    } else if (availableBores.isNotEmpty() && !isReadOnly) {
                        availableBores.forEach { bore ->
                            val isSel = selectedBid == bore
                            val isSug = suggestedBid == bore
                            val boreSpoken = buildString {
                                append("$bore bore")
                                if (isSug) append(", recommended")
                            }
                            Surface(
                                onClick = { if (!timedOut && !isSubmitting) selectedBid = bore },
                                color = if (isSel) BabPalette.DangerSolid else BabPalette.Surface2,
                                shape = RoundedCornerShape(BabRadius.sm),
                                border = BorderStroke(
                                    width = if (isSug) 2.dp else 1.dp,
                                    color = when {
                                        isSug -> BabPalette.Gold
                                        isSel -> BabPalette.DangerSolid
                                        else -> BabPalette.LineSubtle
                                    },
                                ),
                                modifier = Modifier
                                    .heightIn(min = if (isCompactHeight) 34.dp else 40.dp)
                                    .semantics {
                                        role = Role.Button
                                        selected = isSel
                                        contentDescription = boreSpoken
                                    },
                            ) {
                                Box(contentAlignment = Alignment.Center, modifier = Modifier.padding(horizontal = if (isCompactHeight) 12.dp else 16.dp)) {
                                    Text(
                                        text = bore,
                                        color = BabPalette.TextPrimary,
                                        fontWeight = FontWeight.ExtraBold,
                                        fontSize = 14.sp,
                                    )
                                }
                            }
                        }
                    }

                    // Centered HSI tag between Bore and Submit (D9)
                    Box(
                        contentAlignment = Alignment.Center,
                        modifier = Modifier.weight(1f),
                    ) {
                        if (myHsi != null && table.mode == GameMode.CLASSIC) {
                            Text(
                                text = "HSI ${String.format(Locale.US, "%.1f", myHsi)}",
                                color = BabPalette.Gold,
                                fontSize = 12.sp,
                                fontWeight = FontWeight.SemiBold,
                                fontFamily = FontFamily.Monospace,
                                maxLines = 1,
                            )
                        }
                    }

                    if (!isReadOnly) {
                        Button(
                            enabled = selectedBid != null && !timedOut && !isSubmitting,
                            onClick = { selectedBid?.let(onSubmitBid) },
                            colors = ButtonDefaults.buttonColors(
                                containerColor = BabPalette.Primary,
                                contentColor = BabPalette.TextOnPrimary,
                            ),
                            contentPadding = if (isCompactHeight) PaddingValues(horizontal = 14.dp, vertical = 4.dp) else ButtonDefaults.ContentPadding,
                            shape = RoundedCornerShape(BabRadius.md),
                            modifier = Modifier.heightIn(min = if (isCompactHeight) 36.dp else 42.dp),
                        ) {
                            if (isSubmitting) {
                                CircularProgressIndicator(strokeWidth = 2.dp, color = BabPalette.TextOnPrimary, modifier = Modifier.size(16.dp))
                            } else {
                                Text("Submit", fontWeight = FontWeight.Bold)
                            }
                        }
                    }
                }
            }
        }
    }
}

@Composable
private fun BidClockPill(sec: Int, compact: Boolean = false) {
    val urgent = sec <= 10
    Surface(
        color = if (urgent) BabPalette.DangerSolid else BabPalette.Surface2,
        shape = RoundedCornerShape(BabRadius.pill),
        border = BorderStroke(1.dp, if (urgent) BabPalette.Warning else BabPalette.LineStrong),
        shadowElevation = if (compact) 1.dp else 4.dp,
    ) {
        Row(
            verticalAlignment = Alignment.CenterVertically,
            horizontalArrangement = Arrangement.spacedBy(3.dp),
            modifier = Modifier.padding(horizontal = if (compact) 7.dp else 10.dp, vertical = if (compact) 2.dp else 5.dp),
        ) {
            Icon(Icons.Default.Timer, null, tint = if (urgent) BabPalette.TextPrimary else BabPalette.Warning, modifier = Modifier.size(if (compact) 12.dp else 14.dp))
            Text(
                text = "${sec}s",
                color = BabPalette.TextPrimary,
                fontSize = if (compact) 11.sp else 13.sp,
                fontWeight = FontWeight.ExtraBold,
            )
        }
    }
}

@Composable
private fun BidGridCell(
    label: String,
    selected: Boolean,
    suggested: Boolean,
    forbidden: Boolean,
    enabled: Boolean,
    cellHeight: androidx.compose.ui.unit.Dp = 40.dp,
    onClick: () -> Unit,
    modifier: Modifier = Modifier,
) {
    val bg = when {
        selected -> BabPalette.Primary
        forbidden -> BabPalette.DangerSolid.copy(alpha = 0.16f)
        else -> BabPalette.Surface2
    }
    val fg = when {
        selected -> BabPalette.TextOnPrimary
        forbidden -> BabPalette.DangerText
        else -> BabPalette.TextPrimary
    }
    val borderColor = when {
        suggested -> BabPalette.Gold
        selected -> BabPalette.Primary
        forbidden -> BabPalette.DangerSolid.copy(alpha = 0.6f)
        else -> BabPalette.LineSubtle
    }

    val bidSpoken = buildString {
        append("Bid $label")
        if (suggested) append(", suggested")
    }
    val bidState = when {
        forbidden -> "Forbidden bid: total bids cannot equal cards dealt"
        selected -> "Selected"
        else -> null
    }

    Box(
        contentAlignment = Alignment.Center,
        modifier = modifier
            .testTag("bid_cell_$label")
            .height(cellHeight)
            .clip(RoundedCornerShape(BabRadius.sm))
            .background(bg)
            .border(if (suggested) 2.5.dp else 1.dp, borderColor, RoundedCornerShape(BabRadius.sm))
            .semantics {
                contentDescription = bidSpoken
                role = Role.Button
                this.selected = selected
                if (bidState != null) stateDescription = bidState
            }
            .clickable(enabled = enabled, onClick = onClick),
    ) {
        Text(
            text = label,
            color = fg,
            fontWeight = FontWeight.Bold,
            fontSize = 14.sp,
            textDecoration = if (forbidden) TextDecoration.LineThrough else TextDecoration.None,
        )
        if (forbidden) {
            Canvas(modifier = Modifier.fillMaxSize()) {
                drawLine(
                    color = BabPalette.DangerSolid,
                    start = Offset(6f, size.height - 6f),
                    end = Offset(size.width - 6f, 6f),
                    strokeWidth = 3f,
                )
            }
        }
    }
}
