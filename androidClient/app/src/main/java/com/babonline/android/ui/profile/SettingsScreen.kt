@file:OptIn(ExperimentalMaterial3Api::class, ExperimentalLayoutApi::class)

package com.babonline.android.ui.profile

import android.content.Intent
import android.net.Uri
import androidx.activity.compose.BackHandler
import androidx.compose.foundation.BorderStroke
import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.gestures.detectTapGestures
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.selection.toggleable
import androidx.compose.foundation.verticalScroll
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.filled.ArrowBack
import androidx.compose.material.icons.filled.ChevronRight
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.autofill.ContentType
import androidx.compose.ui.input.pointer.pointerInput
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.semantics.LiveRegionMode
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.contentType
import androidx.compose.ui.semantics.heading
import androidx.compose.ui.semantics.isTraversalGroup
import androidx.compose.ui.semantics.liveRegion
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.input.ImeAction
import androidx.compose.ui.text.input.PasswordVisualTransformation
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import com.babonline.android.model.StatsScope
import com.babonline.android.push.PushRegistrationController
import com.babonline.android.store.AuthUiState
import com.babonline.android.store.ProfileUiState
import com.babonline.android.store.PushUiState
import com.babonline.android.store.SoundPrefsState
import com.babonline.android.theme.BabPalette
import com.babonline.android.ui.auth.passwordKeyboardOptions
import com.babonline.android.ui.components.BabAvatar
import kotlin.math.roundToInt

enum class SettingsDestination {
    Top,
    Profile,
    ChangePassword,
    BlockedUsers,
    DeleteAccount,
}

internal fun blockedUsersSummary(blockedUsers: Set<String>): String {
    val sorted = blockedUsers.sorted()
    return when (sorted.size) {
        0 -> "None"
        1 -> sorted[0]
        2 -> "${sorted[0]} and ${sorted[1]}"
        else -> "${sorted.size} people"
    }
}

@Composable
private fun settingsListItemColors(
    headlineColor: androidx.compose.ui.graphics.Color = BabPalette.TextPrimary,
    trailingIconColor: androidx.compose.ui.graphics.Color = BabPalette.TextDim,
) = ListItemDefaults.colors(
    containerColor = BabPalette.Surface0,
    headlineColor = headlineColor,
    supportingColor = BabPalette.TextSecondary,
    leadingIconColor = BabPalette.TextSecondary,
    trailingIconColor = trailingIconColor,
)

