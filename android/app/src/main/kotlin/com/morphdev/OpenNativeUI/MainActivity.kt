package com.morphdev.OpenNativeUI

import android.content.Intent
import android.net.Uri
import android.os.Bundle
import android.provider.OpenableColumns
import androidx.activity.ComponentActivity
import androidx.activity.compose.setContent
import androidx.activity.enableEdgeToEdge
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.runtime.CompositionLocalProvider
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.remember
import androidx.compose.ui.Modifier
import androidx.lifecycle.ViewModelProvider
import androidx.lifecycle.viewmodel.initializer
import androidx.lifecycle.viewmodel.viewModelFactory
import com.morphdev.OpenNativeUI.core.backends.openwebui.ChatAttachment
import com.morphdev.OpenNativeUI.ui.LocalNuiToast
import com.morphdev.OpenNativeUI.ui.NuiToastHost
import com.morphdev.OpenNativeUI.ui.NuiToastState

class MainActivity : ComponentActivity() {
    private lateinit var model: NuiViewModel

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        enableEdgeToEdge()
        model = ViewModelProvider(
            this,
            viewModelFactory {
                initializer { NuiViewModel(AppContainer(applicationContext)) }
            },
        )[NuiViewModel::class.java]
        setContent {
            val toast = remember { NuiToastState() }
            CompositionLocalProvider(LocalNuiToast provides toast) {
                Box(modifier = Modifier.fillMaxSize()) {
                    LaunchedEffect(Unit) { model.bootstrap() }
                    NuiApp(model)
                    NuiToastHost(toast)
                }
            }
        }
        handleIntent(intent)
    }

    override fun onResume() {
        super.onResume()
        // Another device may have created, renamed or archived a chat while
        // this app was in the background. The model throttles the fetch.
        model.refreshConversationsQuietly()
    }

    override fun onNewIntent(intent: Intent) {
        super.onNewIntent(intent)
        setIntent(intent)
        handleIntent(intent)
    }

    private fun handleIntent(intent: Intent?) {
        if (intent == null) return
        if ((applicationInfo.flags and android.content.pm.ApplicationInfo.FLAG_DEBUGGABLE) != 0) {
            intent.getStringExtra("voice_demo")?.let { mode ->
                model.startVoiceDemo(mode)
                return
            }
            intent.getStringExtra("status_demo")?.let { state ->
                model.startStatusDemo(state)
                return
            }
        }
        if (intent.action == Intent.ACTION_SEND || intent.action == Intent.ACTION_SEND_MULTIPLE) {
            handleShare(intent)
            return
        }
        val data = intent.data ?: return
        model.handleDeepLink(data.toString())
    }

    private fun handleShare(intent: Intent) {
        val text = intent.getCharSequenceExtra(Intent.EXTRA_TEXT)?.toString()
        val uris = mutableListOf<Uri>()
        intent.clipData?.let { clip ->
            for (index in 0 until clip.itemCount) {
                clip.getItemAt(index)?.uri?.let { uris.add(it) }
            }
        }
        @Suppress("DEPRECATION")
        (intent.getParcelableExtra(Intent.EXTRA_STREAM) as? Uri)?.let { uris.add(it) }
        val attachments = uris.take(10).mapNotNull { uri ->
            val mime = contentResolver.getType(uri) ?: "application/octet-stream"
            var name = uri.lastPathSegment ?: "attachment"
            contentResolver.query(
                uri,
                arrayOf(OpenableColumns.DISPLAY_NAME),
                null,
                null,
                null,
            )?.use { cursor ->
                if (cursor.moveToFirst()) {
                    name = cursor.getString(0) ?: name
                }
            }
            val bytes = runCatching {
                contentResolver.openInputStream(uri)?.use { it.readBytes() }
            }.getOrNull() ?: return@mapNotNull null
            if (bytes.size > 25 * 1_024 * 1_024) return@mapNotNull null
            ChatAttachment(
                name = name,
                mimeType = mime,
                bytes = bytes,
            )
        }
        model.ingestSharedContent(text, attachments)
    }
}
