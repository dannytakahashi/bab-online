package com.babonline.android.ui.profile

import androidx.compose.foundation.BorderStroke
import androidx.compose.foundation.ExperimentalFoundationApi
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.grid.GridCells
import androidx.compose.foundation.lazy.grid.LazyVerticalGrid
import androidx.compose.foundation.lazy.grid.items
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.verticalScroll
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.filled.*
import androidx.compose.material.icons.outlined.FilterAlt
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.semantics.clearAndSetSemantics
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.heading
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.semantics.testTag
import androidx.compose.ui.text.font.FontStyle
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import com.babonline.android.model.*
import com.babonline.android.store.ProfileUiState
import com.babonline.android.theme.BabPalette
import com.babonline.android.theme.BabRadius
import com.babonline.android.ui.components.BabAvatar
import com.babonline.android.ui.components.BundledAssetImage
import java.text.NumberFormat
import java.util.Locale

@OptIn(ExperimentalMaterial3Api::class)
@Composable
fun StatsSheet(
    profileState: ProfileUiState,
    myUsername: String?,
    onSelectScope: (StatsScope) -> Unit,
    onRefresh: () -> Unit,
    onInspectUser: (String) -> Unit,
    onDismiss: () -> Unit,
) {
    ModalBottomSheet(
        onDismissRequest = onDismiss,
        sheetState = rememberModalBottomSheetState(skipPartiallyExpanded = true),
        containerColor = BabPalette.Surface1,
        contentColor = BabPalette.TextPrimary,
    ) {
        StatsSheetContent(
            profileState = profileState,
            myUsername = myUsername,
            onSelectScope = onSelectScope,
            onRefresh = onRefresh,
            onInspectUser = onInspectUser,
            onDismiss = onDismiss,
            modifier = Modifier
                .fillMaxWidth()
                .fillMaxHeight(0.88f)
                .navigationBarsPadding()
                .padding(horizontal = 14.dp),
        )
    }
}

