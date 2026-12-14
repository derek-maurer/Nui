@file:OptIn(androidx.compose.material3.ExperimentalMaterial3Api::class)

package com.morphdev.OpenNativeUI

import androidx.activity.compose.BackHandler
import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.horizontalScroll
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
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.rounded.ArrowBack
import androidx.compose.material.icons.rounded.Add
import androidx.compose.material.icons.rounded.Close
import androidx.compose.material.icons.rounded.MoreVert
import androidx.compose.material.icons.rounded.Refresh
import androidx.compose.material.icons.rounded.Schedule
import androidx.compose.material.icons.rounded.Search
import androidx.compose.material3.AlertDialog
import androidx.compose.material3.Button
import androidx.compose.material3.CircularProgressIndicator
import androidx.compose.material3.DropdownMenu
import androidx.compose.material3.DropdownMenuItem
import androidx.compose.material3.FilterChip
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
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.semantics.selected
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import com.morphdev.OpenNativeUI.core.backends.openwebui.Automation
import com.morphdev.OpenNativeUI.core.backends.openwebui.AutomationRun
import com.morphdev.OpenNativeUI.core.backends.openwebui.AutomationSchedule
import com.morphdev.OpenNativeUI.ui.LocalNuiColors
import com.morphdev.OpenNativeUI.ui.NuiEmptyState
import java.text.DateFormat
import java.util.Date

@Composable
fun AutomationsScreen(
    automations: List<Automation>,
    isLoading: Boolean,
    error: String?,
    onOpen: (String) -> Unit,
    onCreate: (String, String, String) -> Unit,
    onNew: (() -> Unit)? = null,
    onEdit: (Automation) -> Unit = {},
    onDuplicate: (Automation) -> Unit = {},
    onRefresh: (() -> Unit)? = null,
    onSearch: (String) -> Unit = {},
    onFilter: (String?) -> Unit = {},
    onLoadMore: () -> Unit = {},
    isLoadingMore: Boolean = false,
    hasMore: Boolean = false,
    onClose: () -> Unit,
) {
    var createOpen by remember { mutableStateOf(false) }
    var name by remember { mutableStateOf("") }
    var prompt by remember { mutableStateOf("") }
    var rrule by remember { mutableStateOf("RRULE:FREQ=DAILY;BYHOUR=9;BYMINUTE=0") }

    BackHandler(onBack = onClose)

    Scaffold(
        topBar = {
            TopAppBar(
                title = { Text(stringResource(R.string.nui_automations)) },
                navigationIcon = {
                    IconButton(onClick = onClose) {
                        Icon(
                            Icons.AutoMirrored.Rounded.ArrowBack,
                            contentDescription = stringResource(R.string.nui_back_to_chat),
                        )
                    }
                },
                actions = {
                    if (onRefresh != null) {
                        IconButton(
                            onClick = onRefresh,
                            modifier = Modifier.testTag("automations.refresh"),
                        ) {
                            Icon(
                                Icons.Rounded.Refresh,
                                contentDescription = stringResource(R.string.nui_refresh_automations),
                            )
                        }
                    }
                    IconButton(
                        onClick = {
                            if (onNew != null) {
                                onNew.invoke()
                            } else {
                                name = ""
                                prompt = ""
                                createOpen = true
                            }
                        },
                        modifier = Modifier.testTag("automations.new"),
                    ) {
                        Icon(
                            Icons.Rounded.Add,
                            contentDescription = stringResource(R.string.nui_new_automation),
                        )
                    }
                },
            )
        },
    ) { innerPadding ->
        AutomationsListContent(
            automations = automations,
            isLoading = isLoading,
            error = error,
            onOpen = onOpen,
            onNew = onNew,
            onEdit = onEdit,
            onDuplicate = onDuplicate,
            onSearch = onSearch,
            onFilter = onFilter,
            onLoadMore = onLoadMore,
            isLoadingMore = isLoadingMore,
            hasMore = hasMore,
            modifier = Modifier
                .fillMaxSize()
                .padding(innerPadding),
        )
    }

    if (createOpen) {
        AlertDialog(
            onDismissRequest = { createOpen = false },
            title = { Text(stringResource(R.string.nui_new_automation)) },
            text = {
                Column(verticalArrangement = Arrangement.spacedBy(8.dp)) {
                    OutlinedTextField(
                        value = name,
                        onValueChange = { name = it },
                        label = { Text(stringResource(R.string.nui_name)) },
                        modifier = Modifier.testTag("automation.name.field"),
                        singleLine = true,
                    )
                    OutlinedTextField(
                        value = prompt,
                        onValueChange = { prompt = it },
                        label = { Text(stringResource(R.string.nui_prompt)) },
                        modifier = Modifier.testTag("automation.prompt.field"),
                        maxLines = 3,
                    )
                    OutlinedTextField(
                        value = rrule,
                        onValueChange = { rrule = it },
                        label = { Text(stringResource(R.string.nui_schedule_rrule)) },
                        modifier = Modifier.testTag("automation.rrule.field"),
                        singleLine = true,
                    )
                }
            },
            confirmButton = {
                Button(
                    onClick = {
                        val trimmedName = name.trim()
                        val trimmedPrompt = prompt.trim()
                        createOpen = false
                        if (trimmedName.isNotEmpty() && trimmedPrompt.isNotEmpty()) {
                            onCreate(trimmedName, trimmedPrompt, rrule)
                        }
                    },
                ) { Text(stringResource(R.string.nui_create)) }
            },
            dismissButton = {
                TextButton(onClick = { createOpen = false }) { Text(stringResource(R.string.nui_cancel)) }
            },
        )
    }
}

