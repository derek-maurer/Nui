package com.morphdev.OpenNativeUI

import android.content.ClipData
import android.content.ClipboardManager
import android.content.Context
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.text.BasicTextField
import androidx.compose.material3.MaterialTheme
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.setValue
import androidx.compose.ui.Modifier
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.test.junit4.createComposeRule
import androidx.compose.ui.test.longClick
import androidx.compose.ui.test.onNodeWithTag
import androidx.compose.ui.test.performClick
import androidx.compose.ui.test.performTouchInput
import androidx.core.content.FileProvider
import androidx.test.core.app.ApplicationProvider
import androidx.test.espresso.Espresso.onView
import androidx.test.espresso.action.ViewActions.click
import androidx.test.espresso.matcher.RootMatchers.isPlatformPopup
import androidx.test.espresso.matcher.ViewMatchers.withText
import androidx.test.ext.junit.runners.AndroidJUnit4
import com.morphdev.OpenNativeUI.core.backends.openwebui.ChatAttachment
import org.junit.Assert.assertEquals
import org.junit.Rule
import org.junit.Test
import org.junit.runner.RunWith
import java.io.File
import java.util.concurrent.atomic.AtomicReference

@RunWith(AndroidJUnit4::class)
class ComposerPasteMenuTest {
    @get:Rule
    val compose = createComposeRule()

    @Test
    fun contextMenuPastesClipboardFilesAsAttachments() {
        val context = ApplicationProvider.getApplicationContext<Context>()
        val directory = File(context.cacheDir, "attachments").apply { mkdirs() }
        val file = File(directory, "menu-note.txt").apply {
            writeText("menu text")
        }
        val clip = ClipData.newRawUri(
            "menu-note.txt",
            FileProvider.getUriForFile(
                context,
                "${context.packageName}.fileprovider",
                file,
            ),
        )
        context.getSystemService(ClipboardManager::class.java)
            .setPrimaryClip(clip)
        val attached = AtomicReference<ChatAttachment?>()

        compose.setContent {
            MaterialTheme {
                var text by remember { mutableStateOf("hello") }
                val scope = rememberCoroutineScope()
                val handler = remember {
                    ComposerPasteHandler(
                        context = context,
                        scope = scope,
                        onAttach = { attached.set(it) },
                        onError = {},
                        clipProvider = { clip },
                    )
                }
                BasicTextField(
                    value = text,
                    onValueChange = { text = it },
                    modifier = Modifier
                        .fillMaxWidth()
                        .composerPasteContextMenu(
                            label = stringResource(R.string.nui_paste),
                            pasteHandler = handler,
                        )
                        .testTag("paste.field"),
                )
            }
        }

        compose.onNodeWithTag("paste.field").performClick()
        compose.waitForIdle()
        compose.onNodeWithTag("paste.field").performTouchInput { longClick() }
        compose.waitForIdle()
        onView(withText("Paste"))
            .inRoot(isPlatformPopup())
            .perform(click())

        compose.waitUntil(timeoutMillis = 5_000) { attached.get() != null }
        assertEquals("menu-note.txt", attached.get()?.name)
        assertEquals("menu text", attached.get()?.bytes?.decodeToString())

        context.getSystemService(ClipboardManager::class.java)
            .setPrimaryClip(ClipData.newPlainText("", ""))
    }
}
