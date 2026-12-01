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
import androidx.compose.ui.window.DialogProperties
import androidx.compose.ui.window.SecureFlagPolicy
import com.babonline.android.model.*
import com.babonline.android.network.ServerConfig
import com.babonline.android.network.SocketService
import com.babonline.android.store.AdminUiState
import com.babonline.android.theme.BabPalette
import com.babonline.android.theme.BabRadius
import kotlinx.coroutines.launch
import org.json.JSONArray
import org.json.JSONObject

/**
 * Pure wire parsers for adminResponse payloads (tested in JVM unit tests).
 */
object AdminParsers {
    fun buildResetLinkUrl(origin: String, token: String): String =
        "${origin.trimEnd('/')}/reset#$token"

    fun parseResetLink(resp: JSONObject, fallbackUser: String, origin: String = ServerConfig.baseUrl): AdminResetLink? {
        if (!resp.optBoolean("ok", false)) return null
        val token = resp.optString("token", "")
        if (token.isEmpty()) return null
        val uname = resp.optString("username", "").ifEmpty { fallbackUser }
        return AdminResetLink(
            username = uname,
            url = buildResetLinkUrl(origin, token),
            expiresAt = resp.optString("expiresAt", "").takeIf { it.isNotEmpty() },
        )
    }

    fun parsePlayers(arr: JSONArray?): List<AdminPlayerRow> {
        if (arr == null) return emptyList()
        return (0 until arr.length()).mapNotNull { i ->
            val p = arr.optJSONObject(i) ?: return@mapNotNull null
            val uname = p.optString("username", "")
            if (uname.isEmpty()) return@mapNotNull null
            AdminPlayerRow(
                id = p.optString("_id", p.optString("id", uname)),
                username = uname,
                isAdmin = p.optBoolean("isAdmin", false),
                isOnline = p.optBoolean("online", false),
                mergedInto = p.optString("mergedInto", "").takeIf { it.isNotEmpty() && !p.isNull("mergedInto") },
                renamed = p.optBoolean("renamed", false),
                renameUnfinished = p.optString("renameUnfinished", "").takeIf { it.isNotEmpty() && !p.isNull("renameUnfinished") },
                heldUntil = p.optString("heldUntil", "").takeIf { it.isNotEmpty() && !p.isNull("heldUntil") },
                createdAt = p.optString("createdAt", "").takeIf { it.isNotEmpty() && !p.isNull("createdAt") },
                lastSeenAt = p.optString("lastSeenAt", "").takeIf { it.isNotEmpty() && !p.isNull("lastSeenAt") },
                gamesPlayed = p.optInt("gamesPlayed", 0),
                botGamesPlayed = p.optInt("botGamesPlayed", 0),
            )
        }
    }

    fun parseMergePlan(resp: JSONObject): AdminMergePlan? {
        if (!resp.optBoolean("ok", false)) return null
        val plan = resp.optJSONObject("plan") ?: resp
        val hash = resp.optString("planHash", plan.optString("planHash", ""))
        val target = plan.optString("target", "")
        if (target.isEmpty()) return null
        fun strList(obj: JSONObject, key: String): List<String> {
            val a = obj.optJSONArray(key) ?: return emptyList()
            return (0 until a.length()).mapNotNull { a.optString(it, "").takeIf { s -> s.isNotEmpty() } }
        }
        val sources = strList(plan, "sources")
        val errors = strList(plan, "errors")
        val warnings = strList(plan, "warnings")
        val retire = strList(plan, "retire")
        val changeCount = plan.optInt("changeCount", 0)
        val gameRecords = plan.optJSONArray("gameRecords")?.length() ?: 0
        val reports = plan.optJSONArray("reports")?.length() ?: 0
        val statChanges = plan.optJSONArray("statChanges")?.length() ?: 0
        val summary = buildList {
            add("Keep: $target ← ${sources.joinToString(", ")}")
            add("Changes: $changeCount ($statChanges stats, $gameRecords games, $reports reports)")
            if (retire.isNotEmpty()) add("Retire: ${retire.joinToString(", ")}")
        }
        return AdminMergePlan(
            target = target,
            sources = sources,
            planHash = hash,
            summaryLines = summary,
            errors = errors,
            warnings = warnings,
            retire = retire,
            changeCount = changeCount,
        )
    }

