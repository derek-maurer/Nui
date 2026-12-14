package com.morphdev.OpenNativeUI

import androidx.compose.material3.MaterialTheme
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.test.junit4.createComposeRule
import androidx.compose.ui.test.onNodeWithTag
import androidx.compose.ui.test.onNodeWithText
import androidx.compose.ui.test.performClick
import androidx.compose.ui.test.performTextClearance
import androidx.compose.ui.test.performTextInput
import androidx.test.ext.junit.runners.AndroidJUnit4
import com.morphdev.OpenNativeUI.core.backends.openwebui.Note
import com.morphdev.OpenNativeUI.core.backends.openwebui.NoteContent
import com.morphdev.OpenNativeUI.core.backends.openwebui.NoteData
import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Rule
import org.junit.Test
import org.junit.runner.RunWith

@RunWith(AndroidJUnit4::class)
class NotesScreenTest {
    @get:Rule
    val compose = createComposeRule()

    @Test
    fun notesListOpensCreatesAndShowsPinned() {
        var opened: String? = null
        var created = false
        val notes = listOf(
            Note(
                id = "n1",
                title = "First note",
                data = NoteData(NoteContent(md = "hello")),
                isPinned = true,
            ),
            Note(
                id = "n2",
                title = "Second note",
                data = NoteData(NoteContent(md = "world")),
            ),
        )
        compose.setContent {
            MaterialTheme {
                NotesListScreen(
                    notes = notes,
                    isLoading = false,
                    error = null,
                    onOpen = { opened = it },
                    onNew = { created = true },
                    onRefresh = {},
                    onClose = {},
                )
            }
        }
        compose.onNodeWithText("First note").assertExists()
        compose.onNodeWithText("Pinned").assertExists()
        compose.onNodeWithTag("notes.new").performClick()
        assertTrue(created)
        compose.onNodeWithTag("notes.row.n1").performClick()
        assertEquals("n1", opened)
    }

    @Test
    fun noteEditorEmitsDraftChangesAndActions() {
        var title = "Original"
        var markdown = "Body"
        var pinned = false
        var deleted = false
        var back = false
        compose.setContent {
            var stateTitle by remember { mutableStateOf("Original") }
            var stateMarkdown by remember { mutableStateOf("Body") }
            MaterialTheme {
                NoteEditorScreen(
                    title = stateTitle,
                    markdown = stateMarkdown,
                    status = "Saved",
                    isPinned = false,
                    error = null,
                    onTitleChange = {
                        stateTitle = it
                        title = it
                    },
                    onMarkdownChange = {
                        stateMarkdown = it
                        markdown = it
                    },
                    onPin = { pinned = true },
                    onDelete = { deleted = true },
                    onBack = { back = true },
                )
            }
        }
        compose.onNodeWithTag("note.title").performTextClearance()
        compose.onNodeWithTag("note.title").performTextInput("Renamed")
        assertEquals("Renamed", title)

        compose.onNodeWithTag("note.body").performTextClearance()
        compose.onNodeWithTag("note.body").performTextInput("New body")
        assertEquals("New body", markdown)

        compose.onNodeWithTag("note.more").performClick()
        compose.onNodeWithTag("note.pin").performClick()
        assertTrue(pinned)
        compose.onNodeWithTag("note.more").performClick()
        compose.onNodeWithTag("note.delete").performClick()
        compose.onNodeWithTag("note.delete.confirm").performClick()
        assertTrue(deleted)
        compose.onNodeWithTag("note.back").performClick()
        assertTrue(back)
    }
}
