@file:OptIn(androidx.compose.material3.ExperimentalMaterial3Api::class)

package com.morphdev.nui

import android.text.format.DateUtils
import androidx.activity.compose.BackHandler
import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.BoxWithConstraints
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxHeight
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.imePadding
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.widthIn
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.verticalScroll
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.rounded.ArrowBack
import androidx.compose.material.icons.rounded.Add
import androidx.compose.material.icons.rounded.Close
import androidx.compose.material.icons.rounded.Description
import androidx.compose.material.icons.rounded.Edit
import androidx.compose.material.icons.rounded.MoreVert
import androidx.compose.material.icons.rounded.PushPin
import androidx.compose.material.icons.rounded.Refresh
import androidx.compose.material.icons.rounded.Search
import androidx.compose.material.icons.rounded.Visibility
import androidx.compose.material3.AlertDialog
import androidx.compose.material3.CircularProgressIndicator
import androidx.compose.material3.DropdownMenu
import androidx.compose.material3.DropdownMenuItem
import androidx.compose.material3.HorizontalDivider
import androidx.compose.material3.Icon
import androidx.compose.material3.IconButton
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.OutlinedTextField
import androidx.compose.material3.Scaffold
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.material3.TopAppBar
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.semantics.LiveRegionMode
import androidx.compose.ui.semantics.liveRegion
import androidx.compose.ui.semantics.selected
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import com.morphdev.nui.core.backends.openwebui.Note
import com.morphdev.nui.ui.LocalNuiColors
import com.morphdev.nui.ui.NuiEmptyState
import com.morphdev.nui.ui.NuiMarkdown
import com.morphdev.nui.ui.nuiPointer

@Composable
fun NotesListScreen(
    notes: List<Note>,
    isLoading: Boolean,
    error: String?,
    onOpen: (String) -> Unit,
    onNew: () -> Unit,
    onRefresh: () -> Unit,
    onClose: () -> Unit,
    onPin: (Note) -> Unit = {},
    onDelete: (Note) -> Unit = {},
) {
    BackHandler(onBack = onClose)
    Scaffold(
        topBar = {
            TopAppBar(
                title = { Text(stringResource(R.string.nui_notes)) },
                navigationIcon = {
                    IconButton(onClick = onClose) {
                        Icon(
                            Icons.AutoMirrored.Rounded.ArrowBack,
                            contentDescription = stringResource(R.string.nui_back_to_chat),
                        )
                    }
                },
                actions = {
                    IconButton(onClick = onRefresh, modifier = Modifier.testTag("notes.refresh")) {
                        Icon(
                            Icons.Rounded.Refresh,
                            contentDescription = stringResource(R.string.nui_refresh_notes),
                        )
                    }
                    IconButton(onClick = onNew, modifier = Modifier.testTag("notes.new")) {
                        Icon(
                            Icons.Rounded.Add,
                            contentDescription = stringResource(R.string.nui_new_note),
                        )
                    }
                },
            )
        },
    ) { innerPadding ->
        NotesListContent(
            notes = notes,
            isLoading = isLoading,
            error = error,
            onOpen = onOpen,
            onNew = onNew,
            onPin = onPin,
            onDelete = onDelete,
            modifier = Modifier
                .fillMaxSize()
                .padding(innerPadding),
        )
    }
}

