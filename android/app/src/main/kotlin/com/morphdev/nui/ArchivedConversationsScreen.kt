package com.morphdev.nui

import androidx.activity.compose.BackHandler
import android.content.Intent
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.items
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.rounded.ArrowBack
import androidx.compose.material.icons.rounded.Delete
import androidx.compose.material.icons.rounded.Info
import androidx.compose.material.icons.rounded.Refresh
import androidx.compose.material3.AlertDialog
import androidx.compose.material3.CircularProgressIndicator
import androidx.compose.material3.Icon
import androidx.compose.material3.IconButton
import androidx.compose.material3.OutlinedTextField
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.material3.TopAppBar
import androidx.compose.material3.ExperimentalMaterial3Api
import androidx.compose.material3.Scaffold
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.platform.LocalClipboardManager
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.text.AnnotatedString
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import androidx.core.content.FileProvider
import com.morphdev.nui.core.backends.openwebui.ConversationSummary
import com.morphdev.nui.ui.LocalNuiColors
import com.morphdev.nui.ui.NuiCenteredContent
import com.morphdev.nui.ui.nuiPointer

@OptIn(ExperimentalMaterial3Api::class)
@Composable
fun ArchivedConversationsScreen(model: NuiViewModel) {
    val colors = LocalNuiColors.current
    var deleteTarget by remember { mutableStateOf<ConversationSummary?>(null) }
    var query by remember { mutableStateOf("") }
    BackHandler(onBack = model::closeArchived)

    val filtered = remember(model.archivedConversations, query) {
        val value = query.trim()
        if (value.isEmpty()) {
            model.archivedConversations
        } else {
            model.archivedConversations.filter {
                it.title.contains(value, ignoreCase = true)
            }
        }
    }

    Scaffold(
        topBar = {
            TopAppBar(
                title = { Text("Archived Chats") },
                navigationIcon = {
                    IconButton(onClick = model::closeArchived) {
                        Icon(Icons.Rounded.ArrowBack, contentDescription = "Back")
                    }
                },
                actions = {
                    IconButton(onClick = model::loadArchived) {
                        Icon(Icons.Rounded.Refresh, contentDescription = "Refresh")
                    }
                },
            )
        },
    ) { padding ->
        NuiCenteredContent(modifier = Modifier.padding(padding)) {
            Column(
                modifier = Modifier.fillMaxSize(),
            ) {
                OutlinedTextField(
                    value = query,
                    onValueChange = { query = it },
                    label = { Text("Search archived chats") },
                    singleLine = true,
                    modifier = Modifier
                        .fillMaxWidth()
                        .padding(horizontal = 12.dp, vertical = 8.dp),
                )
                model.error?.let { ErrorBanner(it) }
                if (model.isLoadingArchived && model.archivedConversations.isEmpty()) {
                    Row(
                        modifier = Modifier
                            .fillMaxWidth()
                            .padding(32.dp),
                        horizontalArrangement = Arrangement.Center,
                    ) {
                        CircularProgressIndicator()
                    }
                } else if (filtered.isEmpty()) {
                    Column(
                        modifier = Modifier
                            .fillMaxSize()
                            .padding(24.dp),
                        horizontalAlignment = Alignment.CenterHorizontally,
                        verticalArrangement = Arrangement.Center,
                    ) {
                        Text(
                            if (query.isBlank()) "No Archived Chats" else "No Results",
                            fontSize = 20.sp,
                            fontWeight = FontWeight.SemiBold,
                        )
                        Text(
                            if (query.isBlank()) {
                                "Chats you archive will appear here."
                            } else {
                                "Try a different search."
                            },
                            color = colors.textMuted,
                            fontSize = 14.sp,
                        )
                    }
                } else {
                    LazyColumn(modifier = Modifier.fillMaxSize()) {
                        items(filtered, key = { it.id }) { conversation ->
                            Row(
                                modifier = Modifier
                                    .fillMaxWidth()
                                    .nuiPointer().clickable {
                                        model.closeArchived()
                                        model.openConversation(conversation.id)
                                    }
                                    .padding(horizontal = 18.dp, vertical = 14.dp),
                                verticalAlignment = Alignment.CenterVertically,
                            ) {
                                Column(modifier = Modifier.weight(1f)) {
                                    Text(
                                        conversation.title,
                                        fontSize = 16.sp,
                                        fontWeight = FontWeight.Medium,
                                        color = colors.text,
                                    )
                                    Text(
                                        "Archived",
                                        fontSize = 12.sp,
                                        color = colors.textMuted,
                                    )
                                }
                                TextButton(onClick = { model.unarchiveConversation(conversation) }) {
                                    Text("Unarchive")
                                }
                                IconButton(onClick = { model.showConversationInfo(conversation) }) {
                                    Icon(
                                        Icons.Rounded.Info,
                                        contentDescription = "Conversation info",
                                        tint = colors.textMuted,
                                    )
                                }
                                IconButton(onClick = { deleteTarget = conversation }) {
                                    Icon(
                                        Icons.Rounded.Delete,
                                        contentDescription = "Delete",
                                        tint = colors.danger,
                                    )
                                }
                            }
                        }
                    }
                }
            }
        }
    }

    deleteTarget?.let { target ->
        AlertDialog(
            onDismissRequest = { deleteTarget = null },
            title = { Text("Delete conversation?") },
            text = { Text("This removes the conversation from the server.") },
            confirmButton = {
                TextButton(
                    onClick = {
                        deleteTarget = null
                        model.deleteConversation(target.id)
                    },
                ) { Text("Delete") }
            },
            dismissButton = {
                TextButton(onClick = { deleteTarget = null }) { Text("Cancel") }
            },
        )
    }
}

