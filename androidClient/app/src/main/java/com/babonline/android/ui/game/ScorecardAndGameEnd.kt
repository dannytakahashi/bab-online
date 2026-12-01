package com.babonline.android.ui.game

import androidx.compose.foundation.BorderStroke
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.clickable
import androidx.compose.foundation.horizontalScroll
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.lazy.rememberLazyListState
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.verticalScroll
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.filled.ChevronRight
import androidx.compose.material.icons.filled.EmojiEvents
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.semantics.clearAndSetSemantics
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.text.SpanStyle
import androidx.compose.ui.text.buildAnnotatedString
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.text.style.TextDecoration
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.text.withStyle
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import com.babonline.android.model.*
import com.babonline.android.theme.BabPalette
import com.babonline.android.theme.BabRadius
import com.babonline.android.theme.seatAccentColor
import com.babonline.android.theme.suitColorOnDark
import kotlin.math.roundToInt

fun teamColorFor(colour: Int): Color = when (colour) {
    1 -> BabPalette.TeamA
    2 -> BabPalette.TeamB
    else -> BabPalette.Gold
}

fun scorecardInkColor(ink: ScorecardLedger.Ink): Color = when (ink) {
    ScorecardLedger.Ink.PLAIN -> BabPalette.TextPrimary
    ScorecardLedger.Ink.GOLD -> BabPalette.Gold
    ScorecardLedger.Ink.RED -> BabPalette.DangerText
    ScorecardLedger.Ink.GREEN -> BabPalette.Primary
}

@OptIn(ExperimentalMaterial3Api::class)
@Composable
fun ScorecardSheet(
    table: TableState,
    onDismiss: () -> Unit,
) {
    ModalBottomSheet(
        onDismissRequest = onDismiss,
        sheetState = rememberModalBottomSheetState(skipPartiallyExpanded = true),
        containerColor = BabPalette.Surface1,
        contentColor = BabPalette.TextPrimary,
    ) {
        Column(
            modifier = Modifier
                .fillMaxWidth()
                .navigationBarsPadding()
                .padding(horizontal = 10.dp, vertical = 6.dp),
            verticalArrangement = Arrangement.spacedBy(10.dp),
        ) {
            Row(verticalAlignment = Alignment.CenterVertically, modifier = Modifier.fillMaxWidth().padding(horizontal = 4.dp)) {
                Text("Scorecard", style = MaterialTheme.typography.titleLarge, color = BabPalette.TextPrimary, modifier = Modifier.weight(1f))
                TextButton(onClick = onDismiss) { Text("Done", color = BabPalette.Primary, fontWeight = FontWeight.SemiBold) }
            }
            ScorecardTable(table = table, modifier = Modifier.heightIn(max = 520.dp))
            Spacer(Modifier.height(8.dp))
        }
    }
}

@Composable
fun ScorecardTable(
    table: TableState,
    modifier: Modifier = Modifier,
) {
    val model = remember(table.scorecard, table.seats, table.mode, table.myPosition, table.shoulderPosition, table.handNo, table.handSize, table.trump, table.dealer, table.phase) {
        ScorecardLedger.fromTableState(table)
    }
    ScorecardLedgerTable(model = model, autoScrollToEnd = true, modifier = modifier)
}

