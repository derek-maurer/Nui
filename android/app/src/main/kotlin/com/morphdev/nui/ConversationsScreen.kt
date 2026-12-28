package com.morphdev.nui

import android.text.format.DateUtils
import androidx.compose.foundation.ExperimentalFoundationApi
import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.combinedClickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.PaddingValues
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.WindowInsets
import androidx.compose.foundation.layout.asPaddingValues
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.navigationBars
import androidx.compose.foundation.layout.navigationBarsPadding
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.safeDrawing
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.layout.windowInsetsPadding
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.text.BasicTextField
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.rounded.ArrowBack
import androidx.compose.material.icons.rounded.Add
import androidx.compose.material.icons.rounded.Archive
import androidx.compose.material.icons.rounded.Bolt
import androidx.compose.material.icons.rounded.Cancel
import androidx.compose.material.icons.rounded.ChatBubbleOutline
import androidx.compose.material.icons.rounded.Description
import androidx.compose.material.icons.rounded.Folder
import androidx.compose.material.icons.rounded.FolderOpen
import androidx.compose.material.icons.rounded.KeyboardArrowDown
import androidx.compose.material.icons.rounded.KeyboardArrowRight
import androidx.compose.material.icons.rounded.PushPin
import androidx.compose.material.icons.rounded.Search
import androidx.compose.material.icons.rounded.Settings
import androidx.compose.material3.AlertDialog
import androidx.compose.material3.Button
import androidx.compose.material3.CircularProgressIndicator
import androidx.compose.material3.DropdownMenu
import androidx.compose.material3.DropdownMenuItem
import androidx.compose.material3.HorizontalDivider
import androidx.compose.material3.Icon
import androidx.compose.material3.IconButton
import androidx.compose.material3.OutlinedTextField
import androidx.compose.material3.Surface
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
import androidx.compose.ui.draw.clip
import androidx.compose.ui.focus.FocusRequester
import androidx.compose.ui.focus.focusRequester
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.SolidColor
import androidx.compose.ui.graphics.vector.ImageVector
import androidx.compose.ui.platform.LocalSoftwareKeyboardController
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.clearAndSetSemantics
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.TextStyle
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import androidx.compose.ui.window.Dialog
import androidx.compose.ui.window.DialogProperties
import com.morphdev.nui.core.backends.openwebui.ConversationSummary
import com.morphdev.nui.core.backends.openwebui.Folder
import com.morphdev.nui.ui.LocalNuiColors
import com.morphdev.nui.ui.nuiGlass
import kotlinx.coroutines.delay
import com.morphdev.nui.ui.nuiPointer

/**
 * Conversation drawer modelled on the iOS phone drawer: Nui wordmark and search
 * at the top, navigation tiles, folders, pinned/recents, and a Chat/Settings
 * footer. Row actions live behind a long press rather than a persistent menu.
 */
