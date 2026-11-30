package com.babonline.android.ui.admin

import android.content.ClipData
import android.content.ClipDescription
import android.content.ClipboardManager
import android.content.Context
import android.content.Intent
import android.os.Build
import android.os.PersistableBundle
import androidx.compose.foundation.BorderStroke
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.filled.MoreVert
import androidx.compose.material.icons.filled.Refresh
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import com.babonline.android.model.*
import com.babonline.android.network.SocketService
import com.babonline.android.store.AdminUiState
import com.babonline.android.theme.BabPalette
import com.babonline.android.theme.BabRadius
import kotlinx.coroutines.launch
import org.json.JSONArray
import org.json.JSONObject

@OptIn(ExperimentalMaterial3Api::class)
@Composable
fun AdminPanelSheet(
    adminState: AdminUiState,
    socketService: SocketService,
    myUsername: String?,
    onDismiss: () -> Unit,
) {
    val scope = rememberCoroutineScope()
    val context = LocalContext.current
    var tab by remember { mutableIntStateOf(0) }
    val tabs = listOf("Players", "Merge", "Reports", "Admins", "Audit")

    var playerFilter by remember { mutableStateOf("") }
    var reportsOpenOnly by remember { mutableStateOf(true) }
    var mergeKeep by remember { mutableStateOf("") }
    var mergeSources by remember { mutableStateOf("") }
    var typedConfirmTarget by remember { mutableStateOf<Pair<String, String>?>(null) } // (action, username)
    var typedInput by remember { mutableStateOf("") }

    fun loadPlayers() = scope.launch {
        val resp = socketService.adminCall("listPlayers", JSONObject().put("query", playerFilter.trim()))
        if (resp.optBoolean("ok", false)) {
            val arr = resp.optJSONArray("players") ?: JSONArray()
            val list = (0 until arr.length()).mapNotNull { i ->
                val p = arr.optJSONObject(i) ?: return@mapNotNull null
                AdminPlayerRow(
                    id = p.optString("_id", p.optString("id", i.toString())),
                    username = p.optString("username", ""),
                    isAdmin = p.optBoolean("isAdmin", false),
                    isOnline = p.optBoolean("online", false),
                    isTombstone = p.optBoolean("tombstone", false),
                    mergedInto = p.optString("mergedInto", "").takeIf { it.isNotEmpty() },
                    gamesPlayed = p.optInt("gamesPlayed", 0),
                    botGamesPlayed = p.optInt("botGamesPlayed", 0),
                )
            }
            socketService.store.updateAdmin { it.copy(players = list, playersTotal = resp.optInt("total", list.size)) }
        } else {
            socketService.store.updateAdmin { it.copy(statusLine = resp.optString("message", "Failed to load players")) }
        }
    }

    fun loadReports() = scope.launch {
        val resp = socketService.adminCall("listReports", JSONObject().put("openOnly", reportsOpenOnly))
        if (resp.optBoolean("ok", false)) {
            val arr = resp.optJSONArray("reports") ?: JSONArray()
            val list = (0 until arr.length()).mapNotNull { i ->
                val r = arr.optJSONObject(i) ?: return@mapNotNull null
                AdminReportRow(
                    id = r.optString("_id", r.optString("id", i.toString())),
                    reporter = r.optString("reporter", ""),
                    reported = r.optString("reported", ""),
                    reportedDeleted = r.optBoolean("reportedDeleted", false),
                    reason = r.optString("reason", ""),
                    context = r.optString("context", "").takeIf { it.isNotEmpty() },
                    status = r.optString("status", "open"),
                    createdAt = r.optString("createdAt", "").takeIf { it.isNotEmpty() },
                )
            }
            socketService.store.updateAdmin { it.copy(reports = list) }
        }
    }

    fun loadAdmins() = scope.launch {
        val resp = socketService.adminCall("listAdmins")
        if (resp.optBoolean("ok", false)) {
            val arr = resp.optJSONArray("admins") ?: JSONArray()
            val list = (0 until arr.length()).mapNotNull { i ->
                val a = arr.optJSONObject(i) ?: return@mapNotNull null
                AdminPlayerRow(
                    id = a.optString("_id", i.toString()),
                    username = a.optString("username", ""),
                    isAdmin = true,
                    createdAt = a.optString("adminSince", "").takeIf { it.isNotEmpty() },
                )
            }
            socketService.store.updateAdmin { it.copy(admins = list) }
        }
    }

    fun loadAudit() = scope.launch {
        val resp = socketService.adminCall("listAudit")
        if (resp.optBoolean("ok", false)) {
            val arr = resp.optJSONArray("entries") ?: JSONArray()
            val list = (0 until arr.length()).mapNotNull { i ->
                val a = arr.optJSONObject(i) ?: return@mapNotNull null
                AdminAuditRow(
                    id = a.optString("_id", i.toString()),
                    action = a.optString("action", ""),
                    result = a.optString("result", "ok"),
                    actor = a.optString("actor", ""),
                    target = a.optString("target", "").takeIf { it.isNotEmpty() },
                    detail = a.optString("detail", "").takeIf { it.isNotEmpty() },
                    at = a.optString("at", "").takeIf { it.isNotEmpty() },
                )
            }
            socketService.store.updateAdmin { it.copy(audit = list, auditHasMore = resp.optBoolean("hasMore", false)) }
        }
    }

    LaunchedEffect(tab) {
        when (tab) {
            0 -> loadPlayers()
            2 -> loadReports()
            3 -> loadAdmins()
            4 -> loadAudit()
        }
    }

    ModalBottomSheet(
        onDismissRequest = { if (adminState.busyCount == 0) onDismiss() },
        sheetState = rememberModalBottomSheetState(skipPartiallyExpanded = true),
        containerColor = BabPalette.Surface1,
        contentColor = BabPalette.TextPrimary,
    ) {
        Column(
            modifier = Modifier
                .fillMaxWidth()
                .fillMaxHeight(0.92f)
                .navigationBarsPadding()
                .padding(horizontal = 14.dp),
            verticalArrangement = Arrangement.spacedBy(10.dp),
        ) {
            Row(verticalAlignment = Alignment.CenterVertically, modifier = Modifier.fillMaxWidth()) {
                Text("Admin Panel", style = MaterialTheme.typography.titleLarge, color = BabPalette.Warning, modifier = Modifier.weight(1f))
                if (adminState.busyCount > 0) {
                    CircularProgressIndicator(strokeWidth = 2.dp, color = BabPalette.Warning, modifier = Modifier.size(18.dp))
                }
                TextButton(enabled = adminState.busyCount == 0, onClick = onDismiss) {
                    Text("Done", color = BabPalette.Primary, fontWeight = FontWeight.SemiBold)
                }
            }

            ScrollableTabRow(selectedTabIndex = tab, containerColor = BabPalette.Surface0, edgePadding = 4.dp) {
                tabs.forEachIndexed { idx, label ->
                    Tab(selected = tab == idx, onClick = { tab = idx }, text = { Text(label) })
                }
            }

            if (!adminState.statusLine.isNullOrBlank()) {
                Text(adminState.statusLine, color = BabPalette.TeamA, fontSize = 12.sp)
            }

            when (tab) {
                0 -> {
                    Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                        OutlinedTextField(
                            value = playerFilter,
                            onValueChange = { playerFilter = it },
                            placeholder = { Text("Filter username…", color = BabPalette.TextDim) },
                            singleLine = true,
                            modifier = Modifier.weight(1f),
                        )
                        IconButton(onClick = { loadPlayers() }) {
                            Icon(Icons.Default.Refresh, "Refresh players", tint = BabPalette.TextPrimary)
                        }
                    }
                    LazyColumn(verticalArrangement = Arrangement.spacedBy(6.dp), modifier = Modifier.weight(1f)) {
                        items(adminState.players, key = { it.id }) { p ->
                            var menu by remember { mutableStateOf(false) }
                            Surface(
                                color = BabPalette.Surface0,
                                shape = RoundedCornerShape(BabRadius.md),
                                border = BorderStroke(1.dp, BabPalette.LineSubtle),
                                modifier = Modifier.fillMaxWidth(),
                            ) {
                                Row(verticalAlignment = Alignment.CenterVertically, modifier = Modifier.padding(10.dp)) {
                                    Column(modifier = Modifier.weight(1f)) {
                                        Text(
                                            text = buildString {
                                                append(p.username)
                                                if (p.username.equals(myUsername, ignoreCase = true)) append(" (you)")
                                                if (p.isAdmin) append(" · ADMIN")
                                            },
                                            color = BabPalette.TextPrimary,
                                            fontWeight = FontWeight.SemiBold,
                                        )
                                        Text(
                                            text = if (p.isTombstone) "Merged into ${p.mergedInto ?: "another account"}"
                                            else "${p.gamesPlayed} games · ${p.botGamesPlayed} bot games",
                                            color = BabPalette.TextDim,
                                            fontSize = 11.sp,
                                        )
                                    }
                                    Box {
                                        IconButton(onClick = { menu = true }) {
                                            Icon(Icons.Default.MoreVert, "Actions", tint = BabPalette.TextSecondary)
                                        }
                                        DropdownMenu(expanded = menu, onDismissRequest = { menu = false }, containerColor = BabPalette.Surface2) {
                                            DropdownMenuItem(
                                                text = { Text("Create Reset Link") },
                                                onClick = {
                                                    menu = false
                                                    scope.launch {
                                                        val r = socketService.adminCall("createResetLink", JSONObject().put("username", p.username))
                                                        if (r.optBoolean("ok", false)) {
                                                            socketService.store.updateAdmin {
                                                                it.copy(resetLink = AdminResetLink(p.username, r.optString("url", ""), r.optString("expiresAt", "")))
                                                            }
                                                        } else {
                                                            socketService.store.updateAdmin { it.copy(statusLine = r.optString("message", "Failed")) }
                                                        }
                                                    }
                                                },
                                            )
                                            DropdownMenuItem(
                                                text = { Text("Sign Out Everywhere") },
                                                onClick = {
                                                    menu = false
                                                    typedConfirmTarget = "signOut" to p.username
                                                    typedInput = ""
                                                },
                                            )
                                            DropdownMenuItem(
                                                text = { Text("Delete Account", color = BabPalette.DangerText) },
                                                onClick = {
                                                    menu = false
                                                    typedConfirmTarget = "delete" to p.username
                                                    typedInput = ""
                                                },
                                            )
                                        }
                                    }
                                }
                            }
                        }
                    }
                }

                1 -> {
                    Column(verticalArrangement = Arrangement.spacedBy(10.dp), modifier = Modifier.weight(1f)) {
                        OutlinedTextField(value = mergeKeep, onValueChange = { mergeKeep = it }, label = { Text("Keep username") }, singleLine = true, modifier = Modifier.fillMaxWidth())
                        OutlinedTextField(value = mergeSources, onValueChange = { mergeSources = it }, label = { Text("Source usernames (comma-separated)") }, singleLine = true, modifier = Modifier.fillMaxWidth())
                        Button(
                            enabled = mergeKeep.isNotBlank() && mergeSources.isNotBlank(),
                            onClick = {
                                scope.launch {
                                    val sources = mergeSources.split(",").map { it.trim() }.filter { it.isNotEmpty() }
                                    val r = socketService.adminCall(
                                        "previewMerge",
                                        JSONObject().put("keep", mergeKeep.trim()).put("sources", JSONArray(sources)),
                                    )
                                    socketService.store.updateAdmin {
                                        it.copy(statusLine = r.optString("message", if (r.optBoolean("ok", false)) "Preview loaded" else "Preview failed"))
                                    }
                                }
                            },
                            modifier = Modifier.fillMaxWidth(),
                        ) { Text("Preview Merge") }
                    }
                }

                2 -> {
                    Row(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                        FilterChip(selected = reportsOpenOnly, onClick = { reportsOpenOnly = true; loadReports() }, label = { Text("Open") })
                        FilterChip(selected = !reportsOpenOnly, onClick = { reportsOpenOnly = false; loadReports() }, label = { Text("All") })
                    }
                    LazyColumn(verticalArrangement = Arrangement.spacedBy(8.dp), modifier = Modifier.weight(1f)) {
                        items(adminState.reports, key = { it.id }) { rep ->
                            Surface(color = BabPalette.Surface0, shape = RoundedCornerShape(BabRadius.md), modifier = Modifier.fillMaxWidth()) {
                                Column(modifier = Modifier.padding(12.dp), verticalArrangement = Arrangement.spacedBy(6.dp)) {
                                    Text("${rep.reported} (reported by ${rep.reporter})", color = BabPalette.TextPrimary, fontWeight = FontWeight.Bold)
                                    Text(rep.reason, color = BabPalette.TextSecondary, fontSize = 13.sp)
                                    if (rep.status == "open") {
                                        Row(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                                            Button(onClick = {
                                                scope.launch {
                                                    socketService.adminCall("resolveReport", JSONObject().put("id", rep.id).put("status", "resolved"))
                                                    loadReports()
                                                }
                                            }) { Text("Resolve") }
                                            OutlinedButton(onClick = {
                                                scope.launch {
                                                    socketService.adminCall("resolveReport", JSONObject().put("id", rep.id).put("status", "dismissed"))
                                                    loadReports()
                                                }
                                            }) { Text("Dismiss") }
                                        }
                                    } else {
                                        Text("Status: ${rep.status}", color = BabPalette.TextDim, fontSize = 12.sp)
                                    }
                                }
                            }
                        }
                    }
                }

                3 -> {
                    LazyColumn(verticalArrangement = Arrangement.spacedBy(6.dp), modifier = Modifier.weight(1f)) {
                        items(adminState.admins, key = { it.id }) { a ->
                            Surface(color = BabPalette.Surface0, shape = RoundedCornerShape(BabRadius.md), modifier = Modifier.fillMaxWidth()) {
                                Row(verticalAlignment = Alignment.CenterVertically, modifier = Modifier.padding(12.dp)) {
                                    Text(a.username, color = BabPalette.TextPrimary, fontWeight = FontWeight.SemiBold, modifier = Modifier.weight(1f))
                                    Text(a.createdAt ?: "", color = BabPalette.TextDim, fontSize = 11.sp)
                                }
                            }
                        }
                    }
                }

                4 -> {
                    LazyColumn(verticalArrangement = Arrangement.spacedBy(6.dp), modifier = Modifier.weight(1f)) {
                        items(adminState.audit, key = { it.id }) { row ->
                            Surface(color = BabPalette.Surface0, shape = RoundedCornerShape(BabRadius.md), modifier = Modifier.fillMaxWidth()) {
                                Column(modifier = Modifier.padding(10.dp)) {
                                    Row(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                                        Text(row.action, color = BabPalette.TextPrimary, fontWeight = FontWeight.Bold, fontSize = 13.sp)
                                        Text(
                                            row.result,
                                            color = if (row.result == "ok") BabPalette.Success else BabPalette.DangerText,
                                            fontSize = 12.sp,
                                            fontWeight = FontWeight.SemiBold,
                                        )
                                    }
                                    Text("${row.actor} → ${row.target ?: "—"}", color = BabPalette.TextSecondary, fontSize = 12.sp)
                                    if (!row.detail.isNullOrBlank()) Text(row.detail, color = BabPalette.TextDim, fontSize = 11.sp)
                                }
                            }
                        }
                    }
                }
            }
        }
    }

    // Typed destructive confirmation
    typedConfirmTarget?.let { (action, targetUser) ->
        AlertDialog(
            onDismissRequest = { typedConfirmTarget = null },
            containerColor = BabPalette.Surface1,
            title = { Text("Confirm $action", color = BabPalette.DangerText) },
            text = {
                Column(verticalArrangement = Arrangement.spacedBy(8.dp)) {
                    Text("Type “$targetUser” to confirm.", color = BabPalette.TextSecondary)
                    OutlinedTextField(value = typedInput, onValueChange = { typedInput = it }, singleLine = true, modifier = Modifier.fillMaxWidth())
                }
            },
            confirmButton = {
                Button(
                    enabled = typedInput == targetUser,
                    onClick = {
                        typedConfirmTarget = null
                        scope.launch {
                            val rpc = if (action == "delete") "deleteAccount" else "signOutUser"
                            val resp = socketService.adminCall(rpc, JSONObject().put("username", targetUser))
                            socketService.store.updateAdmin { it.copy(statusLine = resp.optString("message", "Done")) }
                            loadPlayers()
                        }
                    },
                    colors = ButtonDefaults.buttonColors(containerColor = BabPalette.DangerSolid, contentColor = BabPalette.TextPrimary),
                ) { Text("Confirm") }
            },
            dismissButton = {
                TextButton(onClick = { typedConfirmTarget = null }) { Text("Cancel", color = BabPalette.TextSecondary) }
            },
        )
    }

    // Reset Link Sheet (sensitive clipboard flag on Android 13+)
    adminState.resetLink?.let { link ->
        AlertDialog(
            onDismissRequest = {},
            containerColor = BabPalette.Surface1,
            title = { Text("Password Reset Link", color = BabPalette.Warning) },
            text = {
                Column(verticalArrangement = Arrangement.spacedBy(8.dp)) {
                    Text("One-time reset link for ${link.username}. Treat this link as a secret.", color = BabPalette.TextSecondary, fontSize = 13.sp)
                    Surface(color = BabPalette.Surface0, shape = RoundedCornerShape(BabRadius.sm)) {
                        Text(link.url, color = BabPalette.TextPrimary, fontSize = 12.sp, modifier = Modifier.padding(10.dp))
                    }
                }
            },
            confirmButton = {
                Row(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                    OutlinedButton(onClick = {
                        val cm = context.getSystemService(Context.CLIPBOARD_SERVICE) as ClipboardManager
                        val clip = ClipData.newPlainText("Reset Link", link.url)
                        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
                            clip.description.extras = PersistableBundle().apply {
                                putBoolean(ClipDescription.EXTRA_IS_SENSITIVE, true)
                            }
                        }
                        cm.setPrimaryClip(clip)
                        socketService.store.showToast("Reset link copied", isError = false)
                    }) { Text("Copy") }
                    OutlinedButton(onClick = {
                        val send = Intent(Intent.ACTION_SEND).apply {
                            type = "text/plain"
                            putExtra(Intent.EXTRA_TEXT, link.url)
                        }
                        context.startActivity(Intent.createChooser(send, "Share reset link"))
                    }) { Text("Share") }
                    Button(onClick = { socketService.store.updateAdmin { it.copy(resetLink = null) } }) {
                        Text("Done")
                    }
                }
            },
        )
    }
}
