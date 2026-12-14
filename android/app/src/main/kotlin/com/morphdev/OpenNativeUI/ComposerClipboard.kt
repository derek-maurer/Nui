package com.morphdev.OpenNativeUI

import android.content.ClipData
import android.content.ClipboardManager
import android.content.Context
import android.net.Uri
import android.provider.OpenableColumns
import android.webkit.MimeTypeMap
import androidx.compose.foundation.text.contextmenu.builder.item
import androidx.compose.foundation.text.contextmenu.data.TextContextMenuKeys
import androidx.compose.foundation.text.contextmenu.modifier.appendTextContextMenuComponents
import androidx.compose.foundation.text.contextmenu.modifier.filterTextContextMenuComponents
import androidx.compose.ui.Modifier
import com.morphdev.OpenNativeUI.core.backends.openwebui.ChatAttachment
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext
import java.io.ByteArrayOutputStream
import java.io.InputStream

/**
 * Reads files copied to the Android clipboard (a content/file URI or a
 * text/uri-list payload) and turns them into composer attachments.
 *
 * A plain-text clipboard never produces attachments, so callers can fall back
 * to the text field's normal paste behavior.
 */
object ComposerClipboard {
    const val maxBytes = 25 * 1_024 * 1_024
    const val maxItems = 10

    data class Result(
        val attachments: List<ChatAttachment>,
        val error: String?,
    )

    fun hasAttachments(clip: ClipData?): Boolean {
        if (clip == null) return false
        for (index in 0 until clip.itemCount) {
            val item = clip.getItemAt(index)
            if (item.uri?.let(::isFileUri) == true ||
                uriValues(item.text).isNotEmpty()
            ) {
                return true
            }
        }
        return false
    }

    /** Reads the clip off the main thread; safe to call from Compose handlers. */
    suspend fun read(context: Context, clip: ClipData?): Result = withContext(Dispatchers.IO) {
        if (clip == null) return@withContext Result(emptyList(), null)

        val uris = linkedSetOf<Uri>()
        for (index in 0 until clip.itemCount) {
            val item = clip.getItemAt(index)
            item.uri?.takeIf(::isFileUri)?.let(uris::add)
            uriValues(item.text).forEach(uris::add)
        }
        if (uris.isEmpty()) return@withContext Result(emptyList(), null)

        val attachments = mutableListOf<ChatAttachment>()
        var error: String? = null
        for ((index, uri) in uris.take(maxItems).withIndex()) {
            when (val result = readUri(context, uri, index)) {
                is UriResult.Success -> attachments += result.attachment
                is UriResult.Failure -> if (error == null) error = result.message
            }
        }
        Result(attachments, error)
    }

    fun readClip(context: Context): ClipData? = runCatching {
        context.getSystemService(ClipboardManager::class.java)?.primaryClip
    }.getOrNull()

    private fun isFileUri(uri: Uri): Boolean =
        uri.scheme == "content" || uri.scheme == "file"

    private fun uriValues(text: CharSequence?): List<Uri> {
        val value = text?.toString() ?: return emptyList()
        return value.lineSequence().mapNotNull { line ->
            val trimmed = line.trim()
            if (trimmed.startsWith("content://") || trimmed.startsWith("file://")) {
                Uri.parse(trimmed)
            } else {
                null
            }
        }.toList()
    }

    private fun readUri(context: Context, uri: Uri, index: Int): UriResult {
        return try {
            val resolver = context.contentResolver
            val mime = resolver.getType(uri) ?: guessMime(uri)
            val name = displayName(context, uri)
                ?: filenameFromUri(uri)
                ?: fallbackName(mime, index)
            val stream = resolver.openInputStream(uri)
                ?: return UriResult.Failure(
                    context.getString(R.string.nui_clipboard_attachment_unreadable),
                )
            val bytes = stream.use(::readBounded)
                ?: return UriResult.Failure(
                    context.getString(R.string.nui_clipboard_attachment_too_large),
                )
            if (bytes.isEmpty()) {
                return UriResult.Failure(
                    context.getString(R.string.nui_clipboard_attachment_empty, name),
                )
            }
            UriResult.Success(
                ChatAttachment(name = name, mimeType = mime, bytes = bytes),
            )
        } catch (failure: Exception) {
            UriResult.Failure(
                context.getString(R.string.nui_clipboard_attachment_unreadable),
            )
        }
    }

