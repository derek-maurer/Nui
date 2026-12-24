package com.morphdev.nui

import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxHeight
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.navigationBarsPadding
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.verticalScroll
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.rounded.Bookmark
import androidx.compose.material.icons.rounded.Check
import androidx.compose.material.icons.rounded.KeyboardArrowDown
import androidx.compose.material.icons.rounded.KeyboardArrowRight
import androidx.compose.material.icons.rounded.MoreVert
import androidx.compose.material.icons.rounded.Search
import androidx.compose.material3.DropdownMenu
import androidx.compose.material3.DropdownMenuItem
import androidx.compose.material3.ExperimentalMaterial3Api
import androidx.compose.material3.Icon
import androidx.compose.material3.IconButton
import androidx.compose.material3.ModalBottomSheet
import androidx.compose.material3.OutlinedTextField
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateMapOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import com.morphdev.nui.core.backends.openwebui.ChatModel
import com.morphdev.nui.core.chat.ModelGrouping
import com.morphdev.nui.core.chat.ModelSourceGroup
import com.morphdev.nui.ui.LocalNuiColors
import androidx.compose.ui.res.stringResource
import com.morphdev.nui.ui.nuiPointer

enum class ModelPickerMode {
    /** Selecting a model switches the current conversation. */
    Chat,

    /** Selecting a model stores the default for new chats. */
    DefaultModel,
}

/**
 * Model picker shared by the composer and Settings: favorites first, then one
 * collapsible section per inference provider, with per-row actions to favorite
 * a model or make it the default.
 */
@OptIn(ExperimentalMaterial3Api::class)
@Composable
fun ModelPickerSheet(
    model: NuiViewModel,
    mode: ModelPickerMode,
    onDismiss: () -> Unit,
) {
    val colors = LocalNuiColors.current
    LaunchedEffect(Unit) { model.refreshModelsQuietly() }
    var query by remember { mutableStateOf("") }
    val collapsed = remember { mutableStateMapOf<String, Boolean>() }
    val sections = remember(model.models, query, model.pinnedModelIds) {
        ModelGrouping.sections(
            models = model.models,
            query = query,
            pinnedIds = model.pinnedModelIds,
        )
    }

    ModalBottomSheet(
        onDismissRequest = onDismiss,
        containerColor = colors.surface,
    ) {
        Column(
            modifier = Modifier
                .fillMaxWidth()
                .fillMaxHeight(0.86f)
                .navigationBarsPadding(),
        ) {
            Row(
                modifier = Modifier
                    .fillMaxWidth()
                    .padding(horizontal = 16.dp, vertical = 4.dp),
                verticalAlignment = Alignment.CenterVertically,
            ) {
                Text(
                    if (mode == ModelPickerMode.DefaultModel) {
                        "Default model"
                    } else {
                        "Select model"
                    },
                    fontSize = 18.sp,
                    fontWeight = FontWeight.Bold,
                    color = colors.text,
                )
                Spacer(Modifier.weight(1f))
                TextButton(onClick = onDismiss) { Text(stringResource(R.string.nui_done)) }
            }

            OutlinedTextField(
                value = query,
                onValueChange = { query = it },
                singleLine = true,
                placeholder = { Text(stringResource(R.string.nui_filter_models_or_providers)) },
                leadingIcon = {
                    Icon(
                        Icons.Rounded.Search,
                        contentDescription = null,
                        modifier = Modifier.size(18.dp),
                    )
                },
                shape = RoundedCornerShape(999.dp),
                modifier = Modifier
                    .fillMaxWidth()
                    .padding(horizontal = 16.dp, vertical = 6.dp),
            )

            Column(
                modifier = Modifier
                    .fillMaxWidth()
                    .verticalScroll(rememberScrollState())
                    .padding(horizontal = 12.dp),
            ) {
                if (mode == ModelPickerMode.DefaultModel) {
                    ServerDefaultRow(
                        selected = model.defaultModelId == null,
                        onSelect = {
                            model.setDefaultModel(null)
                            onDismiss()
                        },
                    )
                }

                sections.forEach { section ->
                    SectionHeader(
                        section = section,
                        collapsed = collapsed[section.id] == true,
                        onToggle = {
                            collapsed[section.id] = collapsed[section.id] != true
                        },
                    )
                    if (collapsed[section.id] != true) {
                        section.models.forEach { chatModel ->
                            ModelRow(
                                chatModel = chatModel,
                                selected = if (mode == ModelPickerMode.Chat) {
                                    chatModel.id == model.selectedModel?.id
                                } else {
                                    chatModel.id == model.defaultModelId
                                },
                                isDefault = chatModel.id == model.defaultModelId,
                                pinned = model.isPinnedModel(chatModel.id),
                                onSelect = {
                                    if (mode == ModelPickerMode.Chat) {
                                        model.selectedModel = chatModel
                                    } else {
                                        model.setDefaultModel(chatModel.id)
                                    }
                                    onDismiss()
                                },
                                onToggleDefault = {
                                    model.setDefaultModel(
                                        if (chatModel.id == model.defaultModelId) {
                                            null
                                        } else {
                                            chatModel.id
                                        },
                                    )
                                },
                                onTogglePinned = { model.togglePinnedModel(chatModel.id) },
                            )
                        }
                    }
                }

                if (sections.isEmpty()) {
                    Text(
                        if (model.models.isEmpty()) {
                            "No models available"
                        } else {
                            "No models match “$query”"
                        },
                        fontSize = 14.sp,
                        color = colors.textMuted,
                        modifier = Modifier
                            .fillMaxWidth()
                            .padding(top = 32.dp, bottom = 32.dp),
                        textAlign = androidx.compose.ui.text.style.TextAlign.Center,
                    )
                }
                Spacer(Modifier.heightIn(min = 24.dp))
            }
        }
    }
}

