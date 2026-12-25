package com.morphdev.nui

import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.navigationBarsPadding
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.rounded.Build
import androidx.compose.material.icons.rounded.Check
import androidx.compose.material.icons.rounded.Folder
import androidx.compose.material.icons.rounded.Refresh
import androidx.compose.material.icons.rounded.RemoveCircleOutline
import androidx.compose.material3.CircularProgressIndicator
import androidx.compose.material3.ExperimentalMaterial3Api
import androidx.compose.material3.Icon
import androidx.compose.material3.IconButton
import androidx.compose.material3.ModalBottomSheet
import androidx.compose.material3.Switch
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.runtime.Composable
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import com.morphdev.nui.core.backends.openwebui.Folder
import com.morphdev.nui.core.backends.openwebui.OpenWebUITool
import com.morphdev.nui.ui.LocalNuiColors
import com.morphdev.nui.ui.nuiPointer
import com.morphdev.nui.ui.nuiSwitchColors

/**
 * Composer tool picker: lists workspace tools and hosted MCP servers from the
 * server's `/api/v1/tools/` endpoint. The switches build the `tool_ids` array
 * sent with the next completion; OAuth-disconnected tools are shown but can
 * only be connected, never enabled.
 */
@OptIn(ExperimentalMaterial3Api::class)
@Composable
fun ComposerToolsSheet(
    tools: List<OpenWebUITool>,
    selectedIds: Set<String>,
    isLoading: Boolean,
    error: String?,
    onToggle: (String) -> Unit,
    onConnect: (OpenWebUITool) -> Unit,
    onRefresh: () -> Unit,
    onDismiss: () -> Unit,
) {
    val colors = LocalNuiColors.current
    ModalBottomSheet(
        onDismissRequest = onDismiss,
        containerColor = colors.background,
    ) {
        Column(
            modifier = Modifier
                .fillMaxWidth()
                .navigationBarsPadding()
                .padding(start = 20.dp, end = 20.dp, bottom = 24.dp),
        ) {
            Row(verticalAlignment = Alignment.CenterVertically) {
                Text(
                    stringResource(R.string.nui_tools),
                    fontSize = 22.sp,
                    fontWeight = FontWeight.Bold,
                    color = colors.text,
                )
                Spacer(Modifier.weight(1f))
                IconButton(onClick = onRefresh, modifier = Modifier.size(48.dp)) {
                    Icon(
                        Icons.Rounded.Refresh,
                        contentDescription = stringResource(R.string.nui_refresh),
                        modifier = Modifier.size(20.dp),
                        tint = colors.textMuted,
                    )
                }
            }
            Text(
                stringResource(R.string.nui_tools_sent_with_next_message),
                fontSize = 13.sp,
                color = colors.textMuted,
            )
            Spacer(Modifier.height(12.dp))
            when {
                isLoading -> Box(
                    modifier = Modifier
                        .fillMaxWidth()
                        .height(120.dp),
                    contentAlignment = Alignment.Center,
                ) {
                    CircularProgressIndicator(modifier = Modifier.size(24.dp), strokeWidth = 2.dp)
                }

                error != null -> Text(
                    error,
                    fontSize = 14.sp,
                    color = colors.danger,
                    modifier = Modifier.padding(vertical = 20.dp),
                )

                tools.isEmpty() -> Text(
                    stringResource(R.string.nui_no_tools_available),
                    fontSize = 14.sp,
                    color = colors.textMuted,
                    modifier = Modifier.padding(vertical = 20.dp),
                )

                else -> LazyColumn(
                    modifier = Modifier.heightIn(max = 460.dp),
                    verticalArrangement = Arrangement.spacedBy(2.dp),
                ) {
                    items(tools, key = { it.id }) { tool ->
                        ToolRow(
                            tool = tool,
                            selected = tool.id in selectedIds,
                            onToggle = { onToggle(tool.id) },
                            onConnect = { onConnect(tool) },
                        )
                    }
                }
            }
        }
    }
}

