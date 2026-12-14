package com.morphdev.OpenNativeUI

import android.content.ClipData
import android.content.Context
import android.net.Uri
import androidx.core.content.FileProvider
import androidx.test.core.app.ApplicationProvider
import androidx.test.ext.junit.runners.AndroidJUnit4
import com.morphdev.OpenNativeUI.core.backends.openwebui.ChatAttachment
import kotlinx.coroutines.CompletableDeferred
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.runBlocking
import kotlinx.coroutines.withTimeout
import org.junit.Assert.assertArrayEquals
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test
import org.junit.runner.RunWith
import java.io.File

@RunWith(AndroidJUnit4::class)
class ComposerClipboardTest {
    private val context = ApplicationProvider.getApplicationContext<Context>()

    @Test
    fun readsAFileUriFromTheClipboard() = runBlocking {
        val file = File(context.cacheDir, "pasted-note.txt").apply {
            writeText("pasted text")
        }
        val clip = ClipData.newRawUri("pasted-note.txt", Uri.fromFile(file))

        assertTrue(ComposerClipboard.hasAttachments(clip))

        val result = ComposerClipboard.read(context, clip)
        val attachment = result.attachments.single()
        assertEquals("pasted-note.txt", attachment.name)
        assertEquals("text/plain", attachment.mimeType)
        assertArrayEquals("pasted text".toByteArray(), attachment.bytes)
        assertNull(result.error)
    }

    @Test
    fun readsEveryUriFromAUriListTextPayload() = runBlocking {
        val first = File(context.cacheDir, "first.txt").apply { writeText("one") }
        val second = File(context.cacheDir, "second.txt").apply { writeText("two") }
        val clip = ClipData.newPlainText(
            "files",
            "${Uri.fromFile(first)}\n${Uri.fromFile(second)}",
        )

        val result = ComposerClipboard.read(context, clip)
        assertEquals(listOf("first.txt", "second.txt"), result.attachments.map { it.name })
    }

    @Test
    fun ignoresPlainTextAndEmptyClips() {
        assertFalse(
            ComposerClipboard.hasAttachments(
                ClipData.newPlainText("note", "hello world"),
            ),
        )
        assertFalse(ComposerClipboard.hasAttachments(null))
    }

    @Test
    fun pasteHandlerAttachesFilesAndLeavesTextAlone() = runBlocking {
        val directory = File(context.cacheDir, "attachments").apply { mkdirs() }
        val file = File(directory, "handler-note.txt").apply {
            writeText("handler text")
        }
        val uri = FileProvider.getUriForFile(
            context,
            "${context.packageName}.fileprovider",
            file,
        )
        val clip = ClipData.newRawUri("handler-note.txt", uri)

        var error: String? = null
        val received = CompletableDeferred<ChatAttachment>()
        var currentClip: ClipData? = clip
        val handler = ComposerPasteHandler(
            context = context,
            scope = CoroutineScope(Dispatchers.Main),
            onAttach = { received.complete(it) },
            onError = { error = it },
            clipProvider = { currentClip },
        )

        assertTrue(handler.pasteAttachments())
        val attachment = withTimeout(5_000) { received.await() }
        assertEquals("handler-note.txt", attachment.name)
        assertEquals("handler text", attachment.bytes.decodeToString())
        assertNull(error)

        currentClip = ClipData.newPlainText("note", "hello")
        assertFalse(handler.pasteAttachments())
        currentClip = null
        assertFalse(handler.pasteAttachments())
    }
}
