package com.babonline.android.ui.components

import android.app.Activity
import android.graphics.BitmapFactory
import android.text.format.DateFormat
import androidx.activity.compose.BackHandler
import androidx.compose.animation.AnimatedVisibility
import androidx.compose.animation.fadeIn
import androidx.compose.animation.fadeOut
import androidx.compose.foundation.BorderStroke
import androidx.compose.foundation.ExperimentalFoundationApi
import androidx.compose.foundation.Image
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.clickable
import androidx.compose.foundation.combinedClickable
import androidx.compose.foundation.focusable
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.itemsIndexed
import androidx.compose.foundation.lazy.rememberLazyListState
import androidx.compose.foundation.relocation.BringIntoViewRequester
import androidx.compose.foundation.relocation.bringIntoViewRequester
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.text.KeyboardActions
import androidx.compose.foundation.text.KeyboardOptions
import androidx.compose.foundation.text.selection.SelectionContainer
import androidx.compose.foundation.verticalScroll
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.filled.Send
import androidx.compose.material.icons.filled.CheckCircle
import androidx.compose.material.icons.filled.ErrorOutline
import androidx.compose.material.icons.filled.Info
import androidx.compose.material.icons.outlined.Home
import androidx.compose.material.icons.filled.SmartToy
import androidx.compose.material.icons.filled.SystemUpdate
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.draw.shadow
import androidx.compose.ui.focus.FocusRequester
import androidx.compose.ui.focus.focusRequester
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.ImageBitmap
import androidx.compose.ui.graphics.asImageBitmap
import androidx.compose.ui.layout.ContentScale
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.semantics.LiveRegionMode
import androidx.compose.ui.semantics.clearAndSetSemantics
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.heading
import androidx.compose.ui.semantics.liveRegion
import androidx.compose.ui.semantics.paneTitle
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.font.FontStyle
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.input.ImeAction
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.text.style.TextDirection
import androidx.compose.ui.text.style.TextOverflow
import com.babonline.android.util.ChatTimestamps
import kotlinx.coroutines.delay
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import coil.compose.SubcomposeAsyncImage
import com.babonline.android.model.ChatLine
import com.babonline.android.model.EarnedBadge
import com.babonline.android.network.ServerConfig
import com.babonline.android.platform.AvatarHelper
import com.babonline.android.store.ConnectionUiState
import com.babonline.android.store.SameRoomNotice
import com.babonline.android.store.ToastNotice
import com.babonline.android.store.UpdateRequiredNotice
import com.babonline.android.theme.BabPalette
import com.babonline.android.theme.BabRadius
import com.babonline.android.theme.BabSpace
import com.babonline.android.theme.usernameChatColor
import kotlinx.coroutines.delay
import java.text.SimpleDateFormat
import java.util.Date
import java.util.Locale
import java.util.concurrent.ConcurrentHashMap

private object AssetBitmapCache {
    private val cache = ConcurrentHashMap<String, ImageBitmap>()
    fun load(context: android.content.Context, assetPath: String): ImageBitmap? {
        cache[assetPath]?.let { return it }
        return runCatching {
            context.assets.open(assetPath).use { stream ->
                BitmapFactory.decodeStream(stream)?.asImageBitmap()
            }
        }.getOrNull()?.also { cache[assetPath] = it }
    }
}

/** A bundled picture, decoded at once so it is there in the first frame, and kept. */
@Composable
fun rememberAssetBitmap(assetPath: String): ImageBitmap? {
    val context = LocalContext.current
    return remember(assetPath) { AssetBitmapCache.load(context, assetPath) }
}

@Composable
fun BundledAssetImage(
    assetPath: String,
    contentDescription: String?,
    modifier: Modifier = Modifier,
    contentScale: ContentScale = ContentScale.Fit,
) {
    val bmp = rememberAssetBitmap(assetPath)
    if (bmp != null) {
        Image(
            bitmap = bmp,
            contentDescription = contentDescription,
            contentScale = contentScale,
            modifier = modifier,
        )
    }
}

