package com.morphdev.OpenNativeUI

import android.content.Intent
import android.content.pm.ShortcutManager
import android.os.Build
import androidx.test.ext.junit.runners.AndroidJUnit4
import androidx.test.platform.app.InstrumentationRegistry
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNotNull
import org.junit.Assume.assumeTrue
import org.junit.Test
import org.junit.runner.RunWith

@RunWith(AndroidJUnit4::class)
class ManifestIdentityTest {
    private val context get() = InstrumentationRegistry.getInstrumentation().targetContext

    @Test
    fun applicationIdMatchesTheLegacyIdentity() {
        assertEquals("com.morphdev.OpenNativeUI", context.packageName)
    }

    @Test
    fun staticShortcutsTargetTheApp() {
        assumeTrue(Build.VERSION.SDK_INT >= Build.VERSION_CODES.N_MR1)
        val manager = context.getSystemService(ShortcutManager::class.java)
            ?: error("ShortcutManager is unavailable")
        val shortcuts = manager.manifestShortcuts.associateBy { it.id }
        mapOf(
            "new_chat" to "opennativeui://new-chat",
            "voice_chat" to "opennativeui://voice",
        ).forEach { (id, data) ->
            val shortcut = shortcuts[id] ?: error("Missing shortcut $id")
            val intent = shortcut.intents?.firstOrNull()
                ?: error("The $id shortcut has no intent")
            assertEquals(data, intent.dataString)
            val component = intent.component ?: error("The $id shortcut has no target")
            assertEquals("com.morphdev.OpenNativeUI", component.packageName)
            assertEquals("com.morphdev.OpenNativeUI.MainActivity", component.className)
        }
    }

    @Test
    fun voiceTileServiceIsDeclared() {
        val query = Intent("android.service.quicksettings.action.QS_TILE")
            .setPackage(context.packageName)
        val services = context.packageManager.queryIntentServices(query, 0)
        val tile = services.firstOrNull {
            it.serviceInfo.name == "com.morphdev.OpenNativeUI.VoiceTileService"
        }
        assertNotNull("VoiceTileService must be declared", tile)
        assertEquals(
            "android.permission.BIND_QUICK_SETTINGS_TILE",
            tile?.serviceInfo?.permission,
        )
    }
}
