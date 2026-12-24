package com.morphdev.nui

import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.layout.widthIn
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.rounded.Close
import androidx.compose.material.icons.rounded.FastForward
import androidx.compose.material.icons.rounded.FastRewind
import androidx.compose.material.icons.rounded.Pause
import androidx.compose.material.icons.rounded.PlayArrow
import androidx.compose.material3.CircularProgressIndicator
import androidx.compose.material3.Icon
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.SpanStyle
import androidx.compose.ui.text.buildAnnotatedString
import androidx.compose.ui.text.font.FontFamily
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.text.withStyle
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import com.morphdev.nui.ui.LocalNuiColors
import com.morphdev.nui.ui.nuiGlass
import com.morphdev.nui.voice.VoiceController
import com.morphdev.nui.ui.nuiPointer

/**
 * Floating glass capsule shown while a reply is being read aloud, mirroring
 * Apple's `ReadAloudBanner`: neutral voice orb, title + source, server-voice
 * progress and seek controls, pause/resume where the engine supports it, and a
 * stop control.
 */
@Composable
internal fun ReadAloudBanner(
    voice: VoiceController,
    modifier: Modifier = Modifier,
) {
    val colors = LocalNuiColors.current
    val capsule = RoundedCornerShape(999.dp)
    Box(
        modifier = modifier
            .fillMaxWidth()
            .padding(horizontal = 16.dp)
            .widthIn(max = 620.dp)
            .nuiGlass(capsule, shadowElevation = 16.dp)
            .testTag("readAloud.banner")
            .semantics { contentDescription = "Reading aloud" },
    ) {
        Row(
            modifier = Modifier
                .fillMaxWidth()
                .padding(start = 9.dp, end = 8.dp, top = 8.dp, bottom = 8.dp),
            verticalAlignment = Alignment.CenterVertically,
            horizontalArrangement = Arrangement.spacedBy(9.dp),
        ) {
            VoiceOrb(paused = voice.isReadAloudPaused)

            Column(
                modifier = Modifier.weight(1f),
                verticalArrangement = Arrangement.spacedBy(3.dp),
            ) {
                TitleLine(voice)
                if (voice.isReadAloudServerBacked) {
                    ProgressLine(voice)
                }
            }

            Controls(voice)
        }
    }
}

@Composable
private fun VoiceOrb(paused: Boolean) {
    val colors = LocalNuiColors.current
    Box(
        modifier = Modifier
            .size(34.dp)
            .clip(CircleShape)
            .background(colors.text.copy(alpha = 0.07f))
            .border(0.75.dp, colors.border, CircleShape),
        contentAlignment = Alignment.Center,
    ) {
        Row(
            verticalAlignment = Alignment.CenterVertically,
            horizontalArrangement = Arrangement.spacedBy(2.dp),
            modifier = Modifier.then(
                if (paused) Modifier.background(Color.Transparent) else Modifier,
            ),
        ) {
            listOf(5, 10, 15, 8, 11).forEach { height ->
                Box(
                    modifier = Modifier
                        .width(2.dp)
                        .height(height.dp)
                        .clip(RoundedCornerShape(1.dp))
                        .background(colors.textMuted.copy(alpha = if (paused) 0.72f else 1f)),
                )
            }
        }
    }
}

@Composable
private fun TitleLine(voice: VoiceController) {
    val colors = LocalNuiColors.current
    val title = voice.readingTitle
    val text = buildAnnotatedString {
        if (!title.isNullOrBlank()) {
            withStyle(SpanStyle(color = colors.textMuted)) { append("Reading ") }
            append(title)
        } else {
            append("Reading aloud")
        }
    }
    Row(
        modifier = Modifier.fillMaxWidth(),
        verticalAlignment = Alignment.CenterVertically,
        horizontalArrangement = Arrangement.spacedBy(5.dp),
    ) {
        Text(
            text = text,
            fontSize = 12.5.sp,
            fontWeight = FontWeight.SemiBold,
            color = colors.text,
            maxLines = 1,
            overflow = TextOverflow.Ellipsis,
            modifier = Modifier.weight(1f, fill = false),
        )
        Spacer(Modifier.width(0.dp))
        Text(
            text = voice.readAloudSourceLabel,
            fontSize = 10.sp,
            color = colors.textFaint,
            maxLines = 1,
        )
    }
}