@OptIn(ExperimentalMaterial3Api::class, ExperimentalFoundationApi::class)
@Composable
internal fun StatsSheetContent(
    profileState: ProfileUiState,
    myUsername: String?,
    onSelectScope: (StatsScope) -> Unit,
    onRefresh: () -> Unit,
    onInspectUser: (String) -> Unit,
    onDismiss: () -> Unit,
    modifier: Modifier = Modifier,
) {
    var tab by remember { mutableIntStateOf(0) } // 0=Leaderboard, 1=Records
    var sortColumn by remember { mutableStateOf(LeaderboardColumn.WIN_RATE) }
    var sortAsc by remember { mutableStateOf(LeaderboardColumn.WIN_RATE.defaultAscending) }
    var expandedUser by remember { mutableStateOf<String?>(null) }

    Column(
        modifier = modifier,
        verticalArrangement = Arrangement.spacedBy(10.dp),
    ) {
            Row(verticalAlignment = Alignment.CenterVertically, modifier = Modifier.fillMaxWidth()) {
                Text(
                    if (tab == 0) "Leaderboard" else "Records",
                    style = MaterialTheme.typography.titleLarge,
                    color = BabPalette.TextPrimary,
                    modifier = Modifier.weight(1f),
                )
                Box {
                    var scopeMenuOpen by remember { mutableStateOf(false) }
                    val isFiltered = profileState.scope != StatsScope.ALL
                    IconButton(
                        onClick = { scopeMenuOpen = true },
                        modifier = Modifier.testTag("statsScopeFilterButton"),
                    ) {
                        Icon(
                            imageVector = if (isFiltered) Icons.Filled.FilterAlt else Icons.Outlined.FilterAlt,
                            contentDescription = "Games counted, ${profileState.scope.menuLabel}",
                            tint = if (isFiltered) BabPalette.Primary else BabPalette.TextSecondary,
                        )
                    }
                    DropdownMenu(
                        expanded = scopeMenuOpen,
                        onDismissRequest = { scopeMenuOpen = false },
                        containerColor = BabPalette.Surface2,
                    ) {
                        StatsScope.entries.forEach { sc ->
                            val selected = sc == profileState.scope
                            DropdownMenuItem(
                                text = {
                                    Text(
                                        sc.menuLabel,
                                        color = if (selected) BabPalette.Primary else BabPalette.TextPrimary,
                                        fontWeight = if (selected) FontWeight.SemiBold else FontWeight.Normal,
                                    )
                                },
                                trailingIcon = if (selected) {
                                    {
                                        Icon(
                                            Icons.Default.Check,
                                            contentDescription = "Selected",
                                            tint = BabPalette.Primary,
                                            modifier = Modifier.size(18.dp),
                                        )
                                    }
                                } else {
                                    null
                                },
                                onClick = {
                                    onSelectScope(sc)
                                    scopeMenuOpen = false
                                },
                                modifier = Modifier.testTag("statsScopeOption_${sc.wire}"),
                            )
                        }
                    }
                }
                IconButton(onClick = onRefresh) {
                    Icon(Icons.Default.Refresh, contentDescription = "Refresh", tint = BabPalette.TextSecondary)
                }
                TextButton(onClick = onDismiss) { Text("Done", color = BabPalette.Primary, fontWeight = FontWeight.SemiBold) }
            }

            SingleChoiceSegmentedButtonRow(modifier = Modifier.fillMaxWidth()) {
                SegmentedButton(selected = tab == 0, onClick = { tab = 0 }, shape = SegmentedButtonDefaults.itemShape(0, 2)) {
                    Text("Leaderboard")
                }
                SegmentedButton(selected = tab == 1, onClick = { tab = 1 }, shape = SegmentedButtonDefaults.itemShape(1, 2)) {
                    Text("Records")
                }
            }

            if (tab == 0) {
                // Sort controls matching all 9 server/iOS columns
                Row(
                    verticalAlignment = Alignment.CenterVertically,
                    horizontalArrangement = Arrangement.spacedBy(8.dp),
                    modifier = Modifier.fillMaxWidth(),
                ) {
                    var sortMenu by remember { mutableStateOf(false) }
                    Box {
                        OutlinedButton(
                            onClick = { sortMenu = true },
                            contentPadding = PaddingValues(horizontal = 12.dp, vertical = 4.dp),
                            modifier = Modifier.testTag("leaderboardSortButton"),
                        ) {
                            Text("Sort: ${sortColumn.title}", fontSize = 12.sp, color = BabPalette.TextPrimary)
                        }
                        DropdownMenu(expanded = sortMenu, onDismissRequest = { sortMenu = false }, containerColor = BabPalette.Surface2) {
                            LeaderboardColumn.entries.forEach { col ->
                                DropdownMenuItem(
                                    text = { Text(col.title, color = if (col == sortColumn) BabPalette.Primary else BabPalette.TextPrimary) },
                                    onClick = {
                                        if (col == sortColumn) {
                                            sortAsc = !sortAsc
                                        } else {
                                            sortColumn = col
                                            sortAsc = col.defaultAscending
                                        }
                                        sortMenu = false
                                    },
                                )
                            }
                        }
                    }
                    OutlinedButton(
                        onClick = { sortAsc = !sortAsc },
                        contentPadding = PaddingValues(horizontal = 10.dp, vertical = 4.dp),
                        modifier = Modifier.testTag("leaderboardSortDirButton"),
                    ) {
                        Text(if (sortAsc) "Low → High" else "High → Low", fontSize = 12.sp, color = BabPalette.TextSecondary)
                    }
                }

                if (profileState.leaderboardError != null) {
                    Text(profileState.leaderboardError, color = BabPalette.DangerText, fontSize = 13.sp)
                }

                val rankedRows = remember(profileState.leaderboard, sortColumn, sortAsc) {
                    LeaderboardRow.sortAndRank(profileState.leaderboard, sortColumn, sortAsc)
                }

                if (profileState.leaderboardLoading && rankedRows.isEmpty()) {
                    Box(Modifier.fillMaxWidth().padding(32.dp), contentAlignment = Alignment.Center) {
                        CircularProgressIndicator(color = BabPalette.Primary)
                    }
                } else {
                    LazyColumn(
                        verticalArrangement = Arrangement.spacedBy(6.dp),
                        modifier = Modifier.weight(1f).fillMaxWidth(),
                    ) {
                        items(rankedRows, key = { (_, r) -> "${r.isPopulation}_${r.username}" }) { (rank, row) ->
                            val isSelf = !row.isPopulation && myUsername != null && row.username.equals(myUsername, ignoreCase = true)
                            val rowKey = "${row.isPopulation}_${row.username}"
                            val isExpanded = expandedUser == rowKey
                            val rankColor = when {
                                row.isPopulation || rank == null -> BabPalette.TextDim
                                rank == 1 -> BabPalette.Gold
                                rank == 2 -> BabPalette.MedalSilver
                                rank == 3 -> BabPalette.MedalBronze
                                else -> BabPalette.TextDim
                            }
                            Surface(
                                color = if (row.isPopulation) BabPalette.Surface2 else BabPalette.Surface0,
                                shape = RoundedCornerShape(BabRadius.md),
                                border = BorderStroke(1.dp, if (isSelf) BabPalette.Primary else BabPalette.LineSubtle),
                                modifier = Modifier
                                    .fillMaxWidth()
                                    .testTag("leaderboardRow_$rowKey")
                                    .clickable {
                                        expandedUser = if (expandedUser == rowKey) null else rowKey
                                    },
                            ) {
                                Column(modifier = Modifier.padding(10.dp), verticalArrangement = Arrangement.spacedBy(8.dp)) {
                                    Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(10.dp)) {
                                        Text(
                                            text = if (rank == null) "—" else "#$rank",
                                            color = rankColor,
                                            fontWeight = FontWeight.ExtraBold,
                                            fontSize = 13.sp,
                                            modifier = Modifier.width(30.dp),
                                        )
                                        if (!row.isPopulation) {
                                            BabAvatar(
                                                username = row.username,
                                                stockPic = row.stockPic,
                                                avatarUrl = row.avatarUrl,
                                                size = 36.dp,
                                                ringColor = if (isSelf) BabPalette.Primary else null,
                                                modifier = Modifier.clickable { onInspectUser(row.username) },
                                            )
                                        }
                                        Column(modifier = Modifier.weight(1f)) {
                                            Text(
                                                row.username,
                                                color = if (isSelf) BabPalette.Primary else BabPalette.TextPrimary,
                                                fontWeight = FontWeight.SemiBold,
                                                maxLines = 1,
                                                overflow = TextOverflow.Ellipsis,
                                            )
                                            Text(
                                                "${row.gamesPlayed} games · ${"%.1f".format(row.pointsPerGame)} pts/g · ${"%.1f".format(row.winRate)}% win",
                                                color = BabPalette.TextDim,
                                                fontSize = 11.sp,
                                            )
                                        }
                                        Text(
                                            text = sortColumn.format(row),
                                            color = BabPalette.Primary,
                                            fontWeight = FontWeight.ExtraBold,
                                            fontSize = 16.sp,
                                            maxLines = 1,
                                            softWrap = false,
                                            modifier = if (sortColumn == LeaderboardColumn.RATING) {
                                                Modifier.clearAndSetSemantics {
                                                    contentDescription = LeaderboardColumn.RATING.spoken(row)
                                                    testTag = "leaderboardRowValue_$rowKey"
                                                }
                                            } else {
                                                Modifier.testTag("leaderboardRowValue_$rowKey")
                                            },
                                        )
                                    }

                                    if (isExpanded) {
                                        Row(horizontalArrangement = Arrangement.spacedBy(6.dp), modifier = Modifier.fillMaxWidth()) {
                                            MiniStatCell("Games", LeaderboardColumn.GAMES_PLAYED.format(row), Modifier.weight(1f))
                                            MiniStatCell("Win %", LeaderboardColumn.WIN_RATE.format(row), Modifier.weight(1f))
                                            MiniStatCell(
                                                label = "Rating",
                                                value = LeaderboardColumn.RATING.format(row),
                                                modifier = Modifier.weight(1f),
                                                spokenDescription = LeaderboardColumn.RATING.spoken(row),
                                                cellTag = "leaderboardRatingCell_$rowKey",
                                            )
                                        }
                                        Row(horizontalArrangement = Arrangement.spacedBy(6.dp), modifier = Modifier.fillMaxWidth()) {
                                            MiniStatCell("Pts/G", LeaderboardColumn.POINTS_PER_GAME.format(row), Modifier.weight(1f))
                                            MiniStatCell("Bids/G", LeaderboardColumn.BIDS_PER_GAME.format(row), Modifier.weight(1f))
                                            MiniStatCell("Trk/Bid", LeaderboardColumn.TRICKS_PER_BID.format(row), Modifier.weight(1f))
                                        }
                                        Row(horizontalArrangement = Arrangement.spacedBy(6.dp), modifier = Modifier.fillMaxWidth()) {
                                            MiniStatCell("Set %", LeaderboardColumn.SET_RATE.format(row), Modifier.weight(1f))
                                            MiniStatCell("Drag", LeaderboardColumn.DRAG.format(row), Modifier.weight(1f))
                                            MiniStatCell("HSI", LeaderboardColumn.AVG_HSI.format(row), Modifier.weight(1f))
                                        }
                                        LeaderboardColumn.explainRating(row, isSelf)?.let { words ->
                                            Text(
                                                text = words,
                                                color = BabPalette.TextSecondary,
                                                fontSize = 13.sp,
                                                modifier = Modifier.testTag("leaderboardRatingExplained_$rowKey"),
                                            )
                                        }
                                    }
                                }
                            }
                        }
                        if (rankedRows.isNotEmpty()) {
                            item(key = "rating_note") {
                                Text(
                                    text = LeaderboardColumn.RATING_NOTE,
                                    color = BabPalette.TextDim,
                                    fontSize = 11.sp,
                                    textAlign = TextAlign.Center,
                                    modifier = Modifier
                                        .fillMaxWidth()
                                        .padding(top = 6.dp, bottom = 12.dp, start = 4.dp, end = 4.dp)
                                        .testTag("leaderboardRatingNote"),
                                )
                            }
                        }
                    }
                }
            } else {
                // Records Tab: All Time, This Year, This Month stacked on one scrolling page with sticky headers
                if (profileState.recordsError != null && profileState.records.isNotEmpty()) {
                    Text(profileState.recordsError, color = BabPalette.DangerText, fontSize = 13.sp)
                }
                if (profileState.recordsLoading && profileState.records.isEmpty()) {
                    Box(Modifier.fillMaxWidth().padding(32.dp), contentAlignment = Alignment.Center) {
                        CircularProgressIndicator(color = BabPalette.Primary)
                    }
                } else if (profileState.records.isNotEmpty()) {
                    LazyColumn(
                        verticalArrangement = Arrangement.spacedBy(8.dp),
                        contentPadding = PaddingValues(bottom = 16.dp),
                        modifier = Modifier.weight(1f).fillMaxWidth().testTag("recordsList"),
                    ) {
                        profileState.records.forEachIndexed { idx, period ->
                            stickyHeader(key = "header_${period.periodKey}") {
                                Column(
                                    modifier = Modifier
                                        .fillMaxWidth()
                                        .background(BabPalette.Surface1)
                                        .padding(top = if (idx == 0) 2.dp else 8.dp, bottom = 6.dp)
                                        .testTag("recordsHeader_${period.periodKey}"),
                                ) {
                                    Row(
                                        verticalAlignment = Alignment.CenterVertically,
                                        horizontalArrangement = Arrangement.spacedBy(8.dp),
                                        modifier = Modifier.fillMaxWidth(),
                                    ) {
                                        Text(
                                            text = period.title,
                                            color = BabPalette.TextPrimary,
                                            fontSize = 16.sp,
                                            fontWeight = FontWeight.Bold,
                                            modifier = Modifier
                                                .weight(1f)
                                                .semantics { heading() },
                                        )
                                        Text(
                                            text = formatGamesPlayed(period.gamesCount),
                                            color = BabPalette.TextSecondary,
                                            fontSize = 12.sp,
                                            modifier = Modifier.testTag("recordsCount_${period.periodKey}"),
                                        )
                                    }
                                    HorizontalDivider(
                                        color = BabPalette.LineSubtle,
                                        modifier = Modifier.padding(top = 6.dp),
                                    )
                                }
                            }

                            if (period.entries.isEmpty() && period.superlatives.isEmpty()) {
                                item(key = "empty_${period.periodKey}") {
                                    Surface(
                                        color = BabPalette.Surface0,
                                        shape = RoundedCornerShape(BabRadius.md),
                                        border = BorderStroke(1.dp, BabPalette.LineSubtle),
                                        modifier = Modifier.fillMaxWidth(),
                                    ) {
                                        Text(
                                            text = "No games yet",
                                            color = BabPalette.TextDim,
                                            fontSize = 13.sp,
                                            fontStyle = FontStyle.Italic,
                                            textAlign = TextAlign.Center,
                                            modifier = Modifier
                                                .fillMaxWidth()
                                                .padding(vertical = 14.dp)
                                                .testTag("recordsEmpty_${period.periodKey}"),
                                        )
                                    }
                                }
                            } else {
                                items(period.entries) { rec ->
                                    RecordRowCard(rec)
                                }
                                if (period.superlatives.isNotEmpty()) {
                                    item(key = "sup_header_${period.periodKey}") {
                                        Text(
                                            "SUPERLATIVES",
                                            color = BabPalette.Gold,
                                            fontSize = 11.sp,
                                            fontWeight = FontWeight.Bold,
                                            modifier = Modifier.padding(top = 4.dp),
                                        )
                                    }
                                    items(period.superlatives) { sup ->
                                        RecordRowCard(sup)
                                    }
                                }
                            }
                        }
                    }
                } else {
                    Text(profileState.recordsError ?: "No records available yet.", color = BabPalette.TextDim, fontSize = 14.sp)
                }
            }
    }
}