@Composable
private fun NotesListContent(
    notes: List<Note>,
    isLoading: Boolean,
    error: String?,
    onOpen: (String) -> Unit,
    onNew: () -> Unit,
    onPin: (Note) -> Unit,
    onDelete: (Note) -> Unit,
    modifier: Modifier = Modifier,
    selectedId: String? = null,
) {
    val colors = LocalNuiColors.current
    var query by remember { mutableStateOf("") }
    var deleteTarget by remember { mutableStateOf<Note?>(null) }
    val value = query.trim()
    val filtered = remember(notes, value) {
        if (value.isEmpty()) {
            notes
        } else {
            notes.filter {
                it.title.contains(value, ignoreCase = true)
                    || it.markdown.contains(value, ignoreCase = true)
            }
        }
    }
    val pinned = filtered.filter { it.isPinned }
    val regular = filtered.filterNot { it.isPinned }

    Box(
        modifier = modifier,
        contentAlignment = Alignment.TopCenter,
    ) {
        Column(
            modifier = Modifier
                .fillMaxHeight()
                .widthIn(max = 760.dp)
                .fillMaxWidth(),
        ) {
            OutlinedTextField(
                value = query,
                onValueChange = { query = it },
                placeholder = { Text(stringResource(R.string.nui_search_notes)) },
                leadingIcon = { Icon(Icons.Rounded.Search, contentDescription = null) },
                trailingIcon = {
                    if (query.isNotEmpty()) {
                        IconButton(onClick = { query = "" }) {
                            Icon(Icons.Rounded.Close, contentDescription = stringResource(R.string.nui_close))
                        }
                    }
                },
                singleLine = true,
                modifier = Modifier
                    .fillMaxWidth()
                    .padding(horizontal = 12.dp, vertical = 8.dp)
                    .testTag("notes.search"),
            )

            ErrorBanner(error)

            when {
                isLoading && notes.isEmpty() -> {
                    Box(
                        modifier = Modifier
                            .weight(1f)
                            .fillMaxWidth(),
                        contentAlignment = Alignment.Center,
                    ) {
                        CircularProgressIndicator()
                    }
                }

                filtered.isEmpty() -> {
                    NuiEmptyState(
                        icon = if (value.isEmpty()) Icons.Rounded.Description else Icons.Rounded.Search,
                        title = stringResource(
                            if (value.isEmpty()) R.string.nui_no_notes_yet else R.string.nui_no_results,
                        ),
                        description = if (value.isEmpty()) {
                            stringResource(R.string.nui_no_notes_description)
                        } else {
                            null
                        },
                        actionLabel = if (value.isEmpty()) {
                            stringResource(R.string.nui_new_note)
                        } else {
                            null
                        },
                        onAction = if (value.isEmpty()) onNew else null,
                        modifier = Modifier.weight(1f),
                    )
                }

                else -> {
                    LazyColumn(modifier = Modifier.weight(1f)) {
                        if (pinned.isNotEmpty()) {
                            item(key = "notes-pinned-header") {
                                NoteSectionHeader(stringResource(R.string.nui_pinned), colors.textMuted)
                            }
                            items(pinned, key = { "note-${it.id}" }) { note ->
                                NoteListRow(
                                    note = note,
                                    textColor = colors.text,
                                    mutedColor = colors.textMuted,
                                    onOpen = onOpen,
                                    onPin = onPin,
                                    onDeleteRequest = { deleteTarget = it },
                                    selected = note.id == selectedId,
                                )
                            }
                        }
                        item(key = "notes-all-header") {
                            NoteSectionHeader(
                                if (pinned.isEmpty()) {
                                    stringResource(R.string.nui_all_notes)
                                } else {
                                    stringResource(R.string.nui_notes)
                                },
                                colors.textMuted,
                            )
                        }
                        items(regular, key = { "note-${it.id}" }) { note ->
                            NoteListRow(
                                note = note,
                                textColor = colors.text,
                                mutedColor = colors.textMuted,
                                onOpen = onOpen,
                                onPin = onPin,
                                onDeleteRequest = { deleteTarget = it },
                            )
                        }
                    }
                }
            }
        }
    }

    deleteTarget?.let { target ->
        DeleteNoteDialog(
            title = target.title,
            onConfirm = {
                deleteTarget = null
                onDelete(target)
            },
            onDismiss = { deleteTarget = null },
        )
    }
}

