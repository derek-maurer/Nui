package com.morphdev.nui

import android.provider.OpenableColumns
import androidx.activity.compose.rememberLauncherForActivityResult
import androidx.activity.result.contract.ActivityResultContracts
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.PaddingValues
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.WindowInsets
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.safeDrawing
import androidx.compose.foundation.layout.windowInsetsPadding
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.items
import androidx.compose.material3.AlertDialog
import androidx.compose.material3.Button
import androidx.compose.material3.HorizontalDivider
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.OutlinedTextField
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import com.morphdev.nui.core.backends.openwebui.ConversationSummary
import com.morphdev.nui.core.backends.openwebui.Folder
import com.morphdev.nui.ui.LocalNuiColors
import com.morphdev.nui.ui.NuiCenteredContent
import androidx.compose.ui.res.stringResource
import kotlinx.serialization.json.JsonArray
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.contentOrNull
import kotlinx.serialization.json.jsonPrimitive
import com.morphdev.nui.ui.nuiPointer

@Composable
fun FoldersScreen(
    folders: List<Folder>,
    isLoading: Boolean,
    error: String?,
    onOpen: (Folder) -> Unit,
    onCreate: (String) -> Unit,
    onRename: (String, String) -> Unit,
    onDelete: (String) -> Unit,
    onClose: () -> Unit,
) {
    var createOpen by remember { mutableStateOf(false) }
    var createName by remember { mutableStateOf("") }
    var renameTarget by remember { mutableStateOf<Folder?>(null) }
    var renameName by remember { mutableStateOf("") }
    var deleteTarget by remember { mutableStateOf<Folder?>(null) }

    NuiCenteredContent(
        modifier = Modifier.windowInsetsPadding(WindowInsets.safeDrawing),
    ) {
        Column(modifier = Modifier.fillMaxSize()) {
            Row(
                modifier = Modifier
                    .fillMaxWidth()
                    .padding(horizontal = 12.dp, vertical = 8.dp),
                verticalAlignment = Alignment.CenterVertically,
            ) {
                Text(stringResource(R.string.nui_folders), style = MaterialTheme.typography.titleLarge)
                Spacer(Modifier.weight(1f))
                TextButton(
                    onClick = {
                        createName = ""
                        createOpen = true
                    },
                    modifier = Modifier.testTag("folders.new"),
                ) { Text(stringResource(R.string.nui_new)) }
                TextButton(onClick = onClose) { Text(stringResource(R.string.nui_done)) }
            }
            ErrorBanner(error)
            if (isLoading) {
                Text(stringResource(R.string.nui_loading), modifier = Modifier.padding(12.dp))
            }
            if (folders.isEmpty()) {
                Text(stringResource(R.string.nui_no_folders_yet),
                    modifier = Modifier.padding(12.dp),
                    style = MaterialTheme.typography.bodyMedium,
                )
            } else {
                LazyColumn(modifier = Modifier.fillMaxSize()) {
                    items(folders, key = { it.id }) { folder ->
                        Column(
                            modifier = Modifier
                                .fillMaxWidth()
                                .nuiPointer().clickable { onOpen(folder) }
                                .testTag("folders.row.${folder.id}")
                                .padding(horizontal = 12.dp, vertical = 8.dp),
                        ) {
                            Row(
                                verticalAlignment = Alignment.CenterVertically,
                                horizontalArrangement = Arrangement.spacedBy(8.dp),
                            ) {
                                Text(folder.name, style = MaterialTheme.typography.bodyLarge)
                                if (folder.unreadCount > 0) {
                                    UnreadCountBadge(folder.unreadCount)
                                }
                            }
                            Row(horizontalArrangement = Arrangement.spacedBy(4.dp)) {
                                TextButton(
                                    onClick = {
                                        renameTarget = folder
                                        renameName = folder.name
                                    },
                                ) { Text(stringResource(R.string.nui_rename)) }
                                TextButton(onClick = { deleteTarget = folder }) {
                                    Text(stringResource(R.string.nui_delete))
                                }
                            }
                        }
                        HorizontalDivider()
                    }
                }
            }
        }
    }

    if (createOpen) {
        AlertDialog(
            onDismissRequest = { createOpen = false },
            title = { Text(stringResource(R.string.nui_new_folder)) },
            text = {
                OutlinedTextField(
                    value = createName,
                    onValueChange = { createName = it },
                    label = { Text(stringResource(R.string.nui_folder_name)) },
                    modifier = Modifier.testTag("folder.name.field"),
                    singleLine = true,
                )
            },
            confirmButton = {
                Button(
                    onClick = {
                        val name = createName.trim()
                        createOpen = false
                        if (name.isNotEmpty()) onCreate(name)
                    },
                ) { Text(stringResource(R.string.nui_save)) }
            },
            dismissButton = {
                TextButton(onClick = { createOpen = false }) { Text(stringResource(R.string.nui_cancel)) }
            },
        )
    }

    renameTarget?.let { folder ->
        AlertDialog(
            onDismissRequest = { renameTarget = null },
            title = { Text(stringResource(R.string.nui_rename_folder)) },
            text = {
                OutlinedTextField(
                    value = renameName,
                    onValueChange = { renameName = it },
                    label = { Text(stringResource(R.string.nui_folder_name)) },
                    modifier = Modifier.testTag("folder.rename.field"),
                    singleLine = true,
                )
            },
            confirmButton = {
                Button(
                    onClick = {
                        val name = renameName.trim()
                        renameTarget = null
                        if (name.isNotEmpty()) onRename(folder.id, name)
                    },
                ) { Text(stringResource(R.string.nui_save)) }
            },
            dismissButton = {
                TextButton(onClick = { renameTarget = null }) { Text(stringResource(R.string.nui_cancel)) }
            },
        )
    }

    deleteTarget?.let { folder ->
        AlertDialog(
            onDismissRequest = { deleteTarget = null },
            title = { Text(stringResource(R.string.nui_delete_folder)) },
            text = { Text(stringResource(R.string.nui_delete_folder_confirm, folder.name)) },
            confirmButton = {
                Button(
                    onClick = {
                        deleteTarget = null
                        onDelete(folder.id)
                    },
                ) { Text(stringResource(R.string.nui_delete)) }
            },
            dismissButton = {
                TextButton(onClick = { deleteTarget = null }) { Text(stringResource(R.string.nui_cancel)) }
            },
        )
    }
}