internal fun formatGamesPlayed(count: Int): String =
    if (count == 1) "1 game played"
    else "${NumberFormat.getIntegerInstance(Locale.US).format(count)} games played"

@Composable
private fun RecordRowCard(rec: RecordEntry) {
    val valColor = when (rec.tone) {
        "success" -> BabPalette.Success
        "danger" -> BabPalette.DangerText
        "warning" -> BabPalette.Warning
        "gold" -> BabPalette.Gold
        else -> BabPalette.TextPrimary
    }
    Surface(
        color = BabPalette.Surface0,
        shape = RoundedCornerShape(BabRadius.md),
        border = BorderStroke(1.dp, BabPalette.LineSubtle),
        modifier = Modifier.fillMaxWidth(),
    ) {
        Row(
            verticalAlignment = Alignment.CenterVertically,
            modifier = Modifier.padding(12.dp),
        ) {
            Column(modifier = Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(2.dp)) {
                Text(rec.label, color = BabPalette.TextSecondary, fontSize = 12.sp)
                Text(rec.holder, color = BabPalette.TextPrimary, fontSize = 15.sp, fontWeight = FontWeight.Bold)
                if (!rec.detail.isNullOrBlank()) {
                    Text(rec.detail, color = BabPalette.TextDim, fontSize = 11.sp)
                }
                rec.extraLines.forEach { extra ->
                    Text(extra, color = BabPalette.TextDim, fontSize = 11.sp)
                }
            }
            if (rec.value.isNotBlank()) {
                Text(rec.value, color = valColor, fontSize = 17.sp, fontWeight = FontWeight.ExtraBold)
            }
        }
    }
}