@Composable
fun BabAvatar(
    username: String,
    stockPic: Int? = null,
    avatarUrl: String? = null,
    isBot: Boolean = false,
    size: Dp = 44.dp,
    ringColor: Color? = null,
    ringWidth: Dp = 2.dp,
    modifier: Modifier = Modifier,
) {
    val resolvedCustom = remember(avatarUrl) { AvatarHelper.resolveAvatarUrl(ServerConfig.baseUrl, avatarUrl) }
    val stockPath = remember(stockPic) { stockPic?.takeIf { it in 1..82 }?.let { "avatars/profile$it.webp" } }
    val borderMod = if (ringColor != null) Modifier.border(ringWidth, ringColor, CircleShape) else Modifier.border(1.dp, BabPalette.LineStrong, CircleShape)

    Box(
        contentAlignment = Alignment.Center,
        modifier = modifier
            .size(size)
            .clip(CircleShape)
            .background(BabPalette.Surface2)
            .then(borderMod),
    ) {
        when {
            resolvedCustom != null -> {
                SubcomposeAsyncImage(
                    model = resolvedCustom,
                    contentDescription = "$username avatar",
                    contentScale = ContentScale.Crop,
                    modifier = Modifier.fillMaxSize(),
                    error = {
                        AvatarFallbackContent(username, stockPath, isBot, size)
                    },
                    loading = {
                        AvatarFallbackContent(username, stockPath, isBot, size)
                    },
                )
            }
            stockPath != null -> {
                BundledAssetImage(
                    assetPath = stockPath,
                    contentDescription = "$username avatar",
                    contentScale = ContentScale.Crop,
                    modifier = Modifier.fillMaxSize(),
                )
            }
            else -> AvatarFallbackContent(username, null, isBot, size)
        }
    }
}

@Composable
private fun AvatarFallbackContent(
    username: String,
    stockPath: String?,
    isBot: Boolean,
    size: Dp,
) {
    if (stockPath != null) {
        BundledAssetImage(
            assetPath = stockPath,
            contentDescription = "$username avatar",
            contentScale = ContentScale.Crop,
            modifier = Modifier.fillMaxSize(),
        )
    } else if (isBot) {
        Icon(
            imageVector = Icons.Default.SmartToy,
            contentDescription = "Bot",
            tint = BabPalette.Warning,
            modifier = Modifier.size(size * 0.56f),
        )
    } else {
        Text(
            text = username.firstOrNull()?.uppercase() ?: "?",
            color = BabPalette.TextPrimary,
            fontWeight = FontWeight.Bold,
            fontSize = (size.value * 0.42f).sp,
        )
    }
}

@Composable
fun GybChip(modifier: Modifier = Modifier) {
    Surface(
        color = BabPalette.Gold.copy(alpha = 0.14f),
        shape = RoundedCornerShape(BabRadius.pill),
        border = BorderStroke(1.dp, BabPalette.Gold.copy(alpha = 0.75f)),
        modifier = modifier,
    ) {
        Text(
            text = "Get Your Bid",
            color = BabPalette.Gold,
            fontSize = 11.sp,
            fontWeight = FontWeight.SemiBold,
            modifier = Modifier.padding(horizontal = 8.dp, vertical = 2.dp),
        )
    }
}

