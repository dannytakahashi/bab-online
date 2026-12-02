package com.babonline.android.theme

import androidx.compose.animation.core.CubicBezierEasing
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp

/**
 * BAB Online design tokens mirrored from `client/tokens/tokens.json`.
 */
object BabPalette {
    // Felt
    val FeltEdge = Color(0xFF071D15)
    val FeltDeep = Color(0xFF0B2E22)
    val FeltBase = Color(0xFF0F3D2E)
    val FeltLight = Color(0xFF145A41)
    val FeltRail = Color(0xFF082419)
    val FeltRailHighlight = Color(0xFF1F6E51)

    // Surfaces
    val Surface0 = Color(0xFF0C1411)
    val Surface1 = Color(0xFF131D19)
    val Surface2 = Color(0xFF1B2722)
    val Surface3 = Color(0xFF25342D)

    // Lines
    val LineSubtle = Color(0x1FFFFFFF)
    val LineStrong = Color(0x38FFFFFF)

    // Text
    val TextPrimary = Color(0xFFF4F7F5)
    val TextSecondary = Color(0xFFC3CFCA)
    val TextDim = Color(0xFF93A39C)
    val TextOnLight = Color(0xFF0C1411)
    val TextOnPrimary = Color(0xFF04230F)

    // Teams & Seats
    val TeamA = Color(0xFF5AA9FF)
    val TeamB = Color(0xFFFF7F6E)
    val Gold = Color(0xFFF2C14E)

    // Semantic
    val Primary = Color(0xFF3CCF84)
    val PrimaryHover = Color(0xFF5BDC99)
    val DangerText = Color(0xFFFF7B72)
    val DangerSolid = Color(0xFFC4302B)
    val DangerSolidHover = Color(0xFFA8261F)
    val Success = Color(0xFF4ADE80)
    val Warning = Color(0xFFF5B041)
    val Scrim = Color(0xB8000000)

    // Medals
    val MedalSilver = Color(0xFFC0C7C4)
    val MedalBronze = Color(0xFFCD8034)

    // Card palette (4-color deck)
    val CardFace = Color(0xFFFFFFFF)
    val CardBorder = Color(0xFFB3B3B3)
    val CardRed = Color(0xFFD91A1A)
    val CardBlack = Color(0xFF1A1A1A)
    val CardBlue = Color(0xFF1F5BD8)
    val CardGreen = Color(0xFF0F7A33)
    val CardBlueOnDark = Color(0xFF8EA2FF)
    val CardGreenOnDark = Color(0xFF5FCF86)
    val CardJoker = Color(0xFF800080)
    val CardBack = Color(0xFF1A4D26)
    val CardBackBorder = Color(0xFF33803F)
    val CardBackInner = Color(0xFF266633)
    val CardBackDiamond = Color(0xFF408C4D)
    val CardBackDiamondStroke = Color(0xFF4DA659)
    val CardBackRed = Color(0xFFB22222)
    val CardBackBlue = Color(0xFF1F4E9B)
    val CardBackPaper = Color(0xFFFFFDF8)
    val CardDimTint = Color(0xFF999999)
    val CardShadow = Color(0x73000000)

    // Logo plaque
    val PlaquePaper = Color(0xFFF5EFE0)
    val PlaqueEdge = Color(0xFFE9DFC9)
    val PlaqueRule = Color(0xFFC5A04D)
}

object BabSpace {
    val s1 = 4.dp
    val s2 = 8.dp
    val s3 = 12.dp
    val s4 = 16.dp
    val s5 = 20.dp
    val s6 = 24.dp
    val s8 = 32.dp
    val s10 = 40.dp
    val s12 = 48.dp
    val hitTarget = 48.dp
}

object BabRadius {
    val sm = 6.dp
    val md = 10.dp
    val lg = 16.dp
    val pill = 999.dp
}

object BabTypeSize {
    val xs = 12.sp
    val sm = 14.sp
    val md = 16.sp
    val lg = 20.sp
    val xl = 24.sp
    val xxl = 32.sp
    val display = 48.sp
}

object BabMotion {
    const val FAST_MS = 120
    const val BASE_MS = 200
    const val SLOW_MS = 350
    const val DEAL_STAGGER_MS = 35
    const val GLOW_PERIOD_MS = 1600
    val EmphasizedEasing = CubicBezierEasing(0.2f, 0.8f, 0.2f, 1.0f)
    val StandardEasing = CubicBezierEasing(0.4f, 0.0f, 0.2f, 1.0f)
}
