package com.morphdev.OpenNativeUI

import androidx.compose.material3.MaterialTheme
import androidx.compose.ui.test.junit4.createComposeRule
import androidx.compose.ui.test.onAllNodesWithContentDescription
import androidx.compose.ui.test.onAllNodesWithTag
import androidx.compose.ui.test.onAllNodesWithText
import androidx.compose.ui.test.onNodeWithContentDescription
import androidx.compose.ui.test.onNodeWithTag
import androidx.compose.ui.test.onNodeWithText
import androidx.compose.ui.semantics.SemanticsActions
import androidx.compose.ui.semantics.SemanticsProperties
import androidx.compose.ui.semantics.getOrNull
import androidx.compose.ui.test.performClick
import androidx.compose.ui.test.performSemanticsAction
import androidx.compose.ui.test.performTextClearance
import androidx.compose.ui.test.performTextInput
import androidx.test.ext.junit.runners.AndroidJUnit4
import androidx.test.platform.app.InstrumentationRegistry
import com.morphdev.OpenNativeUI.core.backends.openwebui.SocketAskUser
import com.morphdev.OpenNativeUI.core.backends.openwebui.SocketAskUserOption
import com.morphdev.OpenNativeUI.core.backends.openwebui.SocketAskUserQuestion
import com.morphdev.OpenNativeUI.core.backends.openwebui.ConversationSummary
import com.morphdev.OpenNativeUI.core.backends.openwebui.SocketToolApproval
import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Rule
import org.junit.Test
import org.junit.runner.RunWith

@RunWith(AndroidJUnit4::class)
class ChatCardsTest {
    @get:Rule
    val compose = createComposeRule()

    @Test
    fun approvalCardInvokesAllowAndDeny() {
        var allowed = false
        var denied = false
        compose.setContent {
            MaterialTheme {
                ApprovalCard(
                    approval = SocketToolApproval(
                        callId = "call-1",
                        name = "danger",
                        arguments = """{"path":"/tmp"}""",
                    ),
                    onAllow = { allowed = true },
                    onDeny = { denied = true },
                )
            }
        }
        compose.onNodeWithText("danger").assertExists()
        compose.onNodeWithText("Allow").performClick()
        assertTrue(allowed)
        compose.onNodeWithText("Deny").performClick()
        assertTrue(denied)
    }

    @Test
    fun conversationsScreenFiltersOpensAndRenames() {
        val conversations = listOf(
            ConversationSummary("c1", "Alpha"),
            ConversationSummary("c2", "Beta"),
        )
        var opened: String? = null
        var renamed: Pair<String, String>? = null
        compose.setContent {
            MaterialTheme {
                ConversationsScreen(
                    conversations = conversations,
                    activeId = null,
                    isLoading = false,
                    error = null,
                    onOpen = { opened = it },
                    onRename = { id, title -> renamed = id to title },
                    onDelete = {},
                    onNewChat = {},
                )
            }
        }
        compose.onNodeWithText("Alpha").assertExists()
        compose.onNodeWithTag("conversation.row.c2").performSemanticsAction(SemanticsActions.OnClick)
        assertEquals("c2", opened)

        compose.onNodeWithContentDescription("Search conversations").performClick()
        compose.waitUntil(timeoutMillis = 2_000) {
            compose.onAllNodesWithTag("conversation.search")
                .fetchSemanticsNodes()
                .any { it.config.getOrNull(SemanticsProperties.Focused) == true }
        }
        compose.onNodeWithTag("conversation.search").performTextInput("Bet")
        compose.onNodeWithTag("conversation.search.row.c1").assertDoesNotExist()
        compose.onNodeWithTag("conversation.search.row.c2").assertExists()
        compose.onNodeWithTag("conversation.search").performTextClearance()
        compose.onNodeWithTag("conversation.search.row.c1").assertExists()
        compose.onNodeWithTag("conversation.search.close").performClick()
        compose.onNodeWithTag("conversation.search").assertDoesNotExist()
        compose.onNodeWithTag("conversation.row.c1")
            .performSemanticsAction(SemanticsActions.OnLongClick)
        compose.onNodeWithText("Rename").performClick()
        compose.onNodeWithTag("conversation.rename.field").performTextClearance()
        compose.onNodeWithTag("conversation.rename.field").performTextInput("Alpha 2")
        compose.onNodeWithText("Save").performClick()
        assertEquals("c1" to "Alpha 2", renamed)
    }

    @Test
    fun setupScreenSelectsDirectProvider() {
        val context = InstrumentationRegistry.getInstrumentation().targetContext
        val model = NuiViewModel(AppContainer(context))
        compose.setContent {
            MaterialTheme { SetupScreen(model) }
        }
        compose.onNodeWithText("Provider: Open WebUI").performClick()
        compose.onNodeWithText("Ollama").performClick()
        compose.onNodeWithText("Provider: Ollama").assertExists()
        compose.onNodeWithText("API key (optional)").assertExists()
    }

    @Test
    fun setupScreenOffersHermesProvider() {
        val context = InstrumentationRegistry.getInstrumentation().targetContext
        val model = NuiViewModel(AppContainer(context))
        compose.setContent {
            MaterialTheme { SetupScreen(model) }
        }
        compose.onNodeWithText("Provider: Open WebUI").performClick()
        compose.onNodeWithText("Hermes").performClick()
        compose.onNodeWithText("Provider: Hermes").assertExists()
    }

    @Test
    fun setupScreenOffersHermesDesktopGateway() {
        val context = InstrumentationRegistry.getInstrumentation().targetContext
        val model = NuiViewModel(AppContainer(context))
        compose.setContent {
            MaterialTheme { SetupScreen(model) }
        }
        compose.onNodeWithText("Provider: Open WebUI").performClick()
        compose.onNodeWithText("Hermes Desktop Gateway").performClick()
        compose.onNodeWithText("Provider: Hermes Desktop Gateway").assertExists()
    }

    @Test
    fun askUserCardRendersOptionsAndSubmits() {
        var selected: SocketAskUserOption? = null
        var submitted = false
        var cancelled = false
        val prompt = SocketAskUser(
            questions = listOf(
                SocketAskUserQuestion(
                    id = "q1",
                    header = "Header",
                    question = "Which option?",
                    options = listOf(
                        SocketAskUserOption("A"),
                        SocketAskUserOption("B", "second"),
                    ),
                ),
            ),
            allowOther = true,
        )
        compose.setContent {
            MaterialTheme {
                AskUserCard(
                    prompt = prompt,
                    selections = emptyMap(),
                    otherAnswers = emptyMap(),
                    onSelect = { _, option -> selected = option },
                    onOther = { _, _ -> },
                    onSubmit = { submitted = true },
                    onCancel = { cancelled = true },
                )
            }
        }
        compose.onNodeWithText("Which option?").assertExists()
        compose.onNodeWithText("A").performClick()
        assertEquals("A", selected?.label)
        compose.onNodeWithText("Submit").performClick()
        assertTrue(submitted)
        compose.onNodeWithText("Cancel").performClick()
        assertTrue(cancelled)
    }
}
