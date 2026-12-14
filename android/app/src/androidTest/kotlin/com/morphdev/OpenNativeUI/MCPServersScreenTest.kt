package com.morphdev.OpenNativeUI

import androidx.compose.material3.MaterialTheme
import androidx.compose.ui.test.junit4.createComposeRule
import androidx.compose.ui.test.onNodeWithTag
import androidx.compose.ui.test.onNodeWithText
import androidx.compose.ui.test.performClick
import androidx.compose.ui.test.performTextInput
import androidx.test.ext.junit.runners.AndroidJUnit4
import com.morphdev.OpenNativeUI.core.backends.DirectToolCall
import com.morphdev.OpenNativeUI.core.backends.mcp.MCPConsentRequest
import com.morphdev.OpenNativeUI.core.connections.MCPServerConfig
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.JsonPrimitive
import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Rule
import org.junit.Test
import org.junit.runner.RunWith

@RunWith(AndroidJUnit4::class)
class MCPServersScreenTest {
    @get:Rule
    val compose = createComposeRule()

    @Test
    fun mcpServersAddsAndDeletes() {
        var saved: List<Any?>? = null
        var deleted: String? = null
        var oauth: String? = null
        compose.setContent {
            MaterialTheme {
                MCPServersScreen(
                    servers = listOf(
                        MCPServerConfig("m1", "Files", "http://127.0.0.1:8765/mcp"),
                    ),
                    error = null,
                    onSave = { id, name, url, token ->
                        saved = listOf(id, name, url, token)
                    },
                    onDelete = { deleted = it },
                    onClose = {},
                    onOAuth = { oauth = it },
                )
            }
        }
        compose.onNodeWithText("Files").assertExists()
        compose.onNodeWithTag("mcp.new").performClick()
        compose.onNodeWithTag("mcp.name").performTextInput("Search")
        compose.onNodeWithTag("mcp.url").performTextInput("https://mcp.test/mcp")
        compose.onNodeWithText("Save").performClick()
        assertEquals("Search", saved?.get(1))
        assertEquals("https://mcp.test/mcp", saved?.get(2))

        compose.onNodeWithTag("mcp.oauth.m1").performClick()
        assertEquals("m1", oauth)
        compose.onNodeWithText("Delete").performClick()
        assertEquals("m1", deleted)
    }

    @Test
    fun mcpConsentCardAllowsAndDenies() {
        var allowed = false
        var denied = false
        compose.setContent {
            MaterialTheme {
                MCPConsentCard(
                    request = MCPConsentRequest(
                        call = DirectToolCall(
                            id = "c1",
                            name = "mcp_read",
                            arguments = JsonObject(
                                mapOf("path" to JsonPrimitive("/tmp/a")),
                            ),
                        ),
                        serverId = "m1",
                        serverName = "Files",
                        serverUrl = "http://127.0.0.1:8765/mcp",
                        headers = emptyMap(),
                        staticToken = null,
                        remoteName = "read",
                    ),
                    onAllow = { allowed = true },
                    onDeny = { denied = true },
                )
            }
        }
        compose.onNodeWithText("MCP tool permission").assertExists()
        compose.onNodeWithText("read").assertExists()
        compose.onNodeWithText("Allow").performClick()
        assertTrue(allowed)
        compose.onNodeWithText("Deny").performClick()
        assertTrue(denied)
    }
}