@Composable
fun SettingsScreen(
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
    onSendTestNotification: () -> Unit = {},
    onOpenNotificationSettings: () -> Unit = {},
    onChangePassword: (String, String) -> Unit,
    onUnblockUser: (String) -> Unit,
    onDeleteAccount: (String) -> Unit,
    onSignOut: () -> Unit,
    onOpenGameHistory: () -> Unit,
    onDismiss: () -> Unit,
    modifier: Modifier = Modifier,
) {
    var destination by rememberSaveable { mutableStateOf(SettingsDestination.Top) }
    var signOutDialogOpen by rememberSaveable { mutableStateOf(false) }
    var avatarPickerOpen by rememberSaveable { mutableStateOf(false) }

    fun navigateBack() {
        if (destination != SettingsDestination.Top) {
            destination = SettingsDestination.Top
        } else {
            onDismiss()
        }
    }

    // Rendered inside the Activity window (like GameHistorySheet) so BackHandler reliably steps
    // sub-screen -> Settings -> Main Room on every Android version including Android 16 / targetSdk 36.
    BackHandler { navigateBack() }

    Box(
        modifier = modifier
            .fillMaxSize()
            .testTag("settingsScreen")
            .semantics { isTraversalGroup = true },
    ) {
        // Opaque backdrop consumes stray taps without exposing an unlabeled TalkBack clickable node.
        Box(
            modifier = Modifier
                .fillMaxSize()
                .background(BabPalette.Surface0)
                .pointerInput(Unit) { detectTapGestures {} },
        )

        when (destination) {
            SettingsDestination.Top -> SettingsTopLevelPage(
                auth = auth,
                profileState = profileState,
                soundPrefs = soundPrefs,
                pushState = pushState,
                blockedUsers = blockedUsers,
                onBack = { navigateBack() },
                onOpenProfile = { destination = SettingsDestination.Profile },
                onOpenGameHistory = onOpenGameHistory,
                onUpdateSoundEnabled = onUpdateSoundEnabled,
                onUpdateVolume = onUpdateVolume,
                onUpdateVibrateOnTurn = onUpdateVibrateOnTurn,
                onToggleNewGamePush = onToggleNewGamePush,
                onSendTestNotification = onSendTestNotification,
                onOpenNotificationSettings = onOpenNotificationSettings,
                onOpenChangePassword = { destination = SettingsDestination.ChangePassword },
                onOpenBlockedUsers = { destination = SettingsDestination.BlockedUsers },
                onRequestSignOut = { signOutDialogOpen = true },
                onOpenDeleteAccount = { destination = SettingsDestination.DeleteAccount },
            )

            SettingsDestination.Profile -> SettingsProfileSubScreen(
                auth = auth,
                profileState = profileState,
                onSelectScope = onSelectScope,
                onPickPhoto = onPickPhoto,
                onOpenAvatarPicker = { avatarPickerOpen = true },
                onBack = { navigateBack() },
            )

            SettingsDestination.ChangePassword -> SettingsChangePasswordSubScreen(
                auth = auth,
                onChangePassword = onChangePassword,
                onBack = { navigateBack() },
            )

            SettingsDestination.BlockedUsers -> SettingsBlockedUsersSubScreen(
                blockedUsers = blockedUsers,
                onUnblockUser = onUnblockUser,
                onBack = { navigateBack() },
            )

            SettingsDestination.DeleteAccount -> SettingsDeleteAccountSubScreen(
                auth = auth,
                onDeleteAccount = onDeleteAccount,
                onBack = { navigateBack() },
            )
        }
    }

    if (signOutDialogOpen) {
        AlertDialog(
            onDismissRequest = { signOutDialogOpen = false },
            containerColor = BabPalette.Surface1,
            title = { Text("Sign out?", color = BabPalette.TextPrimary) },
            confirmButton = {
                TextButton(
                    onClick = {
                        signOutDialogOpen = false
                        onDismiss()
                        onSignOut()
                    },
                    modifier = Modifier
                        .heightIn(min = 48.dp)
                        .testTag("signOutConfirmButton"),
                ) {
                    Text("Sign Out", color = BabPalette.DangerText, fontWeight = FontWeight.SemiBold)
                }
            },
            dismissButton = {
                TextButton(
                    onClick = { signOutDialogOpen = false },
                    modifier = Modifier.heightIn(min = 48.dp),
                ) {
                    Text("Cancel", color = BabPalette.TextSecondary)
                }
            },
        )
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

@Composable
private fun SettingsTopBar(
    title: String,
    onBack: () -> Unit,
) {
    Column {
        TopAppBar(
            title = {
                Text(
                    text = title,
                    color = BabPalette.TextPrimary,
                    softWrap = true,
                )
            },
            navigationIcon = {
                IconButton(
                    onClick = onBack,
                    modifier = Modifier.sizeIn(minWidth = 48.dp, minHeight = 48.dp),
                ) {
                    Icon(
                        imageVector = Icons.AutoMirrored.Filled.ArrowBack,
                        contentDescription = "Back",
                        tint = BabPalette.TextPrimary,
                    )
                }
            },
            colors = TopAppBarDefaults.topAppBarColors(
                containerColor = BabPalette.Surface1,
                titleContentColor = BabPalette.TextPrimary,
                navigationIconContentColor = BabPalette.TextPrimary,
            ),
        )
        HorizontalDivider(color = BabPalette.LineSubtle)
    }
}

@Composable
private fun SettingsSectionHeader(title: String) {
    Text(
        text = title,
        color = BabPalette.Primary,
        style = MaterialTheme.typography.titleSmall,
        fontWeight = FontWeight.SemiBold,
        softWrap = true,
        modifier = Modifier
            .fillMaxWidth()
            .padding(start = 16.dp, end = 16.dp, top = 16.dp, bottom = 4.dp)
            .semantics { heading() },
    )
}

@Composable
private fun SettingsTopLevelPage(
    auth: AuthUiState,
    profileState: ProfileUiState,
    soundPrefs: SoundPrefsState,
    pushState: PushUiState,
    blockedUsers: Set<String>,
    onBack: () -> Unit,
    onOpenProfile: () -> Unit,
    onOpenGameHistory: () -> Unit,
    onUpdateSoundEnabled: (Boolean) -> Unit,
    onUpdateVolume: (Float) -> Unit,
    onUpdateVibrateOnTurn: (Boolean) -> Unit,
    onToggleNewGamePush: (Boolean) -> Unit,
    onSendTestNotification: () -> Unit,
    onOpenNotificationSettings: () -> Unit,
    onOpenChangePassword: () -> Unit,
    onOpenBlockedUsers: () -> Unit,
    onRequestSignOut: () -> Unit,
    onOpenDeleteAccount: () -> Unit,
) {
    val context = LocalContext.current
    val own = profileState.ownProfile

    Scaffold(
        containerColor = BabPalette.Surface0,
        contentColor = BabPalette.TextPrimary,
        contentWindowInsets = WindowInsets.safeDrawing,
        topBar = { SettingsTopBar(title = "Settings", onBack = onBack) },
    ) { innerPadding ->
        Column(
            modifier = Modifier
                .fillMaxSize()
                .padding(innerPadding)
                .verticalScroll(rememberScrollState())
                .padding(bottom = 24.dp),
        ) {
            // Profile
            ListItem(
                leadingContent = {
                    BabAvatar(
                        username = auth.username ?: "Player",
                        stockPic = own?.stockPic,
                        avatarUrl = own?.avatarUrl,
                        size = 44.dp,
                    )
                },
                headlineContent = {
                    Text(
                        text = auth.username ?: "Player",
                        fontWeight = FontWeight.SemiBold,
                        softWrap = true,
                    )
                },
                supportingContent = {
                    Text(
                        text = "Profile, statistics and badges",
                        softWrap = true,
                    )
                },
                trailingContent = {
                    Icon(Icons.Default.ChevronRight, contentDescription = null)
                },
                colors = settingsListItemColors(),
                modifier = Modifier
                    .fillMaxWidth()
                    .heightIn(min = 48.dp)
                    .testTag("settingsProfileRow")
                    .clickable(onClick = onOpenProfile),
            )

            // Game History
            ListItem(
                headlineContent = {
                    Text(
                        text = "Game History",
                        fontWeight = FontWeight.Medium,
                        softWrap = true,
                    )
                },
                supportingContent = {
                    Text(
                        text = "Past scorecards & hand-by-hand replay",
                        softWrap = true,
                    )
                },
                trailingContent = {
                    Icon(Icons.Default.ChevronRight, contentDescription = null)
                },
                colors = settingsListItemColors(),
                modifier = Modifier
                    .fillMaxWidth()
                    .heightIn(min = 48.dp)
                    .testTag("settingsGameHistoryRow")
                    .clickable(onClick = onOpenGameHistory),
            )

            HorizontalDivider(color = BabPalette.LineSubtle)

            // This device
            SettingsSectionHeader("This device")

            ListItem(
                headlineContent = {
                    Text(
                        text = "Table sounds",
                        softWrap = true,
                    )
                },
                supportingContent = {
                    Text(
                        text = "Card, turn and trick sounds",
                        softWrap = true,
                    )
                },
                trailingContent = {
                    Switch(
                        checked = soundPrefs.soundEnabled,
                        onCheckedChange = null,
                    )
                },
                colors = settingsListItemColors(),
                modifier = Modifier
                    .fillMaxWidth()
                    .heightIn(min = 48.dp)
                    .testTag("settingsTableSoundsSwitch")
                    .toggleable(
                        value = soundPrefs.soundEnabled,
                        role = Role.Switch,
                        onValueChange = onUpdateSoundEnabled,
                    ),
            )

            if (soundPrefs.soundEnabled) {
                Row(
                    verticalAlignment = Alignment.CenterVertically,
                    horizontalArrangement = Arrangement.spacedBy(12.dp),
                    modifier = Modifier
                        .fillMaxWidth()
                        .heightIn(min = 48.dp)
                        .padding(horizontal = 16.dp, vertical = 4.dp),
                ) {
                    Text(
                        text = "Volume",
                        color = BabPalette.TextSecondary,
                        style = MaterialTheme.typography.bodyMedium,
                        softWrap = true,
                    )
                    Slider(
                        value = soundPrefs.volume,
                        onValueChange = onUpdateVolume,
                        valueRange = 0f..1f,
                        modifier = Modifier
                            .weight(1f)
                            .testTag("settingsVolumeSlider")
                            .semantics { contentDescription = "Volume" },
                    )
                    Text(
                        text = "${(soundPrefs.volume * 100).roundToInt()}%",
                        color = BabPalette.TextSecondary,
                        style = MaterialTheme.typography.bodySmall,
                        textAlign = TextAlign.End,
                        modifier = Modifier.widthIn(min = 40.dp),
                    )
                }
            }

            ListItem(
                headlineContent = {
                    Text(
                        text = "Vibrate on my turn",
                        softWrap = true,
                    )
                },
                trailingContent = {
                    Switch(
                        checked = soundPrefs.vibrateOnTurn,
                        onCheckedChange = null,
                    )
                },
                colors = settingsListItemColors(),
                modifier = Modifier
                    .fillMaxWidth()
                    .heightIn(min = 48.dp)
                    .testTag("settingsVibrateSwitch")
                    .toggleable(
                        value = soundPrefs.vibrateOnTurn,
                        role = Role.Switch,
                        onValueChange = onUpdateVibrateOnTurn,
                    ),
            )

            NewGameNotificationsSection(
                pushState = pushState,
                onToggle = onToggleNewGamePush,
                onOpenNotificationSettings = onOpenNotificationSettings,
                onSendTestNotification = onSendTestNotification,
            )

            HorizontalDivider(color = BabPalette.LineSubtle)

            // Account
            SettingsSectionHeader("Account")

            ListItem(
                headlineContent = {
                    Text(
                        text = "Change Password",
                        softWrap = true,
                    )
                },
                trailingContent = {
                    Icon(Icons.Default.ChevronRight, contentDescription = null)
                },
                colors = settingsListItemColors(),
                modifier = Modifier
                    .fillMaxWidth()
                    .heightIn(min = 48.dp)
                    .testTag("settingsChangePasswordRow")
                    .clickable(onClick = onOpenChangePassword),
            )

            ListItem(
                headlineContent = {
                    Text(
                        text = "Blocked Users",
                        softWrap = true,
                    )
                },
                supportingContent = {
                    Text(
                        text = blockedUsersSummary(blockedUsers),
                        softWrap = true,
                    )
                },
                trailingContent = {
                    Icon(Icons.Default.ChevronRight, contentDescription = null)
                },
                colors = settingsListItemColors(),
                modifier = Modifier
                    .fillMaxWidth()
                    .heightIn(min = 48.dp)
                    .testTag("settingsBlockedUsersRow")
                    .clickable(onClick = onOpenBlockedUsers),
            )

            HorizontalDivider(color = BabPalette.LineSubtle)

            // About
            SettingsSectionHeader("About")

            ListItem(
                headlineContent = {
                    Text(
                        text = "Privacy Policy",
                        softWrap = true,
                    )
                },
                colors = settingsListItemColors(),
                modifier = Modifier
                    .fillMaxWidth()
                    .heightIn(min = 48.dp)
                    .clickable {
                        runCatching {
                            context.startActivity(Intent(Intent.ACTION_VIEW, Uri.parse("https://babonline.io/privacy")))
                        }
                    },
            )

            ListItem(
                headlineContent = {
                    Text(
                        text = "Terms of Use",
                        softWrap = true,
                    )
                },
                colors = settingsListItemColors(),
                modifier = Modifier
                    .fillMaxWidth()
                    .heightIn(min = 48.dp)
                    .clickable {
                        runCatching {
                            context.startActivity(Intent(Intent.ACTION_VIEW, Uri.parse("https://babonline.io/terms")))
                        }
                    },
            )

            HorizontalDivider(color = BabPalette.LineSubtle)

            // Sign Out
            ListItem(
                headlineContent = {
                    Text(
                        text = "Sign Out",
                        softWrap = true,
                    )
                },
                colors = settingsListItemColors(),
                modifier = Modifier
                    .fillMaxWidth()
                    .heightIn(min = 48.dp)
                    .testTag("settingsSignOutRow")
                    .clickable(onClick = onRequestSignOut),
            )

            // Delete Account (last row, error colour)
            ListItem(
                headlineContent = {
                    Text(
                        text = "Delete Account",
                        fontWeight = FontWeight.Medium,
                        softWrap = true,
                    )
                },
                trailingContent = {
                    Icon(Icons.Default.ChevronRight, contentDescription = null)
                },
                colors = settingsListItemColors(
                    headlineColor = BabPalette.DangerText,
                    trailingIconColor = BabPalette.DangerText,
                ),
                modifier = Modifier
                    .fillMaxWidth()
                    .heightIn(min = 48.dp)
                    .testTag("settingsDeleteAccountRow")
                    .clickable(onClick = onOpenDeleteAccount),
            )
        }
    }
}

@Composable
internal fun NewGameNotificationsSection(
    pushState: PushUiState,
    onToggle: (Boolean) -> Unit,
    onOpenNotificationSettings: () -> Unit,
    modifier: Modifier = Modifier,
    onSendTestNotification: () -> Unit = {},
) {
    val switchEnabled = (pushState.isAvailable || pushState.enabled) && !pushState.busy
    Column(modifier = modifier.fillMaxWidth()) {
        ListItem(
            headlineContent = {
                Text(
                    text = "Notify me when someone starts a game",
                    color = if (pushState.isAvailable || pushState.enabled) BabPalette.TextPrimary else BabPalette.TextDim,
                    softWrap = true,
                )
            },
            trailingContent = {
                Switch(
                    checked = pushState.enabled,
                    onCheckedChange = null,
                    enabled = switchEnabled,
                )
            },
            colors = settingsListItemColors(),
            modifier = Modifier
                .fillMaxWidth()
                .heightIn(min = 48.dp)
                .testTag("newGamePushSwitch")
                .toggleable(
                    value = pushState.enabled,
                    enabled = switchEnabled,
                    role = Role.Switch,
                    onValueChange = onToggle,
                ),
        )
        if (pushState.enabled && pushState.serverCanTest) {
            ListItem(
                headlineContent = {
                    Text(
                        text = if (pushState.testBusy) "Sending a test notification…" else "Send a test notification",
                        color = if (pushState.testBusy) BabPalette.TextSecondary else BabPalette.Primary,
                        fontWeight = FontWeight.Medium,
                        softWrap = true,
                    )
                },
                trailingContent = if (pushState.testBusy) {
                    {
                        CircularProgressIndicator(
                            modifier = Modifier.size(18.dp),
                            strokeWidth = 2.dp,
                            color = BabPalette.Primary,
                        )
                    }
                } else {
                    null
                },
                colors = settingsListItemColors(),
                modifier = Modifier
                    .fillMaxWidth()
                    .heightIn(min = 48.dp)
                    .testTag("sendTestPushRow")
                    .clickable(enabled = !pushState.testBusy, onClick = onSendTestNotification),
            )
            if (!pushState.testResultMessage.isNullOrBlank()) {
                Column(
                    modifier = Modifier
                        .fillMaxWidth()
                        .padding(start = 16.dp, end = 16.dp, bottom = 12.dp),
                    verticalArrangement = Arrangement.spacedBy(8.dp),
                ) {
                    key(pushState.testResultSeq) {
                        Text(
                            text = pushState.testResultMessage,
                            color = if (pushState.testResultIsSent) BabPalette.Success else BabPalette.Warning,
                            fontSize = 13.sp,
                            softWrap = true,
                            modifier = Modifier
                                .fillMaxWidth()
                                .testTag("testPushResultNote")
                                .semantics { liveRegion = LiveRegionMode.Polite },
                        )
                    }
                    if (pushState.testResultNeedsSettings) {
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
                                softWrap = true,
                            )
                        }
                    }
                }
            }
        }
        if (pushState.permissionDenied) {
            Column(
                modifier = Modifier
                    .fillMaxWidth()
                    .padding(start = 16.dp, end = 16.dp, bottom = 12.dp),
                verticalArrangement = Arrangement.spacedBy(8.dp),
            ) {
                Text(
                    text = PushRegistrationController.PERMISSION_DENIED_LINE,
                    color = BabPalette.Warning,
                    fontSize = 13.sp,
                    softWrap = true,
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
                        softWrap = true,
                    )
                }
            }
        } else if (!pushState.isAvailable) {
            Text(
                text = "Notifications aren't available in this build.",
                color = BabPalette.TextDim,
                fontSize = 12.sp,
                softWrap = true,
                modifier = Modifier
                    .fillMaxWidth()
                    .padding(start = 16.dp, end = 16.dp, bottom = 12.dp)
                    .testTag("newGamePushUnavailableNote"),
            )
        }
    }
}