@Composable
fun ConversationsScreen(
    conversations: List<ConversationSummary>,
    activeId: String?,
    isLoading: Boolean,
    error: String?,
    onOpen: (String) -> Unit,
    onRename: (String, String) -> Unit,
    onDelete: (String) -> Unit,
    onNewChat: () -> Unit,
    folders: List<Folder> = emptyList(),
    onMove: (String, String?) -> Unit = { _, _ -> },
    showServerActions: Boolean = true,
    onTogglePin: (ConversationSummary) -> Unit = {},
    onClone: (ConversationSummary) -> Unit = {},
    onArchive: (ConversationSummary) -> Unit = {},
    onShare: (ConversationSummary) -> Unit = {},
    onInfo: (ConversationSummary) -> Unit = {},
    onNotes: (() -> Unit)? = null,
    onFolders: (() -> Unit)? = null,
    onAutomations: (() -> Unit)? = null,
    onOpenArchived: (() -> Unit)? = null,
    hasMore: Boolean = false,
    isLoadingMore: Boolean = false,
    onLoadMore: () -> Unit = {},
    onOpenFolder: (Folder) -> Unit = {},
    onSettings: (() -> Unit)? = null,
) {
    val colors = LocalNuiColors.current
    var searchOpen by remember { mutableStateOf(false) }
    var renameTarget by remember { mutableStateOf<ConversationSummary?>(null) }
    var renameText by remember { mutableStateOf("") }
    var deleteTarget by remember { mutableStateOf<ConversationSummary?>(null) }
    var moveTarget by remember { mutableStateOf<ConversationSummary?>(null) }
    var openFolderIds by remember { mutableStateOf<Set<String>>(emptySet()) }
    val sortedConversations = conversations.sortedByDescending { it.updatedAt }
    val pinned = sortedConversations.filter { it.pinned }
    val recent = sortedConversations.filterNot { it.pinned }
    val visibleFolders = folders
        .sortedWith(
            compareByDescending<Folder> { folder ->
                maxOf(
                    folder.updatedAt,
                    conversations
                        .filter { it.folderId == folder.id }
                        .maxOfOrNull { it.updatedAt } ?: 0,
                )
            }.thenBy { it.name.lowercase() },
        )
        .take(3)

    val navigationBarInset = WindowInsets.navigationBars
        .asPaddingValues()
        .calculateBottomPadding()
    val footerClearance = 46.dp + 8.dp + 10.dp + navigationBarInset + 12.dp

    Box(
        modifier = Modifier
            .fillMaxSize()
            .background(colors.drawerBackground),
    ) {
        Column(modifier = Modifier.fillMaxSize()) {
            DrawerHeader(
                onOpenSearch = { searchOpen = true },
            )

            ErrorBanner(error)

            LazyColumn(
                modifier = Modifier.weight(1f),
                contentPadding = PaddingValues(
                    start = 16.dp,
                    end = 16.dp,
                    top = 6.dp,
                    bottom = footerClearance,
                ),
            ) {
                if (onNotes != null) {
                    item(key = "nav-notes") {
                        DrawerTile(
                            icon = Icons.Rounded.Description,
                            label = stringResource(R.string.nui_notes),
                            onClick = onNotes,
                        )
                    }
                }
                if (onAutomations != null) {
                    item(key = "nav-automations") {
                        DrawerTile(
                            icon = Icons.Rounded.Bolt,
                            label = stringResource(R.string.nui_automations),
                            onClick = onAutomations,
                        )
                    }
                }
                if (onOpenArchived != null) {
                    item(key = "nav-archived") {
                        DrawerTile(
                            icon = Icons.Rounded.Archive,
                            label = "Archived Chats",
                            onClick = onOpenArchived,
                        )
                    }
                }
                if (onFolders != null) {
                    item(key = "folders-header") {
                        FoldersHeader(onFolders)
                    }
                    items(visibleFolders, key = { "folder-${it.id}" }) { folder ->
                        FolderSection(
                            folder = folder,
                            conversations = conversations,
                            activeId = activeId,
                            expanded = folder.id in openFolderIds,
                            showServerActions = showServerActions,
                            onToggle = {
                                openFolderIds = if (folder.id in openFolderIds) {
                                    openFolderIds - folder.id
                                } else {
                                    openFolderIds + folder.id
                                }
                            },
                            onOpen = onOpen,
                            onTogglePin = onTogglePin,
                            onRename = {
                                renameText = it.title
                                renameTarget = it
                            },
                            onClone = onClone,
                            onArchive = onArchive,
                            onMove = { moveTarget = it },
                            onShare = onShare,
                            onDelete = { deleteTarget = it },
                            onSeeAll = { onOpenFolder(folder) },
                        )
                    }
                }

                if (pinned.isNotEmpty()) {
                    item(key = "section-pinned") {
                        SectionHeader(stringResource(R.string.nui_pinned))
                    }
                    items(pinned, key = { "pinned-${it.id}" }) { conversation ->
                        ConversationRow(
                            conversation = conversation,
                            active = conversation.id == activeId,
                            showServerActions = showServerActions,
                            onOpen = { onOpen(conversation.id) },
                            onTogglePin = { onTogglePin(conversation) },
                            onRename = {
                                renameTarget = conversation
                                renameText = conversation.title
                            },
                            onClone = { onClone(conversation) },
                            onArchive = { onArchive(conversation) },
                            onMove = { moveTarget = conversation },
                            onShare = { onShare(conversation) },
                            onInfo = { onInfo(conversation) },
                            onDelete = { deleteTarget = conversation },
                        )
                    }
                }

                if (recent.isNotEmpty()) {
                    item(key = "section-recent") {
                        SectionHeader(stringResource(R.string.nui_recents))
                    }
                    items(recent, key = { it.id }) { conversation ->
                        ConversationRow(
                            conversation = conversation,
                            active = conversation.id == activeId,
                            showServerActions = showServerActions,
                            onOpen = { onOpen(conversation.id) },
                            onTogglePin = { onTogglePin(conversation) },
                            onRename = {
                                renameTarget = conversation
                                renameText = conversation.title
                            },
                            onClone = { onClone(conversation) },
                            onArchive = { onArchive(conversation) },
                            onMove = { moveTarget = conversation },
                            onShare = { onShare(conversation) },
                            onInfo = { onInfo(conversation) },
                            onDelete = { deleteTarget = conversation },
                        )
                    }
                }

                if (isLoading && conversations.isEmpty()) {
                    item(key = "loading") {
                        LoadingRow()
                    }
                } else if (conversations.isEmpty()) {
                    item(key = "empty") {
                        Text(
                            stringResource(R.string.nui_no_conversations_yet),
                            fontSize = 14.sp,
                            color = colors.textMuted,
                            modifier = Modifier
                                .fillMaxWidth()
                                .padding(top = 32.dp),
                        )
                    }
                } else if (hasMore) {
                    item(key = "load-more") {
                        Row(
                            modifier = Modifier
                                .fillMaxWidth()
                                .padding(vertical = 12.dp),
                            horizontalArrangement = Arrangement.Center,
                        ) {
                            if (isLoadingMore) {
                                CircularProgressIndicator(modifier = Modifier.size(18.dp))
                            } else {
                                TextButton(onClick = onLoadMore) {
                                    Text("Load more")
                                }
                            }
                        }
                    }
                }
            }
        }
        DrawerFooter(
            onNewChat = onNewChat,
            onSettings = onSettings,
            modifier = Modifier.align(Alignment.BottomCenter),
        )
    }

    if (searchOpen) {
        ConversationSearchDialog(
            conversations = conversations,
            activeId = activeId,
            isLoading = isLoading,
            onDismiss = { searchOpen = false },
            onOpen = { id ->
                searchOpen = false
                onOpen(id)
            },
        )
    }

    renameTarget?.let { target ->
        AlertDialog(
            onDismissRequest = { renameTarget = null },
            title = { Text(stringResource(R.string.nui_rename_conversation)) },
            text = {
                OutlinedTextField(
                    value = renameText,
                    onValueChange = { renameText = it },
                    label = { Text(stringResource(R.string.nui_title)) },
                    modifier = Modifier.testTag("conversation.rename.field"),
                    singleLine = true,
                )
            },
            confirmButton = {
                Button(
                    onClick = {
                        val title = renameText.trim()
                        renameTarget = null
                        if (title.isNotEmpty()) onRename(target.id, title)
                    },
                ) { Text(stringResource(R.string.nui_save)) }
            },
            dismissButton = {
                TextButton(onClick = { renameTarget = null }) {
                    Text(stringResource(R.string.nui_cancel))
                }
            },
        )
    }

    moveTarget?.let { target ->
        AlertDialog(
            onDismissRequest = { moveTarget = null },
            title = { Text(stringResource(R.string.nui_move_to_folder)) },
            text = {
                Column {
                    TextButton(
                        onClick = {
                            moveTarget = null
                            onMove(target.id, null)
                        },
                    ) { Text(stringResource(R.string.nui_no_folder)) }
                    folders.forEach { folder ->
                        TextButton(
                            onClick = {
                                moveTarget = null
                                onMove(target.id, folder.id)
                            },
                        ) { Text(folder.name) }
                    }
                }
            },
            confirmButton = {
                TextButton(onClick = { moveTarget = null }) {
                    Text(stringResource(R.string.nui_cancel))
                }
            },
        )
    }

    deleteTarget?.let { target ->
        AlertDialog(
            onDismissRequest = { deleteTarget = null },
            title = { Text(stringResource(R.string.nui_delete_conversation)) },
            text = {
                Text(
                    stringResource(
                        R.string.nui_delete_conversation_confirm,
                        target.title,
                    ),
                )
            },
            confirmButton = {
                Button(
                    onClick = {
                        deleteTarget = null
                        onDelete(target.id)
                    },
                ) { Text(stringResource(R.string.nui_delete)) }
            },
            dismissButton = {
                TextButton(onClick = { deleteTarget = null }) {
                    Text(stringResource(R.string.nui_cancel))
                }
            },
        )
    }
}