@Composable
private fun AutomationsListContent(
    automations: List<Automation>,
    isLoading: Boolean,
    error: String?,
    onOpen: (String) -> Unit,
    onNew: (() -> Unit)?,
    onEdit: (Automation) -> Unit,
    onDuplicate: (Automation) -> Unit,
    onSearch: (String) -> Unit,
    onFilter: (String?) -> Unit,
    onLoadMore: () -> Unit,
    isLoadingMore: Boolean,
    hasMore: Boolean,
    modifier: Modifier = Modifier,
    selectedId: String? = null,
) {
    val colors = LocalNuiColors.current
    var query by remember { mutableStateOf("") }
    var filter by remember { mutableStateOf("all") }

    val filtered = remember(automations, query, filter) {
        val value = query.trim()
        automations.filter { automation ->
            val matchesFilter = when (filter) {
                "active" -> automation.isActive
                "paused" -> !automation.isActive
                else -> true
            }
            matchesFilter && (
                value.isEmpty() ||
                    automation.name.contains(value, ignoreCase = true) ||
                    automation.data.prompt.contains(value, ignoreCase = true)
                )
        }
    }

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
                onValueChange = {
                    query = it
                    onSearch(it)
                },
                placeholder = { Text(stringResource(R.string.nui_search_automations)) },
                leadingIcon = { Icon(Icons.Rounded.Search, contentDescription = null) },
                trailingIcon = {
                    if (query.isNotEmpty()) {
                        IconButton(onClick = {
                            query = ""
                            onSearch("")
                        }) {
                            Icon(Icons.Rounded.Close, contentDescription = stringResource(R.string.nui_close))
                        }
                    }
                },
                singleLine = true,
                modifier = Modifier
                    .fillMaxWidth()
                    .padding(horizontal = 12.dp, vertical = 8.dp)
                    .testTag("automations.search"),
            )

            Row(
                modifier = Modifier
                    .fillMaxWidth()
                    .horizontalScroll(rememberScrollState())
                    .padding(horizontal = 12.dp, vertical = 4.dp),
                horizontalArrangement = Arrangement.spacedBy(8.dp),
            ) {
                listOf("all" to "All", "active" to "Active", "paused" to "Paused").forEach {
                    (value, label) ->
                    FilterChip(
                        selected = filter == value,
                        onClick = {
                            filter = value
                            onFilter(if (value == "all") null else value)
                        },
                        label = { Text(label) },
                        modifier = Modifier.testTag("automations.filter.$value"),
                    )
                }
            }

            ErrorBanner(error)

            when {
                isLoading && automations.isEmpty() -> {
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
                        icon = if (query.isBlank()) Icons.Rounded.Schedule else Icons.Rounded.Search,
                        title = stringResource(
                            if (query.isBlank()) {
                                R.string.nui_no_automations_yet
                            } else {
                                R.string.nui_no_results
                            },
                        ),
                        description = if (query.isBlank()) {
                            stringResource(R.string.nui_no_automations_description)
                        } else {
                            null
                        },
                        actionLabel = if (query.isBlank()) {
                            stringResource(R.string.nui_new_automation)
                        } else {
                            null
                        },
                        onAction = if (query.isBlank()) onNew else null,
                        modifier = Modifier.weight(1f),
                    )
                }

                else -> {
                    LazyColumn(modifier = Modifier.weight(1f)) {
                        items(filtered, key = { it.id }) { automation ->
                            var menuOpen by remember(automation.id) { mutableStateOf(false) }
                            Column(
                                modifier = Modifier
                                    .fillMaxWidth()
                                    .background(
                                        if (automation.id == selectedId) {
                                            colors.surfaceMuted
                                        } else {
                                            Color.Transparent
                                        },
                                    )
                                    .semantics { this.selected = automation.id == selectedId }
                                    .clickable { onOpen(automation.id) }
                                    .testTag("automations.row.${automation.id}")
                                    .padding(horizontal = 12.dp, vertical = 10.dp),
                            ) {
                                Row(verticalAlignment = Alignment.CenterVertically) {
                                    Text(
                                        automation.name,
                                        modifier = Modifier.weight(1f),
                                        fontWeight = FontWeight.SemiBold,
                                        maxLines = 1,
                                        overflow = TextOverflow.Ellipsis,
                                    )
                                    AutomationStatusBadge(automation.isActive)
                                    Box {
                                        IconButton(
                                            onClick = { menuOpen = true },
                                            modifier = Modifier.testTag("automations.row.menu.${automation.id}"),
                                        ) {
                                            Icon(
                                                Icons.Rounded.MoreVert,
                                                contentDescription = stringResource(R.string.nui_automation_actions),
                                                tint = colors.textMuted,
                                            )
                                        }
                                        DropdownMenu(
                                            expanded = menuOpen,
                                            onDismissRequest = { menuOpen = false },
                                        ) {
                                            DropdownMenuItem(
                                                text = { Text(stringResource(R.string.nui_edit)) },
                                                onClick = {
                                                    menuOpen = false
                                                    onEdit(automation)
                                                },
                                            )
                                            DropdownMenuItem(
                                                text = { Text(stringResource(R.string.nui_duplicate)) },
                                                onClick = {
                                                    menuOpen = false
                                                    onDuplicate(automation)
                                                },
                                            )
                                        }
                                    }
                                }
                                Text(
                                    AutomationSchedule.summary(automation.data.rrule),
                                    style = MaterialTheme.typography.bodySmall,
                                    color = colors.textMuted,
                                )
                                automaticNextRun(automation)?.let { next ->
                                    Text(
                                        "Next $next",
                                        style = MaterialTheme.typography.bodySmall,
                                        color = colors.textMuted,
                                    )
                                }
                            }
                            HorizontalDivider()
                        }
                        if (hasMore) {
                            item(key = "automations-load-more") {
                                Row(
                                    modifier = Modifier
                                        .fillMaxWidth()
                                        .padding(12.dp),
                                    horizontalArrangement = Arrangement.Center,
                                ) {
                                    TextButton(
                                        onClick = onLoadMore,
                                        enabled = !isLoadingMore,
                                        modifier = Modifier.testTag("automations.loadMore"),
                                    ) {
                                        Text(stringResource(if (isLoadingMore) R.string.nui_loading_ellipsis else R.string.nui_load_more))
                                    }
                                }
                                LaunchedEffect(Unit) { onLoadMore() }
                            }
                        }
                    }
                }
            }
        }
    }
}