@Composable
private fun SettingsProfileSubScreen(
    auth: AuthUiState,
    profileState: ProfileUiState,
    onSelectScope: (StatsScope) -> Unit,
    onPickPhoto: () -> Unit,
    onOpenAvatarPicker: () -> Unit,
    onBack: () -> Unit,
) {
    val own = profileState.ownProfile
    Scaffold(
        containerColor = BabPalette.Surface0,
        contentColor = BabPalette.TextPrimary,
        contentWindowInsets = WindowInsets.safeDrawing,
        topBar = { SettingsTopBar(title = "Profile", onBack = onBack) },
    ) { innerPadding ->
        Column(
            horizontalAlignment = Alignment.CenterHorizontally,
            verticalArrangement = Arrangement.spacedBy(14.dp),
            modifier = Modifier
                .fillMaxSize()
                .padding(innerPadding)
                .verticalScroll(rememberScrollState())
                .padding(horizontal = 16.dp, vertical = 16.dp),
        ) {
            BabAvatar(
                username = auth.username ?: "Player",
                stockPic = own?.stockPic,
                avatarUrl = own?.avatarUrl,
                size = 84.dp,
            )
            Text(
                text = auth.username ?: "",
                style = MaterialTheme.typography.headlineSmall,
                color = BabPalette.TextPrimary,
                textAlign = TextAlign.Center,
                softWrap = true,
            )
            FlowRow(
                horizontalArrangement = Arrangement.spacedBy(10.dp, Alignment.CenterHorizontally),
                verticalArrangement = Arrangement.spacedBy(8.dp),
                modifier = Modifier.fillMaxWidth(),
            ) {
                OutlinedButton(
                    onClick = onPickPhoto,
                    enabled = !profileState.picSaving,
                    modifier = Modifier.heightIn(min = 48.dp),
                ) {
                    Text("Upload Photo", color = BabPalette.TextPrimary, softWrap = true)
                }
                OutlinedButton(
                    onClick = onOpenAvatarPicker,
                    enabled = !profileState.picSaving,
                    modifier = Modifier.heightIn(min = 48.dp),
                ) {
                    Text("Choose Avatar", color = BabPalette.TextPrimary, softWrap = true)
                }
            }
            if (!profileState.picNotice.isNullOrBlank()) {
                Text(
                    text = profileState.picNotice,
                    color = BabPalette.Primary,
                    fontSize = 13.sp,
                    textAlign = TextAlign.Center,
                    softWrap = true,
                )
            }

            when {
                profileState.ownProfile != null -> {
                    ProfileStatsAndBadgesContent(
                        profile = profileState.ownProfile,
                        scope = profileState.scope,
                        onSelectScope = onSelectScope,
                    )
                }
                profileState.ownProfileLoading -> {
                    Box(
                        modifier = Modifier
                            .fillMaxWidth()
                            .padding(vertical = 16.dp),
                        contentAlignment = Alignment.Center,
                    ) {
                        CircularProgressIndicator(
                            color = BabPalette.Primary,
                            modifier = Modifier.size(24.dp),
                            strokeWidth = 2.dp,
                        )
                    }
                }
                !profileState.ownProfileError.isNullOrBlank() -> {
                    Text(
                        text = profileState.ownProfileError,
                        color = BabPalette.DangerText,
                        fontSize = 13.sp,
                        softWrap = true,
                        modifier = Modifier
                            .fillMaxWidth()
                            .padding(horizontal = 4.dp),
                    )
                }
            }
            Spacer(Modifier.height(16.dp))
        }
    }
}