@Composable
private fun DrawerHeader(onOpenSearch: () -> Unit) {
    val colors = LocalNuiColors.current

    Row(
        modifier = Modifier
            .fillMaxWidth()
            .padding(horizontal = 20.dp)
            .padding(top = 8.dp, bottom = 10.dp),
        verticalAlignment = Alignment.CenterVertically,
    ) {
        Text(
            stringResource(R.string.app_name),
            fontSize = 26.sp,
            fontWeight = FontWeight.Bold,
            letterSpacing = (-0.6).sp,
            color = colors.text,
        )
        Spacer(Modifier.weight(1f))
        IconButton(
            onClick = onOpenSearch,
            modifier = Modifier
                .size(44.dp)
                .background(colors.text.copy(alpha = 0.06f), CircleShape),
        ) {
            Icon(
                Icons.Rounded.Search,
                contentDescription = stringResource(R.string.nui_search_conversations),
                modifier = Modifier.size(17.dp),
                tint = colors.text,
            )
        }
    }
}

/**
 * Full-screen modal search opened from the drawer's magnifying glass. The
 * field takes focus as soon as the screen appears so the keyboard opens, and
 * the loaded conversations filter beneath it as the query changes.
 */
@Composable
private fun ConversationSearchDialog(
    conversations: List<ConversationSummary>,
    activeId: String?,
    isLoading: Boolean,
    onDismiss: () -> Unit,
    onOpen: (String) -> Unit,
) {
    val colors = LocalNuiColors.current
    val focusRequester = remember { FocusRequester() }
    val keyboard = LocalSoftwareKeyboardController.current
    var query by remember { mutableStateOf("") }
    val needle = query.trim()
    val results = remember(conversations, needle) {
        conversations
            .filter { needle.isEmpty() || it.title.contains(needle, ignoreCase = true) }
            .sortedByDescending { it.updatedAt }
    }

    LaunchedEffect(Unit) {
        // Let the dialog window attach before taking focus; focusing in the
        // same frame loses the keyboard request.
        delay(120)
        focusRequester.requestFocus()
        keyboard?.show()
    }

    Dialog(
        onDismissRequest = onDismiss,
        properties = DialogProperties(
            usePlatformDefaultWidth = false,
            decorFitsSystemWindows = false,
        ),
    ) {
        Surface(
            modifier = Modifier
                .fillMaxSize()
                .testTag("conversation.search.screen"),
            color = colors.drawerBackground,
        ) {
            Column(
                modifier = Modifier
                    .fillMaxSize()
                    .windowInsetsPadding(WindowInsets.safeDrawing),
            ) {
                Row(
                    modifier = Modifier
                        .fillMaxWidth()
                        .padding(horizontal = 12.dp)
                        .padding(top = 8.dp, bottom = 10.dp),
                    verticalAlignment = Alignment.CenterVertically,
                ) {
                    IconButton(
                        onClick = onDismiss,
                        modifier = Modifier
                            .size(44.dp)
                            .testTag("conversation.search.close"),
                    ) {
                        Icon(
                            Icons.AutoMirrored.Rounded.ArrowBack,
                            contentDescription = stringResource(R.string.nui_cancel),
                            modifier = Modifier.size(20.dp),
                            tint = colors.text,
                        )
                    }
                    Spacer(Modifier.width(4.dp))
                    Row(
                        modifier = Modifier
                            .weight(1f)
                            .height(44.dp)
                            .clip(RoundedCornerShape(999.dp))
                            .background(colors.text.copy(alpha = 0.06f))
                            .padding(start = 12.dp, end = 4.dp),
                        verticalAlignment = Alignment.CenterVertically,
                    ) {
                        Icon(
                            Icons.Rounded.Search,
                            contentDescription = null,
                            modifier = Modifier.size(16.dp),
                            tint = colors.textMuted,
                        )
                        Spacer(Modifier.width(8.dp))
                        Box(modifier = Modifier.weight(1f)) {
                            if (query.isEmpty()) {
                                Text(
                                    stringResource(R.string.nui_search_conversations),
                                    fontSize = 15.sp,
                                    color = colors.textMuted,
                                    maxLines = 1,
                                )
                            }
                            BasicTextField(
                                value = query,
                                onValueChange = { query = it },
                                singleLine = true,
                                textStyle = TextStyle(fontSize = 16.sp, color = colors.text),
                                cursorBrush = SolidColor(colors.accent),
                                modifier = Modifier
                                    .fillMaxWidth()
                                    .focusRequester(focusRequester)
                                    .testTag("conversation.search"),
                            )
                        }
                        if (query.isNotEmpty()) {
                            IconButton(
                                onClick = { query = "" },
                                modifier = Modifier.size(34.dp),
                            ) {
                                Icon(
                                    Icons.Rounded.Cancel,
                                    contentDescription = stringResource(
                                        R.string.nui_clear_search,
                                    ),
                                    modifier = Modifier.size(16.dp),
                                    tint = colors.textMuted,
                                )
                            }
                        }
                    }
                }

                if (isLoading && conversations.isEmpty()) {
                    Box(
                        modifier = Modifier.fillMaxSize(),
                        contentAlignment = Alignment.Center,
                    ) {
                        LoadingRow()
                    }
                } else if (results.isEmpty()) {
                    Column(
                        modifier = Modifier
                            .fillMaxSize()
                            .padding(horizontal = 24.dp),
                        horizontalAlignment = Alignment.CenterHorizontally,
                        verticalArrangement = Arrangement.Center,
                    ) {
                        Icon(
                            Icons.Rounded.Search,
                            contentDescription = null,
                            modifier = Modifier.size(34.dp),
                            tint = colors.textFaint,
                        )
                        Spacer(Modifier.height(10.dp))
                        Text(
                            stringResource(
                                if (needle.isEmpty()) {
                                    R.string.nui_no_conversations_yet
                                } else {
                                    R.string.nui_no_conversations_found
                                },
                            ),
                            fontSize = 16.sp,
                            fontWeight = FontWeight.SemiBold,
                            color = colors.text,
                        )
                        if (needle.isNotEmpty()) {
                            Spacer(Modifier.height(4.dp))
                            Text(
                                stringResource(R.string.nui_try_a_different_search),
                                fontSize = 13.sp,
                                color = colors.textMuted,
                            )
                        }
                    }
                } else {
                    LazyColumn(
                        modifier = Modifier.fillMaxSize(),
                        contentPadding = PaddingValues(
                            start = 16.dp,
                            end = 16.dp,
                            top = 4.dp,
                            bottom = 16.dp,
                        ),
                    ) {
                        item(key = "search-header") {
                            SectionHeader(
                                stringResource(
                                    if (needle.isEmpty()) {
                                        R.string.nui_all_conversations
                                    } else {
                                        R.string.nui_results
                                    },
                                ),
                            )
                        }
                        items(results, key = { it.id }) { conversation ->
                            SearchResultRow(
                                conversation = conversation,
                                active = conversation.id == activeId,
                                onClick = { onOpen(conversation.id) },
                            )
                        }
                    }
                }
            }
        }
    }
}

