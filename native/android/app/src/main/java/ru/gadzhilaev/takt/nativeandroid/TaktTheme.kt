package ru.gadzhilaev.takt.nativeandroid

import androidx.compose.foundation.isSystemInDarkTheme
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.darkColorScheme
import androidx.compose.material3.lightColorScheme
import androidx.compose.runtime.Composable
import androidx.compose.ui.graphics.Brush
import androidx.compose.ui.graphics.Color

internal val Ink: Color @Composable get() = MaterialTheme.colorScheme.onSurface
internal val Accent: Color @Composable get() = MaterialTheme.colorScheme.primary
internal val Muted: Color @Composable get() = MaterialTheme.colorScheme.onSurfaceVariant

@Composable
internal fun taktColors() = if (isSystemInDarkTheme()) {
    darkColorScheme(
        primary = Color(0xFF97C9DC), onPrimary = Color(0xFF102E39),
        background = Color(0xFF22272E), surface = Color(0xFF353D47),
        onBackground = Color(0xFFE7EBEF), onSurface = Color(0xFFE7EBEF),
        onSurfaceVariant = Color(0xFFAEB8C3), outline = Color(0xFF556170),
        secondaryContainer = Color(0xFF244253), onSecondaryContainer = Color(0xFFB5E4F6)
    )
} else {
    lightColorScheme(
        primary = Color(0xFF315F72), background = Color(0xFFE9EDF2), surface = Color.White,
        onBackground = Color(0xFF202938), onSurface = Color(0xFF202938),
        onSurfaceVariant = Color(0xFF667485), outline = Color(0xFFDCE2E7),
        secondaryContainer = Color(0xFFE8EEF1), onSecondaryContainer = Color(0xFF202938)
    )
}

@Composable
internal fun authBackground() = Brush.verticalGradient(
    if (isSystemInDarkTheme()) listOf(Color(0xFF12151A), Color(0xFF171C22))
    else listOf(Color(0xFFE9F1F3), Color(0xFFF4F7F8), Color(0xFFE9EDF2))
)

@Composable
internal fun authPanel() = if (isSystemInDarkTheme()) Color(0xFF1A1E24) else Color.White