@Composable
private fun SettingsChangePasswordSubScreen(
    auth: AuthUiState,
    onChangePassword: (String, String) -> Unit,
    onBack: () -> Unit,
) {
    var currentPw by rememberSaveable { mutableStateOf("") }
    var newPw by rememberSaveable { mutableStateOf("") }
    var confirmPw by rememberSaveable { mutableStateOf("") }
    val valid = currentPw.isNotEmpty() && newPw.trim().length in 8..100 && newPw == confirmPw && newPw != currentPw

    Scaffold(
        containerColor = BabPalette.Surface0,
        contentColor = BabPalette.TextPrimary,
        contentWindowInsets = WindowInsets.safeDrawing,
        topBar = { SettingsTopBar(title = "Change Password", onBack = onBack) },
    ) { innerPadding ->
        Column(
            verticalArrangement = Arrangement.spacedBy(12.dp),
            modifier = Modifier
                .fillMaxSize()
                .padding(innerPadding)
                .verticalScroll(rememberScrollState())
                .padding(horizontal = 16.dp, vertical = 16.dp),
        ) {
            OutlinedTextField(
                value = currentPw,
                onValueChange = { currentPw = it },
                label = { Text("Current password") },
                singleLine = true,
                visualTransformation = PasswordVisualTransformation(),
                keyboardOptions = passwordKeyboardOptions(ImeAction.Next),
                modifier = Modifier
                    .fillMaxWidth()
                    .semantics { contentType = ContentType.Password },
            )
            OutlinedTextField(
                value = newPw,
                onValueChange = { newPw = it },
                label = { Text("New password (at least 8 characters)") },
                singleLine = true,
                visualTransformation = PasswordVisualTransformation(),
                keyboardOptions = passwordKeyboardOptions(ImeAction.Next),
                modifier = Modifier
                    .fillMaxWidth()
                    .semantics { contentType = ContentType.NewPassword },
            )
            OutlinedTextField(
                value = confirmPw,
                onValueChange = { confirmPw = it },
                label = { Text("New password again") },
                singleLine = true,
                visualTransformation = PasswordVisualTransformation(),
                keyboardOptions = passwordKeyboardOptions(ImeAction.Done),
                modifier = Modifier
                    .fillMaxWidth()
                    .semantics { contentType = ContentType.NewPassword },
            )
            Text(
                text = "Your other devices will be signed out.",
                color = BabPalette.TextSecondary,
                style = MaterialTheme.typography.bodySmall,
                softWrap = true,
            )
            Button(
                enabled = valid && !auth.changePasswordBusy,
                onClick = { onChangePassword(currentPw, newPw) },
                modifier = Modifier
                    .fillMaxWidth()
                    .heightIn(min = 48.dp)
                    .testTag("changePasswordSubmit"),
            ) {
                Text(
                    text = if (auth.changePasswordBusy) "Saving…" else "Change Password",
                    softWrap = true,
                )
            }
            if (!auth.changePasswordResult.isNullOrBlank()) {
                Text(
                    text = auth.changePasswordResult,
                    color = if (auth.changePasswordSuccess == true) BabPalette.Success else BabPalette.DangerText,
                    fontSize = 13.sp,
                    softWrap = true,
                )
            }
            Spacer(Modifier.height(16.dp))
        }
    }
}