@Composable
private fun SearchResultRow(
    conversation: ConversationSummary,
    active: Boolean,
    onClick: () -> Unit,
) {
    val colors = LocalNuiColors.current
    Row(
        modifier = Modifier
            .fillMaxWidth()
            .height(56.dp)
            .clip(RoundedCornerShape(14.dp))
            .background(
                if (active) colors.text.copy(alpha = 0.07f) else Color.Transparent,
            )
            .nuiPointer().clickable(role = Role.Button, onClick = onClick)
            .padding(horizontal = 10.dp)
            .testTag("conversation.search.row.${conversation.id}"),
        verticalAlignment = Alignment.CenterVertically,
    ) {
        if (conversation.active) {
            CircularProgressIndicator(
                modifier = Modifier
                    .size(12.dp)
                    .semantics { contentDescription = "Generating" },
                color = colors.accent,
                strokeWidth = 1.5.dp,
            )
            Spacer(Modifier.width(6.dp))
        } else if (conversation.isUnread && !active) {
            Box(
                modifier = Modifier
                    .size(6.dp)
                    .semantics { contentDescription = "Unread" }
                    .background(colors.accent, CircleShape),
            )
            Spacer(Modifier.width(8.dp))
        }
        Icon(
            if (conversation.pinned) Icons.Rounded.PushPin else Icons.Rounded.ChatBubbleOutline,
            contentDescription = null,
            modifier = Modifier.size(15.dp),
            tint = colors.textFaint,
        )
        Spacer(Modifier.width(10.dp))
        Column(modifier = Modifier.weight(1f)) {
            Text(
                conversation.title.ifEmpty { stringResource(R.string.shortcut_new_chat) },
                fontSize = 15.sp,
                color = colors.text,
                maxLines = 1,
                overflow = TextOverflow.Ellipsis,
            )
            val timestamp = conversationRelativeTime(conversation.updatedAt)
            if (timestamp.isNotEmpty()) {
                Text(
                    timestamp,
                    fontSize = 11.sp,
                    color = colors.textFaint,
                    maxLines = 1,
                )
            }
        }
    }
}