@Composable
fun GlobalFloatingOverlays(
    connection: ConnectionUiState,
    isSignedIn: Boolean,
    restoreRetrying: Boolean,
    toast: ToastNotice?,
    badgeBatch: List<EarnedBadge>?,
    onDismissToast: (Long) -> Unit,
    onDismissBadge: () -> Unit,
    sameRoomNotice: SameRoomNotice? = null,
    onSameRoomAction: (id: Long, actionIndex: Int) -> Unit = { _, _ -> },
    onSameRoomExpired: (id: Long) -> Unit = {},
    sameRoomNoticeInVoicePanel: Boolean = false,
) {
    // Same room's notice hides by itself (note 10 s, hint 30 s); its time starts when it shows, here or in the
    // voice panel
    LaunchedEffect(sameRoomNotice?.id) {
        val n = sameRoomNotice ?: return@LaunchedEffect
        delay(n.durationMs)
        onSameRoomExpired(n.id)
    }

    // Auto-dismiss toast after 3s (or 8s when it carries an action button like "Watch")
    LaunchedEffect(toast?.id) {
        val t = toast ?: return@LaunchedEffect
        delay(if (t.action != null) 8_000L else 3_000L)
        onDismissToast(t.id)
    }

    // Auto-dismiss badge toast after 8s when not covered
    val connectionBannerVisible = (isSignedIn || restoreRetrying) &&
        (!connection.isConnected || restoreRetrying || connection.serverShuttingDown || connection.justReconnected)
    LaunchedEffect(badgeBatch, connectionBannerVisible, toast?.id) {
        if (badgeBatch != null && !connectionBannerVisible && toast == null) {
            delay(8_000L)
            onDismissBadge()
        }
    }

    Box(
        modifier = Modifier
            .fillMaxSize()
            .statusBarsPadding()
            .padding(top = 8.dp, start = 16.dp, end = 16.dp),
        contentAlignment = Alignment.TopCenter,
    ) {
        Column(
            horizontalAlignment = Alignment.CenterHorizontally,
            verticalArrangement = Arrangement.spacedBy(8.dp),
        ) {
            AnimatedVisibility(visible = connectionBannerVisible, enter = fadeIn(), exit = fadeOut()) {
                Surface(
                    shape = RoundedCornerShape(BabRadius.pill),
                    color = BabPalette.Surface1,
                    border = BorderStroke(1.dp, BabPalette.LineStrong),
                    shadowElevation = 6.dp,
                ) {
                    Row(
                        verticalAlignment = Alignment.CenterVertically,
                        horizontalArrangement = Arrangement.spacedBy(8.dp),
                        modifier = Modifier.padding(horizontal = 14.dp, vertical = 8.dp),
                    ) {
                        if (connection.justReconnected && connection.isConnected && !restoreRetrying) {
                            Icon(Icons.Default.CheckCircle, null, tint = BabPalette.Success, modifier = Modifier.size(16.dp))
                            Text("Connected!", color = BabPalette.TextPrimary, fontSize = 13.sp, fontWeight = FontWeight.SemiBold)
                        } else {
                            CircularProgressIndicator(
                                strokeWidth = 2.dp,
                                color = BabPalette.Warning,
                                modifier = Modifier.size(14.dp),
                            )
                            Text(
                                text = if (connection.serverShuttingDown) "Restarting for an update…" else "Reconnecting…",
                                color = BabPalette.TextPrimary,
                                fontSize = 13.sp,
                                fontWeight = FontWeight.SemiBold,
                            )
                        }
                    }
                }
            }

            AnimatedVisibility(visible = toast != null, enter = fadeIn(), exit = fadeOut()) {
                val t = toast ?: return@AnimatedVisibility
                val action = t.action
                Surface(
                    shape = RoundedCornerShape(22.dp),
                    color = BabPalette.Surface1,
                    border = BorderStroke(1.dp, if (t.isError) BabPalette.Warning.copy(alpha = 0.6f) else BabPalette.TeamA.copy(alpha = 0.6f)),
                    shadowElevation = 8.dp,
                    modifier = Modifier
                        .widthIn(max = 480.dp)
                        .testTag("globalToast")
                        .semantics { liveRegion = LiveRegionMode.Polite }
                        .clickable { onDismissToast(t.id) },
                ) {
                    if (action == null) {
                        Row(
                            verticalAlignment = Alignment.CenterVertically,
                            horizontalArrangement = Arrangement.spacedBy(8.dp),
                            modifier = Modifier.padding(horizontal = 14.dp, vertical = 10.dp),
                        ) {
                            Icon(
                                imageVector = if (t.isError) Icons.Default.ErrorOutline else Icons.Default.Info,
                                contentDescription = null,
                                tint = if (t.isError) BabPalette.Warning else BabPalette.TeamA,
                                modifier = Modifier.size(18.dp),
                            )
                            Text(
                                text = t.message,
                                color = BabPalette.TextPrimary,
                                fontSize = 14.sp,
                                fontWeight = FontWeight.SemiBold,
                            )
                        }
                    } else {
                        Column(
                            modifier = Modifier.padding(start = 14.dp, end = 10.dp, top = 10.dp, bottom = 6.dp),
                            verticalArrangement = Arrangement.spacedBy(4.dp),
                        ) {
                            Row(
                                verticalAlignment = Alignment.CenterVertically,
                                horizontalArrangement = Arrangement.spacedBy(8.dp),
                            ) {
                                Icon(
                                    imageVector = if (t.isError) Icons.Default.ErrorOutline else Icons.Default.Info,
                                    contentDescription = null,
                                    tint = if (t.isError) BabPalette.Warning else BabPalette.TeamA,
                                    modifier = Modifier.size(18.dp),
                                )
                                Text(
                                    text = t.message,
                                    color = BabPalette.TextPrimary,
                                    fontSize = 14.sp,
                                    fontWeight = FontWeight.SemiBold,
                                    modifier = Modifier.weight(1f, fill = false),
                                )
                            }
                            Row(
                                modifier = Modifier.fillMaxWidth(),
                                horizontalArrangement = Arrangement.End,
                            ) {
                                TextButton(
                                    onClick = {
                                        onDismissToast(t.id)
                                        action.onClick()
                                    },
                                    modifier = Modifier
                                        .heightIn(min = 48.dp)
                                        .testTag("globalToastAction"),
                                ) {
                                    Text(
                                        text = action.label,
                                        color = BabPalette.Primary,
                                        fontWeight = FontWeight.Bold,
                                    )
                                }
                            }
                        }
                    }
                }
            }

            // the voice panel (a sheet in its own window) draws the pill itself while it is open
            if (sameRoomNotice != null && !sameRoomNoticeInVoicePanel) {
                SameRoomNoticePill(
                    notice = sameRoomNotice,
                    onAction = { index -> onSameRoomAction(sameRoomNotice.id, index) },
                )
            }

            AnimatedVisibility(
                visible = badgeBatch != null && !connectionBannerVisible && toast == null,
                enter = fadeIn(),
                exit = fadeOut(),
            ) {
                val badges = badgeBatch ?: return@AnimatedVisibility
                Surface(
                    shape = RoundedCornerShape(BabRadius.lg),
                    color = BabPalette.Surface1,
                    border = BorderStroke(1.dp, BabPalette.Gold.copy(alpha = 0.65f)),
                    shadowElevation = 8.dp,
                    modifier = Modifier
                        .widthIn(max = 520.dp)
                        .clickable { onDismissBadge() },
                ) {
                    Row(
                        verticalAlignment = Alignment.CenterVertically,
                        horizontalArrangement = Arrangement.spacedBy(10.dp),
                        modifier = Modifier.padding(horizontal = 14.dp, vertical = 10.dp),
                    ) {
                        badges.take(4).forEach { badge ->
                            BundledAssetImage(
                                assetPath = "badges/${badge.id}.webp",
                                contentDescription = badge.name,
                                modifier = Modifier.size(40.dp),
                            )
                        }
                        val title = if (badges.size == 1) {
                            "Badge earned: ${badges.first().name}"
                        } else {
                            "Badges earned: ${badges.joinToString(", ") { it.name }}"
                        }
                        Text(
                            text = title,
                            color = BabPalette.Gold,
                            fontSize = 14.sp,
                            fontWeight = FontWeight.Bold,
                        )
                    }
                }
            }
        }
    }
}

