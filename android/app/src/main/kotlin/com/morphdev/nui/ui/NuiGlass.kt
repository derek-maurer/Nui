package com.morphdev.nui.ui

import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.runtime.Composable
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.draw.shadow
import androidx.compose.ui.graphics.Brush
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.Shape
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.dp

/**
 * Compose counterpart of the Apple Liquid Glass surfaces: a soft translucent
 * fill, a top-lit hairline and a gentle shadow. Compose has no backdrop glass
 * material, so this approximates the look without blurring content behind it.
 */
@Composable
fun Modifier.nuiGlass(
    shape: Shape,
    accentTint: Boolean = false,
    shadowElevation: Dp = 10.dp,
    opaque: Boolean = false,
): Modifier {
    val colors = LocalNuiColors.current
    val base = if (accentTint) colors.accent else colors.surface
    val topAlpha: Float
    val bottomAlpha: Float
    if (opaque) {
        topAlpha = if (accentTint) 0.98f else 0.97f
        bottomAlpha = if (accentTint) 0.95f else 0.94f
    } else {
        topAlpha = if (accentTint) 0.94f else 0.88f
        bottomAlpha = if (accentTint) 0.80f else 0.70f
    }
    val fill = Brush.verticalGradient(
        listOf(
            base.copy(alpha = topAlpha),
            base.copy(alpha = bottomAlpha),
        ),
    )
    val edge = Brush.verticalGradient(
        listOf(
            Color.White.copy(alpha = if (accentTint) 0.30f else 0.18f),
            colors.borderStrong,
        ),
    )
    return this
        .shadow(
            elevation = shadowElevation,
            shape = shape,
            ambientColor = Color.Black.copy(alpha = 0.22f),
            spotColor = Color.Black.copy(alpha = 0.28f),
        )
        .clip(shape)
        .background(fill, shape)
        .border(0.75.dp, edge, shape)
}
