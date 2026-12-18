package com.babonline.android.ui.profile

import android.content.Intent
import android.net.Uri
import androidx.compose.foundation.BorderStroke
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.clickable
import androidx.compose.foundation.selection.toggleable
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.grid.GridCells
import androidx.compose.foundation.lazy.grid.LazyVerticalGrid
import androidx.compose.foundation.lazy.grid.items
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.text.KeyboardOptions
import androidx.compose.foundation.verticalScroll
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.filled.*
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.autofill.ContentType
import androidx.compose.ui.draw.clip
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.semantics.LiveRegionMode
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.contentType
import androidx.compose.ui.semantics.heading
import androidx.compose.ui.semantics.liveRegion
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.input.ImeAction
import androidx.compose.ui.text.input.KeyboardType
import androidx.compose.ui.text.input.PasswordVisualTransformation
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import com.babonline.android.model.*
import com.babonline.android.push.PushRegistrationController
import com.babonline.android.store.AuthUiState
import com.babonline.android.store.ProfileUiState
import com.babonline.android.store.PushUiState
import com.babonline.android.store.SoundPrefsState
import com.babonline.android.theme.BabPalette
import com.babonline.android.theme.BabRadius
import com.babonline.android.ui.auth.passwordKeyboardOptions
import com.babonline.android.ui.components.BabAvatar
import com.babonline.android.ui.components.BundledAssetImage
import kotlin.math.roundToInt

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
    var tab by remember { mutableIntStateOf(0) } // 0=Leaderboard, 1=Records
    var sortColumn by remember { mutableStateOf(LeaderboardColumn.WIN_RATE) }
    var sortAsc by remember { mutableStateOf(LeaderboardColumn.WIN_RATE.defaultAscending) }
    var expandedUser by remember { mutableStateOf<String?>(null) }
    var periodIdx by remember { mutableIntStateOf(0) }

    ModalBottomSheet(
        onDismissRequest = onDismiss,
        sheetState = rememberModalBottomSheetState(skipPartiallyExpanded = true),
        containerColor = BabPalette.Surface1,
        contentColor = BabPalette.TextPrimary,
    ) {
        Column(
            modifier = Modifier
                .fillMaxWidth()
                .fillMaxHeight(0.88f)
                .navigationBarsPadding()
                .padding(horizontal = 14.dp),
            verticalArrangement = Arrangement.spacedBy(10.dp),
        ) {
            Row(verticalAlignment = Alignment.CenterVertically, modifier = Modifier.fillMaxWidth()) {
                Text(
                    if (tab == 0) "Leaderboard" else "Records",
                    style = MaterialTheme.typography.titleLarge,
                    color = BabPalette.TextPrimary,
                    modifier = Modifier.weight(1f),
                )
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

            ScopeSelector(selected = profileState.scope, onSelect = onSelectScope)

            if (tab == 0) {
                // Sort controls matching all 8 server/iOS columns
                Row(
                    verticalAlignment = Alignment.CenterVertically,
                    horizontalArrangement = Arrangement.spacedBy(8.dp),
                    modifier = Modifier.fillMaxWidth(),
                ) {
                    var sortMenu by remember { mutableStateOf(false) }
                    Box {
                        OutlinedButton(onClick = { sortMenu = true }, contentPadding = PaddingValues(horizontal = 12.dp, vertical = 4.dp)) {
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
                            val isExpanded = expandedUser == "${row.isPopulation}_${row.username}"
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
                                    .clickable {
                                        val k = "${row.isPopulation}_${row.username}"
                                        expandedUser = if (expandedUser == k) null else k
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
                                        )
                                    }

                                    if (isExpanded) {
                                        Row(horizontalArrangement = Arrangement.spacedBy(6.dp), modifier = Modifier.fillMaxWidth()) {
                                            MiniStatCell("Pts/G", LeaderboardColumn.POINTS_PER_GAME.format(row), Modifier.weight(1f))
                                            MiniStatCell("Bids/G", LeaderboardColumn.BIDS_PER_GAME.format(row), Modifier.weight(1f))
                                            MiniStatCell("Trk/Bid", LeaderboardColumn.TRICKS_PER_BID.format(row), Modifier.weight(1f))
                                            MiniStatCell("Set %", LeaderboardColumn.SET_RATE.format(row), Modifier.weight(1f))
                                        }
                                        Row(horizontalArrangement = Arrangement.spacedBy(6.dp), modifier = Modifier.fillMaxWidth()) {
                                            MiniStatCell("Drag", LeaderboardColumn.DRAG.format(row), Modifier.weight(1f))
                                            MiniStatCell("HSI", LeaderboardColumn.AVG_HSI.format(row), Modifier.weight(1f))
                                            MiniStatCell("Win %", LeaderboardColumn.WIN_RATE.format(row), Modifier.weight(1f))
                                            MiniStatCell("Games", "${row.gamesPlayed}", Modifier.weight(1f))
                                        }
                                    }
                                }
                            }
                        }
                    }
                }
            } else {
                // Records Tab
                if (profileState.recordsLoading && profileState.records.isEmpty()) {
                    Box(Modifier.fillMaxWidth().padding(32.dp), contentAlignment = Alignment.Center) {
                        CircularProgressIndicator(color = BabPalette.Primary)
                    }
                } else if (profileState.records.isNotEmpty()) {
                    SingleChoiceSegmentedButtonRow(modifier = Modifier.fillMaxWidth()) {
                        profileState.records.forEachIndexed { idx, p ->
                            SegmentedButton(
                                selected = periodIdx == idx,
                                onClick = { periodIdx = idx },
                                shape = SegmentedButtonDefaults.itemShape(idx, profileState.records.size),
                            ) { Text(p.title, fontSize = 12.sp) }
                        }
                    }
                    val period = profileState.records.getOrNull(periodIdx) ?: profileState.records.first()
                    Text("${period.gamesCount} games played", color = BabPalette.TextDim, fontSize = 12.sp)
                    LazyColumn(
                        verticalArrangement = Arrangement.spacedBy(8.dp),
                        modifier = Modifier.weight(1f).fillMaxWidth(),
                    ) {
                        items(period.entries) { rec ->
                            RecordRowCard(rec)
                        }
                        if (period.superlatives.isNotEmpty()) {
                            item {
                                Text(
                                    "SUPERLATIVES",
                                    color = BabPalette.Gold,
                                    fontSize = 11.sp,
                                    fontWeight = FontWeight.Bold,
                                    modifier = Modifier.padding(top = 6.dp),
                                )
                            }
                            items(period.superlatives) { sup ->
                                RecordRowCard(sup)
                            }
                        }
                    }
                } else {
                    Text(profileState.recordsError ?: "No records available yet.", color = BabPalette.TextDim, fontSize = 14.sp)
                }
            }
        }
    }
}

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
private fun MiniStatCell(label: String, value: String, modifier: Modifier = Modifier) {
    Surface(color = BabPalette.Surface2, shape = RoundedCornerShape(BabRadius.sm), modifier = modifier) {
        Column(horizontalAlignment = Alignment.CenterHorizontally, modifier = Modifier.padding(6.dp)) {
            Text(value, color = BabPalette.Primary, fontSize = 14.sp, fontWeight = FontWeight.Bold)
            Text(label, color = BabPalette.TextDim, fontSize = 10.sp)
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
fun AccountSettingsSheet(
    auth: AuthUiState,
    profileState: ProfileUiState,
    soundPrefs: SoundPrefsState,
    pushState: PushUiState = PushUiState(),
    blockedUsers: Set<String>,
    onSelectScope: (StatsScope) -> Unit,
    onPickPhoto: () -> Unit,
    onSelectStockAvatar: (Int) -> Unit,
    onUpdateSoundEnabled: (Boolean) -> Unit,
    onUpdateVolume: (Float) -> Unit,
    onUpdateVibrateOnTurn: (Boolean) -> Unit,
    onToggleNewGamePush: (Boolean) -> Unit = {},
    onOpenNotificationSettings: () -> Unit = {},
    onChangePassword: (String, String) -> Unit,
    onUnblockUser: (String) -> Unit,
    onDeleteAccount: (String) -> Unit,
    onSignOut: () -> Unit,
    onOpenGameHistory: () -> Unit,
    onOpenAdmin: () -> Unit,
    onDismiss: () -> Unit,
) {
    val context = LocalContext.current
    var avatarPickerOpen by remember { mutableStateOf(false) }
    var pwExpanded by remember { mutableStateOf(false) }
    var currentPw by remember { mutableStateOf("") }
    var newPw by remember { mutableStateOf("") }
    var confirmPw by remember { mutableStateOf("") }
    var deleteExpanded by remember { mutableStateOf(false) }
    var deletePw by remember { mutableStateOf("") }

    ModalBottomSheet(
        onDismissRequest = onDismiss,
        sheetState = rememberModalBottomSheetState(skipPartiallyExpanded = true),
        containerColor = BabPalette.Surface1,
        contentColor = BabPalette.TextPrimary,
    ) {
        Column(
            modifier = Modifier
                .fillMaxWidth()
                .fillMaxHeight(0.90f)
                .navigationBarsPadding()
                .verticalScroll(rememberScrollState())
                .padding(horizontal = 16.dp, vertical = 8.dp),
            verticalArrangement = Arrangement.spacedBy(14.dp),
        ) {
            Row(verticalAlignment = Alignment.CenterVertically, modifier = Modifier.fillMaxWidth()) {
                Text("Account & Settings", style = MaterialTheme.typography.titleLarge, color = BabPalette.TextPrimary, modifier = Modifier.weight(1f))
                TextButton(onClick = onDismiss) { Text("Done", color = BabPalette.Primary, fontWeight = FontWeight.SemiBold) }
            }

            // Profile card
            Surface(color = BabPalette.Surface0, shape = RoundedCornerShape(BabRadius.md), modifier = Modifier.fillMaxWidth()) {
                Column(
                    horizontalAlignment = Alignment.CenterHorizontally,
                    verticalArrangement = Arrangement.spacedBy(10.dp),
                    modifier = Modifier.padding(14.dp),
                ) {
                    val own = profileState.ownProfile
                    BabAvatar(
                        username = auth.username ?: "Player",
                        stockPic = own?.stockPic,
                        avatarUrl = own?.avatarUrl,
                        size = 76.dp,
                    )
                    Text("Signed in as ${auth.username ?: ""}", color = BabPalette.TextPrimary, fontWeight = FontWeight.Bold, fontSize = 16.sp)
                    Row(horizontalArrangement = Arrangement.spacedBy(10.dp)) {
                        OutlinedButton(onClick = onPickPhoto, enabled = !profileState.picSaving) {
                            Text("Upload Photo", color = BabPalette.TextPrimary, fontSize = 13.sp)
                        }
                        OutlinedButton(onClick = { avatarPickerOpen = true }, enabled = !profileState.picSaving) {
                            Text("Choose Avatar", color = BabPalette.TextPrimary, fontSize = 13.sp)
                        }
                    }
                    if (!profileState.picNotice.isNullOrBlank()) {
                        Text(profileState.picNotice, color = BabPalette.Primary, fontSize = 12.sp)
                    }
                    OutlinedButton(
                        onClick = { onDismiss(); onSignOut() },
                        border = BorderStroke(1.dp, BabPalette.DangerText.copy(alpha = 0.6f)),
                        modifier = Modifier.fillMaxWidth(),
                    ) { Text("Sign Out", color = BabPalette.DangerText, fontWeight = FontWeight.SemiBold) }
                }
            }

            // Game History row
            Surface(
                onClick = { onDismiss(); onOpenGameHistory() },
                color = BabPalette.Surface0,
                shape = RoundedCornerShape(BabRadius.md),
                border = BorderStroke(1.dp, BabPalette.LineSubtle),
                modifier = Modifier.fillMaxWidth(),
            ) {
                Row(
                    verticalAlignment = Alignment.CenterVertically,
                    horizontalArrangement = Arrangement.spacedBy(10.dp),
                    modifier = Modifier.padding(horizontal = 14.dp, vertical = 12.dp),
                ) {
                    Icon(Icons.Default.History, null, tint = BabPalette.Primary, modifier = Modifier.size(20.dp))
                    Column(modifier = Modifier.weight(1f)) {
                        Text("Game History", color = BabPalette.TextPrimary, fontSize = 15.sp, fontWeight = FontWeight.SemiBold)
                        Text("Past scorecards & hand-by-hand replay", color = BabPalette.TextDim, fontSize = 12.sp)
                    }
                    Icon(Icons.Default.ChevronRight, null, tint = BabPalette.TextDim)
                }
            }

            // Own stats & badges
            when {
                profileState.ownProfile != null -> {
                    ProfileStatsAndBadgesContent(
                        profile = profileState.ownProfile,
                        scope = profileState.scope,
                        onSelectScope = onSelectScope,
                    )
                }
                profileState.ownProfileLoading -> {
                    Box(modifier = Modifier.fillMaxWidth().padding(vertical = 12.dp), contentAlignment = Alignment.Center) {
                        CircularProgressIndicator(color = BabPalette.Primary, modifier = Modifier.size(24.dp), strokeWidth = 2.dp)
                    }
                }
                !profileState.ownProfileError.isNullOrBlank() -> {
                    Text(
                        profileState.ownProfileError,
                        color = BabPalette.DangerText,
                        fontSize = 13.sp,
                        modifier = Modifier.padding(horizontal = 4.dp),
                    )
                }
            }

            // Admin shortcut
            if (auth.isAdmin) {
                Button(
                    onClick = { onDismiss(); onOpenAdmin() },
                    colors = ButtonDefaults.buttonColors(containerColor = BabPalette.Warning, contentColor = BabPalette.TextOnLight),
                    modifier = Modifier.fillMaxWidth(),
                ) {
                    Icon(Icons.Default.AdminPanelSettings, null, modifier = Modifier.size(18.dp))
                    Spacer(Modifier.width(8.dp))
                    Text("Open Admin Panel", fontWeight = FontWeight.Bold)
                }
            }

            // Sound & Haptics
            Surface(color = BabPalette.Surface0, shape = RoundedCornerShape(BabRadius.md), modifier = Modifier.fillMaxWidth()) {
                Column(modifier = Modifier.padding(14.dp), verticalArrangement = Arrangement.spacedBy(8.dp)) {
                    Text("Sound & Haptics", color = BabPalette.TextSecondary, fontSize = 12.sp, fontWeight = FontWeight.Bold)
                    Row(verticalAlignment = Alignment.CenterVertically, modifier = Modifier.fillMaxWidth()) {
                        Text("Table Sounds", color = BabPalette.TextPrimary, modifier = Modifier.weight(1f))
                        Switch(checked = soundPrefs.soundEnabled, onCheckedChange = onUpdateSoundEnabled)
                    }
                    if (soundPrefs.soundEnabled) {
                        Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                            Text("Volume", color = BabPalette.TextSecondary, fontSize = 13.sp)
                            Slider(
                                value = soundPrefs.volume,
                                onValueChange = onUpdateVolume,
                                valueRange = 0f..1f,
                                modifier = Modifier.weight(1f),
                            )
                            Text("${(soundPrefs.volume * 100).roundToInt()}%", color = BabPalette.TextSecondary, fontSize = 12.sp, modifier = Modifier.width(38.dp))
                        }
                    }
                    Row(verticalAlignment = Alignment.CenterVertically, modifier = Modifier.fillMaxWidth()) {
                        Text("Vibrate on my turn", color = BabPalette.TextPrimary, modifier = Modifier.weight(1f))
                        Switch(checked = soundPrefs.vibrateOnTurn, onCheckedChange = onUpdateVibrateOnTurn)
                    }
                }
            }

            // Notifications (per-device, off by default)
            NewGameNotificationsSection(
                pushState = pushState,
                onToggle = onToggleNewGamePush,
                onOpenNotificationSettings = onOpenNotificationSettings,
            )

            // Password change
            Surface(color = BabPalette.Surface0, shape = RoundedCornerShape(BabRadius.md), modifier = Modifier.fillMaxWidth()) {
                Column(modifier = Modifier.padding(14.dp), verticalArrangement = Arrangement.spacedBy(8.dp)) {
                    Row(
                        verticalAlignment = Alignment.CenterVertically,
                        modifier = Modifier.fillMaxWidth().clickable { pwExpanded = !pwExpanded },
                    ) {
                        Text("Change Password", color = BabPalette.TextPrimary, fontWeight = FontWeight.SemiBold, modifier = Modifier.weight(1f))
                        Icon(if (pwExpanded) Icons.Default.ExpandLess else Icons.Default.ExpandMore, null, tint = BabPalette.TextSecondary)
                    }
                    if (pwExpanded) {
                        OutlinedTextField(
                            value = currentPw, onValueChange = { currentPw = it },
                            label = { Text("Current password") }, singleLine = true,
                            visualTransformation = PasswordVisualTransformation(),
                            keyboardOptions = passwordKeyboardOptions(ImeAction.Next),
                            modifier = Modifier
                                .fillMaxWidth()
                                .semantics { contentType = ContentType.Password },
                        )
                        OutlinedTextField(
                            value = newPw, onValueChange = { newPw = it },
                            label = { Text("New password (8+ chars)") }, singleLine = true,
                            visualTransformation = PasswordVisualTransformation(),
                            keyboardOptions = passwordKeyboardOptions(ImeAction.Next),
                            modifier = Modifier
                                .fillMaxWidth()
                                .semantics { contentType = ContentType.NewPassword },
                        )
                        OutlinedTextField(
                            value = confirmPw, onValueChange = { confirmPw = it },
                            label = { Text("Confirm new password") }, singleLine = true,
                            visualTransformation = PasswordVisualTransformation(),
                            keyboardOptions = passwordKeyboardOptions(ImeAction.Done),
                            modifier = Modifier
                                .fillMaxWidth()
                                .semantics { contentType = ContentType.NewPassword },
                        )
                        val valid = currentPw.isNotEmpty() && newPw.trim().length in 8..100 && newPw == confirmPw && newPw != currentPw
                        Button(
                            enabled = valid && !auth.changePasswordBusy,
                            onClick = { onChangePassword(currentPw, newPw) },
                            modifier = Modifier.fillMaxWidth(),
                        ) { Text(if (auth.changePasswordBusy) "Saving…" else "Update Password") }
                        if (!auth.changePasswordResult.isNullOrBlank()) {
                            Text(
                                auth.changePasswordResult,
                                color = if (auth.changePasswordSuccess == true) BabPalette.Success else BabPalette.DangerText,
                                fontSize = 12.sp,
                            )
                        }
                        Text("Your other devices will be signed out.", color = BabPalette.TextDim, fontSize = 11.sp)
                    }
                }
            }

            // Blocked users
            Surface(color = BabPalette.Surface0, shape = RoundedCornerShape(BabRadius.md), modifier = Modifier.fillMaxWidth()) {
                Column(modifier = Modifier.padding(14.dp), verticalArrangement = Arrangement.spacedBy(6.dp)) {
                    Text("Blocked Users", color = BabPalette.TextSecondary, fontSize = 12.sp, fontWeight = FontWeight.Bold)
                    if (blockedUsers.isEmpty()) {
                        Text("No blocked users", color = BabPalette.TextDim, fontSize = 13.sp)
                    } else {
                        blockedUsers.sorted().forEach { u ->
                            Row(verticalAlignment = Alignment.CenterVertically, modifier = Modifier.fillMaxWidth()) {
                                Text(u, color = BabPalette.TextPrimary, modifier = Modifier.weight(1f))
                                TextButton(onClick = { onUnblockUser(u) }) { Text("Unblock", color = BabPalette.TeamA) }
                            }
                        }
                    }
                }
            }

            // Legal links
            Row(horizontalArrangement = Arrangement.spacedBy(16.dp), modifier = Modifier.fillMaxWidth()) {
                TextButton(onClick = {
                    runCatching { context.startActivity(Intent(Intent.ACTION_VIEW, Uri.parse("https://babonline.io/privacy"))) }
                }) { Text("Privacy Policy", color = BabPalette.TeamA) }
                TextButton(onClick = {
                    runCatching { context.startActivity(Intent(Intent.ACTION_VIEW, Uri.parse("https://babonline.io/terms"))) }
                }) { Text("Terms of Use", color = BabPalette.TeamA) }
            }

            // Delete account
            Surface(
                color = BabPalette.DangerSolid.copy(alpha = 0.14f),
                shape = RoundedCornerShape(BabRadius.md),
                border = BorderStroke(1.dp, BabPalette.DangerText.copy(alpha = 0.4f)),
                modifier = Modifier.fillMaxWidth(),
            ) {
                Column(modifier = Modifier.padding(14.dp), verticalArrangement = Arrangement.spacedBy(8.dp)) {
                    Row(
                        verticalAlignment = Alignment.CenterVertically,
                        modifier = Modifier.fillMaxWidth().clickable { deleteExpanded = !deleteExpanded },
                    ) {
                        Text("Delete Account", color = BabPalette.DangerText, fontWeight = FontWeight.Bold, modifier = Modifier.weight(1f))
                        Icon(if (deleteExpanded) Icons.Default.ExpandLess else Icons.Default.ExpandMore, null, tint = BabPalette.DangerText)
                    }
                    if (deleteExpanded) {
                        Text(
                            "Permanently deletes your account, statistics, and profile. This cannot be undone. Your username stays reserved for 30 days.",
                            color = BabPalette.TextSecondary,
                            fontSize = 12.sp,
                        )
                        OutlinedTextField(
                            value = deletePw, onValueChange = { deletePw = it },
                            label = { Text("Confirm password") }, singleLine = true,
                            visualTransformation = PasswordVisualTransformation(),
                            keyboardOptions = passwordKeyboardOptions(ImeAction.Done),
                            modifier = Modifier
                                .fillMaxWidth()
                                .semantics { contentType = ContentType.Password },
                        )
                        if (!auth.deleteAccountError.isNullOrBlank()) {
                            Text(auth.deleteAccountError, color = BabPalette.DangerText, fontSize = 12.sp)
                        }
                        Row(horizontalArrangement = Arrangement.spacedBy(8.dp), modifier = Modifier.fillMaxWidth()) {
                            OutlinedButton(
                                onClick = {
                                    deleteExpanded = false
                                    deletePw = ""
                                },
                                modifier = Modifier.weight(1f),
                            ) { Text("Cancel", color = BabPalette.TextSecondary) }
                            Button(
                                enabled = deletePw.isNotEmpty() && !auth.deleteAccountBusy,
                                onClick = { onDeleteAccount(deletePw) },
                                colors = ButtonDefaults.buttonColors(containerColor = BabPalette.DangerSolid, contentColor = BabPalette.TextPrimary),
                                modifier = Modifier.weight(1.4f),
                            ) { Text("Permanently Delete", fontWeight = FontWeight.Bold) }
                        }
                    }
                }
            }
            Spacer(Modifier.height(16.dp))
        }
    }

    if (avatarPickerOpen) {
        AvatarPickerSheet(
            selectedPic = profileState.ownProfile?.stockPic,
            onSelect = { pic ->
                avatarPickerOpen = false
                onSelectStockAvatar(pic)
            },
            onDismiss = { avatarPickerOpen = false },
        )
    }
}

@OptIn(ExperimentalMaterial3Api::class)
@Composable
private fun AvatarPickerSheet(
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

@Composable
internal fun NewGameNotificationsSection(
    pushState: PushUiState,
    onToggle: (Boolean) -> Unit,
    onOpenNotificationSettings: () -> Unit,
    modifier: Modifier = Modifier,
) {
    Surface(
        color = BabPalette.Surface0,
        shape = RoundedCornerShape(BabRadius.md),
        modifier = modifier.fillMaxWidth(),
    ) {
        Column(
            modifier = Modifier.padding(14.dp),
            verticalArrangement = Arrangement.spacedBy(10.dp),
        ) {
            Text(
                text = "Notifications",
                color = BabPalette.TextSecondary,
                fontSize = 12.sp,
                fontWeight = FontWeight.Bold,
                modifier = Modifier.semantics { heading() },
            )
            Row(
                verticalAlignment = Alignment.CenterVertically,
                horizontalArrangement = Arrangement.spacedBy(12.dp),
                modifier = Modifier
                    .fillMaxWidth()
                    .heightIn(min = 48.dp)
                    .testTag("newGamePushSwitch")
                    .toggleable(
                        value = pushState.enabled,
                        enabled = pushState.isAvailable && !pushState.busy,
                        role = Role.Switch,
                        onValueChange = onToggle,
                    ),
            ) {
                Text(
                    text = "Notify me when someone starts a game",
                    color = if (pushState.isAvailable) BabPalette.TextPrimary else BabPalette.TextDim,
                    modifier = Modifier.weight(1f),
                )
                Switch(
                    checked = pushState.enabled,
                    onCheckedChange = null,
                    enabled = pushState.isAvailable && !pushState.busy,
                )
            }
            if (pushState.permissionDenied) {
                Text(
                    text = PushRegistrationController.PERMISSION_DENIED_LINE,
                    color = BabPalette.Warning,
                    fontSize = 13.sp,
                    modifier = Modifier
                        .fillMaxWidth()
                        .testTag("newGamePushDeniedNote")
                        .semantics { liveRegion = LiveRegionMode.Polite },
                )
                OutlinedButton(
                    onClick = onOpenNotificationSettings,
                    border = BorderStroke(1.dp, BabPalette.Primary.copy(alpha = 0.7f)),
                    modifier = Modifier
                        .fillMaxWidth()
                        .heightIn(min = 48.dp)
                        .testTag("openNotificationSettingsButton"),
                ) {
                    Text(
                        text = "Open Notification Settings",
                        color = BabPalette.Primary,
                        fontWeight = FontWeight.SemiBold,
                        textAlign = TextAlign.Center,
                    )
                }
            } else if (!pushState.isAvailable) {
                Text(
                    text = "Notifications aren't available in this build.",
                    color = BabPalette.TextDim,
                    fontSize = 12.sp,
                    modifier = Modifier
                        .fillMaxWidth()
                        .testTag("newGamePushUnavailableNote"),
                )
            }
        }
    }
}