@Composable
private fun AutomationStatusBadge(active: Boolean) {
    val colors = LocalNuiColors.current
    val background = if (active) colors.accent.copy(alpha = 0.16f) else colors.surfaceMuted
    val foreground = if (active) colors.accentText else colors.textMuted
    Text(
        stringResource(if (active) R.string.nui_active else R.string.nui_paused),
        style = MaterialTheme.typography.labelSmall,
        color = foreground,
        modifier = Modifier
            .padding(end = 2.dp)
            .background(background, androidx.compose.foundation.shape.RoundedCornerShape(999.dp))
            .padding(horizontal = 8.dp, vertical = 3.dp),
    )
}

@Composable
fun AutomationDetailScreen(
    automation: Automation,
    runs: List<AutomationRun>,
    error: String?,
    onRun: () -> Unit,
    onToggle: () -> Unit,
    onEdit: () -> Unit = {},
    onDelete: () -> Unit,
    onBack: () -> Unit,
    model: NuiViewModel? = null,
    onOpenChat: (String) -> Unit = {},
) {
    val colors = LocalNuiColors.current
    var confirmDelete by remember { mutableStateOf(false) }
    var menuOpen by remember { mutableStateOf(false) }

    BackHandler(onBack = onBack)

    Scaffold(
        topBar = {
            TopAppBar(
                title = {
                    Text(
                        automation.name,
                        maxLines = 1,
                        overflow = TextOverflow.Ellipsis,
                    )
                },
                navigationIcon = {
                    IconButton(onClick = onBack, modifier = Modifier.testTag("automation.back")) {
                        Icon(
                            Icons.AutoMirrored.Rounded.ArrowBack,
                            contentDescription = stringResource(R.string.nui_back_to_automations),
                        )
                    }
                },
                actions = {
                    Box {
                        IconButton(
                            onClick = { menuOpen = true },
                            modifier = Modifier.testTag("automation.more"),
                        ) {
                            Icon(
                                Icons.Rounded.MoreVert,
                                contentDescription = stringResource(R.string.nui_automation_actions),
                            )
                        }
                        AutomationActionsMenu(
                            expanded = menuOpen,
                            automation = automation,
                            danger = colors.danger,
                            onDismiss = { menuOpen = false },
                            onEdit = onEdit,
                            onToggle = onToggle,
                            onDelete = {
                                menuOpen = false
                                confirmDelete = true
                            },
                        )
                    }
                },
            )
        },
    ) { innerPadding ->
        AutomationDetailContent(
            automation = automation,
            runs = runs,
            error = error,
            onRun = onRun,
            model = model,
            onOpenChat = onOpenChat,
            modifier = Modifier
                .fillMaxSize()
                .padding(innerPadding),
        )
    }

    if (confirmDelete) {
        DeleteAutomationDialog(
            name = automation.name,
            onConfirm = {
                confirmDelete = false
                onDelete()
            },
            onDismiss = { confirmDelete = false },
        )
    }
}