@Composable
private fun ServerDefaultRow(selected: Boolean, onSelect: () -> Unit) {
    val colors = LocalNuiColors.current
    Row(
        modifier = Modifier
            .fillMaxWidth()
            .clip(RoundedCornerShape(10.dp))
            .nuiPointer().clickable(onClick = onSelect)
            .padding(horizontal = 10.dp, vertical = 10.dp),
        verticalAlignment = Alignment.CenterVertically,
    ) {
        Checkmark(selected)
        Column {
            Text(stringResource(R.string.nui_server_default), fontSize = 15.sp, color = colors.text)
            Text(stringResource(R.string.nui_use_whichever_model_is_first_in_the_list),
                fontSize = 12.sp,
                color = colors.textMuted,
            )
        }
    }
}

@Composable
private fun SectionHeader(
    section: ModelSourceGroup,
    collapsed: Boolean,
    onToggle: () -> Unit,
) {
    val colors = LocalNuiColors.current
    Row(
        modifier = Modifier
            .fillMaxWidth()
            .nuiPointer().clickable(onClick = onToggle)
            .padding(horizontal = 10.dp, vertical = 8.dp)
            .padding(top = 8.dp),
        verticalAlignment = Alignment.CenterVertically,
    ) {
        Icon(
            if (collapsed) Icons.Rounded.KeyboardArrowRight else Icons.Rounded.KeyboardArrowDown,
            contentDescription = null,
            modifier = Modifier.size(16.dp),
            tint = colors.textFaint,
        )
        Spacer(Modifier.width(4.dp))
        Text(
            section.title,
            fontSize = 13.sp,
            fontWeight = FontWeight.SemiBold,
            color = colors.text,
        )
        Spacer(Modifier.weight(1f))
        Text(
            section.models.size.toString(),
            fontSize = 11.sp,
            color = colors.textFaint,
        )
    }
}

@Composable
private fun ModelRow(
    chatModel: ChatModel,
    selected: Boolean,
    isDefault: Boolean,
    pinned: Boolean,
    onSelect: () -> Unit,
    onToggleDefault: () -> Unit,
    onTogglePinned: () -> Unit,
) {
    val colors = LocalNuiColors.current
    var menuOpen by remember { mutableStateOf(false) }
    Row(
        modifier = Modifier
            .fillMaxWidth()
            .clip(RoundedCornerShape(10.dp))
            .background(if (selected) colors.text.copy(alpha = 0.06f) else Color.Transparent)
            .heightIn(min = 44.dp),
        verticalAlignment = Alignment.CenterVertically,
    ) {
        Row(
            modifier = Modifier
                .weight(1f)
                .nuiPointer().clickable(onClick = onSelect)
                .padding(start = 10.dp, top = 6.dp, bottom = 6.dp),
            verticalAlignment = Alignment.CenterVertically,
        ) {
            Checkmark(selected)
            Spacer(Modifier.width(10.dp))
            Column(modifier = Modifier.weight(1f)) {
                Text(
                    chatModel.name.ifEmpty { chatModel.id },
                    fontSize = 15.sp,
                    color = colors.text,
                    maxLines = 2,
                    overflow = TextOverflow.Ellipsis,
                )
                if (chatModel.name.isNotEmpty() && chatModel.name != chatModel.id) {
                    Text(
                        chatModel.id,
                        fontSize = 11.sp,
                        color = colors.textMuted,
                        maxLines = 1,
                        overflow = TextOverflow.Ellipsis,
                    )
                }
            }
            if (isDefault) {
                Icon(
                    Icons.Rounded.Bookmark,
                    contentDescription = stringResource(R.string.nui_default_model),
                    modifier = Modifier.size(14.dp),
                    tint = colors.accentText,
                )
                Spacer(Modifier.width(4.dp))
            }
        }
        Box {
            IconButton(
                onClick = { menuOpen = true },
                modifier = Modifier.size(48.dp),
            ) {
                Icon(
                    Icons.Rounded.MoreVert,
                    contentDescription = stringResource(R.string.nui_model_actions),
                    modifier = Modifier.size(18.dp),
                    tint = colors.textMuted,
                )
            }
            DropdownMenu(
                expanded = menuOpen,
                onDismissRequest = { menuOpen = false },
            ) {
                DropdownMenuItem(
                    text = {
                        Text(
                            if (isDefault) {
                                "Remove as default for new chats"
                            } else {
                                "Set as default for new chats"
                            },
                        )
                    },
                    onClick = {
                        menuOpen = false
                        onToggleDefault()
                    },
                )
                DropdownMenuItem(
                    text = {
                        Text(stringResource(if (pinned) R.string.nui_unpin_from_favorites else R.string.nui_pin_to_favorites))
                    },
                    onClick = {
                        menuOpen = false
                        onTogglePinned()
                    },
                )
            }
        }
    }
}

@Composable
private fun Checkmark(visible: Boolean) {
    Icon(
        Icons.Rounded.Check,
        contentDescription = null,
        modifier = Modifier.size(18.dp),
        tint = if (visible) {
            LocalNuiColors.current.accentText
        } else {
            Color.Transparent
        },
    )
}