@Composable
fun ScorecardLedgerTable(
    model: ScorecardLedger.Model,
    redeals: Map<Int, List<ScorecardLedger.Redeal>> = emptyMap(),
    onSelectRow: ((ScorecardLedger.Row) -> Unit)? = null,
    scrollableVertical: Boolean = true,
    autoScrollToEnd: Boolean = false,
    modifier: Modifier = Modifier,
) {
    if (model.rows.isEmpty()) {
        Box(modifier = modifier.fillMaxWidth().padding(24.dp), contentAlignment = Alignment.Center) {
            Text("No completed hands yet.", color = BabPalette.TextDim, fontSize = 14.sp)
        }
        return
    }

    val scrollH = rememberScrollState()
    val handW = 40.dp
    val dealerW = 48.dp
    val playerW = 46.dp
    val scoreW = 52.dp
    val chevronW = if (onSelectRow != null) 16.dp else 0.dp

    Column(modifier = modifier.fillMaxWidth().horizontalScroll(scrollH)) {
        // Pair group header row (Classic mode only)
        if (!model.solo && model.pairs.isNotEmpty()) {
            Row(
                verticalAlignment = Alignment.CenterVertically,
                modifier = Modifier
                    .background(BabPalette.Surface2, RoundedCornerShape(topStart = 8.dp, topEnd = 8.dp))
                    .padding(top = 6.dp, bottom = 2.dp, start = 6.dp, end = 6.dp),
            ) {
                Spacer(Modifier.width(handW + dealerW))
                model.pairs.forEach { pair ->
                    Text(
                        text = pair.label,
                        color = teamColorFor(pair.colour),
                        fontSize = 10.sp,
                        fontWeight = FontWeight.Bold,
                        textAlign = TextAlign.Center,
                        maxLines = 1,
                        overflow = TextOverflow.Ellipsis,
                        modifier = Modifier.width(playerW * pair.positions.size),
                    )
                }
                Spacer(Modifier.width(scoreW * model.scoreColumns.size + chevronW))
            }
        }

        // Column headers row
        Row(
            verticalAlignment = Alignment.Bottom,
            modifier = Modifier
                .background(
                    BabPalette.Surface2,
                    if (model.solo) RoundedCornerShape(topStart = 8.dp, topEnd = 8.dp) else RoundedCornerShape(0.dp),
                )
                .padding(vertical = 6.dp, horizontal = 6.dp),
        ) {
            Text("Hand", color = BabPalette.TextSecondary, fontSize = 10.sp, fontWeight = FontWeight.Bold, modifier = Modifier.width(handW))
            Text("Dealer", color = BabPalette.TextSecondary, fontSize = 10.sp, fontWeight = FontWeight.Bold, maxLines = 1, modifier = Modifier.width(dealerW))
            model.players.forEach { p ->
                Text(
                    text = p.name,
                    color = if (p.mine) BabPalette.TextPrimary else BabPalette.TextSecondary,
                    fontSize = 10.sp,
                    fontWeight = if (p.mine) FontWeight.Bold else FontWeight.SemiBold,
                    textAlign = TextAlign.Center,
                    maxLines = 1,
                    overflow = TextOverflow.Ellipsis,
                    modifier = Modifier.width(playerW).padding(horizontal = 2.dp),
                )
            }
            model.scoreColumns.forEach { sc ->
                Column(horizontalAlignment = Alignment.End, modifier = Modifier.width(scoreW).padding(horizontal = 2.dp)) {
                    sc.lines.forEach { line ->
                        Text(
                            text = line,
                            color = teamColorFor(sc.colour),
                            fontSize = 10.sp,
                            fontWeight = FontWeight.Bold,
                            textAlign = TextAlign.End,
                            maxLines = 1,
                            overflow = TextOverflow.Ellipsis,
                        )
                    }
                }
            }
            if (onSelectRow != null) {
                Spacer(Modifier.width(chevronW))
            }
        }
        HorizontalDivider(color = BabPalette.LineStrong)

        val rowContent: @Composable (ScorecardLedger.Row) -> Unit = { row ->
            // Redeals thrown away before this hand (Game History)
            redeals[row.handNo]?.forEach { rd ->
                Row(
                    verticalAlignment = Alignment.CenterVertically,
                    modifier = Modifier
                        .background(BabPalette.Surface0.copy(alpha = 0.7f))
                        .padding(vertical = 4.dp, horizontal = 6.dp),
                ) {
                    Text("${rd.handSize}", color = BabPalette.TextDim, fontSize = 11.sp, modifier = Modifier.width(handW))
                    Text("Redealt", color = BabPalette.TextDim, fontSize = 10.sp, maxLines = 1, modifier = Modifier.width(dealerW))
                    rd.bids.forEach { b ->
                        Text(
                            text = b,
                            color = BabPalette.TextDim,
                            fontSize = 11.sp,
                            textAlign = TextAlign.Center,
                            modifier = Modifier.width(playerW),
                        )
                    }
                    Spacer(Modifier.width(scoreW * model.scoreColumns.size + chevronW))
                }
                HorizontalDivider(color = BabPalette.LineSubtle.copy(alpha = 0.5f))
            }

            val clickableMod = if (onSelectRow != null && !row.current) {
                Modifier.clickable { onSelectRow(row) }
            } else {
                Modifier
            }
            Row(
                verticalAlignment = Alignment.CenterVertically,
                modifier = Modifier
                    .background(
                        when {
                            row.current -> BabPalette.Surface2.copy(alpha = 0.55f)
                            row.handNo % 2 == 0 -> BabPalette.Surface0
                            else -> BabPalette.Surface1
                        },
                    )
                    .testTag("scorecard_row_${row.handNo}")
                    .then(clickableMod)
                    .clearAndSetSemantics { contentDescription = row.spoken }
                    .padding(vertical = 6.dp, horizontal = 6.dp),
            ) {
                // Hand size + trump
                Row(verticalAlignment = Alignment.CenterVertically, modifier = Modifier.width(handW)) {
                    Text("${row.hand.size}", color = BabPalette.TextPrimary, fontSize = 12.sp, fontWeight = FontWeight.Bold)
                    if (row.hand.symbol.isNotEmpty()) {
                        Spacer(Modifier.width(3.dp))
                        val symColor = when {
                            row.hand.joker -> BabPalette.Gold
                            row.hand.suit != null -> suitColorOnDark(row.hand.suit)
                            else -> BabPalette.TextSecondary
                        }
                        Text(
                            text = row.hand.symbol,
                            color = symColor,
                            fontSize = if (row.hand.joker) 10.sp else 12.sp,
                            fontWeight = FontWeight.Bold,
                        )
                    }
                }

                // Dealer
                Text(
                    text = row.dealer,
                    color = BabPalette.TextDim,
                    fontSize = 11.sp,
                    maxLines = 1,
                    overflow = TextOverflow.Ellipsis,
                    modifier = Modifier.width(dealerW).padding(end = 4.dp),
                )

                // Player cells
                row.cells.forEach { cell ->
                    ScorecardLedgerCellView(cell = cell, modifier = Modifier.width(playerW))
                }

                // Ledger score cells (delta above running total)
                val scores = row.scores
                if (scores != null) {
                    scores.forEach { sc ->
                        LedgerScoreCellView(score = sc, modifier = Modifier.width(scoreW))
                    }
                } else {
                    repeat(model.scoreColumns.size) {
                        Text(
                            text = "\u2013",
                            color = BabPalette.TextDim,
                            fontSize = 12.sp,
                            textAlign = TextAlign.End,
                            modifier = Modifier.width(scoreW).padding(end = 4.dp),
                        )
                    }
                }

                if (onSelectRow != null) {
                    Box(modifier = Modifier.width(chevronW), contentAlignment = Alignment.CenterEnd) {
                        if (!row.current) {
                            Icon(Icons.Default.ChevronRight, null, tint = BabPalette.TextDim, modifier = Modifier.size(15.dp))
                        }
                    }
                }
            }
            HorizontalDivider(color = BabPalette.LineSubtle)
        }

        if (scrollableVertical) {
            val listState = rememberLazyListState()
            if (autoScrollToEnd) {
                LaunchedEffect(model.rows.size) {
                    if (model.rows.isNotEmpty()) {
                        listState.scrollToItem(model.rows.lastIndex)
                    }
                }
            }
            LazyColumn(state = listState, modifier = Modifier.weight(1f, fill = false)) {
                items(model.rows, key = { if (it.current) 100 + it.handNo else it.handNo }) { row ->
                    rowContent(row)
                }
            }
        } else {
            Column {
                model.rows.forEach { row -> rowContent(row) }
            }
        }
    }
}