/**
 * Same room's pill (docs/claude/voice.md "Same room"): the note "Mom marked you as in the same room." [Undo] or
 * the hint "You and Dad look like you're on the same Wi-Fi. Sitting together?" [Same room] [No thanks]. Not an
 * AlertDialog (the bid clock runs and the table stays usable) and not a toast (a toast is one action, the whole
 * pill). A polite live region, keyed by the notice, so TalkBack reads each one once; nothing requests focus.
 */
@Composable
fun SameRoomNoticePill(
    notice: SameRoomNotice,
    onAction: (actionIndex: Int) -> Unit,
) {
    key(notice.id) {
        Surface(
            shape = RoundedCornerShape(22.dp),
            color = BabPalette.Surface1,
            border = BorderStroke(1.dp, BabPalette.TeamA.copy(alpha = 0.6f)),
            shadowElevation = 8.dp,
            modifier = Modifier
                .widthIn(max = 520.dp)
                .testTag("sameRoomNotice")
                .semantics { liveRegion = LiveRegionMode.Polite },
        ) {
            Column(
                modifier = Modifier.padding(start = 14.dp, end = 6.dp, top = 10.dp, bottom = 4.dp),
            ) {
                Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                    Icon(
                        imageVector = Icons.Outlined.Home,
                        contentDescription = null,
                        tint = BabPalette.TeamA,
                        modifier = Modifier.size(18.dp),
                    )
                    Text(
                        text = notice.text,
                        color = BabPalette.TextPrimary,
                        fontSize = 14.sp,
                        fontWeight = FontWeight.SemiBold,
                        modifier = Modifier.padding(end = 8.dp),
                    )
                }
                Row(
                    horizontalArrangement = Arrangement.End,
                    modifier = Modifier.align(Alignment.End),
                ) {
                    notice.actions.forEachIndexed { index, action ->
                        TextButton(
                            onClick = { onAction(index) },
                            modifier = Modifier
                                .heightIn(min = 48.dp)
                                .testTag("sameRoomNotice.action.$index"),
                        ) {
                            Text(
                                action.label,
                                color = if (action.primary) BabPalette.Primary else BabPalette.TeamA,
                                fontWeight = if (action.primary) FontWeight.Bold else FontWeight.SemiBold,
                            )
                        }
                    }
                }
            }
        }
    }
}