@Composable
private fun ToolRow(
    tool: OpenWebUITool,
    selected: Boolean,
    onToggle: () -> Unit,
    onConnect: () -> Unit,
) {
    val colors = LocalNuiColors.current
    val canConnect = !tool.authenticated && tool.id.startsWith("server:mcp:")
    val connectLabel = stringResource(R.string.nui_connect_named, tool.name)
    Row(
        modifier = Modifier
            .fillMaxWidth()
            .clip(RoundedCornerShape(12.dp))
            .nuiPointer().clickable(enabled = tool.authenticated, role = Role.Button, onClick = onToggle)
            .testTag("tool.row.${tool.id}")
            .padding(horizontal = 12.dp, vertical = 10.dp)
            .heightIn(min = 56.dp),
        verticalAlignment = Alignment.CenterVertically,
    ) {
        Icon(
            Icons.Rounded.Build,
            contentDescription = null,
            modifier = Modifier.size(20.dp),
            tint = if (selected) colors.accent else colors.textMuted,
        )
        Spacer(Modifier.width(12.dp))
        Column(modifier = Modifier.weight(1f)) {
            Text(
                tool.name,
                fontSize = 15.sp,
                color = colors.text,
                maxLines = 1,
                overflow = TextOverflow.Ellipsis,
            )
            val hint = when {
                !tool.authenticated && canConnect ->
                    stringResource(R.string.nui_sign_in_to_connect)
                !tool.authenticated -> stringResource(R.string.nui_unavailable)
                !tool.description.isNullOrBlank() -> tool.description
                tool.id.startsWith("server:mcp:") -> stringResource(R.string.nui_mcp_server)
                else -> null
            }
            if (hint != null) {
                Text(
                    hint,
                    fontSize = 12.sp,
                    color = colors.textMuted,
                    maxLines = 1,
                    overflow = TextOverflow.Ellipsis,
                )
            }
        }
        Spacer(Modifier.width(8.dp))
        if (tool.authenticated) {
            Switch(
                checked = selected,
                onCheckedChange = { onToggle() },
                modifier = Modifier.semantics { contentDescription = tool.name },
                colors = nuiSwitchColors(),
            )
        } else if (canConnect) {
            TextButton(
                onClick = onConnect,
                modifier = Modifier.semantics { contentDescription = connectLabel },
            ) {
                Text(stringResource(R.string.nui_connect))
            }
        } else {
            Text(
                stringResource(R.string.nui_unavailable),
                fontSize = 12.sp,
                color = colors.textFaint,
            )
        }
    }
}

/** Folder picker for the composer: assigns the active chat or the pending new chat. */
@OptIn(ExperimentalMaterial3Api::class)
@Composable
fun ComposerFolderSheet(
    folders: List<Folder>,
    selectedId: String?,
    onSelect: (String?) -> Unit,
    onDismiss: () -> Unit,
) {
    val colors = LocalNuiColors.current
    ModalBottomSheet(
        onDismissRequest = onDismiss,
        containerColor = colors.background,
    ) {
        Column(
            modifier = Modifier
                .fillMaxWidth()
                .navigationBarsPadding()
                .padding(start = 20.dp, end = 20.dp, bottom = 24.dp),
        ) {
            Text(
                stringResource(R.string.nui_move_to_folder),
                fontSize = 22.sp,
                fontWeight = FontWeight.Bold,
                color = colors.text,
            )
            Spacer(Modifier.height(12.dp))
            LazyColumn(
                modifier = Modifier.heightIn(max = 460.dp),
                verticalArrangement = Arrangement.spacedBy(2.dp),
            ) {
                item(key = "none") {
                    FolderChoiceRow(
                        label = stringResource(R.string.nui_none),
                        selected = selectedId == null,
                        icon = Icons.Rounded.RemoveCircleOutline,
                        tag = "folder.row.none",
                        onClick = { onSelect(null) },
                    )
                }
                if (folders.isEmpty()) {
                    item(key = "empty") {
                        Text(
                            stringResource(R.string.nui_no_folders_yet),
                            fontSize = 13.sp,
                            color = colors.textMuted,
                            modifier = Modifier.padding(start = 12.dp, top = 12.dp, bottom = 12.dp),
                        )
                    }
                }
                items(folders, key = { it.id }) { folder ->
                    FolderChoiceRow(
                        label = folder.name,
                        selected = folder.id == selectedId,
                        icon = Icons.Rounded.Folder,
                        tag = "folder.row.${folder.id}",
                        onClick = { onSelect(folder.id) },
                    )
                }
            }
        }
    }
}

@Composable
private fun FolderChoiceRow(
    label: String,
    selected: Boolean,
    icon: androidx.compose.ui.graphics.vector.ImageVector,
    tag: String,
    onClick: () -> Unit,
) {
    val colors = LocalNuiColors.current
    Row(
        modifier = Modifier
            .fillMaxWidth()
            .clip(RoundedCornerShape(12.dp))
            .nuiPointer().clickable(role = Role.Button, onClick = onClick)
            .testTag(tag)
            .padding(horizontal = 12.dp)
            .heightIn(min = 52.dp),
        verticalAlignment = Alignment.CenterVertically,
    ) {
        Icon(
            icon,
            contentDescription = null,
            modifier = Modifier.size(20.dp),
            tint = if (selected) colors.accent else colors.textMuted,
        )
        Spacer(Modifier.width(12.dp))
        Text(
            label,
            modifier = Modifier.weight(1f),
            fontSize = 15.sp,
            color = colors.text,
            maxLines = 1,
            overflow = TextOverflow.Ellipsis,
        )
        if (selected) {
            Icon(
                Icons.Rounded.Check,
                contentDescription = null,
                modifier = Modifier.size(18.dp),
                tint = colors.accent,
            )
        }
    }
}