@OptIn(ExperimentalMaterial3Api::class)
@Composable
fun ConversationInfoScreen(model: NuiViewModel, conversation: ConversationSummary) {
    val colors = LocalNuiColors.current
    val clipboard = LocalClipboardManager.current
    val context = LocalContext.current
    var renameOpen by remember { mutableStateOf(false) }
    var renameText by remember { mutableStateOf(conversation.title) }
    var deleteOpen by remember { mutableStateOf(false) }
    var folderPickerOpen by remember { mutableStateOf(false) }

    BackHandler(onBack = model::dismissConversationInfo)

    Scaffold(
        topBar = {
            TopAppBar(
                title = { Text("Conversation Info") },
                navigationIcon = {
                    IconButton(onClick = model::dismissConversationInfo) {
                        Icon(Icons.Rounded.ArrowBack, contentDescription = "Back")
                    }
                },
            )
        },
    ) { padding ->
        NuiCenteredContent(modifier = Modifier.padding(padding)) {
            Column(
                modifier = Modifier
                    .fillMaxSize()
                    .padding(horizontal = 18.dp),
                verticalArrangement = Arrangement.spacedBy(2.dp),
            ) {
                Spacer(Modifier.height(12.dp))
                Text(conversation.title, fontSize = 26.sp, fontWeight = FontWeight.SemiBold)
                Text(
                    if (conversation.archived) "Archived" else "Active",
                    color = colors.textMuted,
                    fontSize = 13.sp,
                )
                Spacer(Modifier.height(16.dp))
                InfoRow("Created", timestamp(conversation.createdAt))
                InfoRow("Updated", timestamp(conversation.updatedAt))
                InfoRow("Folder", model.folders.firstOrNull { it.id == conversation.folderId }?.name ?: "None")
                InfoRow("Messages", model.conversationInfoMessageCount?.toString() ?: "Loading…")
                InfoRow("Conversation ID", conversation.id)
                Spacer(Modifier.height(20.dp))
                ActionRow("Rename") {
                    renameText = conversation.title
                    renameOpen = true
                }
                ActionRow("Pin / Unpin") { model.togglePinned(conversation) }
                ActionRow("Clone") { model.cloneConversation(conversation) }
                ActionRow("Move to Folder") { folderPickerOpen = true }
                ActionRow(if (conversation.archived) "Unarchive" else "Archive") {
                    if (conversation.archived) {
                        model.unarchiveConversation(conversation)
                    } else {
                        model.archiveConversation(conversation)
                    }
                }
                ActionRow("Copy share link") {
                    model.shareConversation(conversation) { url ->
                        clipboard.setText(AnnotatedString(url))
                    }
                }
                ActionRow("Export JSON") {
                    model.exportConversation(conversation) { file ->
                        if (file != null) {
                            val uri = FileProvider.getUriForFile(
                                context,
                                "${context.packageName}.fileprovider",
                                file,
                            )
                            val intent = Intent(Intent.ACTION_SEND).apply {
                                type = "application/json"
                                putExtra(Intent.EXTRA_STREAM, uri)
                                addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION)
                            }
                            context.startActivity(
                                Intent.createChooser(intent, "Export conversation"),
                            )
                        }
                    }
                }
                ActionRow("Delete", destructive = true) { deleteOpen = true }
            }
        }
    }

    if (renameOpen) {
        AlertDialog(
            onDismissRequest = { renameOpen = false },
            title = { Text("Rename Conversation") },
            text = {
                androidx.compose.material3.OutlinedTextField(
                    value = renameText,
                    onValueChange = { renameText = it },
                    label = { Text("Title") },
                    singleLine = true,
                )
            },
            confirmButton = {
                TextButton(
                    onClick = {
                        renameOpen = false
                        model.renameConversation(conversation.id, renameText)
                        model.dismissConversationInfo()
                    },
                ) { Text("Save") }
            },
            dismissButton = {
                TextButton(onClick = { renameOpen = false }) { Text("Cancel") }
            },
        )
    }
    if (deleteOpen) {
        AlertDialog(
            onDismissRequest = { deleteOpen = false },
            title = { Text("Delete conversation?") },
            text = { Text("This removes the conversation from the server.") },
            confirmButton = {
                TextButton(
                    onClick = {
                        deleteOpen = false
                        model.deleteConversation(conversation.id)
                        model.dismissConversationInfo()
                    },
                ) { Text("Delete") }
            },
            dismissButton = {
                TextButton(onClick = { deleteOpen = false }) { Text("Cancel") }
            },
        )
    }
    if (folderPickerOpen) {
        AlertDialog(
            onDismissRequest = { folderPickerOpen = false },
            title = { Text("Move to Folder") },
            text = {
                Column {
                    TextButton(
                        onClick = {
                            model.assignConversation(conversation.id, null)
                            folderPickerOpen = false
                        },
                    ) { Text("No Folder") }
                    model.folders.forEach { folder ->
                        TextButton(
                            onClick = {
                                model.assignConversation(conversation.id, folder.id)
                                folderPickerOpen = false
                            },
                        ) { Text(folder.name) }
                    }
                }
            },
            confirmButton = {
                TextButton(onClick = { folderPickerOpen = false }) { Text("Cancel") }
            },
        )
    }
}

@Composable
private fun InfoRow(label: String, value: String) {
    val colors = LocalNuiColors.current
    Row(
        modifier = Modifier
            .fillMaxWidth()
            .padding(vertical = 8.dp),
    ) {
        Text(label, color = colors.textMuted, fontSize = 14.sp)
        Spacer(Modifier.weight(1f))
        Text(value, color = colors.text, fontSize = 14.sp)
    }
}

@Composable
private fun ActionRow(label: String, destructive: Boolean = false, onClick: () -> Unit) {
    val colors = LocalNuiColors.current
    Row(
        modifier = Modifier
            .fillMaxWidth()
            .height(48.dp)
            .nuiPointer().clickable(onClick = onClick),
        verticalAlignment = Alignment.CenterVertically,
    ) {
        Text(
            label,
            fontSize = 16.sp,
            color = if (destructive) colors.danger else colors.text,
        )
    }
}

private fun timestamp(value: Long): String {
    if (value <= 0) return "Unknown"
    val millis = when {
        value > 1_000_000_000_000_000_000L -> value / 1_000_000
        value > 1_000_000_000_000L -> value
        else -> value * 1_000
    }
    return java.text.DateFormat.getDateTimeInstance().format(java.util.Date(millis))
}
