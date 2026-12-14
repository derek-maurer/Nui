package com.morphdev.OpenNativeUI

import androidx.compose.material3.MaterialTheme
import androidx.compose.ui.semantics.SemanticsActions
import androidx.compose.ui.test.performSemanticsAction
import androidx.compose.ui.test.junit4.createComposeRule
import androidx.compose.ui.test.onAllNodesWithContentDescription
import androidx.compose.ui.test.onAllNodesWithText
import androidx.compose.ui.test.onNodeWithTag
import androidx.compose.ui.test.onNodeWithText
import androidx.compose.ui.test.performClick
import androidx.compose.ui.test.performTextClearance
import androidx.compose.ui.test.performTextInput
import androidx.test.ext.junit.runners.AndroidJUnit4
import com.morphdev.OpenNativeUI.core.backends.openwebui.ConversationSummary
import com.morphdev.OpenNativeUI.core.backends.openwebui.Folder
import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Rule
import org.junit.Test
import org.junit.runner.RunWith

@RunWith(AndroidJUnit4::class)
class FoldersScreenTest {
    @get:Rule
    val compose = createComposeRule()

    @Test
    fun foldersListOpensCreatesAndRenames() {
        var opened: Folder? = null
        var created: String? = null
        var renamed: Pair<String, String>? = null
        compose.setContent {
            MaterialTheme {
                FoldersScreen(
                    folders = listOf(Folder("f1", "Alpha"), Folder("f2", "Beta")),
                    isLoading = false,
                    error = null,
                    onOpen = { opened = it },
                    onCreate = { created = it },
                    onRename = { id, name -> renamed = id to name },
                    onDelete = {},
                    onClose = {},
                )
            }
        }
        compose.onNodeWithText("Alpha").assertExists()
        compose.onNodeWithTag("folders.new").performClick()
        compose.onNodeWithTag("folder.name.field").performTextInput("Gamma")
        compose.onNodeWithText("Save").performClick()
        assertEquals("Gamma", created)

        compose.onNodeWithTag("folders.row.f1").performClick()
        assertEquals("f1", opened?.id)

        compose.onAllNodesWithText("Rename")[0].performClick()
        compose.onNodeWithTag("folder.rename.field").performTextClearance()
        compose.onNodeWithTag("folder.rename.field").performTextInput("Renamed")
        compose.onNodeWithText("Save").performClick()
        assertEquals("f1" to "Renamed", renamed)
    }

    @Test
    fun folderDetailOpensConversationAndReturns() {
        var opened: String? = null
        var back = false
        compose.setContent {
            MaterialTheme {
                FolderDetailScreen(
                    folder = Folder("f1", "Alpha"),
                    conversations = listOf(ConversationSummary("c1", "Chat One")),
                    error = null,
                    onOpenConversation = { opened = it },
                    onBack = { back = true },
                )
            }
        }
        compose.onNodeWithText("Chat One").assertExists()
        compose.onNodeWithTag("folder.conversation.c1").performClick()
        assertEquals("c1", opened)
        compose.onNodeWithTag("folder.back").performClick()
        assertTrue(back)
    }

    @Test
    fun conversationMoveDialogAssignsFolder() {
        var moved: Pair<String, String?>? = null
        compose.setContent {
            MaterialTheme {
                ConversationsScreen(
                    conversations = listOf(ConversationSummary("c1", "Chat One")),
                    activeId = null,
                    isLoading = false,
                    error = null,
                    onOpen = {},
                    onRename = { _, _ -> },
                    onDelete = {},
                    onNewChat = {},
                    folders = listOf(Folder("f1", "Alpha")),
                    onMove = { id, folder -> moved = id to folder },
                )
            }
        }
        compose.onNodeWithTag("conversation.row.c1")
            .performSemanticsAction(SemanticsActions.OnLongClick)
        compose.onNodeWithText("Move to folder").performClick()
        compose.onNodeWithText("Alpha").performClick()
        assertEquals("c1" to "f1", moved)
    }
}
