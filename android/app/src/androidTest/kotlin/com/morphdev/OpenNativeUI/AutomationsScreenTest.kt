package com.morphdev.OpenNativeUI

import androidx.compose.material3.MaterialTheme
import androidx.compose.ui.test.junit4.createComposeRule
import androidx.compose.ui.test.onNodeWithTag
import androidx.compose.ui.test.onNodeWithText
import androidx.compose.ui.test.performClick
import androidx.compose.ui.test.performTextInput
import androidx.test.ext.junit.runners.AndroidJUnit4
import com.morphdev.OpenNativeUI.core.backends.openwebui.Automation
import com.morphdev.OpenNativeUI.core.backends.openwebui.AutomationData
import com.morphdev.OpenNativeUI.core.backends.openwebui.AutomationRun
import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Rule
import org.junit.Test
import org.junit.runner.RunWith

@RunWith(AndroidJUnit4::class)
class AutomationsScreenTest {
    @get:Rule
    val compose = createComposeRule()

    @Test
    fun automationsListCreatesAndOpens() {
        var opened: String? = null
        var created: Triple<String, String, String>? = null
        compose.setContent {
            MaterialTheme {
                AutomationsScreen(
                    automations = listOf(automation("a1", "Daily digest", true)),
                    isLoading = false,
                    error = null,
                    onOpen = { opened = it },
                    onCreate = { name, prompt, rrule -> created = Triple(name, prompt, rrule) },
                    onClose = {},
                )
            }
        }
        compose.onNodeWithText("Daily digest").assertExists()
        compose.onNodeWithTag("automations.new").performClick()
        compose.onNodeWithTag("automation.name.field").performTextInput("Weekly")
        compose.onNodeWithTag("automation.prompt.field").performTextInput("Summarize")
        compose.onNodeWithText("Create").performClick()
        assertEquals("Weekly", created?.first)
        assertEquals("Summarize", created?.second)
        assertTrue(created?.third?.startsWith("RRULE:") == true)

        compose.onNodeWithTag("automations.row.a1").performClick()
        assertEquals("a1", opened)
    }

    @Test
    fun automationDetailRunsTogglesDeletesAndReturns() {
        var ran = false
        var toggled = false
        var deleted = false
        var back = false
        compose.setContent {
            MaterialTheme {
                AutomationDetailScreen(
                    automation = automation("a1", "Daily digest", true),
                    runs = listOf(
                        AutomationRun(
                            id = "r1",
                            automationId = "a1",
                            status = "success",
                        ),
                    ),
                    error = null,
                    onRun = { ran = true },
                    onToggle = { toggled = true },
                    onDelete = { deleted = true },
                    onBack = { back = true },
                )
            }
        }
        compose.onNodeWithText("Success").assertExists()
        compose.onNodeWithTag("automation.run").performClick()
        assertTrue(ran)
        compose.onNodeWithTag("automation.more").performClick()
        compose.onNodeWithTag("automation.toggle").performClick()
        assertTrue(toggled)
        compose.onNodeWithTag("automation.more").performClick()
        compose.onNodeWithTag("automation.delete").performClick()
        compose.onNodeWithTag("automation.delete.confirm").performClick()
        assertTrue(deleted)
        compose.onNodeWithTag("automation.back").performClick()
        assertTrue(back)
    }

    private fun automation(id: String, name: String, active: Boolean) = Automation(
        id = id,
        name = name,
        data = AutomationData(
            prompt = "Prompt",
            modelId = "model-1",
            rrule = "RRULE:FREQ=DAILY;BYHOUR=9",
        ),
        isActive = active,
    )
}
