package com.babonline.android.ui.auth

import android.content.Intent
import android.net.Uri
import androidx.activity.compose.BackHandler
import androidx.compose.foundation.BorderStroke
import androidx.compose.foundation.Canvas
import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.text.KeyboardActions
import androidx.compose.foundation.text.KeyboardOptions
import androidx.compose.foundation.verticalScroll
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.filled.Visibility
import androidx.compose.material.icons.filled.VisibilityOff
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.autofill.ContentType
import androidx.compose.ui.focus.FocusDirection
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.graphics.Brush
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.platform.LocalFocusManager
import androidx.compose.ui.semantics.contentType
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.input.ImeAction
import androidx.compose.ui.text.input.KeyboardType
import androidx.compose.ui.text.input.PasswordVisualTransformation
import androidx.compose.ui.text.input.VisualTransformation
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.text.style.TextDecoration
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import com.babonline.android.store.AuthUiState
import com.babonline.android.theme.BabPalette
import com.babonline.android.theme.BabRadius

internal val SPLASH_PHRASES = listOf(
    "he sends a boy!",
    "i got my bid...",
    "out of boolats!",
    "heartless!",
    "this one is mandatory.",
    "i bid on that one.",
    "you need to get my one.",
    "surely...",
    "no guts, no glory!",
    "the locusts descend!",
    "eat fast, kick ass!",
    "5...what's trump?",
    "this is a man's game!",
    "you should be dealing already!",
    "i did it frank's way, that bastard!",
    "alls we gotta do...",
    "coulda bored!",
)

@Composable
fun AuthVignetteBackground(modifier: Modifier = Modifier) {
    Canvas(modifier = modifier.fillMaxSize().background(BabPalette.Surface0)) {
        val center = Offset(size.width * 0.50f, size.height * 0.34f)
        val radius = maxOf(size.width * 0.65f, size.height * 0.50f)
        drawRect(
            brush = Brush.radialGradient(
                0.0f to BabPalette.FeltLight.copy(alpha = 0.95f),
                0.38f to BabPalette.FeltBase,
                0.66f to BabPalette.FeltDeep,
                1.0f to BabPalette.Surface0,
                center = center,
                radius = radius,
            )
        )
    }
}

/** The page the two screens share: the felt, the plaque and the card, scrolling when they do not fit. */
@Composable
private fun AuthPage(phrase: String?, card: @Composable () -> Unit) {
    Box(modifier = Modifier.fillMaxSize()) {
        AuthVignetteBackground()
        AuthPageFrame { page ->
            Column(
                horizontalAlignment = Alignment.CenterHorizontally,
                modifier = Modifier
                    .fillMaxSize()
                    .imePadding()
                    .verticalScroll(rememberScrollState())
                    .authPagePadding(page),
            ) {
                AuthPlaque(page, phrase = phrase)
                Spacer(Modifier.height(page.gap.dp))
                Surface(
                    color = BabPalette.Surface1.copy(alpha = 0.92f),
                    shape = RoundedCornerShape(BabRadius.lg),
                    border = BorderStroke(1.dp, BabPalette.LineSubtle),
                    shadowElevation = 12.dp,
                    modifier = Modifier.widthIn(max = AuthPageLayout.CARD_MAX.dp).fillMaxWidth(),
                    content = card,
                )
            }
        }
    }
}