@Composable
private fun DeleteNoteDialog(
    title: String,
    onConfirm: () -> Unit,
    onDismiss: () -> Unit,
    confirmTag: String = "notes.delete.confirm",
) {
    val colors = LocalNuiColors.current
    AlertDialog(
        onDismissRequest = onDismiss,
        title = { Text(stringResource(R.string.nui_delete_note)) },
        text = {
            Text(
                stringResource(
                    R.string.nui_delete_note_confirm,
                    title.ifBlank { stringResource(R.string.nui_untitled) },
                ),
            )
        },
        confirmButton = {
            TextButton(
                onClick = onConfirm,
                modifier = Modifier.testTag(confirmTag),
            ) { Text(stringResource(R.string.nui_delete), color = colors.danger) }
        },
        dismissButton = {
            TextButton(onClick = onDismiss) {
                Text(stringResource(R.string.nui_cancel))
            }
        },
    )
}

@Composable
private fun NoteSectionHeader(title: String, color: Color) {
    Text(
        title,
        modifier = Modifier.padding(horizontal = 12.dp, vertical = 8.dp),
        color = color,
        fontSize = 12.sp,
        fontWeight = FontWeight.SemiBold,
    )
}

@Composable
private fun NoteListRow(
    note: Note,
    textColor: Color,
    mutedColor: Color,
    onOpen: (String) -> Unit,
    onPin: (Note) -> Unit,
    onDeleteRequest: (Note) -> Unit,
    selected: Boolean = false,
) {
    val colors = LocalNuiColors.current
    var menuOpen by remember { mutableStateOf(false) }
    Column(
        modifier = Modifier
            .fillMaxWidth()
            .background(if (selected) colors.surfaceMuted else Color.Transparent)
            .semantics { this.selected = selected }
            .nuiPointer().clickable { onOpen(note.id) }
            .testTag("notes.row.${note.id}")
            .padding(start = 12.dp, top = 10.dp, bottom = 10.dp, end = 4.dp),
    ) {
        Row(verticalAlignment = Alignment.CenterVertically) {
            Column(modifier = Modifier.weight(1f)) {
                Row(verticalAlignment = Alignment.CenterVertically) {
                    Text(
                        note.title.ifBlank { stringResource(R.string.nui_untitled) },
                        modifier = Modifier.weight(1f, fill = false),
                        fontWeight = FontWeight.SemiBold,
                        color = textColor,
                        maxLines = 1,
                        overflow = TextOverflow.Ellipsis,
                    )
                    if (note.isPinned) {
                        Spacer(Modifier.size(6.dp))
                        Icon(
                            Icons.Rounded.PushPin,
                            contentDescription = stringResource(R.string.nui_pinned),
                            modifier = Modifier.size(14.dp),
                            tint = colors.accentText,
                        )
                    }
                }
                if (note.markdown.isNotBlank()) {
                    Text(
                        note.markdown.lineSequence().first(),
                        style = MaterialTheme.typography.bodySmall,
                        color = mutedColor,
                        maxLines = 2,
                        overflow = TextOverflow.Ellipsis,
                    )
                }
                noteTimestamp(note.updatedAt).takeIf { it.isNotEmpty() }?.let {
                    Text(
                        it,
                        style = MaterialTheme.typography.labelSmall,
                        color = colors.textFaint,
                    )
                }
            }
            Box {
                IconButton(
                    onClick = { menuOpen = true },
                    modifier = Modifier.testTag("notes.row.menu.${note.id}"),
                ) {
                    Icon(
                        Icons.Rounded.MoreVert,
                        contentDescription = stringResource(R.string.nui_note_actions),
                        tint = mutedColor,
                    )
                }
                DropdownMenu(
                    expanded = menuOpen,
                    onDismissRequest = { menuOpen = false },
                ) {
                    DropdownMenuItem(
                        text = {
                            Text(
                                stringResource(
                                    if (note.isPinned) R.string.nui_unpin else R.string.nui_pin,
                                ),
                            )
                        },
                        onClick = {
                            menuOpen = false
                            onPin(note)
                        },
                        modifier = Modifier.testTag("notes.row.pin.${note.id}"),
                    )
                    DropdownMenuItem(
                        text = { Text(stringResource(R.string.nui_delete), color = colors.danger) },
                        onClick = {
                            menuOpen = false
                            onDeleteRequest(note)
                        },
                        modifier = Modifier.testTag("notes.row.delete.${note.id}"),
                    )
                }
            }
        }
    }
    HorizontalDivider()
}