@Composable
private fun SettingsBlockedUsersSubScreen(
    blockedUsers: Set<String>,
    onUnblockUser: (String) -> Unit,
    onBack: () -> Unit,
) {
    Scaffold(
        containerColor = BabPalette.Surface0,
        contentColor = BabPalette.TextPrimary,
        contentWindowInsets = WindowInsets.safeDrawing,
        topBar = { SettingsTopBar(title = "Blocked Users", onBack = onBack) },
    ) { innerPadding ->
        Column(
            modifier = Modifier
                .fillMaxSize()
                .padding(innerPadding)
                .verticalScroll(rememberScrollState())
                .padding(bottom = 24.dp),
        ) {
            Text(
                text = "You don't see their chat, and they can't see yours.",
                color = BabPalette.TextSecondary,
                style = MaterialTheme.typography.bodyMedium,
                softWrap = true,
                modifier = Modifier.padding(horizontal = 16.dp, vertical = 12.dp),
            )
            HorizontalDivider(color = BabPalette.LineSubtle)
            if (blockedUsers.isEmpty()) {
                Text(
                    text = "No blocked users",
                    color = BabPalette.TextDim,
                    style = MaterialTheme.typography.bodyMedium,
                    softWrap = true,
                    modifier = Modifier.padding(horizontal = 16.dp, vertical = 16.dp),
                )
            } else {
                blockedUsers.sorted().forEach { u ->
                    ListItem(
                        headlineContent = { Text(u, softWrap = true) },
                        trailingContent = {
                            TextButton(
                                onClick = { onUnblockUser(u) },
                                modifier = Modifier.heightIn(min = 48.dp),
                            ) {
                                Text("Unblock", color = BabPalette.TeamA)
                            }
                        },
                        colors = settingsListItemColors(),
                        modifier = Modifier
                            .fillMaxWidth()
                            .heightIn(min = 48.dp),
                    )
                }
            }
        }
    }
}

