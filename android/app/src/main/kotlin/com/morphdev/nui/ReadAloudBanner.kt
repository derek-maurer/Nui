package com.morphdev.nui

import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.rounded.Close
import androidx.compose.material.icons.rounded.Pause
import androidx.compose.material.icons.rounded.PlayArrow
import androidx.compose.material3.Icon
import androidx.compose.runtime.Composable
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.vector.ImageVector
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.unit.dp
import com.morphdev.nui.ui.LocalNuiColors
import com.morphdev.nui.ui.nuiGlass
import com.morphdev.nui.ui.nuiPointer
import com.morphdev.nui.voice.VoiceController

/**
 * Compact floating playback controls for manual read-aloud and dictation
 * auto-speak, placed at the composer's leading corner (mirrors Apple's
 * `ReadAloudFloatingControls`).
 */
@Composable
internal fun ReadAloudFloatingControls(
    voice: VoiceController,
    modifier: Modifier = Modifier,
) {
    Row(
        modifier = modifier,
        verticalAlignment = Alignment.CenterVertically,
        horizontalArrangement = Arrangement.spacedBy(2.dp),
    ) {
        if (voice.canPauseReadAloud) {
            FloatingPlaybackButton(
                icon = if (voice.isReadAloudPaused) Icons.Rounded.PlayArrow else Icons.Rounded.Pause,
                label = if (voice.isReadAloudPaused) "Resume reading" else "Pause reading",
                testTag = "readAloud.pause",
                onClick = {
                    if (voice.isReadAloudPaused) voice.resumeReadAloud() else voice.pauseReadAloud()
                },
            )
        }
        FloatingPlaybackButton(
            icon = Icons.Rounded.Close,
            label = "Stop reading",
            testTag = "readAloud.stop",
            onClick = voice::stopSpeaking,
        )
    }
}

@Composable
private fun FloatingPlaybackButton(
    icon: ImageVector,
    label: String,
    testTag: String,
    onClick: () -> Unit,
) {
    val colors = LocalNuiColors.current
    Box(
        modifier = Modifier
            .size(44.dp)
            .nuiPointer()
            .clickable(role = Role.Button, onClick = onClick)
            .semantics { contentDescription = label }
            .testTag(testTag),
        contentAlignment = Alignment.Center,
    ) {
        Box(
            modifier = Modifier
                .size(36.dp)
                .nuiGlass(CircleShape, shadowElevation = 10.dp),
            contentAlignment = Alignment.Center,
        ) {
            Icon(
                imageVector = icon,
                contentDescription = null,
                modifier = Modifier.size(16.dp),
                tint = colors.text,
            )
        }
    }
}