@Composable
private fun ScorecardLedgerCellView(
    cell: ScorecardLedger.Cell,
    modifier: Modifier = Modifier,
) {
    val bg = when (cell.role) {
        ScorecardLedger.Role.FAULT, ScorecardLedger.Role.BORE_SET -> BabPalette.DangerText.copy(alpha = 0.18f)
        else -> Color.Transparent
    }
    val borderColor = when (cell.role) {
        ScorecardLedger.Role.BORE -> BabPalette.Primary
        ScorecardLedger.Role.BORE_SET -> BabPalette.DangerText
        else -> null
    }
    Box(
        contentAlignment = Alignment.Center,
        modifier = modifier
            .padding(horizontal = 2.dp)
            .clip(RoundedCornerShape(5.dp))
            .background(bg)
            .then(if (borderColor != null) Modifier.border(1.2.dp, borderColor, RoundedCornerShape(5.dp)) else Modifier)
            .padding(vertical = 3.dp, horizontal = 2.dp),
    ) {
        Column(horizontalAlignment = Alignment.CenterHorizontally) {
            if (cell.bid == null) {
                Text("\u2013", color = BabPalette.TextDim, fontSize = 11.sp)
            } else {
                val baseInk = scorecardInkColor(cell.ink)
                val tookInk = scorecardInkColor(cell.tookInk)
                val text = buildAnnotatedString {
                    withStyle(SpanStyle(color = baseInk)) {
                        append("${cell.bid}\u2192")
                    }
                    withStyle(SpanStyle(color = tookInk)) {
                        append(cell.took?.toString() ?: "\u2013")
                    }
                }
                Text(
                    text = text,
                    fontSize = 11.sp,
                    fontWeight = if (cell.role != ScorecardLedger.Role.PLAIN || cell.extra) FontWeight.Bold else FontWeight.Medium,
                    maxLines = 1,
                )
            }
            cell.forbidden?.let { f ->
                Text(
                    text = "$f",
                    color = BabPalette.DangerText,
                    fontSize = 9.sp,
                    textDecoration = TextDecoration.LineThrough,
                )
            }
        }
    }
}