/**
 * Full-screen opaque, non-dismissable upgrade gate screen (Upgrade Gate rules 1, 2, 3, 9).
 * Composed alone by [com.babonline.android.BabAppRoot] when `updateRequired != null` so no other
 * screens, sheets, dialogs, splash, or BackHandlers exist beneath or above it.
 */
@OptIn(ExperimentalFoundationApi::class)
@Composable
fun UpdateRequiredScreen(
    req: UpdateRequiredNotice,
    onOpenStore: () -> Boolean,
) {
    val context = LocalContext.current
    var showFallbackUrl by remember(req.url) { mutableStateOf(false) }
    val focusRequester = remember { FocusRequester() }

    // Rule 9: single BackHandler moving the task to the back.
    BackHandler {
        (context as? Activity)?.moveTaskToBack(true)
    }

    LaunchedEffect(Unit) {
        runCatching { focusRequester.requestFocus() }
    }

    Box(
        modifier = Modifier
            .fillMaxSize()
            .background(BabPalette.Surface0)
            .systemBarsPadding()
            .displayCutoutPadding()
            // TalkBack speaks the pane title when the screen appears and when the message changes.
            .semantics { paneTitle = req.message },
        contentAlignment = Alignment.Center,
    ) {
        Column(
            horizontalAlignment = Alignment.CenterHorizontally,
            verticalArrangement = Arrangement.Center,
            modifier = Modifier
                .fillMaxWidth()
                .verticalScroll(rememberScrollState())
                .padding(horizontal = 24.dp, vertical = 24.dp),
        ) {
            Surface(
                color = BabPalette.Surface1,
                shape = RoundedCornerShape(BabRadius.lg),
                border = BorderStroke(1.dp, BabPalette.LineStrong),
                modifier = Modifier.widthIn(max = 420.dp).fillMaxWidth(),
            ) {
                Column(
                    horizontalAlignment = Alignment.CenterHorizontally,
                    verticalArrangement = Arrangement.spacedBy(16.dp),
                    modifier = Modifier.padding(24.dp),
                ) {
                    Icon(
                        imageVector = Icons.Default.SystemUpdate,
                        contentDescription = null,
                        tint = BabPalette.Primary,
                        modifier = Modifier.size(48.dp),
                    )
                    Text(
                        text = "Update BAB Online",
                        style = MaterialTheme.typography.headlineSmall,
                        color = BabPalette.TextPrimary,
                        textAlign = TextAlign.Center,
                        modifier = Modifier
                            .semantics { heading() }
                            .focusRequester(focusRequester)
                            .focusable(),
                    )
                    Text(
                        text = req.message,
                        style = MaterialTheme.typography.bodyMedium,
                        color = BabPalette.TextSecondary,
                        textAlign = TextAlign.Center,
                    )
                    Button(
                        onClick = {
                            if (!onOpenStore()) {
                                showFallbackUrl = true
                            }
                        },
                        colors = ButtonDefaults.buttonColors(
                            containerColor = BabPalette.Primary,
                            contentColor = BabPalette.TextOnPrimary,
                        ),
                        shape = RoundedCornerShape(BabRadius.md),
                        modifier = Modifier.fillMaxWidth().heightIn(min = 48.dp),
                    ) {
                        Text("Update Now", fontWeight = FontWeight.SemiBold)
                    }
                    if (showFallbackUrl) {
                        val bringIntoView = remember { BringIntoViewRequester() }
                        var spoken by remember { mutableStateOf(false) }
                        LaunchedEffect(Unit) {
                            withFrameNanos { } // laid out first
                            bringIntoView.bringIntoView()
                            // A live region speaks only a change to a node that TalkBack already has.
                            delay(300L)
                            spoken = true
                        }
                        Column(
                            horizontalAlignment = Alignment.CenterHorizontally,
                            verticalArrangement = Arrangement.spacedBy(6.dp),
                            modifier = Modifier
                                .fillMaxWidth()
                                .bringIntoViewRequester(bringIntoView)
                                .semantics {
                                    liveRegion = LiveRegionMode.Polite
                                    if (spoken) contentDescription = "Open this link to update: ${req.url}"
                                },
                        ) {
                            Text(
                                text = "Open this link to update:",
                                style = MaterialTheme.typography.labelMedium,
                                color = BabPalette.TextDim,
                                textAlign = TextAlign.Center,
                                modifier = Modifier.clearAndSetSemantics { },
                            )
                            SelectionContainer {
                                Text(
                                    text = req.url,
                                    style = MaterialTheme.typography.bodySmall,
                                    color = BabPalette.TeamA,
                                    textAlign = TextAlign.Center,
                                )
                            }
                        }
                    }
                }
            }
        }
    }
}