@OptIn(ExperimentalMaterial3Api::class)
@Composable
fun ScopeSelector(selected: StatsScope, onSelect: (StatsScope) -> Unit) {
    SingleChoiceSegmentedButtonRow(modifier = Modifier.fillMaxWidth()) {
        StatsScope.entries.forEachIndexed { idx, sc ->
            SegmentedButton(
                selected = selected == sc,
                onClick = { onSelect(sc) },
                shape = SegmentedButtonDefaults.itemShape(idx, StatsScope.entries.size),
            ) { Text(sc.label, fontSize = 12.sp) }
        }
    }
}

@Composable
private fun MiniStatCell(
    label: String,
    value: String,
    modifier: Modifier = Modifier,
    spokenDescription: String? = null,
    cellTag: String? = null,
) {
    val cellModifier = when {
        spokenDescription != null -> modifier.clearAndSetSemantics {
            contentDescription = spokenDescription
            if (cellTag != null) testTag = cellTag
        }
        cellTag != null -> modifier.testTag(cellTag)
        else -> modifier
    }
    Surface(color = BabPalette.Surface2, shape = RoundedCornerShape(BabRadius.sm), modifier = cellModifier) {
        Column(
            horizontalAlignment = Alignment.CenterHorizontally,
            modifier = Modifier.padding(6.dp),
        ) {
            Text(
                text = value,
                color = BabPalette.Primary,
                fontSize = 14.sp,
                fontWeight = FontWeight.Bold,
            )
            Text(text = label, color = BabPalette.TextDim, fontSize = 10.sp)
        }
    }
}

