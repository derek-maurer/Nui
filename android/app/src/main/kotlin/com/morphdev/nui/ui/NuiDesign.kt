package com.morphdev.nui.ui

import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.BoxScope
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.widthIn
import androidx.compose.material3.SwitchColors
import androidx.compose.material3.SwitchDefaults
import androidx.compose.runtime.Composable
import androidx.compose.runtime.Immutable
import androidx.compose.runtime.staticCompositionLocalOf
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.input.pointer.PointerIcon
import androidx.compose.ui.input.pointer.pointerHoverIcon
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.dp

/**
 * The RN/Electron palette shared with the Apple client. Keep these values in
 * step with `apple/App/DesignSystem/NuiColors.swift`.
 */
@Immutable
data class NuiPalette(
    val background: Color,
    val surface: Color,
    val surfaceMuted: Color,
    val surfaceStrong: Color,
    val text: Color,
    val textMuted: Color,
    val textFaint: Color,
    val border: Color,
    val borderStrong: Color,
    val drawerBackground: Color,
    val accent: Color,
    val accentText: Color,
    val onAccent: Color,
    val danger: Color,
    val rowBackground: Color,
    val actionBackground: Color,
    val actionIcon: Color,
    val voiceFieldBackground: Color,
    val voiceFieldBorder: Color,
) {
    companion object {
        val Light = NuiPalette(
            background = Color(0xFFF5F4EF),
            surface = Color(0xFFFFFFFF),
            surfaceMuted = Color(0xFFECEBE5),
            surfaceStrong = Color(0xFFE0DED6),
            text = Color(0xFF1F1E1C),
            textMuted = Color(0xFF6B6A63),
            textFaint = Color(0xFF9A988F),
            border = Color(0x14000000),
            borderStrong = Color(0x24000000),
            drawerBackground = Color(0xFFF7F6F1),
            accent = Color(0xFF43CDBC),
            accentText = Color(0xFF0F766E),
            onAccent = Color.White,
            danger = Color(0xFFEF4444),
            rowBackground = Color(0xFFF5F5F5),
            actionBackground = Color(0xFF1F1E1C),
            actionIcon = Color(0xFFF5F4EF),
            voiceFieldBackground = Color(0xFFECEBE5),
            voiceFieldBorder = Color(0x24000000),
        )

        val Dark = NuiPalette(
            background = Color(0xFF1A1918),
            surface = Color(0xFF262523),
            surfaceMuted = Color(0xFF302F2C),
            surfaceStrong = Color(0xFF3B3936),
            text = Color(0xFFF5F4EF),
            textMuted = Color(0xFFB3B0A7),
            textFaint = Color(0xFF807D74),
            border = Color(0x14FFFFFF),
            borderStrong = Color(0x29FFFFFF),
            drawerBackground = Color(0xFF000000),
            accent = Color(0xFF43CDBC),
            accentText = Color(0xFF43CDBC),
            onAccent = Color.White,
            danger = Color(0xFFF87171),
            rowBackground = Color(0xFF262626),
            actionBackground = Color(0xFFF5F4EF),
            actionIcon = Color(0xFF1A1918),
            voiceFieldBackground = Color(0xFF151514),
            voiceFieldBorder = Color(0x24FFFFFF),
        )
    }
}

val LocalNuiColors = staticCompositionLocalOf { NuiPalette.Light }

object NuiSpacing {
    val xs = 4.dp
    val sm = 8.dp
    val md = 16.dp
    val lg = 24.dp
    val xl = 32.dp
}

object NuiRadius {
    val sm = 8.dp
    val md = 12.dp
    val lg = 16.dp
    val xl = 24.dp
    val pill = 999.dp
}

/** RN-style hairline: thinner than a Material divider. */
val NuiHairline = 0.5.dp

/**
 * Palette-matched switch colors. Material's dark defaults use the same
 * outline token for the unchecked thumb and track, which makes an off switch
 * look like an empty disabled pill.
 */
@Composable
fun nuiSwitchColors(): SwitchColors {
    val colors = LocalNuiColors.current
    return SwitchDefaults.colors(
        checkedThumbColor = colors.onAccent,
        checkedTrackColor = colors.accent,
        checkedBorderColor = colors.accent,
        uncheckedThumbColor = colors.textMuted,
        uncheckedTrackColor = colors.surfaceStrong,
        uncheckedBorderColor = colors.borderStrong,
        disabledCheckedThumbColor = colors.textFaint,
        disabledCheckedTrackColor = colors.accent.copy(alpha = 0.38f),
        disabledCheckedBorderColor = colors.accent.copy(alpha = 0.38f),
        disabledUncheckedThumbColor = colors.textFaint,
        disabledUncheckedTrackColor = colors.surfaceMuted,
        disabledUncheckedBorderColor = colors.borderStrong,
    )
}

/** Hand cursor over custom clickables on tablet/desktop pointer devices. */
fun Modifier.nuiPointer(): Modifier = pointerHoverIcon(PointerIcon.Hand)

/** Readable maximum width shared by phone-style screens on tablets. */
val NuiContentMaxWidth: Dp = 760.dp

/**
 * Centers single-column page content at a readable width on tablets while
 * filling the window on phones. [modifier] applies to the outer full-size box
 * (for Scaffold padding or window insets).
 */
@Composable
fun NuiCenteredContent(
    modifier: Modifier = Modifier,
    maxWidth: Dp = NuiContentMaxWidth,
    content: @Composable BoxScope.() -> Unit,
) {
    Box(
        modifier = modifier.fillMaxSize(),
        contentAlignment = Alignment.TopCenter,
    ) {
        Box(
            modifier = Modifier
                .widthIn(max = maxWidth)
                .fillMaxSize(),
            content = content,
        )
    }
}