private fun compactUnreadCount(count: Int): String {
    if (count >= 1_000) {
        val thousands = count / 1_000.0
        val formatted = if (count % 1_000 == 0) {
            thousands.toInt().toString()
        } else {
            java.util.Locale.US.let { locale -> String.format(locale, "%.1f", thousands) }
        }
        return "${formatted}k"
    }
    return count.toString()
}

@Composable
internal fun UnreadCountBadge(count: Int, modifier: Modifier = Modifier) {
    val colors = LocalNuiColors.current
    Text(
        compactUnreadCount(count),
        fontSize = 10.sp,
        fontWeight = FontWeight.SemiBold,
        color = colors.accentText,
        maxLines = 1,
        modifier = modifier
            .clearAndSetSemantics {
                contentDescription = "${compactUnreadCount(count)} unread"
            }
            .background(colors.accent.copy(alpha = 0.16f), RoundedCornerShape(5.dp))
            .padding(horizontal = 5.dp, vertical = 2.dp),
    )
}

private fun conversationRelativeTime(value: Long): String {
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

@Composable
private fun DrawerTile(icon: ImageVector, label: String, onClick: () -> Unit) {
    val colors = LocalNuiColors.current
    Row(
        modifier = Modifier
            .fillMaxWidth()
            .height(48.dp)
            .nuiPointer().clickable(role = Role.Button, onClick = onClick)
            .padding(vertical = 2.dp)
            .clip(RoundedCornerShape(10.dp))
            .padding(horizontal = 8.dp),
        verticalAlignment = Alignment.CenterVertically,
    ) {
        Box(modifier = Modifier.width(22.dp), contentAlignment = Alignment.CenterStart) {
            Icon(
                icon,
                contentDescription = null,
                modifier = Modifier.size(17.dp),
                tint = colors.text,
            )
        }
        Spacer(Modifier.width(12.dp))
        Text(label, fontSize = 15.sp, color = colors.text)
    }
}

@Composable
private fun FoldersHeader(onFolders: () -> Unit) {
    val colors = LocalNuiColors.current
    Row(
        modifier = Modifier
            .fillMaxWidth()
            .padding(start = 8.dp, end = 4.dp, top = 20.dp, bottom = 4.dp),
        verticalAlignment = Alignment.CenterVertically,
    ) {
        Text(
            stringResource(R.string.nui_folders),
            fontSize = 17.sp,
            fontWeight = FontWeight.SemiBold,
            color = colors.text,
        )
        Spacer(Modifier.weight(1f))
        IconButton(onClick = onFolders, modifier = Modifier.size(32.dp)) {
            Icon(
                Icons.Rounded.Add,
                contentDescription = stringResource(R.string.nui_new_folder),
                modifier = Modifier.size(16.dp),
                tint = colors.textMuted,
            )
        }
    }
}

@Composable
private fun FolderSection(
    folder: Folder,
    conversations: List<ConversationSummary>,
    activeId: String?,
    expanded: Boolean,
    showServerActions: Boolean,
    onToggle: () -> Unit,
    onOpen: (String) -> Unit,
    onTogglePin: (ConversationSummary) -> Unit,
    onRename: (ConversationSummary) -> Unit,
    onClone: (ConversationSummary) -> Unit,
    onArchive: (ConversationSummary) -> Unit,
    onMove: (ConversationSummary) -> Unit,
    onShare: (ConversationSummary) -> Unit,
    onDelete: (ConversationSummary) -> Unit,
    onSeeAll: () -> Unit,
) {
    val colors = LocalNuiColors.current
    val folderConversations = conversations
        .filter { it.folderId == folder.id }
        .sortedByDescending { it.updatedAt }

    Column {
        Row(
            modifier = Modifier
                .fillMaxWidth()
                .height(48.dp)
                .nuiPointer().clickable(role = Role.Button, onClick = onToggle)
                .padding(vertical = 2.dp)
                .clip(RoundedCornerShape(10.dp))
                .padding(horizontal = 8.dp),
            verticalAlignment = Alignment.CenterVertically,
        ) {
            Box(modifier = Modifier.width(22.dp), contentAlignment = Alignment.CenterStart) {
                Icon(
                    if (expanded) Icons.Rounded.FolderOpen else Icons.Rounded.Folder,
                    contentDescription = null,
                    modifier = Modifier.size(17.dp),
                    tint = colors.textMuted,
                )
            }
            Spacer(Modifier.width(12.dp))
            Text(
                folder.name,
                fontSize = 15.sp,
                color = colors.text,
                maxLines = 1,
                overflow = TextOverflow.Ellipsis,
            )
            Spacer(Modifier.width(4.dp))
            Spacer(Modifier.weight(1f))
            if (folder.unreadCount > 0) {
                UnreadCountBadge(folder.unreadCount)
                Spacer(Modifier.width(6.dp))
            }
            if (folderConversations.isNotEmpty()) {
                Text(
                    folderConversations.size.toString(),
                    fontSize = 12.sp,
                    fontWeight = FontWeight.Medium,
                    color = colors.textMuted,
                )
            }
            Spacer(Modifier.width(6.dp))
            Icon(
                if (expanded) Icons.Rounded.KeyboardArrowDown else Icons.Rounded.KeyboardArrowRight,
                contentDescription = null,
                modifier = Modifier.size(13.dp),
                tint = colors.textFaint,
            )
        }

        if (expanded) {
            Column(
                modifier = Modifier.padding(bottom = 4.dp),
                verticalArrangement = Arrangement.spacedBy(1.dp),
            ) {
                folderConversations.take(4).forEach { conversation ->
                    ConversationRow(
                        conversation = conversation,
                        active = conversation.id == activeId,
                        showServerActions = showServerActions,
                        indented = true,
                        onOpen = { onOpen(conversation.id) },
                        onTogglePin = { onTogglePin(conversation) },
                        onRename = { onRename(conversation) },
                        onClone = { onClone(conversation) },
                        onArchive = { onArchive(conversation) },
                        onMove = { onMove(conversation) },
                        onShare = { onShare(conversation) },
                        onDelete = { onDelete(conversation) },
                    )
                }
                if (folderConversations.isEmpty()) {
                    Text(
                        stringResource(R.string.nui_no_conversations_in_this_folder),
                        fontSize = 13.sp,
                        color = colors.textFaint,
                        modifier = Modifier.padding(start = 42.dp, top = 6.dp, bottom = 6.dp),
                    )
                }
                Text(
                    stringResource(R.string.nui_see_all_conversations),
                    fontSize = 13.sp,
                    color = colors.textMuted,
                    modifier = Modifier
                        .clip(RoundedCornerShape(8.dp))
                        .nuiPointer().clickable(role = Role.Button, onClick = onSeeAll)
                        .padding(start = 42.dp, top = 6.dp, bottom = 6.dp, end = 8.dp),
                )
            }
        }
    }
}

@Composable
private fun SectionHeader(title: String) {
    val colors = LocalNuiColors.current
    Text(
        title,
        fontSize = 17.sp,
        fontWeight = FontWeight.SemiBold,
        color = colors.text,
        modifier = Modifier.padding(start = 8.dp, top = 20.dp, bottom = 4.dp),
    )
}

@OptIn(ExperimentalFoundationApi::class)
@Composable
private fun ConversationRow(
    conversation: ConversationSummary,
    active: Boolean,
    showServerActions: Boolean,
    onOpen: () -> Unit,
    onTogglePin: () -> Unit,
    onRename: () -> Unit,
    onClone: () -> Unit,
    onArchive: () -> Unit,
    onMove: () -> Unit,
    onShare: () -> Unit,
    onInfo: () -> Unit = {},
    onDelete: () -> Unit,
    indented: Boolean = false,
) {
    val colors = LocalNuiColors.current
    var menuOpen by remember { mutableStateOf(false) }

    Box {
        Row(
            modifier = Modifier
                .fillMaxWidth()
                .height(48.dp)
                .combinedClickable(
                    onClick = onOpen,
                    onLongClickLabel = stringResource(R.string.nui_conversation_actions),
                    onLongClick = { menuOpen = true },
                    role = Role.Button,
                )
                .testTag("conversation.row.${conversation.id}"),
            verticalAlignment = Alignment.CenterVertically,
        ) {
            Row(
                modifier = Modifier
                    .fillMaxWidth()
                    .height(40.dp)
                    .clip(RoundedCornerShape(14.dp))
                    .background(
                        if (active) colors.text.copy(alpha = 0.07f) else Color.Transparent,
                    )
                    .padding(start = if (indented) 42.dp else 8.dp, end = 8.dp),
                verticalAlignment = Alignment.CenterVertically,
            ) {
                if (conversation.active) {
                    CircularProgressIndicator(
                        modifier = Modifier
                            .size(12.dp)
                            .semantics { contentDescription = "Generating" },
                        color = colors.accent,
                        strokeWidth = 1.5.dp,
                    )
                    Spacer(Modifier.width(6.dp))
                } else if (conversation.isUnread && !active) {
                    Box(
                        modifier = Modifier
                            .size(6.dp)
                            .semantics { contentDescription = "Unread" }
                            .background(colors.accent, CircleShape),
                    )
                    Spacer(Modifier.width(8.dp))
                }
                Text(
                    conversation.title.ifEmpty { stringResource(R.string.shortcut_new_chat) },
                    fontSize = if (indented) 14.sp else 15.sp,
                    color = colors.text,
                    maxLines = 1,
                    overflow = TextOverflow.Ellipsis,
                )
            }
        }

        DropdownMenu(
            expanded = menuOpen,
            onDismissRequest = { menuOpen = false },
        ) {
            if (showServerActions) {
                DropdownMenuItem(
                    text = {
                        Text(
                            stringResource(
                                if (conversation.pinned) {
                                    R.string.nui_unpin
                                } else {
                                    R.string.nui_pin
                                },
                            ),
                        )
                    },
                    onClick = {
                        menuOpen = false
                        onTogglePin()
                    },
                )
            }
            DropdownMenuItem(
                text = { Text(stringResource(R.string.nui_rename)) },
                onClick = {
                    menuOpen = false
                    onRename()
                },
            )
            DropdownMenuItem(
                text = { Text("Info") },
                onClick = {
                    menuOpen = false
                    onInfo()
                },
            )
            if (showServerActions) {
                DropdownMenuItem(
                    text = { Text(stringResource(R.string.nui_clone)) },
                    onClick = {
                        menuOpen = false
                        onClone()
                    },
                )
                DropdownMenuItem(
                    text = { Text(stringResource(R.string.nui_archive)) },
                    onClick = {
                        menuOpen = false
                        onArchive()
                    },
                )
            }
            DropdownMenuItem(
                text = { Text(stringResource(R.string.nui_move_to_folder)) },
                onClick = {
                    menuOpen = false
                    onMove()
                },
            )
            if (showServerActions) {
                DropdownMenuItem(
                    text = { Text(stringResource(R.string.nui_copy_share_link)) },
                    onClick = {
                        menuOpen = false
                        onShare()
                    },
                )
            }
            HorizontalDivider()
            DropdownMenuItem(
                text = { Text(stringResource(R.string.nui_delete)) },
                onClick = {
                    menuOpen = false
                    onDelete()
                },
            )
        }
    }
}

@Composable
private fun DrawerFooter(
    onNewChat: () -> Unit,
    onSettings: (() -> Unit)?,
    modifier: Modifier = Modifier,
) {
    val colors = LocalNuiColors.current
    Row(
        modifier = modifier
            .fillMaxWidth()
            .padding(horizontal = 20.dp)
            .padding(top = 8.dp, bottom = 10.dp)
            .navigationBarsPadding(),
        verticalAlignment = Alignment.CenterVertically,
    ) {
        Row(
            modifier = Modifier
                .nuiGlass(
                    RoundedCornerShape(999.dp),
                    accentTint = true,
                    shadowElevation = 6.dp,
                )
                .nuiPointer().clickable(role = Role.Button, onClick = onNewChat)
                .padding(horizontal = 18.dp)
                .height(46.dp),
            verticalAlignment = Alignment.CenterVertically,
        ) {
            Icon(
                Icons.Rounded.Add,
                contentDescription = null,
                modifier = Modifier.size(15.dp),
                tint = colors.onAccent,
            )
            Spacer(Modifier.width(6.dp))
            Text(
                stringResource(R.string.nui_chat),
                fontSize = 15.sp,
                fontWeight = FontWeight.SemiBold,
                color = colors.onAccent,
            )
        }
        Spacer(Modifier.weight(1f))
        if (onSettings != null) {
            IconButton(
                onClick = onSettings,
                modifier = Modifier
                    .size(46.dp)
                    .background(colors.text.copy(alpha = 0.06f), CircleShape),
            ) {
                Icon(
                    Icons.Rounded.Settings,
                    contentDescription = stringResource(R.string.nui_settings),
                    modifier = Modifier.size(18.dp),
                    tint = colors.text,
                )
            }
        }
    }
}

@Composable
private fun LoadingRow() {
    val colors = LocalNuiColors.current
    Row(
        modifier = Modifier.padding(horizontal = 8.dp, vertical = 14.dp),
        verticalAlignment = Alignment.CenterVertically,
        horizontalArrangement = Arrangement.spacedBy(8.dp),
    ) {
        CircularProgressIndicator(modifier = Modifier.size(16.dp), strokeWidth = 2.dp)
        Text(
            stringResource(R.string.nui_loading_conversations),
            fontSize = 13.sp,
            color = colors.textMuted,
        )
    }
}