@OptIn(ExperimentalMaterial3Api::class)
@Composable
fun PlayersSheet(
    onlineUsers: List<String>,
    myUsername: String?,
    profileState: ProfileUiState,
    onSearch: (String) -> Unit,
    onInspectUser: (String) -> Unit,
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
                .fillMaxHeight(0.82f)
                .navigationBarsPadding()
                .padding(horizontal = 14.dp),
            verticalArrangement = Arrangement.spacedBy(10.dp),
        ) {
            Row(verticalAlignment = Alignment.CenterVertically, modifier = Modifier.fillMaxWidth()) {
                Text("Players", style = MaterialTheme.typography.titleLarge, color = BabPalette.TextPrimary, modifier = Modifier.weight(1f))
                TextButton(onClick = onDismiss) { Text("Done", color = BabPalette.Primary, fontWeight = FontWeight.SemiBold) }
            }

            OutlinedTextField(
                value = profileState.searchQuery,
                onValueChange = onSearch,
                placeholder = { Text("Type a username…", color = BabPalette.TextDim) },
                leadingIcon = { Icon(Icons.Default.Search, null, tint = BabPalette.TextDim) },
                singleLine = true,
                modifier = Modifier.fillMaxWidth(),
            )

            if (profileState.searchQuery.isBlank()) {
                Text("Online now · ${onlineUsers.size}", color = BabPalette.TextSecondary, fontSize = 12.sp, fontWeight = FontWeight.Bold)
                LazyColumn(verticalArrangement = Arrangement.spacedBy(6.dp), modifier = Modifier.weight(1f)) {
                    items(onlineUsers, key = { it }) { uname ->
                        val card = profileState.onlineCards[uname]
                        val isSelf = myUsername != null && uname.equals(myUsername, ignoreCase = true)
                        PlayerListRow(
                            username = uname,
                            stockPic = card?.stockPic,
                            avatarUrl = card?.avatarUrl,
                            online = true,
                            isSelf = isSelf,
                            onClick = { onInspectUser(uname) },
                        )
                    }
                }
            } else if (profileState.searchLoading) {
                Box(Modifier.fillMaxWidth().padding(24.dp), contentAlignment = Alignment.Center) {
                    CircularProgressIndicator(color = BabPalette.Primary)
                }
            } else if (profileState.searchError != null) {
                Text(profileState.searchError, color = BabPalette.DangerText, fontSize = 14.sp, modifier = Modifier.padding(16.dp))
            } else if (profileState.searchResults.isEmpty()) {
                Text("No players found", color = BabPalette.TextDim, fontSize = 14.sp, modifier = Modifier.padding(16.dp))
            } else {
                LazyColumn(verticalArrangement = Arrangement.spacedBy(6.dp), modifier = Modifier.weight(1f)) {
                    items(profileState.searchResults, key = { it.username }) { p ->
                        PlayerListRow(
                            username = p.username,
                            stockPic = p.stockPic,
                            avatarUrl = p.avatarUrl,
                            online = p.online,
                            isSelf = myUsername != null && p.username.equals(myUsername, ignoreCase = true),
                            onClick = { onInspectUser(p.username) },
                        )
                    }
                }
            }
        }
    }
}