@Composable
private fun ProgressLine(voice: VoiceController) {
    val colors = LocalNuiColors.current
    val duration = voice.readAloudDurationMs
    val progress = if (duration > 0L) {
        (voice.readAloudPositionMs.toFloat() / duration.toFloat()).coerceIn(0f, 1f)
    } else {
        0f
    }
    Row(
        modifier = Modifier.fillMaxWidth(),
        verticalAlignment = Alignment.CenterVertically,
        horizontalArrangement = Arrangement.spacedBy(6.dp),
    ) {
        Text(
            text = clock(voice.readAloudPositionMs),
            fontSize = 10.sp,
            fontFamily = FontFamily.Monospace,
            fontWeight = FontWeight.Medium,
            color = colors.textFaint,
        )
        Box(
            modifier = Modifier
                .weight(1f)
                .height(2.5.dp)
                .clip(RoundedCornerShape(999.dp))
                .background(colors.text.copy(alpha = 0.12f)),
        ) {
            Box(
                modifier = Modifier
                    .fillMaxWidth(progress)
                    .height(2.5.dp)
                    .clip(RoundedCornerShape(999.dp))
                    .background(colors.accent),
            )
        }
        Text(
            text = clock(duration),
            fontSize = 10.sp,
            fontFamily = FontFamily.Monospace,
            fontWeight = FontWeight.Medium,
            color = colors.textFaint,
        )
    }
}

@Composable
private fun Controls(voice: VoiceController) {
    val colors = LocalNuiColors.current
    Row(
        verticalAlignment = Alignment.CenterVertically,
        horizontalArrangement = Arrangement.spacedBy(4.dp),
    ) {
        if (voice.isReadAloudPreparing) {
            Box(
                modifier = Modifier.size(34.dp),
                contentAlignment = Alignment.Center,
            ) {
                CircularProgressIndicator(
                    modifier = Modifier.size(18.dp),
                    strokeWidth = 2.dp,
                    color = colors.accent,
                )
            }
        } else {
            if (voice.canSeekReadAloud) {
                SmallBannerIcon(
                    icon = Icons.Rounded.FastRewind,
                    label = "Back 15 seconds",
                    onClick = { voice.seekReadAloud(-15_000L) },
                )
            }
            if (voice.canPauseReadAloud) {
                val paused = voice.isReadAloudPaused
                Box(
                    modifier = Modifier
                        .size(34.dp)
                        .clip(CircleShape)
                        .background(colors.accent.copy(alpha = 0.16f))
                        .border(0.75.dp, colors.accent.copy(alpha = 0.32f), CircleShape)
                        .nuiPointer().clickable(role = Role.Button) {
                            if (paused) voice.resumeReadAloud() else voice.pauseReadAloud()
                        }
                        .semantics {
                            contentDescription = if (paused) {
                                "Resume reading"
                            } else {
                                "Pause reading"
                            }
                        }
                        .testTag("readAloud.pause"),
                    contentAlignment = Alignment.Center,
                ) {
                    Icon(
                        imageVector = if (paused) Icons.Rounded.PlayArrow else Icons.Rounded.Pause,
                        contentDescription = null,
                        modifier = Modifier.size(15.dp),
                        tint = colors.accentText,
                    )
                }
            }
            if (voice.canSeekReadAloud) {
                SmallBannerIcon(
                    icon = Icons.Rounded.FastForward,
                    label = "Forward 15 seconds",
                    onClick = { voice.seekReadAloud(15_000L) },
                )
            }
        }
        StopBannerButton(onClick = voice::stopSpeaking)
    }
}

@Composable
private fun SmallBannerIcon(
    icon: androidx.compose.ui.graphics.vector.ImageVector,
    label: String,
    onClick: () -> Unit,
) {
    val colors = LocalNuiColors.current
    Box(
        modifier = Modifier
            .size(29.dp)
            .clip(CircleShape)
            .background(colors.text.copy(alpha = 0.055f))
            .border(0.75.dp, colors.border, CircleShape)
            .nuiPointer().clickable(role = Role.Button, onClick = onClick)
            .semantics { contentDescription = label },
        contentAlignment = Alignment.Center,
    ) {
        Icon(
            imageVector = icon,
            contentDescription = null,
            modifier = Modifier.size(13.dp),
            tint = colors.textMuted,
        )
    }
}

@Composable
private fun StopBannerButton(onClick: () -> Unit) {
    val colors = LocalNuiColors.current
    Box(
        modifier = Modifier
            .size(29.dp)
            .clip(CircleShape)
            .nuiPointer().clickable(role = Role.Button, onClick = onClick)
            .semantics { contentDescription = "Stop reading" }
            .testTag("readAloud.stop"),
        contentAlignment = Alignment.Center,
    ) {
        Icon(
            imageVector = Icons.Rounded.Close,
            contentDescription = null,
            modifier = Modifier.size(15.dp),
            tint = colors.textMuted,
        )
    }
}

private fun clock(millis: Long): String {
    val totalSeconds = (millis / 1000L).coerceAtLeast(0L)
    return "%d:%02d".format(totalSeconds / 60L, totalSeconds % 60L)
}