@Composable
fun NoteEditorScreen(
    title: String,
    markdown: String,
    status: String,
    isPinned: Boolean,
    error: String?,
    onTitleChange: (String) -> Unit,
    onMarkdownChange: (String) -> Unit,
    onPin: () -> Unit,
    onDelete: () -> Unit,
    onBack: () -> Unit,
) {
    val colors = LocalNuiColors.current
    var preview by remember { mutableStateOf(false) }
    var menuOpen by remember { mutableStateOf(false) }
    var confirmDelete by remember { mutableStateOf(false) }
    BackHandler(onBack = onBack)

    Scaffold(
        topBar = {
            TopAppBar(
                title = {
                    Column {
                        Text(stringResource(R.string.nui_note), maxLines = 1)
                        if (status.isNotBlank()) {
                            Text(
                                status,
                                style = MaterialTheme.typography.labelSmall,
                                color = if (status == "Save failed") colors.danger else colors.textMuted,
                                maxLines = 1,
                                modifier = Modifier.semantics {
                                    liveRegion = LiveRegionMode.Polite
                                },
                            )
                        }
                    }
                },
                navigationIcon = {
                    IconButton(onClick = onBack, modifier = Modifier.testTag("note.back")) {
                        Icon(
                            Icons.AutoMirrored.Rounded.ArrowBack,
                            contentDescription = stringResource(R.string.nui_back_to_notes),
                        )
                    }
                },
                actions = {
                    IconButton(
                        onClick = { preview = !preview },
                        modifier = Modifier.testTag("note.preview"),
                    ) {
                        Icon(
                            if (preview) Icons.Rounded.Edit else Icons.Rounded.Visibility,
                            contentDescription = stringResource(R.string.nui_preview),
                        )
                    }
                    Box {
                        IconButton(
                            onClick = { menuOpen = true },
                            modifier = Modifier.testTag("note.more"),
                        ) {
                            Icon(
                                Icons.Rounded.MoreVert,
                                contentDescription = stringResource(R.string.nui_note_actions),
                            )
                        }
                        DropdownMenu(
                            expanded = menuOpen,
                            onDismissRequest = { menuOpen = false },
                        ) {
                            DropdownMenuItem(
                                text = {
                                    Text(
                                        stringResource(
                                            if (isPinned) R.string.nui_unpin else R.string.nui_pin,
                                        ),
                                    )
                                },
                                onClick = {
                                    menuOpen = false
                                    onPin()
                                },
                                modifier = Modifier.testTag("note.pin"),
                            )
                            DropdownMenuItem(
                                text = { Text(stringResource(R.string.nui_delete), color = colors.danger) },
                                onClick = {
                                    menuOpen = false
                                    confirmDelete = true
                                },
                                modifier = Modifier.testTag("note.delete"),
                            )
                        }
                    }
                },
            )
        },
    ) { innerPadding ->
        NoteEditorContent(
            title = title,
            markdown = markdown,
            isPinned = isPinned,
            error = error,
            preview = preview,
            onTitleChange = onTitleChange,
            onMarkdownChange = onMarkdownChange,
            modifier = Modifier
                .fillMaxSize()
                .padding(innerPadding),
        )
    }

    if (confirmDelete) {
        DeleteNoteDialog(
            title = title,
            onConfirm = {
                confirmDelete = false
                onDelete()
            },
            onDismiss = { confirmDelete = false },
            confirmTag = "note.delete.confirm",
        )
    }
}