@Composable
private fun PlayerListRow(
    username: String,
    stockPic: Int?,
    avatarUrl: String?,
    online: Boolean,
    isSelf: Boolean,
    onClick: () -> Unit,
) {
    Surface(
        onClick = onClick,
        color = BabPalette.Surface0,
        shape = RoundedCornerShape(BabRadius.md),
        border = BorderStroke(1.dp, BabPalette.LineSubtle),
        modifier = Modifier.fillMaxWidth(),
    ) {
        Row(
            verticalAlignment = Alignment.CenterVertically,
            horizontalArrangement = Arrangement.spacedBy(10.dp),
            modifier = Modifier.padding(10.dp),
        ) {
            BabAvatar(username = username, stockPic = stockPic, avatarUrl = avatarUrl, size = 36.dp)
            Text(username, color = BabPalette.TextPrimary, fontWeight = FontWeight.Medium, modifier = Modifier.weight(1f))
            if (isSelf) {
                Text("You", color = BabPalette.Primary, fontSize = 12.sp, fontWeight = FontWeight.Bold)
            }
            if (online) {
                Box(modifier = Modifier.size(8.dp).clip(CircleShape).background(BabPalette.Success))
            }
        }
    }
}

@OptIn(ExperimentalMaterial3Api::class)
@Composable
fun PlayerProfileSheet(
    profileState: ProfileUiState,
    myUsername: String?,
    blockedUsers: Set<String>,
    onSelectScope: (StatsScope) -> Unit,
    onReport: (String) -> Unit,
    onToggleBlock: (String, Boolean) -> Unit,
    onDismiss: () -> Unit,
) {
    val username = profileState.viewedProfileUsername ?: return
    val data = profileState.viewedProfile?.takeIf { it.username.equals(username, ignoreCase = true) }
    val isSelf = myUsername != null && username.equals(myUsername, ignoreCase = true)
    val isBlocked = blockedUsers.any { it.equals(username, ignoreCase = true) }

    ModalBottomSheet(
        onDismissRequest = onDismiss,
        sheetState = rememberModalBottomSheetState(skipPartiallyExpanded = true),
        containerColor = BabPalette.Surface1,
        contentColor = BabPalette.TextPrimary,
    ) {
        Column(
            modifier = Modifier
                .fillMaxWidth()
                .fillMaxHeight(0.85f)
                .navigationBarsPadding()
                .verticalScroll(rememberScrollState())
                .padding(horizontal = 16.dp, vertical = 8.dp),
            horizontalAlignment = Alignment.CenterHorizontally,
            verticalArrangement = Arrangement.spacedBy(14.dp),
        ) {
            Row(modifier = Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.End) {
                TextButton(onClick = onDismiss) { Text("Done", color = BabPalette.Primary, fontWeight = FontWeight.SemiBold) }
            }

            if (profileState.viewedProfileLoading && data == null) {
                CircularProgressIndicator(color = BabPalette.Primary, modifier = Modifier.padding(32.dp))
            } else if (profileState.viewedProfileError != null && data == null) {
                Text(profileState.viewedProfileError, color = BabPalette.TextSecondary, fontSize = 15.sp, modifier = Modifier.padding(24.dp))
            } else if (data != null) {
                BabAvatar(username = data.username, stockPic = data.stockPic, avatarUrl = data.avatarUrl, size = 104.dp)
                Text(data.username, style = MaterialTheme.typography.headlineMedium, color = BabPalette.TextPrimary)

                if (!isSelf) {
                    Row(horizontalArrangement = Arrangement.spacedBy(10.dp), modifier = Modifier.fillMaxWidth()) {
                        OutlinedButton(
                            onClick = { onReport(data.username) },
                            border = BorderStroke(1.dp, BabPalette.Warning),
                            modifier = Modifier.weight(1f),
                        ) { Text("Report", color = BabPalette.Warning, fontWeight = FontWeight.SemiBold) }
                        OutlinedButton(
                            onClick = { onToggleBlock(data.username, isBlocked) },
                            border = BorderStroke(1.dp, if (isBlocked) BabPalette.LineStrong else BabPalette.DangerText),
                            modifier = Modifier.weight(1f),
                        ) {
                            Text(
                                if (isBlocked) "Unblock" else "Block",
                                color = if (isBlocked) BabPalette.TextPrimary else BabPalette.DangerText,
                                fontWeight = FontWeight.SemiBold,
                            )
                        }
                    }
                }

                ProfileStatsAndBadgesContent(
                    profile = data,
                    scope = profileState.scope,
                    onSelectScope = onSelectScope,
                )
            }
            Spacer(Modifier.height(16.dp))
        }
    }
}