    /** Returns null when the stream is larger than the attachment limit. */
    private fun readBounded(input: InputStream): ByteArray? {
        val output = ByteArrayOutputStream()
        val buffer = ByteArray(16 * 1_024)
        var total = 0
        while (true) {
            val read = input.read(buffer)
            if (read < 0) break
            total += read
            if (total > maxBytes) return null
            output.write(buffer, 0, read)
        }
        return output.toByteArray()
    }

    private fun displayName(context: Context, uri: Uri): String? = runCatching {
        context.contentResolver.query(
            uri,
            arrayOf(OpenableColumns.DISPLAY_NAME),
            null,
            null,
            null,
        )?.use { cursor ->
            if (cursor.moveToFirst()) {
                cursor.getString(0)?.takeIf { it.isNotBlank() }
            } else {
                null
            }
        }
    }.getOrNull()

    private fun filenameFromUri(uri: Uri): String? {
        val segment = uri.lastPathSegment?.trim().orEmpty()
        if (segment.isEmpty()) return null
        val candidate = segment
            .substringAfterLast(':')
            .substringAfterLast('/')
            .trim()
        if (candidate.isEmpty() || candidate.all(Char::isDigit)) return null
        return candidate
    }

    private fun guessMime(uri: Uri): String {
        val extension = uri.lastPathSegment
            ?.substringAfterLast('.', "")
            ?.takeIf { it.isNotBlank() }
        return extension
            ?.let { MimeTypeMap.getSingleton().getMimeTypeFromExtension(it.lowercase()) }
            ?: "application/octet-stream"
    }

    private fun fallbackName(mime: String, index: Int): String {
        val extension = MimeTypeMap.getSingleton().getExtensionFromMimeType(mime)
        val base = if (mime.startsWith("image/")) "Pasted Image" else "Pasted file"
        return if (extension != null) {
            "$base.$extension"
        } else {
            "$base ${index + 1}"
        }
    }

    private sealed interface UriResult {
        data class Success(val attachment: ChatAttachment) : UriResult
        data class Failure(val message: String) : UriResult
    }
}

private val ComposerPasteAttachmentKey = Any()

/**
 * Replaces the text field's Paste item with one that attaches clipboard files
 * instead of inserting their names or no-op'ing. Plain-text clips keep the
 * standard Paste item.
 */
fun Modifier.composerPasteContextMenu(
    label: String,
    pasteHandler: ComposerPasteHandler,
): Modifier = this
    .filterTextContextMenuComponents { component ->
        !(component.key == TextContextMenuKeys.PasteKey &&
            pasteHandler.hasAttachments())
    }
    .appendTextContextMenuComponents {
        if (pasteHandler.hasAttachments()) {
            item(key = ComposerPasteAttachmentKey, label = label) {
                close()
                pasteHandler.pasteAttachments()
            }
        }
    }

class ComposerPasteHandler(
    private val context: Context,
    private val scope: CoroutineScope,
    private val onAttach: (ChatAttachment) -> Unit,
    private val onError: (String) -> Unit,
    private val clipProvider: () -> ClipData? = {
        ComposerClipboard.readClip(context)
    },
) {
    fun hasAttachments(): Boolean = ComposerClipboard.hasAttachments(
        clipProvider(),
    )

    fun pasteAttachments(): Boolean {
        val clip = clipProvider() ?: return false
        if (!ComposerClipboard.hasAttachments(clip)) return false
        scope.launch {
            val result = ComposerClipboard.read(context, clip)
            result.attachments.forEach(onAttach)
            result.error?.let(onError)
        }
        return true
    }
}
