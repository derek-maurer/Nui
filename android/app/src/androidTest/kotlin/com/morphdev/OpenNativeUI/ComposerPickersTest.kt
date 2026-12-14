package com.morphdev.OpenNativeUI

import androidx.compose.material3.MaterialTheme
import androidx.compose.ui.test.assertIsEnabled
import androidx.compose.ui.test.assertIsNotEnabled
import androidx.compose.ui.test.junit4.createComposeRule
import androidx.compose.ui.test.onNodeWithTag
import androidx.compose.ui.test.onNodeWithText
import androidx.compose.ui.test.performClick
import androidx.test.ext.junit.runners.AndroidJUnit4
import com.morphdev.OpenNativeUI.core.backends.openwebui.Folder
import com.morphdev.OpenNativeUI.core.backends.openwebui.OpenWebUITool
import org.junit.Assert.assertEquals
import org.junit.Rule
import org.junit.Test
import org.junit.runner.RunWith

@RunWith(AndroidJUnit4::class)
class ComposerPickersTest {
    @get:Rule
    val compose = createComposeRule()

    @Test
    fun toolsSheetTogglesUsableToolsAndShowsConnectForLockedMCP() {
        var toggled: String? = null
        compose.setContent {
            MaterialTheme {
                ComposerToolsSheet(
                    tools = listOf(
                        OpenWebUITool("web_search", "Web Search", "Search the web", true),
                        OpenWebUITool("server:mcp:files", "Files MCP", null, false),
                    ),
                    selectedIds = setOf("web_search"),
                    isLoading = false,
                    error = null,
                    onToggle = { toggled = it },
                    onConnect = {},
                    onRefresh = {},
                    onDismiss = {},
                )
            }
        }

        compose.onNodeWithTag("tool.row.web_search").assertIsEnabled().performClick()
        assertEquals("web_search", toggled)
        compose.onNodeWithTag("tool.row.server:mcp:files").assertIsNotEnabled()
        compose.onNodeWithText("Sign in to connect").assertExists()
    }

    @Test
    fun folderSheetSelectsFolderAndNone() {
        var selected: String? = "sentinel"
        compose.setContent {
            MaterialTheme {
                ComposerFolderSheet(
                    folders = listOf(Folder("f1", "Alpha")),
                    selectedId = null,
                    onSelect = { selected = it },
                    onDismiss = {},
                )
            }
        }

        compose.onNodeWithTag("folder.row.f1").performClick()
        assertEquals("f1", selected)

        compose.onNodeWithTag("folder.row.none").performClick()
        assertEquals(null, selected)
    }
}