@Composable
fun ProfileStatsAndBadgesContent(
    profile: PlayerProfileData,
    scope: StatsScope,
    onSelectScope: (StatsScope) -> Unit,
) {
    Column(verticalArrangement = Arrangement.spacedBy(12.dp), modifier = Modifier.fillMaxWidth()) {
        ScopeSelector(selected = scope, onSelect = onSelectScope)

        val cells = profile.stats.cells
        cells.chunked(3).forEach { row ->
            Row(horizontalArrangement = Arrangement.spacedBy(8.dp), modifier = Modifier.fillMaxWidth()) {
                row.forEach { cell ->
                    MiniStatCell(label = cell.label, value = cell.value, modifier = Modifier.weight(1f))
                }
            }
        }

        profile.tournaments?.takeIf { !it.isEmpty }?.let { t ->
            Surface(color = BabPalette.Surface0, shape = RoundedCornerShape(BabRadius.md), modifier = Modifier.fillMaxWidth()) {
                Column(modifier = Modifier.padding(12.dp), verticalArrangement = Arrangement.spacedBy(6.dp)) {
                    Text("Tournaments", color = BabPalette.Warning, fontSize = 13.sp, fontWeight = FontWeight.Bold)
                    val cutSummary = t.cutStat?.let { " · Cut for a buck: $it" } ?: ""
                    Text(
                        "Played ${t.played} · Won ${t.won}$cutSummary",
                        color = BabPalette.TextSecondary,
                        fontSize = 13.sp,
                    )
                    t.recent.take(5).forEach { r ->
                        val meta = r.metaLine()
                        val cutLine = r.cutLine(profile.username)
                        Column(verticalArrangement = Arrangement.spacedBy(1.dp)) {
                            Row(modifier = Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.SpaceBetween) {
                                Text(
                                    r.name.ifEmpty { "Tournament" },
                                    color = BabPalette.TextPrimary,
                                    fontSize = 12.sp,
                                    fontWeight = FontWeight.SemiBold,
                                    modifier = Modifier.weight(1f),
                                )
                                Text(
                                    r.resultLabel(),
                                    color = if (r.won) BabPalette.Gold else BabPalette.TextSecondary,
                                    fontSize = 12.sp,
                                    fontWeight = FontWeight.Bold,
                                )
                            }
                            if (meta.isNotEmpty()) {
                                Text(meta, color = BabPalette.TextDim, fontSize = 11.sp)
                            }
                            if (cutLine != null) {
                                Text(
                                    cutLine,
                                    color = if (r.cutWinner.equals(profile.username, ignoreCase = true)) BabPalette.Success else BabPalette.TextDim,
                                    fontSize = 11.sp,
                                )
                            }
                        }
                    }
                }
            }
        }

        if (profile.badges.isNotEmpty()) {
            Surface(color = BabPalette.Surface0, shape = RoundedCornerShape(BabRadius.md), modifier = Modifier.fillMaxWidth()) {
                Column(modifier = Modifier.padding(12.dp), verticalArrangement = Arrangement.spacedBy(10.dp)) {
                    Text("Badges (${profile.badges.size})", color = BabPalette.Gold, fontSize = 13.sp, fontWeight = FontWeight.Bold)
                    profile.badges.chunked(3).forEach { row ->
                        Row(horizontalArrangement = Arrangement.spacedBy(8.dp), modifier = Modifier.fillMaxWidth()) {
                            row.forEach { b ->
                                Column(horizontalAlignment = Alignment.CenterHorizontally, modifier = Modifier.weight(1f)) {
                                    BundledAssetImage("badges/${b.id}.webp", b.name, modifier = Modifier.size(52.dp))
                                    Text(b.name, color = BabPalette.TextPrimary, fontSize = 11.sp, fontWeight = FontWeight.SemiBold, textAlign = TextAlign.Center, maxLines = 2)
                                    Text(b.description, color = BabPalette.TextDim, fontSize = 10.sp, textAlign = TextAlign.Center, maxLines = 3)
                                }
                            }
                            repeat(3 - row.size) { Spacer(Modifier.weight(1f)) }
                        }
                    }
                }
            }
        }
    }
}

