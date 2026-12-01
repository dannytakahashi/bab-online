package com.babonline.android.theme

import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Shapes
import androidx.compose.material3.Typography
import androidx.compose.material3.darkColorScheme
import androidx.compose.runtime.Composable
import androidx.compose.runtime.CompositionLocalProvider
import androidx.compose.runtime.Immutable
import androidx.compose.runtime.staticCompositionLocalOf
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.text.TextStyle
import androidx.compose.ui.text.font.FontWeight
import com.babonline.android.model.GameMode
import com.babonline.android.model.Suit
import kotlin.math.abs

@Immutable
data class BabExtendedColors(
    val feltEdge: Color = BabPalette.FeltEdge,
    val feltDeep: Color = BabPalette.FeltDeep,
    val feltBase: Color = BabPalette.FeltBase,
    val feltLight: Color = BabPalette.FeltLight,
    val feltRail: Color = BabPalette.FeltRail,
    val feltRailHighlight: Color = BabPalette.FeltRailHighlight,
    val surface0: Color = BabPalette.Surface0,
    val surface1: Color = BabPalette.Surface1,
    val surface2: Color = BabPalette.Surface2,
    val surface3: Color = BabPalette.Surface3,
    val lineSubtle: Color = BabPalette.LineSubtle,
    val lineStrong: Color = BabPalette.LineStrong,
    val textPrimary: Color = BabPalette.TextPrimary,
    val textSecondary: Color = BabPalette.TextSecondary,
    val textDim: Color = BabPalette.TextDim,
    val textOnLight: Color = BabPalette.TextOnLight,
    val textOnPrimary: Color = BabPalette.TextOnPrimary,
    val teamA: Color = BabPalette.TeamA,
    val teamB: Color = BabPalette.TeamB,
    val gold: Color = BabPalette.Gold,
    val primary: Color = BabPalette.Primary,
    val primaryHover: Color = BabPalette.PrimaryHover,
    val dangerText: Color = BabPalette.DangerText,
    val dangerSolid: Color = BabPalette.DangerSolid,
    val dangerSolidHover: Color = BabPalette.DangerSolidHover,
    val success: Color = BabPalette.Success,
    val warning: Color = BabPalette.Warning,
    val scrim: Color = BabPalette.Scrim,
    val medalSilver: Color = BabPalette.MedalSilver,
    val medalBronze: Color = BabPalette.MedalBronze,
)

val LocalBabColors = staticCompositionLocalOf { BabExtendedColors() }

private val BabDarkColorScheme = darkColorScheme(
    primary = BabPalette.Primary,
    onPrimary = BabPalette.TextOnPrimary,
    primaryContainer = BabPalette.FeltLight,
    onPrimaryContainer = BabPalette.TextPrimary,
    secondary = BabPalette.TeamA,
    onSecondary = BabPalette.TextOnLight,
    secondaryContainer = BabPalette.Surface2,
    onSecondaryContainer = BabPalette.TextPrimary,
    tertiary = BabPalette.Gold,
    onTertiary = BabPalette.TextOnLight,
    tertiaryContainer = BabPalette.Surface2,
    onTertiaryContainer = BabPalette.Gold,
    background = BabPalette.Surface0,
    onBackground = BabPalette.TextPrimary,
    surface = BabPalette.Surface1,
    onSurface = BabPalette.TextPrimary,
    surfaceVariant = BabPalette.Surface2,
    onSurfaceVariant = BabPalette.TextSecondary,
    surfaceContainerLowest = BabPalette.Surface0,
    surfaceContainerLow = BabPalette.Surface1,
    surfaceContainer = BabPalette.Surface1,
    surfaceContainerHigh = BabPalette.Surface2,
    surfaceContainerHighest = BabPalette.Surface3,
    outline = BabPalette.LineStrong,
    outlineVariant = BabPalette.LineSubtle,
    error = BabPalette.DangerText,
    onError = BabPalette.TextOnLight,
    errorContainer = BabPalette.DangerSolid,
    onErrorContainer = BabPalette.TextPrimary,
    scrim = BabPalette.Scrim,
)