@Composable
fun SignInScreen(
    auth: AuthUiState,
    isConnected: Boolean,
    initialUsername: String,
    onSignIn: (String, String) -> Unit,
    onGoToRegister: () -> Unit,
) {
    var username by remember(initialUsername) { mutableStateOf(initialUsername) }
    var password by remember { mutableStateOf("") }
    var showPassword by remember { mutableStateOf(false) }
    val phrase = remember { SPLASH_PHRASES.random() }
    val focusManager = LocalFocusManager.current

    val canSubmit = isConnected && !auth.isLoading && username.trim().isNotEmpty() && password.isNotEmpty()

    AuthPage(phrase) {
        Column(
            verticalArrangement = Arrangement.spacedBy(14.dp),
            modifier = Modifier.padding(24.dp),
        ) {
            if (!isConnected) {
                Row(
                    verticalAlignment = Alignment.CenterVertically,
                    horizontalArrangement = Arrangement.spacedBy(8.dp),
                ) {
                    CircularProgressIndicator(strokeWidth = 2.dp, color = BabPalette.Warning, modifier = Modifier.size(14.dp))
                    Text("Connecting to server…", color = BabPalette.Warning, fontSize = 13.sp, fontWeight = FontWeight.Medium)
                }
            }

            BabAuthField(
                label = "Username",
                value = username,
                onValueChange = { username = it },
                autofillType = ContentType.Username,
                imeAction = ImeAction.Next,
                onImeAction = { focusManager.moveFocus(FocusDirection.Down) },
            )

            BabAuthField(
                label = "Password",
                value = password,
                onValueChange = { password = it },
                isPassword = true,
                showPassword = showPassword,
                onTogglePassword = { showPassword = !showPassword },
                autofillType = ContentType.Password,
                imeAction = ImeAction.Go,
                onImeAction = { if (canSubmit) onSignIn(username, password) },
            )

            if (!auth.errorMessage.isNullOrBlank()) {
                Text(auth.errorMessage, color = BabPalette.DangerText, fontSize = 13.sp)
            }

            Button(
                enabled = canSubmit,
                onClick = { onSignIn(username, password) },
                colors = ButtonDefaults.buttonColors(
                    containerColor = BabPalette.Primary,
                    contentColor = BabPalette.TextOnPrimary,
                    disabledContainerColor = BabPalette.Primary.copy(alpha = 0.55f),
                    disabledContentColor = BabPalette.TextOnPrimary,
                ),
                shape = RoundedCornerShape(BabRadius.md),
                modifier = Modifier.fillMaxWidth().heightIn(min = 48.dp),
            ) {
                if (auth.isLoading) {
                    CircularProgressIndicator(strokeWidth = 2.dp, color = BabPalette.TextOnPrimary, modifier = Modifier.size(18.dp))
                } else {
                    Text("Sign In", fontWeight = FontWeight.Bold, fontSize = 16.sp)
                }
            }

            Row(
                verticalAlignment = Alignment.CenterVertically,
                horizontalArrangement = Arrangement.spacedBy(10.dp),
                modifier = Modifier.fillMaxWidth().padding(vertical = 2.dp),
            ) {
                HorizontalDivider(color = BabPalette.LineSubtle, modifier = Modifier.weight(1f))
                Text("New user?", color = BabPalette.TextDim, fontSize = 12.sp)
                HorizontalDivider(color = BabPalette.LineSubtle, modifier = Modifier.weight(1f))
            }

            OutlinedButton(
                onClick = onGoToRegister,
                border = BorderStroke(1.dp, BabPalette.LineStrong),
                shape = RoundedCornerShape(BabRadius.md),
                modifier = Modifier.fillMaxWidth().heightIn(min = 48.dp),
            ) {
                Text("Create Account", color = BabPalette.TextPrimary, fontWeight = FontWeight.SemiBold)
            }
        }
    }
}

@Composable
fun RegisterScreen(
    auth: AuthUiState,
    isConnected: Boolean,
    onRegister: (String, String) -> Unit,
    onBackToSignIn: () -> Unit,
) {
    var username by remember { mutableStateOf("") }
    var password by remember { mutableStateOf("") }
    var confirm by remember { mutableStateOf("") }
    var showPassword by remember { mutableStateOf(false) }
    val context = LocalContext.current
    val focusManager = LocalFocusManager.current
    BackHandler { onBackToSignIn() }

    val trimmedPw = password.trim()
    val pwTooShort = password.isNotEmpty() && trimmedPw.length < 8
    val pwTooLong = trimmedPw.length > 100
    val mismatch = confirm.isNotEmpty() && password != confirm
    val canSubmit = isConnected && !auth.isLoading &&
        username.trim().isNotEmpty() &&
        trimmedPw.length in 8..100 &&
        password == confirm

    AuthPage(phrase = null) {
        Column(
            verticalArrangement = Arrangement.spacedBy(12.dp),
            modifier = Modifier.padding(24.dp),
        ) {
            Text("Create Account", style = MaterialTheme.typography.headlineSmall, color = BabPalette.TextPrimary)

            BabAuthField(
                label = "Username",
                value = username,
                onValueChange = { username = it },
                autofillType = ContentType.NewUsername,
                imeAction = ImeAction.Next,
                onImeAction = { focusManager.moveFocus(FocusDirection.Down) },
            )

            BabAuthField(
                label = "Password",
                value = password,
                onValueChange = { password = it },
                isPassword = true,
                showPassword = showPassword,
                onTogglePassword = { showPassword = !showPassword },
                autofillType = ContentType.NewPassword,
                imeAction = ImeAction.Next,
                onImeAction = { focusManager.moveFocus(FocusDirection.Down) },
            )
            if (pwTooShort) {
                Text("Use at least 8 characters.", color = BabPalette.DangerText, fontSize = 12.sp)
            } else if (pwTooLong) {
                Text("Password must be 100 characters or fewer.", color = BabPalette.DangerText, fontSize = 12.sp)
            }

            BabAuthField(
                label = "Confirm Password",
                value = confirm,
                onValueChange = { confirm = it },
                isPassword = true,
                showPassword = showPassword,
                onTogglePassword = { showPassword = !showPassword },
                autofillType = ContentType.NewPassword,
                imeAction = ImeAction.Go,
                onImeAction = { if (canSubmit) onRegister(username, password) },
            )
            if (mismatch) {
                Text("Passwords do not match.", color = BabPalette.DangerText, fontSize = 12.sp)
            }

            if (!auth.errorMessage.isNullOrBlank()) {
                Text(auth.errorMessage, color = BabPalette.DangerText, fontSize = 13.sp)
            }

            Button(
                enabled = canSubmit,
                onClick = { onRegister(username, password) },
                colors = ButtonDefaults.buttonColors(
                    containerColor = BabPalette.Primary,
                    contentColor = BabPalette.TextOnPrimary,
                ),
                shape = RoundedCornerShape(BabRadius.md),
                modifier = Modifier.fillMaxWidth().heightIn(min = 48.dp),
            ) {
                if (auth.isLoading) {
                    CircularProgressIndicator(strokeWidth = 2.dp, color = BabPalette.TextOnPrimary, modifier = Modifier.size(18.dp))
                } else {
                    Text("Register", fontWeight = FontWeight.Bold, fontSize = 16.sp)
                }
            }

            Column(horizontalAlignment = Alignment.CenterHorizontally, modifier = Modifier.fillMaxWidth()) {
                Text(
                    text = "By creating an account you agree to the",
                    color = BabPalette.TextDim,
                    fontSize = 12.sp,
                    textAlign = TextAlign.Center,
                )
                Text(
                    text = "Terms of Use — zero tolerance for abusive content.",
                    color = BabPalette.TeamA,
                    fontSize = 12.sp,
                    textDecoration = TextDecoration.Underline,
                    textAlign = TextAlign.Center,
                    modifier = Modifier.clickable {
                        runCatching {
                            context.startActivity(Intent(Intent.ACTION_VIEW, Uri.parse("https://babonline.io/terms")))
                        }
                    },
                )
            }

            TextButton(
                onClick = onBackToSignIn,
                modifier = Modifier.fillMaxWidth().heightIn(min = 44.dp),
            ) {
                Text("Back to Sign In", color = BabPalette.TextSecondary)
            }
        }
    }
}