@OptIn(ExperimentalMaterial3Api::class)
@Composable
internal fun AvatarPickerSheet(
    selectedPic: Int?,
    onSelect: (Int) -> Unit,
    onDismiss: () -> Unit,
) {
    ModalBottomSheet(
        onDismissRequest = onDismiss,
        sheetState = rememberModalBottomSheetState(skipPartiallyExpanded = true),
        containerColor = BabPalette.Surface1,
    ) {
        Column(
            modifier = Modifier
                .fillMaxWidth()
                .fillMaxHeight(0.75f)
                .navigationBarsPadding()
                .padding(horizontal = 14.dp),
            verticalArrangement = Arrangement.spacedBy(10.dp),
        ) {
            Row(verticalAlignment = Alignment.CenterVertically, modifier = Modifier.fillMaxWidth()) {
                Text("Choose Avatar", style = MaterialTheme.typography.titleLarge, color = BabPalette.TextPrimary, modifier = Modifier.weight(1f))
                TextButton(onClick = onDismiss) { Text("Cancel", color = BabPalette.TextSecondary) }
            }
            LazyVerticalGrid(
                columns = GridCells.Adaptive(minSize = 68.dp),
                verticalArrangement = Arrangement.spacedBy(10.dp),
                horizontalArrangement = Arrangement.spacedBy(10.dp),
                modifier = Modifier.weight(1f),
            ) {
                items((1..82).toList(), key = { it }) { pic ->
                    val isSel = selectedPic == pic
                    Box(
                        contentAlignment = Alignment.Center,
                        modifier = Modifier
                            .size(64.dp)
                            .clip(CircleShape)
                            .border(if (isSel) 3.dp else 1.dp, if (isSel) BabPalette.Primary else BabPalette.LineSubtle, CircleShape)
                            .clickable { onSelect(pic) },
                    ) {
                        BundledAssetImage("avatars/profile$pic.webp", "Avatar $pic", modifier = Modifier.fillMaxSize())
                    }
                }
            }
        }
    }
}
