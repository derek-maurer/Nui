package com.morphdev.OpenNativeUI

import androidx.compose.ui.test.assertTextEquals
import androidx.compose.ui.test.junit4.createComposeRule
import androidx.compose.ui.test.onNodeWithTag
import androidx.test.ext.junit.runners.AndroidJUnit4
import com.morphdev.OpenNativeUI.ui.NuiTheme
import org.junit.Rule
import org.junit.Test
import org.junit.runner.RunWith

@RunWith(AndroidJUnit4::class)
class VoiceDockTest {
    @get:Rule
    val compose = createComposeRule()

    @Test
    fun activeDockShowsMeterMuteInterruptAndEnd() {
        compose.setContent {
            NuiTheme(darkTheme = false) {
                VoiceDock(
                    status = "Listening",
                    caption = null,
                    muted = false,
                    level = 0.5f,
                    listening = true,
                    speaking = false,
                    error = null,
                    onMute = {},
                    onInterrupt = {},
                    onRetry = {},
                    onStop = {},
                )
            }
        }
        compose.onNodeWithTag("voice.status").assertExists().assertTextEquals("Listening")
        compose.onNodeWithTag("voice.mute").assertExists()
        compose.onNodeWithTag("voice.interrupt").assertExists()
        compose.onNodeWithTag("voice.end").assertExists()
        compose.onNodeWithTag("voice.caption").assertDoesNotExist()
    }

    @Test
    fun failedDockReplacesMeterWithRetryAndShowsError() {
        compose.setContent {
            NuiTheme(darkTheme = false) {
                VoiceDock(
                    status = "Something went wrong",
                    caption = "Speech recognition failed.",
                    muted = false,
                    level = 0f,
                    listening = false,
                    speaking = false,
                    error = "Speech recognition failed.",
                    onMute = {},
                    onInterrupt = {},
                    onRetry = {},
                    onStop = {},
                )
            }
        }
        compose.onNodeWithTag("voice.status").assertExists()
        compose.onNodeWithTag("voice.caption").assertExists()
        compose.onNodeWithTag("voice.retry").assertExists()
        compose.onNodeWithTag("voice.mute").assertDoesNotExist()
        compose.onNodeWithTag("voice.interrupt").assertDoesNotExist()
        compose.onNodeWithTag("voice.end").assertExists()
    }
}