@OptIn(ExperimentalFoundationApi::class)
@Composable
fun ChatPanel(
    title: String?,
    messages: List<ChatLine>,
    blockedUsers: Set<String>,
    myUsername: String?,
    draft: String,
    onDraftChange: (String) -> Unit,
    onSend: (String) -> Unit,
    sendEnabled: Boolean = true,
    onInspectUser: (String) -> Unit = {},
    onReportUser: (String, String?) -> Unit = { _, _ -> },
    onBlockUser: (String) -> Unit = {},
    modifier: Modifier = Modifier,
) {
    val visible = remember(messages, blockedUsers) {
        messages.filter { line ->
            line.isSystem || blockedUsers.none { it.equals(line.username, ignoreCase = true) }
        }
    }
    val listState = rememberLazyListState()
    var menuForLine by remember { mutableStateOf<ChatLine?>(null) }
    val context = LocalContext.current
    val is24Hour = DateFormat.is24HourFormat(context)
    // Refresh once per minute so "Today" relabels to "Yesterday" after midnight (r4-ui-5).
    var nowMinuteMs by remember { mutableLongStateOf(System.currentTimeMillis()) }
    LaunchedEffect(Unit) {
        while (true) {
            delay(60_000L)
            nowMinuteMs = System.currentTimeMillis()
        }
    }
    val dividers = remember(visible) {
        ChatTimestamps.dividerIndices(visible.map { it.timestampMs })
    }

    LaunchedEffect(visible.size) {
        if (visible.isNotEmpty()) {
            listState.animateScrollToItem(visible.lastIndex)
        }
    }

    Column(modifier = modifier.background(BabPalette.Surface0)) {
        if (title != null) {
            Text(
                text = title,
                color = BabPalette.TextSecondary,
                fontSize = 13.sp,
                fontWeight = FontWeight.SemiBold,
                modifier = Modifier.padding(horizontal = 14.dp, vertical = 8.dp),
            )
            HorizontalDivider(color = BabPalette.LineSubtle)
        }

        LazyColumn(
            state = listState,
            contentPadding = PaddingValues(horizontal = 12.dp, vertical = 8.dp),
            verticalArrangement = Arrangement.spacedBy(6.dp),
            modifier = Modifier.weight(1f).fillMaxWidth(),
        ) {
            itemsIndexed(visible, key = { _, l -> l.id }) { idx, line ->
                val isSelf = myUsername != null && line.username.equals(myUsername, ignoreCase = true)
                Column {
                    if (idx in dividers) {
                        Text(
                            text = ChatTimestamps.label(line.timestampMs, nowMs = nowMinuteMs, is24Hour = is24Hour),
                            color = BabPalette.TextDim,
                            fontSize = 11.sp,
                            textAlign = TextAlign.Center,
                            modifier = Modifier.fillMaxWidth().padding(vertical = 4.dp),
                        )
                    }
                    Box {
                        if (line.isSystem) {
                            Text(
                                text = line.message,
                                color = BabPalette.TextDim,
                                fontSize = 13.sp,
                                fontStyle = FontStyle.Italic,
                                style = LocalTextStyle.current.copy(textDirection = TextDirection.Content),
                            )
                        } else {
                            Row(
                                verticalAlignment = Alignment.Top,
                                modifier = Modifier
                                    .fillMaxWidth()
                                    .clip(RoundedCornerShape(6.dp))
                                    .combinedClickable(
                                        onClick = {},
                                        onLongClick = { menuForLine = line },
                                    )
                                    .padding(vertical = 2.dp),
                            ) {
                                Text(
                                    text = "${line.username}: ",
                                    color = if (isSelf) BabPalette.Primary else usernameChatColor(line.username),
                                    fontWeight = FontWeight.SemiBold,
                                    fontSize = 14.sp,
                                )
                                Text(
                                    text = line.message,
                                    color = BabPalette.TextPrimary,
                                    fontSize = 14.sp,
                                    style = LocalTextStyle.current.copy(textDirection = TextDirection.Content),
                                    modifier = Modifier.weight(1f),
                                )
                            }
                        }

                    DropdownMenu(
                        expanded = menuForLine?.id == line.id,
                        onDismissRequest = { menuForLine = null },
                        containerColor = BabPalette.Surface2,
                    ) {
                        DropdownMenuItem(
                            text = { Text("View Profile", color = BabPalette.TextPrimary) },
                            onClick = {
                                menuForLine = null
                                onInspectUser(line.username)
                            },
                        )
                        if (!isSelf) {
                            DropdownMenuItem(
                                text = { Text("Report ${line.username}", color = BabPalette.Warning) },
                                onClick = {
                                    menuForLine = null
                                    onReportUser(line.username, line.message)
                                },
                            )
                            DropdownMenuItem(
                                text = { Text("Block ${line.username}", color = BabPalette.DangerText) },
                                onClick = {
                                    menuForLine = null
                                    onBlockUser(line.username)
                                },
                            )
                        }
                    }
                    }
                }
            }
        }

        HorizontalDivider(color = BabPalette.LineSubtle)
        Row(
            verticalAlignment = Alignment.CenterVertically,
            horizontalArrangement = Arrangement.spacedBy(8.dp),
            modifier = Modifier
                .fillMaxWidth()
                .background(BabPalette.Surface1)
                .padding(horizontal = 10.dp, vertical = 6.dp),
        ) {
            OutlinedTextField(
                value = draft,
                onValueChange = { if (it.length <= 500) onDraftChange(it) },
                placeholder = { Text("Type a message…", color = BabPalette.TextDim, fontSize = 14.sp) },
                singleLine = true,
                textStyle = LocalTextStyle.current.copy(textDirection = TextDirection.Content),
                colors = OutlinedTextFieldDefaults.colors(
                    focusedContainerColor = BabPalette.Surface0,
                    unfocusedContainerColor = BabPalette.Surface0,
                    focusedBorderColor = BabPalette.TeamA,
                    unfocusedBorderColor = BabPalette.LineStrong,
                    focusedTextColor = BabPalette.TextPrimary,
                    unfocusedTextColor = BabPalette.TextPrimary,
                ),
                keyboardOptions = KeyboardOptions(imeAction = ImeAction.Send),
                keyboardActions = KeyboardActions(
                    onSend = {
                        if (sendEnabled && draft.isNotBlank()) {
                            onSend(draft.trim())
                            onDraftChange("")
                        }
                    }
                ),
                modifier = Modifier.weight(1f),
            )
            IconButton(
                enabled = sendEnabled && draft.isNotBlank(),
                onClick = {
                    val trimmed = draft.trim()
                    if (trimmed.isNotEmpty()) {
                        onSend(trimmed)
                        onDraftChange("")
                    }
                },
                modifier = Modifier.size(48.dp),
            ) {
                Icon(
                    imageVector = Icons.AutoMirrored.Filled.Send,
                    contentDescription = "Send message",
                    tint = if (sendEnabled && draft.isNotBlank()) BabPalette.Primary else BabPalette.TextDim,
                )
            }
        }
    }
}