@Composable
private fun SettingsDeleteAccountSubScreen(
    auth: AuthUiState,
    onDeleteAccount: (String) -> Unit,
    onBack: () -> Unit,
) {
    var deletePw by rememberSaveable { mutableStateOf("") }

    Scaffold(
        containerColor = BabPalette.Surface0,
        contentColor = BabPalette.TextPrimary,
        contentWindowInsets = WindowInsets.safeDrawing,
        topBar = { SettingsTopBar(title = "Delete Account", onBack = onBack) },
    ) { innerPadding ->
        Column(
            verticalArrangement = Arrangement.spacedBy(12.dp),
            modifier = Modifier
                .fillMaxSize()
                .padding(innerPadding)
                .verticalScroll(rememberScrollState())
                .padding(horizontal = 16.dp, vertical = 16.dp),
        ) {
            Text(
                text = "Permanently deletes your account, statistics, and profile. This cannot be undone. Your username stays reserved for 30 days.",
                color = BabPalette.TextSecondary,
                style = MaterialTheme.typography.bodyMedium,
                softWrap = true,
            )
            OutlinedTextField(
                value = deletePw,
                onValueChange = { deletePw = it },
                label = { Text("Confirm password") },
                singleLine = true,
                visualTransformation = PasswordVisualTransformation(),
                keyboardOptions = passwordKeyboardOptions(ImeAction.Done),
                modifier = Modifier
                    .fillMaxWidth()
                    .semantics { contentType = ContentType.Password },
            )
            if (!auth.deleteAccountError.isNullOrBlank()) {
                Text(
                    text = auth.deleteAccountError,
                    color = BabPalette.DangerText,
                    fontSize = 13.sp,
                    softWrap = true,
                )
            }
            Button(
                enabled = deletePw.isNotEmpty() && !auth.deleteAccountBusy,
                onClick = { onDeleteAccount(deletePw) },
                colors = ButtonDefaults.buttonColors(
                    containerColor = BabPalette.DangerSolid,
                    contentColor = BabPalette.TextPrimary,
                ),
                modifier = Modifier
                    .fillMaxWidth()
                    .heightIn(min = 48.dp)
                    .testTag("deleteAccountSubmit"),
            ) {
                Text("Permanently Delete", fontWeight = FontWeight.Bold, softWrap = true)
            }
            Spacer(Modifier.height(16.dp))
        }
    }
}