@Composable
private fun LedgerScoreCellView(
    score: ScorecardLedger.ScoreCell,
    modifier: Modifier = Modifier,
) {
    Column(horizontalAlignment = Alignment.End, modifier = modifier.padding(horizontal = 2.dp)) {
        if (score.showDelta) {
            Text(
                text = ScorecardLedger.signed(score.delta),
                color = if (score.delta < 0) BabPalette.DangerText else BabPalette.TextDim,
                fontSize = 9.sp,
                maxLines = 1,
            )
        }
        Text(
            text = ScorecardLedger.scoreText(score.total),
            color = teamColorFor(score.colour),
            fontSize = 12.sp,
            fontWeight = FontWeight.Bold,
            maxLines = 1,
        )
    }
}

@OptIn(ExperimentalMaterial3Api::class)
@Composable
fun GameEndOverlay(
    table: TableState,
    hasPlayAgainLobby: Boolean,
    onReturn: () -> Unit,
    modifier: Modifier = Modifier,
) {
    val end = table.gameEnd ?: return
    var tabIndex by remember { mutableIntStateOf(0) }
    val hasScorecard = table.scorecard.isNotEmpty()

    val (headline, headlineColor) = remember(end, table.myPosition, table.isPureSpectator, table.mode) {
        when {
            table.isPureSpectator || table.myPosition == null -> "Game Over" to BabPalette.TextPrimary
            table.mode == GameMode.GYB && end.gybWinners != null -> when {
                end.gybWinners.size == 1 && end.gybWinners.first() == table.myPosition -> "Victory!" to BabPalette.Success
                table.myPosition in end.gybWinners -> "TIE GAME" to BabPalette.Gold
                else -> "Defeat" to BabPalette.DangerText
            }
            else -> {
                val myTeam = Positions.teamOf(table.myPosition)
                val mine = if (myTeam == 1) end.score.team1 else end.score.team2
                val theirs = if (myTeam == 1) end.score.team2 else end.score.team1
                when {
                    mine > theirs -> "Victory!" to BabPalette.Success
                    mine < theirs -> "Defeat" to BabPalette.DangerText
                    else -> "TIE GAME" to BabPalette.Gold
                }
            }
        }
    }

    Box(
        modifier = modifier
            .fillMaxSize()
            .background(BabPalette.Scrim)
            .clickable(
                interactionSource = remember { androidx.compose.foundation.interaction.MutableInteractionSource() },
                indication = null,
                onClick = {},
            ),
        contentAlignment = Alignment.Center,
    ) {
        Surface(
            color = BabPalette.Surface1,
            shape = RoundedCornerShape(BabRadius.lg),
            border = BorderStroke(1.dp, BabPalette.LineStrong),
            shadowElevation = 16.dp,
            modifier = Modifier
                .padding(18.dp)
                .widthIn(max = 460.dp)
                .fillMaxWidth()
                .heightIn(max = 640.dp),
        ) {
            Column(
                horizontalAlignment = Alignment.CenterHorizontally,
                verticalArrangement = Arrangement.spacedBy(12.dp),
                modifier = Modifier.padding(18.dp),
            ) {
                Text(headline, color = headlineColor, fontSize = 28.sp, fontWeight = FontWeight.ExtraBold)

                if (hasScorecard) {
                    SingleChoiceSegmentedButtonRow(modifier = Modifier.fillMaxWidth()) {
                        SegmentedButton(
                            selected = tabIndex == 0,
                            onClick = { tabIndex = 0 },
                            shape = SegmentedButtonDefaults.itemShape(0, 2),
                        ) { Text("Summary") }
                        SegmentedButton(
                            selected = tabIndex == 1,
                            onClick = { tabIndex = 1 },
                            shape = SegmentedButtonDefaults.itemShape(1, 2),
                        ) { Text("Scorecard") }
                    }
                }

                if (tabIndex == 1 && hasScorecard) {
                    ScorecardTable(table = table, modifier = Modifier.weight(1f, fill = false))
                } else {
                    Column(
                        verticalArrangement = Arrangement.spacedBy(12.dp),
                        modifier = Modifier
                            .weight(1f, fill = false)
                            .verticalScroll(rememberScrollState()),
                    ) {
                        if (table.mode == GameMode.GYB && end.gybScores != null) {
                            Text("Get Your Bid", color = BabPalette.Gold, fontSize = 13.sp, fontWeight = FontWeight.Bold)
                            val order = (1..3).sortedByDescending { end.gybScores.getOrElse(it - 1) { 0 } }
                            order.forEach { pos ->
                                val isWinner = end.gybWinners?.contains(pos) == true
                                val score = end.gybScores.getOrElse(pos - 1) { 0 }
                                val made = end.gybMade?.getOrElse(pos - 1) { 0 } ?: 0
                                Surface(
                                    color = BabPalette.Surface2,
                                    shape = RoundedCornerShape(BabRadius.md),
                                    border = if (isWinner) BorderStroke(1.dp, BabPalette.Gold) else null,
                                    modifier = Modifier.fillMaxWidth(),
                                ) {
                                    Row(
                                        verticalAlignment = Alignment.CenterVertically,
                                        modifier = Modifier.padding(12.dp),
                                    ) {
                                        if (isWinner) {
                                            Icon(Icons.Default.EmojiEvents, null, tint = BabPalette.Gold, modifier = Modifier.size(18.dp))
                                            Spacer(Modifier.width(6.dp))
                                        }
                                        Column(modifier = Modifier.weight(1f)) {
                                            Text(
                                                table.ownerName(pos),
                                                color = seatAccentColor(pos, GameMode.GYB),
                                                fontWeight = FontWeight.Bold,
                                            )
                                            Text("Bids made $made of 13", color = BabPalette.TextDim, fontSize = 12.sp)
                                        }
                                        Text("$score", color = BabPalette.TextPrimary, fontSize = 20.sp, fontWeight = FontWeight.ExtraBold)
                                    }
                                }
                            }
                        } else {
                            // Classic score pair
                            Row(
                                horizontalArrangement = Arrangement.spacedBy(10.dp),
                                modifier = Modifier.fillMaxWidth(),
                            ) {
                                EndScoreCard(
                                    title = "${table.ownerName(1)} & ${table.ownerName(3)}",
                                    score = end.score.team1,
                                    color = BabPalette.TeamA,
                                    modifier = Modifier.weight(1f),
                                )
                                EndScoreCard(
                                    title = "${table.ownerName(2)} & ${table.ownerName(4)}",
                                    score = end.score.team2,
                                    color = BabPalette.TeamB,
                                    modifier = Modifier.weight(1f),
                                )
                            }

                            // Player stats table
                            if (end.playerStats.isNotEmpty()) {
                                Surface(
                                    color = BabPalette.Surface2,
                                    shape = RoundedCornerShape(BabRadius.md),
                                    modifier = Modifier.fillMaxWidth(),
                                ) {
                                    Column(modifier = Modifier.padding(10.dp), verticalArrangement = Arrangement.spacedBy(6.dp)) {
                                        Row(modifier = Modifier.fillMaxWidth()) {
                                            Text("Player", color = BabPalette.TextDim, fontSize = 11.sp, fontWeight = FontWeight.Bold, modifier = Modifier.weight(1.4f))
                                            Text("Bids", color = BabPalette.TextDim, fontSize = 11.sp, fontWeight = FontWeight.Bold, textAlign = TextAlign.End, modifier = Modifier.weight(0.6f))
                                            Text("Tricks", color = BabPalette.TextDim, fontSize = 11.sp, fontWeight = FontWeight.Bold, textAlign = TextAlign.End, modifier = Modifier.weight(0.7f))
                                            Text("Sets", color = BabPalette.TextDim, fontSize = 11.sp, fontWeight = FontWeight.Bold, textAlign = TextAlign.End, modifier = Modifier.weight(0.6f))
                                            Text("HSI", color = BabPalette.TextDim, fontSize = 11.sp, fontWeight = FontWeight.Bold, textAlign = TextAlign.End, modifier = Modifier.weight(0.7f))
                                        }
                                        HorizontalDivider(color = BabPalette.LineSubtle)
                                        end.playerStats.forEach { st ->
                                            Row(modifier = Modifier.fillMaxWidth()) {
                                                Text(
                                                    st.username,
                                                    color = seatAccentColor(st.position, GameMode.CLASSIC),
                                                    fontSize = 13.sp,
                                                    fontWeight = FontWeight.SemiBold,
                                                    maxLines = 1,
                                                    overflow = TextOverflow.Ellipsis,
                                                    modifier = Modifier.weight(1.4f),
                                                )
                                                Text("${st.totalBids}", color = BabPalette.TextPrimary, fontSize = 13.sp, textAlign = TextAlign.End, modifier = Modifier.weight(0.6f))
                                                Text("${st.totalTricks}", color = BabPalette.TextPrimary, fontSize = 13.sp, textAlign = TextAlign.End, modifier = Modifier.weight(0.7f))
                                                Text(
                                                    "${st.setsCaused}",
                                                    color = if (st.setsCaused > 0) BabPalette.Success else BabPalette.TextDim,
                                                    fontSize = 13.sp,
                                                    textAlign = TextAlign.End,
                                                    modifier = Modifier.weight(0.6f),
                                                )
                                                Text("${st.avgHsi.roundToInt()}", color = BabPalette.TextSecondary, fontSize = 13.sp, textAlign = TextAlign.End, modifier = Modifier.weight(0.7f))
                                            }
                                        }
                                    }
                                }
                            }
                        }
                    }
                }

                val isTournament = end.tournamentId != null || table.tournamentId != null
                Button(
                    onClick = onReturn,
                    colors = ButtonDefaults.buttonColors(
                        containerColor = if (isTournament) BabPalette.Warning else BabPalette.Primary,
                        contentColor = if (isTournament) BabPalette.TextOnLight else BabPalette.TextOnPrimary,
                    ),
                    shape = RoundedCornerShape(BabRadius.md),
                    modifier = Modifier.fillMaxWidth().heightIn(min = 48.dp),
                ) {
                    Text(
                        text = when {
                            isTournament -> "Return to Tournament"
                            hasPlayAgainLobby -> "Return to Lobby"
                            else -> "Return to Lobby"
                        },
                        fontWeight = FontWeight.Bold,
                        fontSize = 16.sp,
                    )
                }
            }
        }
    }
}

@Composable
private fun EndScoreCard(
    title: String,
    score: Int,
    color: androidx.compose.ui.graphics.Color,
    modifier: Modifier = Modifier,
) {
    Surface(
        color = BabPalette.Surface2,
        shape = RoundedCornerShape(BabRadius.md),
        border = BorderStroke(1.dp, color.copy(alpha = 0.5f)),
        modifier = modifier,
    ) {
        Column(
            horizontalAlignment = Alignment.CenterHorizontally,
            modifier = Modifier.padding(12.dp),
        ) {
            Text(title, color = BabPalette.TextSecondary, fontSize = 12.sp, maxLines = 1, overflow = TextOverflow.Ellipsis)
            Text("$score", color = color, fontSize = 26.sp, fontWeight = FontWeight.ExtraBold)
        }
    }
}