@Composable
fun ReportUserDialog(
    username: String,
    contextText: String?,
    onDismiss: () -> Unit,
    onSubmit: (String) -> Unit,
) {
    var reason by remember { mutableStateOf("") }
    AlertDialog(
        onDismissRequest = onDismiss,
        containerColor = BabPalette.Surface1,
        title = { Text("Report $username", color = BabPalette.TextPrimary) },
        text = {
            Column(verticalArrangement = Arrangement.spacedBy(8.dp)) {
                Text(
                    "Reports are reviewed and abusive accounts are removed.",
                    color = BabPalette.TextSecondary,
                    fontSize = 14.sp,
                )
                if (!contextText.isNullOrBlank()) {
                    Text(
                        "“${contextText.take(120)}”",
                        color = BabPalette.TextDim,
                        fontStyle = FontStyle.Italic,
                        fontSize = 12.sp,
                        maxLines = 2,
                        overflow = TextOverflow.Ellipsis,
                    )
                }
                OutlinedTextField(
                    value = reason,
                    onValueChange = { if (it.length <= 500) reason = it },
                    placeholder = { Text("Reason (optional)", color = BabPalette.TextDim) },
                    minLines = 2,
                    maxLines = 4,
                    modifier = Modifier.fillMaxWidth(),
                )
            }
        },
        confirmButton = {
            Button(
                onClick = { onSubmit(reason.ifBlank { "No reason given" }) },
                colors = ButtonDefaults.buttonColors(containerColor = BabPalette.Warning, contentColor = BabPalette.TextOnLight),
            ) {
                Text("Submit Report", fontWeight = FontWeight.SemiBold)
            }
        },
        dismissButton = {
            TextButton(onClick = onDismiss) { Text("Cancel", color = BabPalette.TextSecondary) }
        },
    )
}

@Composable
fun BlockConfirmDialog(
    username: String,
    onDismiss: () -> Unit,
    onConfirm: () -> Unit,
) {
    AlertDialog(
        onDismissRequest = onDismiss,
        containerColor = BabPalette.Surface1,
        title = { Text("Block $username?", color = BabPalette.TextPrimary) },
        text = {
            Text(
                "You won't see chat messages from $username and voice calls with them will be muted.",
                color = BabPalette.TextSecondary,
            )
        },
        confirmButton = {
            Button(
                onClick = onConfirm,
                colors = ButtonDefaults.buttonColors(containerColor = BabPalette.DangerSolid, contentColor = BabPalette.TextPrimary),
            ) {
                Text("Block", fontWeight = FontWeight.SemiBold)
            }
        },
        dismissButton = {
            TextButton(onClick = onDismiss) { Text("Cancel", color = BabPalette.TextSecondary) }
        },
    )
}