@Composable
private fun NoteEditorContent(
    title: String,
    markdown: String,
    isPinned: Boolean,
    error: String?,
    preview: Boolean,
    onTitleChange: (String) -> Unit,
    onMarkdownChange: (String) -> Unit,
    modifier: Modifier = Modifier,
) {
    val colors = LocalNuiColors.current
    Box(
        modifier = modifier.imePadding(),
        contentAlignment = Alignment.TopCenter,
    ) {
        Column(
            modifier = Modifier
                .fillMaxHeight()
                .widthIn(max = 760.dp)
                .fillMaxWidth()
                .padding(horizontal = 12.dp),
        ) {
            ErrorBanner(error)
            OutlinedTextField(
                value = title,
                onValueChange = onTitleChange,
                label = { Text(stringResource(R.string.nui_title)) },
                placeholder = { Text(stringResource(R.string.nui_untitled)) },
                modifier = Modifier
                    .fillMaxWidth()
                    .padding(top = 8.dp)
                    .testTag("note.title"),
                singleLine = false,
                maxLines = 3,
            )
            if (preview) {
                Column(
                    modifier = Modifier
                        .fillMaxWidth()
                        .weight(1f)
                        .verticalScroll(rememberScrollState())
                        .padding(horizontal = 4.dp, vertical = 12.dp)
                        .testTag("note.previewBody"),
                ) {
                    if (markdown.isBlank()) {
                        Text(
                            "Nothing to preview yet.",
                            color = colors.textMuted,
                            style = MaterialTheme.typography.bodyMedium,
                        )
                    } else {
                        NuiMarkdown(markdown)
                    }
                }
            } else {
                OutlinedTextField(
                    value = markdown,
                    onValueChange = onMarkdownChange,
                    label = { Text(stringResource(R.string.nui_markdown)) },
                    modifier = Modifier
                        .fillMaxWidth()
                        .weight(1f)
                        .padding(top = 8.dp, bottom = 8.dp)
                        .testTag("note.body"),
                )
            }
        }
    }
}