private val BabTypography = Typography(
    displaySmall = TextStyle(fontSize = BabTypeSize.xxl, fontWeight = FontWeight.Bold),
    headlineMedium = TextStyle(fontSize = BabTypeSize.xl, fontWeight = FontWeight.Bold),
    headlineSmall = TextStyle(fontSize = BabTypeSize.lg, fontWeight = FontWeight.SemiBold),
    titleLarge = TextStyle(fontSize = BabTypeSize.lg, fontWeight = FontWeight.SemiBold),
    titleMedium = TextStyle(fontSize = BabTypeSize.md, fontWeight = FontWeight.SemiBold),
    titleSmall = TextStyle(fontSize = BabTypeSize.sm, fontWeight = FontWeight.SemiBold),
    bodyLarge = TextStyle(fontSize = BabTypeSize.md, fontWeight = FontWeight.Normal),
    bodyMedium = TextStyle(fontSize = BabTypeSize.sm, fontWeight = FontWeight.Normal),
    bodySmall = TextStyle(fontSize = BabTypeSize.xs, fontWeight = FontWeight.Normal),
    labelLarge = TextStyle(fontSize = BabTypeSize.md, fontWeight = FontWeight.SemiBold),
    labelMedium = TextStyle(fontSize = BabTypeSize.sm, fontWeight = FontWeight.Medium),
    labelSmall = TextStyle(fontSize = BabTypeSize.xs, fontWeight = FontWeight.Medium),
)

private val BabShapes = Shapes(
    extraSmall = RoundedCornerShape(BabRadius.sm),
    small = RoundedCornerShape(BabRadius.sm),
    medium = RoundedCornerShape(BabRadius.md),
    large = RoundedCornerShape(BabRadius.lg),
    extraLarge = RoundedCornerShape(BabRadius.lg),
)

@Composable
fun BabTheme(content: @Composable () -> Unit) {
    CompositionLocalProvider(LocalBabColors provides BabExtendedColors()) {
        MaterialTheme(
            colorScheme = BabDarkColorScheme,
            typography = BabTypography,
            shapes = BabShapes,
            content = content,
        )
    }
}

object BabThemeAccess {
    val colors: BabExtendedColors
        @Composable get() = LocalBabColors.current
}

fun suitColorOnDark(suit: Suit): Color = when (suit) {
    Suit.SPADES -> BabPalette.TextPrimary
    Suit.HEARTS -> BabPalette.DangerText
    Suit.DIAMONDS -> BabPalette.CardBlueOnDark
    Suit.CLUBS -> BabPalette.CardGreenOnDark
    Suit.JOKER -> BabPalette.Gold
}

fun seatAccentColor(position: Int, mode: GameMode): Color = when (mode) {
    GameMode.GYB -> when (position) {
        1 -> BabPalette.TeamA
        2 -> BabPalette.TeamB
        3 -> BabPalette.Gold
        else -> BabPalette.TextSecondary
    }
    GameMode.CLASSIC -> if (position == 1 || position == 3) BabPalette.TeamA else BabPalette.TeamB
}

private val ChatHuePalette = listOf(
    Color(0xFF7CC4FA),
    Color(0xFFF6A58A),
    Color(0xFF7AE5A6),
    Color(0xFFF5D06F),
    Color(0xFFC4A7FF),
    Color(0xFF6DE2DC),
    Color(0xFFFF9EC6),
    Color(0xFFB5E36E),
)

fun usernameChatColor(username: String): Color {
    var hash = 0
    for (ch in username.lowercase()) {
        hash = (hash * 31 + ch.code)
    }
    return ChatHuePalette[abs(hash) % ChatHuePalette.size]
}