internal fun passwordKeyboardOptions(imeAction: ImeAction = ImeAction.Done): KeyboardOptions = KeyboardOptions(
    keyboardType = KeyboardType.Password,
    autoCorrectEnabled = false,
    imeAction = imeAction,
)

@Composable
private fun BabAuthField(
    label: String,
    value: String,
    onValueChange: (String) -> Unit,
    isPassword: Boolean = false,
    showPassword: Boolean = false,
    onTogglePassword: (() -> Unit)? = null,
    autofillType: ContentType? = null,
    imeAction: ImeAction = ImeAction.Next,
    onImeAction: () -> Unit = {},
) {
    Column(verticalArrangement = Arrangement.spacedBy(4.dp)) {
        Text(label, color = BabPalette.TextSecondary, fontSize = 14.sp, fontWeight = FontWeight.Medium)
        OutlinedTextField(
            value = value,
            onValueChange = onValueChange,
            singleLine = true,
            visualTransformation = if (isPassword && !showPassword) PasswordVisualTransformation() else VisualTransformation.None,
            trailingIcon = if (isPassword && onTogglePassword != null) {
                {
                    IconButton(onClick = onTogglePassword) {
                        Icon(
                            imageVector = if (showPassword) Icons.Default.VisibilityOff else Icons.Default.Visibility,
                            contentDescription = if (showPassword) "Hide password" else "Show password",
                            tint = BabPalette.TextDim,
                        )
                    }
                }
            } else null,
            keyboardOptions = if (isPassword) {
                passwordKeyboardOptions(imeAction)
            } else {
                KeyboardOptions(
                    keyboardType = KeyboardType.Text,
                    autoCorrectEnabled = false,
                    imeAction = imeAction,
                )
            },
            keyboardActions = KeyboardActions(
                onNext = { onImeAction() },
                onGo = { onImeAction() },
                onDone = { onImeAction() },
            ),
            colors = OutlinedTextFieldDefaults.colors(
                focusedContainerColor = BabPalette.Surface0,
                unfocusedContainerColor = BabPalette.Surface0,
                focusedBorderColor = BabPalette.TeamA,
                unfocusedBorderColor = BabPalette.LineStrong,
                focusedTextColor = BabPalette.TextPrimary,
                unfocusedTextColor = BabPalette.TextPrimary,
            ),
            shape = RoundedCornerShape(BabRadius.sm),
            modifier = Modifier
                .fillMaxWidth()
                .then(if (autofillType != null) Modifier.semantics { contentType = autofillType } else Modifier),
        )
    }
}