@Composable
fun NotesWorkspace(model: NuiViewModel) {
    BoxWithConstraints(modifier = Modifier.fillMaxSize()) {
        val wide = maxWidth >= 640.dp && maxHeight >= 600.dp
        val note = model.editingNote
        if (!wide) {
            if (note != null) {
                NoteEditorScreen(
                    title = model.noteTitle,
                    markdown = model.noteMarkdown,
                    status = model.noteStatus,
                    isPinned = note.isPinned,
                    error = model.error,
                    onTitleChange = { model.updateNoteDraft(it, model.noteMarkdown) },
                    onMarkdownChange = { model.updateNoteDraft(model.noteTitle, it) },
                    onPin = model::toggleNotePin,
                    onDelete = model::deleteNote,
                    onBack = model::backToNotes,
                )
            } else {
                NotesListScreen(
                    notes = model.notes,
                    isLoading = model.isLoadingNotes,
                    error = model.error,
                    onOpen = model::openNote,
                    onNew = model::createNote,
                    onRefresh = model::loadNotes,
                    onClose = model::closeNotes,
                    onPin = { note -> model.toggleNotePin(note.id) },
                    onDelete = { note -> model.deleteNote(note.id) },
                )
            }
        } else {
            var preview by remember(note?.id) { mutableStateOf(false) }
            var menuOpen by remember(note?.id) { mutableStateOf(false) }
            var confirmDelete by remember(note?.id) { mutableStateOf(false) }
            val colors = LocalNuiColors.current
            BackHandler(onBack = model::closeNotes)

            Scaffold(
                topBar = {
                    TopAppBar(
                        title = { Text(stringResource(R.string.nui_notes)) },
                        navigationIcon = {
                            IconButton(onClick = model::closeNotes) {
                                Icon(
                                    Icons.AutoMirrored.Rounded.ArrowBack,
                                    contentDescription = stringResource(R.string.nui_back_to_chat),
                                )
                            }
                        },
                        actions = {
                            if (note != null) {
                                IconButton(
                                    onClick = { preview = !preview },
                                    modifier = Modifier.testTag("note.preview"),
                                ) {
                                    Icon(
                                        if (preview) Icons.Rounded.Edit else Icons.Rounded.Visibility,
                                        contentDescription = stringResource(R.string.nui_preview),
                                    )
                                }
                                Box {
                                    IconButton(
                                        onClick = { menuOpen = true },
                                        modifier = Modifier.testTag("note.more"),
                                    ) {
                                        Icon(
                                            Icons.Rounded.MoreVert,
                                            contentDescription = stringResource(R.string.nui_note_actions),
                                        )
                                    }
                                    DropdownMenu(
                                        expanded = menuOpen,
                                        onDismissRequest = { menuOpen = false },
                                    ) {
                                        DropdownMenuItem(
                                            text = {
                                                Text(
                                                    stringResource(
                                                        if (note.isPinned) R.string.nui_unpin else R.string.nui_pin,
                                                    ),
                                                )
                                            },
                                            onClick = {
                                                menuOpen = false
                                                model.toggleNotePin()
                                            },
                                            modifier = Modifier.testTag("note.pin"),
                                        )
                                        DropdownMenuItem(
                                            text = { Text(stringResource(R.string.nui_delete), color = colors.danger) },
                                            onClick = {
                                                menuOpen = false
                                                confirmDelete = true
                                            },
                                            modifier = Modifier.testTag("note.delete"),
                                        )
                                    }
                                }
                            } else {
                                IconButton(onClick = model::loadNotes, modifier = Modifier.testTag("notes.refresh")) {
                                    Icon(
                                        Icons.Rounded.Refresh,
                                        contentDescription = stringResource(R.string.nui_refresh_notes),
                                    )
                                }
                            }
                            IconButton(onClick = model::createNote, modifier = Modifier.testTag("notes.new")) {
                                Icon(
                                    Icons.Rounded.Add,
                                    contentDescription = stringResource(R.string.nui_new_note),
                                )
                            }
                        },
                    )
                },
            ) { innerPadding ->
                Row(
                    modifier = Modifier
                        .fillMaxSize()
                        .padding(innerPadding),
                ) {
                    Box(modifier = Modifier.weight(0.4f)) {
                        NotesListContent(
                            notes = model.notes,
                            isLoading = model.isLoadingNotes,
                            error = model.error,
                            onOpen = model::openNote,
                            onNew = model::createNote,
                            onPin = { item -> model.toggleNotePin(item.id) },
                            onDelete = { item -> model.deleteNote(item.id) },
                            modifier = Modifier.fillMaxSize(),
                            selectedId = note?.id,
                        )
                    }
                    Box(
                        modifier = Modifier
                            .fillMaxHeight()
                            .padding(horizontal = 1.dp)
                            .background(colors.border),
                    )
                    Box(modifier = Modifier.weight(0.6f)) {
                        if (note != null) {
                            NoteEditorContent(
                                title = model.noteTitle,
                                markdown = model.noteMarkdown,
                                isPinned = note.isPinned,
                                error = model.error,
                                preview = preview,
                                onTitleChange = { model.updateNoteDraft(it, model.noteMarkdown) },
                                onMarkdownChange = { model.updateNoteDraft(model.noteTitle, it) },
                                modifier = Modifier.fillMaxSize(),
                            )
                        } else {
                            NuiEmptyState(
                                icon = Icons.Rounded.Description,
                                title = stringResource(R.string.nui_notes),
                                description = stringResource(R.string.nui_select_note),
                            )
                        }
                    }
                }
            }

            if (confirmDelete) {
                DeleteNoteDialog(
                    title = model.noteTitle,
                    onConfirm = {
                        confirmDelete = false
                        model.deleteNote()
                    },
                    onDismiss = { confirmDelete = false },
                    confirmTag = "note.delete.confirm",
                )
            }
        }
    }
}

private fun noteTimestamp(value: Long): String {
    if (value <= 0) return ""
    val millis = when {
        value > 1_000_000_000_000_000_000L -> value / 1_000_000
        value > 1_000_000_000_000L -> value
        else -> value * 1_000
    }
    return DateUtils.getRelativeTimeSpanString(
        millis,
        System.currentTimeMillis(),
        DateUtils.MINUTE_IN_MILLIS,
    ).toString()
}