    fun parseDuplicateGroups(arr: JSONArray?): List<List<String>> {
        if (arr == null) return emptyList()
        return (0 until arr.length()).mapNotNull { i ->
            val group = arr.optJSONArray(i) ?: return@mapNotNull null
            val names = (0 until group.length()).mapNotNull { j ->
                val item = group.opt(j)
                when (item) {
                    is JSONObject -> item.optString("username", "").takeIf { it.isNotEmpty() }
                    is String -> item.takeIf { it.isNotEmpty() }
                    else -> null
                }
            }
            if (names.size >= 2) names else null
        }
    }
}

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
    var mergeTarget by remember { mutableStateOf("") }
    var mergeSources by remember { mutableStateOf("") }
    var mergeConfirmOpen by remember { mutableStateOf(false) }
    var mergeConfirmInput by remember { mutableStateOf("") }
    var typedConfirmTarget by remember { mutableStateOf<Pair<String, String>?>(null) } // (action, username)
    var typedInput by remember { mutableStateOf("") }
    var renameTarget by remember { mutableStateOf<String?>(null) }
    var renameNewName by remember { mutableStateOf("") }
    var renameConfirmInput by remember { mutableStateOf("") }
    // Confirmation dialog state for destructive/privileged single-tap actions (`social-4`)
    var confirmAction by remember { mutableStateOf<AdminActionConfirm?>(null) }

    fun loadPlayers() = scope.launch {
        val resp = socketService.adminCall("listPlayers", JSONObject())
        if (resp.optBoolean("ok", false)) {
            val list = AdminParsers.parsePlayers(resp.optJSONArray("players"))
            socketService.store.updateAdmin { it.copy(players = list, playersTotal = resp.optInt("total", list.size)) }
        } else {
            socketService.store.updateAdmin { it.copy(statusLine = resp.optString("message", "Failed to load players")) }
        }
    }

    fun loadReports() = scope.launch {
        val statusArg = if (reportsOpenOnly) "open" else "all"
        val resp = socketService.adminCall("listReports", JSONObject().put("status", statusArg))
        if (resp.optBoolean("ok", false)) {
            val arr = resp.optJSONArray("reports") ?: JSONArray()
            val list = (0 until arr.length()).mapNotNull { i ->
                val r = arr.optJSONObject(i) ?: return@mapNotNull null
                AdminReportRow(
                    id = r.optString("id", r.optString("_id", i.toString())),
                    reporter = r.optString("reporter", ""),
                    reported = r.optString("reported", ""),
                    reporterDeleted = r.optBoolean("reporterDeleted", false),
                    reportedDeleted = r.optBoolean("reportedDeleted", false),
                    reason = r.optString("reason", ""),
                    context = r.optString("context", "").takeIf { it.isNotEmpty() },
                    status = r.optString("status", "open"),
                    createdAt = r.optString("createdAt", "").takeIf { it.isNotEmpty() },
                    resolvedBy = r.optString("resolvedBy", "").takeIf { it.isNotEmpty() && !r.isNull("resolvedBy") },
                    resolutionNote = r.optString("note", "").takeIf { it.isNotEmpty() && !r.isNull("note") },
                )
            }
            socketService.store.updateAdmin { it.copy(reports = list) }
        } else {
            socketService.store.updateAdmin { it.copy(statusLine = resp.optString("message", "Failed to load reports")) }
        }
    }

    fun loadAdmins() = scope.launch {
        val resp = socketService.adminCall("listAdmins")
        if (resp.optBoolean("ok", false)) {
            val arr = resp.optJSONArray("admins") ?: JSONArray()
            val list = (0 until arr.length()).mapNotNull { i ->
                val a = arr.optJSONObject(i) ?: return@mapNotNull null
                val uname = a.optString("username", "")
                if (uname.isEmpty()) return@mapNotNull null
                AdminPlayerRow(
                    id = a.optString("id", a.optString("_id", uname)),
                    username = uname,
                    isAdmin = true,
                    createdAt = a.optString("adminSince", "").takeIf { it.isNotEmpty() },
                )
            }
            socketService.store.updateAdmin { it.copy(admins = list) }
        }
    }

    fun loadAudit(append: Boolean = false) = scope.launch {
        val args = JSONObject().put("limit", 50)
        if (append) {
            val last = adminState.audit.lastOrNull()
            if (last?.at != null) args.put("before", last.at)
            if (last?.id != null && last.id.length == 24) args.put("beforeId", last.id)
        }
        val resp = socketService.adminCall("listAudit", args)
        if (resp.optBoolean("ok", false)) {
            val arr = resp.optJSONArray("entries") ?: JSONArray()
            val list = (0 until arr.length()).mapNotNull { i ->
                val a = arr.optJSONObject(i) ?: return@mapNotNull null
                AdminAuditRow(
                    id = a.optString("id", a.optString("_id", "${adminState.audit.size}_$i")),
                    action = a.optString("action", ""),
                    result = a.optString("result", "ok"),
                    actor = a.optString("actor", ""),
                    target = a.optString("target", "").takeIf { it.isNotEmpty() && !a.isNull("target") },
                    detail = a.optString("detail", "").takeIf { it.isNotEmpty() && !a.isNull("detail") },
                    at = a.optString("at", "").takeIf { it.isNotEmpty() && !a.isNull("at") },
                )
            }
            socketService.store.updateAdmin { cur ->
                val merged = if (append) (cur.audit + list).distinctBy { it.id } else list
                cur.copy(audit = merged, auditHasMore = resp.optBoolean("hasMore", false))
            }
        }
    }

    fun loadDuplicates() = scope.launch {
        val resp = socketService.adminCall("findDuplicates", JSONObject())
        if (resp.optBoolean("ok", false)) {
            val groups = AdminParsers.parseDuplicateGroups(resp.optJSONArray("groups"))
            socketService.store.updateAdmin {
                it.copy(
                    lookalikes = groups,
                    statusLine = if (groups.isEmpty()) "No look-alike accounts found." else "Found ${groups.size} look-alike group(s).",
                )
            }
        } else {
            socketService.store.updateAdmin { it.copy(statusLine = resp.optString("message", "Could not scan duplicates")) }
        }
    }

    LaunchedEffect(tab) {
        when (tab) {
            0 -> loadPlayers()
            2 -> loadReports()
            3 -> loadAdmins()
            4 -> loadAudit(append = false)
        }
    }

    val filteredPlayers = remember(adminState.players, playerFilter) {
        val q = playerFilter.trim()
        if (q.isEmpty()) adminState.players
        else adminState.players.filter { it.username.contains(q, ignoreCase = true) }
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
                    Text(
                        "${filteredPlayers.size} of ${adminState.playersTotal} accounts",
                        color = BabPalette.TextDim,
                        fontSize = 11.sp,
                    )
                    LazyColumn(verticalArrangement = Arrangement.spacedBy(6.dp), modifier = Modifier.weight(1f)) {
                        items(filteredPlayers, key = { it.id }) { p ->
                            var menu by remember { mutableStateOf(false) }
                            val isSelf = p.username.equals(myUsername, ignoreCase = true)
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
                                                if (isSelf) append(" (you)")
                                                if (p.isAdmin) append(" · ADMIN")
                                                if (p.isOnline) append(" · Online")
                                            },
                                            color = if (p.isTombstone) BabPalette.TextDim else BabPalette.TextPrimary,
                                            fontWeight = FontWeight.SemiBold,
                                        )
                                        Text(
                                            text = when {
                                                p.isHeldName -> "Deleted name hold (until ${p.heldUntil ?: "—"})"
                                                p.isTombstone && p.renamed -> "Renamed to ${p.mergedInto}"
                                                p.isTombstone -> "Merged into ${p.mergedInto}"
                                                p.renameUnfinished != null -> "Unfinished rename from ${p.renameUnfinished}"
                                                else -> "${p.gamesPlayed} games · ${p.botGamesPlayed} bot games"
                                            },
                                            color = if (p.renameUnfinished != null) BabPalette.Warning else BabPalette.TextDim,
                                            fontSize = 11.sp,
                                        )
                                    }
                                    if (!p.isTombstone) {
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
                                                            val link = AdminParsers.parseResetLink(r, p.username)
                                                            if (link != null) {
                                                                socketService.store.updateAdmin {
                                                                    it.copy(resetLink = link, statusLine = "Reset link created for ${link.username}.")
                                                                }
                                                            } else {
                                                                socketService.store.updateAdmin {
                                                                    it.copy(statusLine = r.optString("message", "The server sent no reset link."))
                                                                }
                                                            }
                                                        }
                                                    },
                                                )
                                                DropdownMenuItem(
                                                    text = { Text("Sign Out Everywhere") },
                                                    onClick = {
                                                        menu = false
                                                        confirmAction = AdminActionConfirm(
                                                            title = "Sign Out ${p.username} Everywhere?",
                                                            message = "This will immediately disconnect ${p.username} (including from any live game) and revoke all active sessions and reset links.",
                                                            confirmLabel = "Sign Out",
                                                            destructive = true,
                                                            onConfirm = {
                                                                scope.launch {
                                                                    val r = socketService.adminCall("signOutEverywhere", JSONObject().put("username", p.username))
                                                                    socketService.store.updateAdmin {
                                                                        it.copy(
                                                                            statusLine = if (r.optBoolean("ok", false)) {
                                                                                "Signed out ${p.username} (${r.optInt("revokedSessions", 0)} sessions revoked)."
                                                                            } else {
                                                                                r.optString("message", "Sign out failed.")
                                                                            },
                                                                        )
                                                                    }
                                                                    loadPlayers()
                                                                }
                                                            },
                                                        )
                                                    },
                                                )
                                                if (p.renameUnfinished != null) {
                                                    val oldName = p.renameUnfinished
                                                    DropdownMenuItem(
                                                        text = { Text("Finish Rename", color = BabPalette.Warning) },
                                                        onClick = {
                                                            menu = false
                                                            confirmAction = AdminActionConfirm(
                                                                title = "Finish Rename to ${p.username}?",
                                                                message = "Complete the unfinished rename from $oldName to ${p.username}.",
                                                                confirmLabel = "Finish Rename",
                                                                destructive = false,
                                                                onConfirm = {
                                                                    scope.launch {
                                                                        val r = socketService.adminCall(
                                                                            "renameAccount",
                                                                            JSONObject()
                                                                                .put("username", oldName)
                                                                                .put("newName", p.username)
                                                                                .put("confirm", p.username),
                                                                        )
                                                                        socketService.store.updateAdmin {
                                                                            it.copy(statusLine = r.optString("message", if (r.optBoolean("ok", false)) "Rename finished." else "Rename failed."))
                                                                        }
                                                                        loadPlayers()
                                                                    }
                                                                },
                                                            )
                                                        },
                                                    )
                                                }
                                                if (!isSelf) {
                                                    DropdownMenuItem(
                                                        text = { Text("Rename Account") },
                                                        onClick = {
                                                            menu = false
                                                            renameTarget = p.username
                                                            renameNewName = ""
                                                            renameConfirmInput = ""
                                                        },
                                                    )
                                                }
                                                DropdownMenuItem(
                                                    text = { Text(if (p.isAdmin) "Remove Admin" else "Make Admin") },
                                                    onClick = {
                                                        menu = false
                                                        val nextAdmin = !p.isAdmin
                                                        confirmAction = AdminActionConfirm(
                                                            title = if (nextAdmin) "Make ${p.username} an Admin?" else "Remove Admin from ${p.username}?",
                                                            message = when {
                                                                nextAdmin -> "${p.username} will gain full admin access, including managing players and other admins."
                                                                isSelf -> "You are about to remove your own admin access and close the Admin Panel."
                                                                else -> "${p.username} will lose admin access."
                                                            },
                                                            confirmLabel = if (nextAdmin) "Make Admin" else "Remove Admin",
                                                            destructive = !nextAdmin,
                                                            onConfirm = {
                                                                scope.launch {
                                                                    val r = socketService.adminCall(
                                                                        "setAdmin",
                                                                        JSONObject().put("username", p.username).put("isAdmin", nextAdmin),
                                                                    )
                                                                    if (r.optBoolean("ok", false) && !nextAdmin && isSelf) {
                                                                        socketService.store.updateAuth { it.copy(isAdmin = false) }
                                                                        socketService.store.updateAdmin { it.copy(isOpen = false) }
                                                                        return@launch
                                                                    }
                                                                    socketService.store.updateAdmin {
                                                                        it.copy(
                                                                            statusLine = if (r.optBoolean("ok", false)) {
                                                                                "${p.username} is ${if (nextAdmin) "now an admin" else "no longer an admin"}."
                                                                            } else {
                                                                                r.optString("message", "Could not update admin status.")
                                                                            },
                                                                        )
                                                                    }
                                                                    loadPlayers()
                                                                }
                                                            },
                                                        )
                                                    },
                                                )
                                                if (!isSelf) {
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
                    }
                }

                1 -> {
                    LazyColumn(verticalArrangement = Arrangement.spacedBy(10.dp), modifier = Modifier.weight(1f)) {
                        item {
                            OutlinedButton(onClick = { loadDuplicates() }, modifier = Modifier.fillMaxWidth()) {
                                Text("Find Duplicate / Look-Alike Accounts", color = BabPalette.TeamA)
                            }
                        }
                        if (adminState.lookalikes.isNotEmpty()) {
                            items(adminState.lookalikes) { group ->
                                Surface(color = BabPalette.Surface0, shape = RoundedCornerShape(BabRadius.sm), modifier = Modifier.fillMaxWidth()) {
                                    Row(
                                        verticalAlignment = Alignment.CenterVertically,
                                        modifier = Modifier.padding(10.dp),
                                    ) {
                                        Text(group.joinToString(" · "), color = BabPalette.TextPrimary, fontSize = 13.sp, modifier = Modifier.weight(1f))
                                        TextButton(onClick = {
                                            mergeTarget = group.first()
                                            mergeSources = group.drop(1).joinToString(", ")
                                        }) { Text("Use", color = BabPalette.Primary) }
                                    }
                                }
                            }
                        }
                        item {
                            OutlinedTextField(
                                value = mergeTarget,
                                onValueChange = { mergeTarget = it },
                                label = { Text("Keep (target) username") },
                                singleLine = true,
                                modifier = Modifier.fillMaxWidth(),
                            )
                        }
                        item {
                            OutlinedTextField(
                                value = mergeSources,
                                onValueChange = { mergeSources = it },
                                label = { Text("Source usernames (comma-separated)") },
                                singleLine = true,
                                modifier = Modifier.fillMaxWidth(),
                            )
                        }
                        item {
                            Button(
                                enabled = mergeTarget.isNotBlank() && mergeSources.isNotBlank(),
                                onClick = {
                                    scope.launch {
                                        val sources = mergeSources.split(",").map { it.trim() }.filter { it.isNotEmpty() }.distinct()
                                        val r = socketService.adminCall(
                                            "planMerge",
                                            JSONObject().put("target", mergeTarget.trim()).put("sources", JSONArray(sources)),
                                        )
                                        val plan = AdminParsers.parseMergePlan(r)
                                        socketService.store.updateAdmin {
                                            it.copy(
                                                mergePlan = plan,
                                                statusLine = if (plan != null) "Merge plan ready (${plan.changeCount} changes)."
                                                else r.optString("message", "Merge plan failed."),
                                            )
                                        }
                                    }
                                },
                                modifier = Modifier.fillMaxWidth(),
                            ) { Text("Plan Merge") }
                        }
                        adminState.mergePlan?.let { plan ->
                            item {
                                Surface(
                                    color = BabPalette.Surface0,
                                    shape = RoundedCornerShape(BabRadius.md),
                                    border = BorderStroke(1.dp, if (plan.errors.isNotEmpty()) BabPalette.DangerText else BabPalette.Warning),
                                    modifier = Modifier.fillMaxWidth(),
                                ) {
                                    Column(modifier = Modifier.padding(12.dp), verticalArrangement = Arrangement.spacedBy(6.dp)) {
                                        Text("Merge Preview", color = BabPalette.Warning, fontWeight = FontWeight.Bold)
                                        plan.summaryLines.forEach { line ->
                                            Text(line, color = BabPalette.TextPrimary, fontSize = 12.sp)
                                        }
                                        plan.warnings.forEach { w ->
                                            Text("Warning: $w", color = BabPalette.Warning, fontSize = 12.sp)
                                        }
                                        plan.errors.forEach { e ->
                                            Text("Error: $e", color = BabPalette.DangerText, fontSize = 12.sp)
                                        }
                                        if (plan.errors.isEmpty() && plan.planHash.length == 64) {
                                            Button(
                                                onClick = {
                                                    mergeConfirmInput = ""
                                                    mergeConfirmOpen = true
                                                },
                                                colors = ButtonDefaults.buttonColors(containerColor = BabPalette.DangerSolid, contentColor = BabPalette.TextPrimary),
                                                modifier = Modifier.fillMaxWidth(),
                                            ) { Text("Apply Merge", fontWeight = FontWeight.Bold) }
                                        }
                                    }
                                }
                            }
                        }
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
                                    if (!rep.context.isNullOrBlank()) {
                                        Text(rep.context, color = BabPalette.TextDim, fontSize = 11.sp)
                                    }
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
                                        Text(
                                            "Status: ${rep.status}" + (rep.resolvedBy?.let { " by $it" } ?: ""),
                                            color = BabPalette.TextDim,
                                            fontSize = 12.sp,
                                        )
                                    }
                                }
                            }
                        }
                    }
                }

                3 -> {
                    LazyColumn(verticalArrangement = Arrangement.spacedBy(6.dp), modifier = Modifier.weight(1f)) {
                        items(adminState.admins, key = { it.id }) { a ->
                            val isSelf = a.username.equals(myUsername, ignoreCase = true)
                            Surface(color = BabPalette.Surface0, shape = RoundedCornerShape(BabRadius.md), modifier = Modifier.fillMaxWidth()) {
                                Row(verticalAlignment = Alignment.CenterVertically, modifier = Modifier.padding(12.dp)) {
                                    Column(modifier = Modifier.weight(1f)) {
                                        Text(
                                            a.username + if (isSelf) " (you)" else "",
                                            color = BabPalette.TextPrimary,
                                            fontWeight = FontWeight.SemiBold,
                                        )
                                        if (!a.createdAt.isNullOrBlank()) {
                                            Text(a.createdAt, color = BabPalette.TextDim, fontSize = 11.sp)
                                        }
                                    }
                                    TextButton(onClick = {
                                        confirmAction = AdminActionConfirm(
                                            title = "Remove Admin from ${a.username}?",
                                            message = if (isSelf) {
                                                "You are about to remove your own admin access and close the Admin Panel."
                                            } else {
                                                "${a.username} will lose admin access."
                                            },
                                            confirmLabel = "Remove Admin",
                                            destructive = true,
                                            onConfirm = {
                                                scope.launch {
                                                    val r = socketService.adminCall(
                                                        "setAdmin",
                                                        JSONObject().put("username", a.username).put("isAdmin", false),
                                                    )
                                                    if (r.optBoolean("ok", false) && isSelf) {
                                                        socketService.store.updateAuth { it.copy(isAdmin = false) }
                                                        socketService.store.updateAdmin { it.copy(isOpen = false) }
                                                        return@launch
                                                    }
                                                    socketService.store.updateAdmin {
                                                        it.copy(statusLine = r.optString("message", if (r.optBoolean("ok", false)) "Removed admin." else "Could not remove admin."))
                                                    }
                                                    loadAdmins()
                                                }
                                            },
                                        )
                                    }) { Text("Remove", color = BabPalette.DangerText, fontSize = 12.sp) }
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
                        if (adminState.auditHasMore) {
                            item {
                                OutlinedButton(
                                    onClick = { loadAudit(append = true) },
                                    modifier = Modifier.fillMaxWidth(),
                                ) { Text("Load older entries") }
                            }
                        }
                    }
                }
            }
        }
    }

    // Typed destructive confirmation for Delete Account
    typedConfirmTarget?.let { (_, targetUser) ->
        AlertDialog(
            onDismissRequest = { typedConfirmTarget = null },
            containerColor = BabPalette.Surface1,
            title = { Text("Delete $targetUser?", color = BabPalette.DangerText) },
            text = {
                Column(verticalArrangement = Arrangement.spacedBy(8.dp)) {
                    Text("Type “$targetUser” to permanently delete this account.", color = BabPalette.TextSecondary)
                    OutlinedTextField(value = typedInput, onValueChange = { typedInput = it }, singleLine = true, modifier = Modifier.fillMaxWidth())
                }
            },
            confirmButton = {
                Button(
                    enabled = typedInput == targetUser,
                    onClick = {
                        val confirmVal = typedInput
                        typedConfirmTarget = null
                        scope.launch {
                            val resp = socketService.adminCall(
                                "deleteAccount",
                                JSONObject().put("username", targetUser).put("confirm", confirmVal),
                            )
                            socketService.store.updateAdmin {
                                it.copy(statusLine = resp.optString("message", if (resp.optBoolean("ok", false)) "Deleted $targetUser." else "Delete failed."))
                            }
                            loadPlayers()
                        }
                    },
                    colors = ButtonDefaults.buttonColors(containerColor = BabPalette.DangerSolid, contentColor = BabPalette.TextPrimary),
                ) { Text("Delete Account") }
            },
            dismissButton = {
                TextButton(onClick = { typedConfirmTarget = null }) { Text("Cancel", color = BabPalette.TextSecondary) }
            },
        )
    }

    // Rename Account dialog
    renameTarget?.let { oldName ->
        AlertDialog(
            onDismissRequest = { renameTarget = null },
            containerColor = BabPalette.Surface1,
            title = { Text("Rename $oldName", color = BabPalette.Warning) },
            text = {
                Column(verticalArrangement = Arrangement.spacedBy(8.dp)) {
                    OutlinedTextField(
                        value = renameNewName,
                        onValueChange = { renameNewName = it },
                        label = { Text("New username") },
                        singleLine = true,
                        modifier = Modifier.fillMaxWidth(),
                    )
                    OutlinedTextField(
                        value = renameConfirmInput,
                        onValueChange = { renameConfirmInput = it },
                        label = { Text("Type new username again to confirm") },
                        singleLine = true,
                        modifier = Modifier.fillMaxWidth(),
                    )
                }
            },
            confirmButton = {
                Button(
                    enabled = renameNewName.isNotBlank() && renameConfirmInput == renameNewName,
                    onClick = {
                        val next = renameNewName
                        val confirm = renameConfirmInput
                        renameTarget = null
                        scope.launch {
                            val resp = socketService.adminCall(
                                "renameAccount",
                                JSONObject().put("username", oldName).put("newName", next).put("confirm", confirm),
                            )
                            socketService.store.updateAdmin {
                                it.copy(statusLine = resp.optString("message", if (resp.optBoolean("ok", false)) "Renamed $oldName to $next." else "Rename failed."))
                            }
                            loadPlayers()
                        }
                    },
                ) { Text("Rename") }
            },
            dismissButton = {
                TextButton(onClick = { renameTarget = null }) { Text("Cancel", color = BabPalette.TextSecondary) }
            },
        )
    }

    // Apply Merge confirmation
    if (mergeConfirmOpen) {
        val plan = adminState.mergePlan
        if (plan != null) {
            AlertDialog(
                onDismissRequest = { mergeConfirmOpen = false },
                containerColor = BabPalette.Surface1,
                title = { Text("Apply Merge into ${plan.target}?", color = BabPalette.DangerText) },
                text = {
                    Column(verticalArrangement = Arrangement.spacedBy(8.dp)) {
                        Text("Type “${plan.target}” to merge ${plan.sources.joinToString(", ")} into ${plan.target}. This cannot be undone.", color = BabPalette.TextSecondary)
                        OutlinedTextField(value = mergeConfirmInput, onValueChange = { mergeConfirmInput = it }, singleLine = true, modifier = Modifier.fillMaxWidth())
                    }
                },
                confirmButton = {
                    Button(
                        enabled = mergeConfirmInput == plan.target,
                        onClick = {
                            val confirm = mergeConfirmInput
                            mergeConfirmOpen = false
                            scope.launch {
                                val resp = socketService.adminCall(
                                    "applyMerge",
                                    JSONObject()
                                        .put("target", plan.target)
                                        .put("sources", JSONArray(plan.sources))
                                        .put("planHash", plan.planHash)
                                        .put("confirm", confirm),
                                )
                                socketService.store.updateAdmin {
                                    it.copy(
                                        mergePlan = if (resp.optBoolean("ok", false)) null else it.mergePlan,
                                        statusLine = resp.optString("message", if (resp.optBoolean("ok", false)) "Merge applied." else "Merge failed."),
                                    )
                                }
                                loadPlayers()
                            }
                        },
                        colors = ButtonDefaults.buttonColors(containerColor = BabPalette.DangerSolid, contentColor = BabPalette.TextPrimary),
                    ) { Text("Apply Merge") }
                },
                dismissButton = {
                    TextButton(onClick = { mergeConfirmOpen = false }) { Text("Cancel", color = BabPalette.TextSecondary) }
                },
            )
        }
    }

    confirmAction?.let { act ->
        AlertDialog(
            onDismissRequest = { confirmAction = null },
            containerColor = BabPalette.Surface1,
            title = {
                Text(
                    act.title,
                    color = if (act.destructive) BabPalette.DangerText else BabPalette.Warning,
                )
            },
            text = { Text(act.message, color = BabPalette.TextSecondary, fontSize = 13.sp) },
            confirmButton = {
                Button(
                    onClick = {
                        confirmAction = null
                        act.onConfirm()
                    },
                    colors = if (act.destructive) {
                        ButtonDefaults.buttonColors(containerColor = BabPalette.DangerSolid, contentColor = BabPalette.TextPrimary)
                    } else {
                        ButtonDefaults.buttonColors(containerColor = BabPalette.Primary, contentColor = BabPalette.TextOnPrimary)
                    },
                ) { Text(act.confirmLabel) }
            },
            dismissButton = {
                TextButton(onClick = { confirmAction = null }) { Text("Cancel", color = BabPalette.TextSecondary) }
            },
        )
    }

    // Reset Link Sheet (FLAG_SECURE blocks Recents snapshot/screenshots + sensitive clipboard flag on Android 13+)
    adminState.resetLink?.let { link ->
        AlertDialog(
            onDismissRequest = {},
            properties = DialogProperties(securePolicy = SecureFlagPolicy.SecureOn),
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

private data class AdminActionConfirm(
    val title: String,
    val message: String,
    val confirmLabel: String,
    val destructive: Boolean,
    val onConfirm: () -> Unit,
)
