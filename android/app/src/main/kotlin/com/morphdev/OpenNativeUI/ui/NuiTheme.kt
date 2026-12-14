package com.morphdev.OpenNativeUI.ui

import androidx.compose.foundation.isSystemInDarkTheme
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Typography
import androidx.compose.material3.darkColorScheme
import androidx.compose.material3.lightColorScheme
import androidx.compose.runtime.Composable
import androidx.compose.runtime.CompositionLocalProvider
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.text.TextStyle
import androidx.compose.ui.text.font.FontFamily
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.sp

private val Teal = Color(0xFF43CDBC)
private val TealDarkText = Color(0xFF0F766E)

private val LightColors = lightColorScheme(
    primary = Teal,
    onPrimary = Color.White,
    primaryContainer = Color(0xFFD8F5F0),
    onPrimaryContainer = Color(0xFF0F3D38),
    secondary = TealDarkText,
    onSecondary = Color.White,
    secondaryContainer = Color(0xFFECEBE5),
    onSecondaryContainer = Color(0xFF1F1E1C),
    tertiary = TealDarkText,
    onTertiary = Color.White,
    tertiaryContainer = Color(0xFFD8F5F0),
    onTertiaryContainer = Color(0xFF0F3D38),
    background = Color(0xFFF5F4EF),
    onBackground = Color(0xFF1F1E1C),
    surface = Color(0xFFFFFFFF),
    onSurface = Color(0xFF1F1E1C),
    surfaceVariant = Color(0xFFECEBE5),
    onSurfaceVariant = Color(0xFF6B6A63),
    surfaceTint = Teal,
    surfaceBright = Color(0xFFFFFFFF),
    surfaceDim = Color(0xFFF5F4EF),
    surfaceContainerLowest = Color(0xFFFFFFFF),
    surfaceContainerLow = Color(0xFFF5F4EF),
    surfaceContainer = Color(0xFFFFFFFF),
    surfaceContainerHigh = Color(0xFFF5F4EF),
    surfaceContainerHighest = Color(0xFFECEBE5),
    inverseSurface = Color(0xFF1F1E1C),
    inverseOnSurface = Color(0xFFF5F4EF),
    outline = Color(0xFFD8D6CE),
    outlineVariant = Color(0xFFE0DED6),
    error = Color(0xFFEF4444),
    onError = Color.White,
)

private val DarkColors = darkColorScheme(
    primary = Teal,
    onPrimary = Color(0xFF062B27),
    primaryContainer = Color(0xFF134E48),
    onPrimaryContainer = Color(0xFFCFFAF2),
    secondary = Teal,
    onSecondary = Color(0xFF062B27),
    secondaryContainer = Color(0xFF302F2C),
    onSecondaryContainer = Color(0xFFF5F4EF),
    tertiary = Teal,
    onTertiary = Color(0xFF062B27),
    tertiaryContainer = Color(0xFF134E48),
    onTertiaryContainer = Color(0xFFCFFAF2),
    background = Color(0xFF1A1918),
    onBackground = Color(0xFFF5F4EF),
    surface = Color(0xFF262523),
    onSurface = Color(0xFFF5F4EF),
    surfaceVariant = Color(0xFF302F2C),
    onSurfaceVariant = Color(0xFFB3B0A7),
    surfaceTint = Teal,
    surfaceBright = Color(0xFF302F2C),
    surfaceDim = Color(0xFF1A1918),
    surfaceContainerLowest = Color(0xFF141312),
    surfaceContainerLow = Color(0xFF262523),
    surfaceContainer = Color(0xFF262523),
    surfaceContainerHigh = Color(0xFF302F2C),
    surfaceContainerHighest = Color(0xFF3B3936),
    inverseSurface = Color(0xFFF5F4EF),
    inverseOnSurface = Color(0xFF1A1918),
    outline = Color(0xFF3B3936),
    outlineVariant = Color(0xFF4A4843),
    error = Color(0xFFF87171),
    onError = Color(0xFF1A1918),
)

private val Display = FontFamily.SansSerif

private val NuiTypography = Typography(
    displayLarge = TextStyle(
        fontFamily = Display,
        fontWeight = FontWeight.Normal,
        fontSize = 56.sp,
        lineHeight = 60.sp,
    ),
    displaySmall = TextStyle(
        fontFamily = Display,
        fontWeight = FontWeight.Normal,
        fontSize = 40.sp,
        lineHeight = 44.sp,
    ),
    headlineMedium = TextStyle(
        fontFamily = Display,
        fontWeight = FontWeight.Normal,
        fontSize = 30.sp,
        lineHeight = 34.sp,
    ),
    titleLarge = TextStyle(
        fontFamily = Display,
        fontWeight = FontWeight.Normal,
        fontSize = 22.sp,
        lineHeight = 26.sp,
    ),
    titleMedium = TextStyle(
        fontWeight = FontWeight.SemiBold,
        fontSize = 16.sp,
        lineHeight = 20.sp,
    ),
    bodyLarge = TextStyle(fontSize = 16.sp, lineHeight = 23.sp),
    bodyMedium = TextStyle(fontSize = 14.sp, lineHeight = 20.sp),
    labelLarge = TextStyle(fontWeight = FontWeight.Medium, fontSize = 14.sp),
)

@Composable
fun NuiTheme(
    darkTheme: Boolean = isSystemInDarkTheme(),
    content: @Composable () -> Unit,
) {
    CompositionLocalProvider(
        LocalNuiColors provides if (darkTheme) NuiPalette.Dark else NuiPalette.Light,
    ) {
        MaterialTheme(
            colorScheme = if (darkTheme) DarkColors else LightColors,
            typography = NuiTypography,
            content = content,
        )
    }
}
