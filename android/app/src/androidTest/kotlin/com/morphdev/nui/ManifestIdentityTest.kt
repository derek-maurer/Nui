package com.morphdev.nui

import android.content.Intent
import android.content.pm.ActivityInfo
import android.content.pm.ShortcutManager
import android.os.Build
import androidx.test.ext.junit.runners.AndroidJUnit4
import androidx.test.platform.app.InstrumentationRegistry
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertTrue
import org.junit.Assume.assumeTrue
import org.junit.Test
import org.junit.runner.RunWith

@RunWith(AndroidJUnit4::class)
class ManifestIdentityTest {
    private val context get() = InstrumentationRegistry.getInstrumentation().targetContext

    @Test
    fun applicationIdMatchesNuiIdentity() {
        assertEquals("com.morphdev.nui", context.packageName)
    }

    @Test
    fun staticShortcutsTargetTheApp() {
        assumeTrue(Build.VERSION.SDK_INT >= Build.VERSION_CODES.N_MR1)
        val manager = context.getSystemService(ShortcutManager::class.java)
            ?: error("ShortcutManager is unavailable")
        val shortcuts = manager.manifestShortcuts.associateBy { it.id }
        mapOf(
            "new_chat" to "nui://new-chat",
            "voice_chat" to "nui://voice",
        ).forEach { (id, data) ->
            val shortcut = shortcuts[id] ?: error("Missing shortcut $id")
            val intent = shortcut.intents?.firstOrNull()
                ?: error("The $id shortcut has no intent")
            assertEquals(data, intent.dataString)
            val component = intent.component ?: error("The $id shortcut has no target")
            assertEquals("com.morphdev.nui", component.packageName)
            assertEquals("com.morphdev.nui.MainActivity", component.className)
        }
    }

    @Test
    fun mainActivityHandlesWindowConfigurationChanges() {
        val intent = Intent(Intent.ACTION_MAIN)
            .addCategory(Intent.CATEGORY_LAUNCHER)
            .setPackage(context.packageName)
        val activity = context.packageManager.resolveActivity(intent, 0)?.activityInfo
            ?: error("MainActivity is not resolvable")
        listOf(
            ActivityInfo.CONFIG_ORIENTATION,
            ActivityInfo.CONFIG_SCREEN_SIZE,
            ActivityInfo.CONFIG_SCREEN_LAYOUT,
            ActivityInfo.CONFIG_SMALLEST_SCREEN_SIZE,
        ).forEach { flag ->
            assertTrue(
                "MainActivity must handle configuration flag $flag",
                activity.configChanges and flag != 0,
            )
        }
    }

    @Test
    fun voiceTileServiceIsDeclared() {
        val query = Intent("android.service.quicksettings.action.QS_TILE")
            .setPackage(context.packageName)
        val services = context.packageManager.queryIntentServices(query, 0)
        val tile = services.firstOrNull {
            it.serviceInfo.name == "com.morphdev.nui.VoiceTileService"
        }
        assertNotNull("VoiceTileService must be declared", tile)
        assertEquals(
            "android.permission.BIND_QUICK_SETTINGS_TILE",
            tile?.serviceInfo?.permission,
        )
    }
}