@Composable
private fun AutomationActionsMenu(
    expanded: Boolean,
    automation: Automation,
    danger: Color,
    onDismiss: () -> Unit,
    onEdit: () -> Unit,
    onToggle: () -> Unit,
    onDelete: () -> Unit,
) {
    DropdownMenu(
        expanded = expanded,
        onDismissRequest = onDismiss,
    ) {
        DropdownMenuItem(
            text = { Text(stringResource(R.string.nui_edit)) },
            onClick = onEdit,
            modifier = Modifier.testTag("automation.edit"),
        )
        DropdownMenuItem(
            text = {
                Text(
                    stringResource(
                        if (automation.isActive) R.string.nui_pause else R.string.nui_resume,
                    ),
                )
            },
            onClick = onToggle,
            modifier = Modifier.testTag("automation.toggle"),
        )
        DropdownMenuItem(
            text = { Text(stringResource(R.string.nui_delete), color = danger) },
            onClick = onDelete,
            modifier = Modifier.testTag("automation.delete"),
        )
    }
}

@Composable
private fun DeleteAutomationDialog(
    name: String,
    onConfirm: () -> Unit,
    onDismiss: () -> Unit,
) {
    val colors = LocalNuiColors.current
    AlertDialog(
        onDismissRequest = onDismiss,
        title = { Text(stringResource(R.string.nui_delete_automation)) },
        text = {
            Text(stringResource(R.string.nui_delete_automation_confirm, name))
        },
        confirmButton = {
            TextButton(
                onClick = onConfirm,
                modifier = Modifier.testTag("automation.delete.confirm"),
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
private fun AutomationDetailContent(
    automation: Automation,
    runs: List<AutomationRun>,
    error: String?,
    onRun: () -> Unit,
    model: NuiViewModel?,
    onOpenChat: (String) -> Unit,
    modifier: Modifier = Modifier,
) {
    val colors = LocalNuiColors.current
    val modelName = model?.models?.firstOrNull { it.id == automation.data.modelId }?.name
        ?: automation.data.modelId.ifBlank { stringResource(R.string.nui_default_model) }
    val destination = when (automation.data.target?.type) {
        "channel" -> {
            val name = model?.channels
                ?.firstOrNull { it.id == automation.data.target?.channelId }
                ?.name
            name?.let { stringResource(R.string.nui_channel_destination, it) } ?: stringResource(R.string.nui_channel)
        }
        else -> automation.folderId
            ?.let { id -> model?.folders?.firstOrNull { it.id == id }?.name }
            ?.let { stringResource(R.string.nui_folder_destination, it) }
            ?: stringResource(R.string.nui_new_chat)
    }
    val lastRun = automation.lastRun?.let {
        "${it.status.replaceFirstChar(Char::uppercase)} · ${formatTimestamp(it.createdAt)}"
    } ?: automation.lastRunAt?.let(::formatTimestamp) ?: stringResource(R.string.nui_never)

    Box(
        modifier = modifier,
        contentAlignment = Alignment.TopCenter,
    ) {
        LazyColumn(
            modifier = Modifier
                .fillMaxHeight()
                .widthIn(max = 760.dp)
                .fillMaxWidth()
                .padding(horizontal = 12.dp),
        ) {
            item(key = "automation-summary") {
                Spacer(Modifier.height(8.dp))
                ErrorBanner(error)
                Row(verticalAlignment = Alignment.CenterVertically) {
                    AutomationStatusBadge(automation.isActive)
                    Spacer(Modifier.weight(1f))
                }
                Text(
                    AutomationSchedule.summary(automation.data.rrule),
                    style = MaterialTheme.typography.bodySmall,
                    color = colors.textMuted,
                    modifier = Modifier.padding(top = 6.dp),
                )
                Spacer(Modifier.height(8.dp))
                DetailRow(stringResource(R.string.nui_model), modelName, colors.textMuted, colors.text)
                DetailRow(stringResource(R.string.nui_destination), destination, colors.textMuted, colors.text)
                DetailRow(
                    stringResource(R.string.nui_next_run),
                    automaticNextRun(automation) ?: stringResource(R.string.nui_not_scheduled),
                    colors.textMuted,
                    colors.text,
                )
                DetailRow(stringResource(R.string.nui_last_run_label), lastRun, colors.textMuted, colors.text)
                Spacer(Modifier.height(10.dp))
                Text(automation.data.prompt, style = MaterialTheme.typography.bodyMedium)
                Spacer(Modifier.height(12.dp))
                Button(onClick = onRun, modifier = Modifier.testTag("automation.run")) {
                    Text(stringResource(R.string.nui_run_now))
                }
                HorizontalDivider(modifier = Modifier.padding(top = 14.dp))
                Text(
                    stringResource(R.string.nui_run_history),
                    modifier = Modifier.padding(vertical = 12.dp),
                    style = MaterialTheme.typography.titleMedium,
                )
            }

            if (runs.isEmpty()) {
                item(key = "automation-no-runs") {
                    Text(
                        stringResource(R.string.nui_no_runs_yet),
                        modifier = Modifier.padding(bottom = 16.dp),
                        style = MaterialTheme.typography.bodySmall,
                        color = colors.textMuted,
                    )
                }
            } else {
                items(runs, key = { it.id }) { run ->
                    Column(modifier = Modifier.padding(vertical = 6.dp)) {
                        Row(verticalAlignment = Alignment.CenterVertically) {
                            Text(
                                run.status.replaceFirstChar(Char::uppercase),
                                fontWeight = FontWeight.SemiBold,
                                color = if (run.status.equals("success", ignoreCase = true)) {
                                    colors.accentText
                                } else {
                                    colors.danger
                                },
                                modifier = Modifier.weight(1f),
                            )
                            run.chatId?.let { chatId ->
                                TextButton(onClick = { onOpenChat(chatId) }) {
                                    Text(stringResource(R.string.nui_view_chat))
                                }
                            }
                        }
                        formatTimestamp(run.createdAt).takeIf { it.isNotEmpty() }?.let {
                            Text(it, style = MaterialTheme.typography.bodySmall, color = colors.textMuted)
                        }
                        run.error?.let {
                            Text(it, style = MaterialTheme.typography.bodySmall, color = colors.danger)
                        }
                    }
                    HorizontalDivider()
                }
            }
        }
    }
}

@Composable
fun AutomationsWorkspace(model: NuiViewModel) {
    BoxWithConstraints(modifier = Modifier.fillMaxSize()) {
        val wide = maxWidth >= 640.dp && maxHeight >= 600.dp
        val automation = model.editingAutomation
        if (!wide) {
            if (automation != null) {
                AutomationDetailScreen(
                    automation = automation,
                    runs = model.automationRuns,
                    error = model.error,
                    onRun = model::runAutomation,
                    onToggle = model::toggleAutomation,
                    onEdit = { model.openAutomationEditor(automation) },
                    onDelete = model::deleteAutomation,
                    onBack = model::backToAutomations,
                    model = model,
                    onOpenChat = { chatId ->
                        model.closeAutomations()
                        model.openConversation(chatId)
                    },
                )
            } else {
                AutomationsScreen(
                    automations = model.automations,
                    isLoading = model.isLoadingAutomations,
                    error = model.error,
                    onOpen = model::openAutomation,
                    onCreate = model::createAutomation,
                    onNew = { model.openAutomationEditor(null) },
                    onEdit = model::openAutomationEditor,
                    onDuplicate = model::duplicateAutomation,
                    onRefresh = { model.loadAutomations() },
                    onSearch = model::searchAutomations,
                    onFilter = model::filterAutomations,
                    onLoadMore = model::loadMoreAutomations,
                    isLoadingMore = model.isLoadingMoreAutomations,
                    hasMore = model.canLoadMoreAutomations,
                    onClose = model::closeAutomations,
                )
            }
        } else {
            var menuOpen by remember(automation?.id) { mutableStateOf(false) }
            var confirmDelete by remember(automation?.id) { mutableStateOf(false) }
            val colors = LocalNuiColors.current
            BackHandler(onBack = model::closeAutomations)

            Scaffold(
                topBar = {
                    TopAppBar(
                        title = {
                            Text(
                                automation?.name ?: stringResource(R.string.nui_automations),
                                maxLines = 1,
                                overflow = TextOverflow.Ellipsis,
                            )
                        },
                        navigationIcon = {
                            IconButton(onClick = model::closeAutomations) {
                                Icon(
                                    Icons.AutoMirrored.Rounded.ArrowBack,
                                    contentDescription = stringResource(R.string.nui_back_to_chat),
                                )
                            }
                        },
                        actions = {
                            if (automation != null) {
                                Box {
                                    IconButton(
                                        onClick = { menuOpen = true },
                                        modifier = Modifier.testTag("automation.more"),
                                    ) {
                                        Icon(
                                            Icons.Rounded.MoreVert,
                                            contentDescription = stringResource(R.string.nui_automation_actions),
                                        )
                                    }
                                    AutomationActionsMenu(
                                        expanded = menuOpen,
                                        automation = automation,
                                        danger = colors.danger,
                                        onDismiss = { menuOpen = false },
                                        onEdit = { model.openAutomationEditor(automation) },
                                        onToggle = model::toggleAutomation,
                                        onDelete = {
                                            menuOpen = false
                                            confirmDelete = true
                                        },
                                    )
                                }
                            } else {
                                IconButton(
                                    onClick = { model.loadAutomations() },
                                    modifier = Modifier.testTag("automations.refresh"),
                                ) {
                                    Icon(
                                        Icons.Rounded.Refresh,
                                        contentDescription = stringResource(R.string.nui_refresh_automations),
                                    )
                                }
                            }
                            IconButton(
                                onClick = { model.openAutomationEditor(null) },
                                modifier = Modifier.testTag("automations.new"),
                            ) {
                                Icon(
                                    Icons.Rounded.Add,
                                    contentDescription = stringResource(R.string.nui_new_automation),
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
                        AutomationsListContent(
                            automations = model.automations,
                            isLoading = model.isLoadingAutomations,
                            error = model.error,
                            onOpen = model::openAutomation,
                            onNew = { model.openAutomationEditor(null) },
                            onEdit = model::openAutomationEditor,
                            onDuplicate = model::duplicateAutomation,
                            onSearch = model::searchAutomations,
                            onFilter = model::filterAutomations,
                            onLoadMore = model::loadMoreAutomations,
                            isLoadingMore = model.isLoadingMoreAutomations,
                            hasMore = model.canLoadMoreAutomations,
                            modifier = Modifier.fillMaxSize(),
                            selectedId = automation?.id,
                        )
                    }
                    Box(
                        modifier = Modifier
                            .fillMaxHeight()
                            .padding(horizontal = 1.dp)
                            .background(colors.border),
                    )
                    Box(modifier = Modifier.weight(0.6f)) {
                        if (automation != null) {
                            AutomationDetailContent(
                                automation = automation,
                                runs = model.automationRuns,
                                error = model.error,
                                onRun = model::runAutomation,
                                model = model,
                                onOpenChat = { chatId ->
                                    model.closeAutomations()
                                    model.openConversation(chatId)
                                },
                                modifier = Modifier.fillMaxSize(),
                            )
                        } else {
                            NuiEmptyState(
                                icon = Icons.Rounded.Schedule,
                                title = stringResource(R.string.nui_automations),
                                description = stringResource(R.string.nui_select_automation),
                            )
                        }
                    }
                }
            }

            if (confirmDelete && automation != null) {
                DeleteAutomationDialog(
                    name = automation.name,
                    onConfirm = {
                        confirmDelete = false
                        model.deleteAutomation()
                    },
                    onDismiss = { confirmDelete = false },
                )
            }
        }
    }
}

@Composable
private fun DetailRow(
    label: String,
    value: String,
    labelColor: Color,
    valueColor: Color,
) {
    Row(
        modifier = Modifier
            .fillMaxWidth()
            .padding(vertical = 3.dp),
    ) {
        Text(label, color = labelColor, fontSize = 13.sp)
        Spacer(Modifier.weight(1f))
        Text(value, color = valueColor, fontSize = 13.sp)
    }
}

private fun automaticNextRun(automation: Automation): String? {
    val next = automation.nextRuns?.firstOrNull() ?: automation.nextRunAt ?: return null
    return formatTimestamp(next).takeIf { it.isNotEmpty() }
}

private fun formatTimestamp(value: Long): String {
    if (value <= 0) return ""
    val millis = when {
        value > 1_000_000_000_000_000_000L -> value / 1_000_000
        value > 1_000_000_000_000L -> value
        else -> value * 1_000
    }
    return DateFormat.getDateTimeInstance(DateFormat.MEDIUM, DateFormat.SHORT)
        .format(Date(millis))
}