@Composable
fun FolderDetailScreen(
    folder: Folder,
    conversations: List<ConversationSummary>,
    error: String?,
    onOpenConversation: (String) -> Unit,
    onBack: () -> Unit,
    model: NuiViewModel? = null,
) {
    val colors = LocalNuiColors.current
    val context = LocalContext.current
    var editOpen by remember { mutableStateOf(false) }
    var name by remember(folder.id) { mutableStateOf(folder.name) }
    var prompt by remember(folder.id) { mutableStateOf(folder.data?.systemPrompt ?: "") }
    var files by remember(folder.id) { mutableStateOf(folder.data?.files ?: JsonArray(emptyList())) }
    var uploading by remember { mutableStateOf(false) }

    LaunchedEffect(folder.id) {
        model?.loadAutomations()
    }

    val picker = rememberLauncherForActivityResult(
        contract = ActivityResultContracts.OpenDocument(),
    ) { uri ->
        val selected = uri ?: return@rememberLauncherForActivityResult
        val resolver = context.contentResolver
        val nameValue = resolver.query(
            selected,
            arrayOf(OpenableColumns.DISPLAY_NAME),
            null,
            null,
            null,
        )?.use { cursor ->
            if (cursor.moveToFirst()) cursor.getString(0) else null
        } ?: "File"
        val mime = resolver.getType(selected) ?: "application/octet-stream"
        val bytes = runCatching { resolver.openInputStream(selected)?.use { it.readBytes() } }
            .getOrNull()
        if (bytes == null) return@rememberLauncherForActivityResult
        uploading = true
        model?.uploadFolderFile(nameValue, mime, bytes) { uploaded ->
            uploading = false
            if (uploaded != null) files = JsonArray(files + uploaded)
        }
    }

    NuiCenteredContent(
        modifier = Modifier.windowInsetsPadding(WindowInsets.safeDrawing),
    ) {
        Column(modifier = Modifier.fillMaxSize()) {
            Row(
                modifier = Modifier
                    .fillMaxWidth()
                    .padding(horizontal = 12.dp, vertical = 8.dp),
                verticalAlignment = Alignment.CenterVertically,
            ) {
                TextButton(onClick = onBack, modifier = Modifier.testTag("folder.back")) {
                    Text(stringResource(R.string.nui_folders))
                }
                Spacer(Modifier.weight(1f))
                Text(folder.name, style = MaterialTheme.typography.titleMedium)
                if (model != null) {
                    TextButton(onClick = { editOpen = true }) { Text("Edit") }
                }
            }
            ErrorBanner(error)
            LazyColumn(
                modifier = Modifier.fillMaxSize(),
                contentPadding = PaddingValues(horizontal = 16.dp),
            ) {
                val systemPrompt = folder.data?.systemPrompt
                if (!systemPrompt.isNullOrBlank()) {
                    item(key = "prompt") {
                        Column(
                            modifier = Modifier.padding(
                                horizontal = 0.dp,
                                vertical = 14.dp,
                            ),
                        ) {
                            Text("System Prompt", fontWeight = FontWeight.SemiBold)
                            Text(systemPrompt, color = colors.textMuted)
                        }
                        HorizontalDivider()
                    }
                }
                val attached = folder.data?.files ?: JsonArray(emptyList())
                if (attached.isNotEmpty()) {
                    item(key = "files-header") {
                        Text(
                            "Files",
                            modifier = Modifier.padding(horizontal = 0.dp, vertical = 14.dp),
                            fontWeight = FontWeight.SemiBold,
                        )
                    }
                    items(attached.size, key = { "file-$it" }) { index ->
                        val file = attached[index] as? JsonObject
                        Text(
                            "📎 " + (file?.get("name")?.jsonPrimitive?.contentOrNull ?: "File"),
                            modifier = Modifier
                                .fillMaxWidth()
                                .padding(horizontal = 8.dp, vertical = 10.dp),
                            color = colors.text,
                        )
                        HorizontalDivider()
                    }
                }
                val folderAutomations = model?.automations?.filter { it.folderId == folder.id }.orEmpty()
                if (folderAutomations.isNotEmpty()) {
                    item(key = "automations-header") {
                        Text(
                            "Folder Automations",
                            modifier = Modifier.padding(horizontal = 0.dp, vertical = 14.dp),
                            fontWeight = FontWeight.SemiBold,
                        )
                    }
                    items(folderAutomations, key = { "automation-${it.id}" }) { automation ->
                        Row(
                            modifier = Modifier
                                .fillMaxWidth()
                                .padding(horizontal = 8.dp, vertical = 8.dp),
                            verticalAlignment = Alignment.CenterVertically,
                        ) {
                            Column(modifier = Modifier.weight(1f)) {
                                Text(automation.name, color = colors.text)
                                Text(
                                    automation.data.rrule,
                                    fontSize = 11.sp,
                                    color = colors.textMuted,
                                )
                            }
                            TextButton(onClick = { model?.runAutomationById(automation.id) }) {
                                Text("Run")
                            }
                            TextButton(onClick = { model?.toggleAutomationById(automation.id) }) {
                                Text(if (automation.isActive) "Pause" else "Resume")
                            }
                        }
                        HorizontalDivider()
                    }
                }

                item(key = "conversations-header") {
                    Text(
                        "Conversations",
                        modifier = Modifier.padding(horizontal = 0.dp, vertical = 14.dp),
                        fontWeight = FontWeight.SemiBold,
                    )
                }
                if (conversations.isEmpty()) {
                    item(key = "empty") {
                        Text(
                            stringResource(R.string.nui_no_conversations_in_this_folder),
                            modifier = Modifier.padding(horizontal = 0.dp, vertical = 12.dp),
                            style = MaterialTheme.typography.bodyMedium,
                        )
                    }
                } else {
                    items(conversations, key = { it.id }) { conversation ->
                        Text(
                            conversation.title,
                            modifier = Modifier
                                .fillMaxWidth()
                                .nuiPointer().clickable { onOpenConversation(conversation.id) }
                                .testTag("folder.conversation.${conversation.id}")
                                .padding(horizontal = 8.dp, vertical = 12.dp),
                        )
                        HorizontalDivider()
                    }
                }
            }
        }
    }

    if (editOpen) {
        AlertDialog(
            onDismissRequest = { editOpen = false },
            title = { Text("Edit Folder") },
            text = {
                Column(verticalArrangement = Arrangement.spacedBy(10.dp)) {
                    OutlinedTextField(
                        value = name,
                        onValueChange = { name = it },
                        label = { Text("Name") },
                        singleLine = true,
                    )
                    OutlinedTextField(
                        value = prompt,
                        onValueChange = { prompt = it },
                        label = { Text("System prompt") },
                        minLines = 3,
                        maxLines = 7,
                    )
                    files.forEachIndexed { index, value ->
                        val file = value as? JsonObject
                        Row(verticalAlignment = Alignment.CenterVertically) {
                            Text(
                                file?.get("name")?.jsonPrimitive?.contentOrNull ?: "File",
                                modifier = Modifier.weight(1f),
                            )
                            TextButton(
                                onClick = {
                                    files = JsonArray(files.filterIndexed { i, _ -> i != index })
                                },
                            ) { Text("Remove") }
                        }
                    }
                    Row(verticalAlignment = Alignment.CenterVertically) {
                        TextButton(
                            onClick = { picker.launch(arrayOf("*/*")) },
                            enabled = !uploading,
                        ) {
                            Text(if (uploading) "Uploading…" else "Add File")
                        }
                    }
                }
            },
            confirmButton = {
                TextButton(
                    onClick = {
                        editOpen = false
                        model?.updateFolder(
                            id = folder.id,
                            name = name,
                            systemPrompt = prompt,
                            files = files,
                        )
                    },
                ) { Text("Save") }
            },
            dismissButton = {
                TextButton(onClick = { editOpen = false }) { Text("Cancel") }
            },
        )
    }
}
