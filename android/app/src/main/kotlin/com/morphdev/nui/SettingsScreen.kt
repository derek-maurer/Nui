package com.morphdev.nui

import androidx.activity.compose.BackHandler
import androidx.activity.compose.rememberLauncherForActivityResult
import androidx.activity.result.contract.ActivityResultContracts
import androidx.compose.foundation.BorderStroke
import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.ColumnScope
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.layout.widthIn
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.verticalScroll
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.rounded.ArrowBack
import androidx.compose.material.icons.rounded.KeyboardArrowRight
import androidx.compose.material.icons.rounded.PlayArrow
import androidx.compose.material3.AlertDialog
import androidx.compose.material3.Button
import androidx.compose.material3.ExperimentalMaterial3Api
import androidx.compose.material3.HorizontalDivider
import androidx.compose.material3.Icon
import androidx.compose.material3.IconButton
import androidx.compose.material3.Scaffold
import androidx.compose.material3.Slider
import androidx.compose.material3.SliderDefaults
import androidx.compose.material3.Surface
import androidx.compose.material3.Switch
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.material3.TopAppBar
import androidx.compose.runtime.Composable
import androidx.compose.runtime.DisposableEffect
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import com.morphdev.nui.core.connections.BackendKind
import com.morphdev.nui.core.backends.openwebui.OpenWebUITool
import com.morphdev.nui.core.voice.StandardVoiceAdapter
import com.morphdev.nui.ui.LocalNuiColors
import com.morphdev.nui.ui.NuiHairline
import androidx.compose.ui.res.stringResource

@OptIn(ExperimentalMaterial3Api::class)
@Composable
fun SettingsScreen(model: NuiViewModel) {
    val colors = LocalNuiColors.current
    val context = LocalContext.current
    var modelPickerOpen by remember { mutableStateOf(false) }
    var defaultToolsOpen by remember { mutableStateOf(false) }
    var voicePickerOpen by remember { mutableStateOf(false) }
    var deviceVoicePickerOpen by remember { mutableStateOf(false) }
    var confirmSignOut by remember { mutableStateOf(false) }
    var confirmRemove by remember { mutableStateOf(false) }
    var confirmClearHistory by remember { mutableStateOf(false) }

    LaunchedEffect(Unit) {
        model.loadServerVoices()
    }
    DisposableEffect(Unit) {
        onDispose { model.cancelVoiceChimePreview() }
    }

    val legacyLauncher = rememberLauncherForActivityResult(
        ActivityResultContracts.GetContent(),
    ) { uri ->
        if (uri != null) {
            val text = runCatching {
                context.contentResolver.openInputStream(uri)?.use {
                    it.readBytes().toString(Charsets.UTF_8)
                }
            }.getOrNull()
            if (text != null) model.importLegacyMigration(text)
        }
    }

    BackHandler { model.closeSettings() }

    Scaffold(
        containerColor = colors.background,
        topBar = {
            TopAppBar(
                title = {
                    Text(stringResource(R.string.nui_settings),
                        fontSize = 18.sp,
                        fontWeight = FontWeight.SemiBold,
                        color = colors.text,
                    )
                },
                navigationIcon = {
                    IconButton(onClick = { model.closeSettings() }) {
                        Icon(
                            Icons.AutoMirrored.Rounded.ArrowBack,
                            contentDescription = stringResource(R.string.nui_back),
                            tint = colors.text,
                        )
                    }
                },
            )
        },
    ) { padding ->
        Column(
            modifier = Modifier
                .fillMaxSize()
                .padding(padding)
                .verticalScroll(rememberScrollState())
                .padding(horizontal = 16.dp, vertical = 12.dp),
            verticalArrangement = Arrangement.spacedBy(20.dp),
        ) {
            model.profile?.let { profile ->
                SettingsCard(stringResource(R.string.nui_account)) {
                    InfoRow(stringResource(R.string.nui_name), profile.name)
                    SettingsDivider()
                    InfoRow(stringResource(R.string.nui_provider), profile.kind.displayName)
                    SettingsDivider()
                    InfoRow(stringResource(R.string.nui_server), profile.baseUrl)
                    model.account?.user?.let { user ->
                        SettingsDivider()
                        InfoRow(stringResource(R.string.nui_account), user.name.ifEmpty { user.email })
                    }
                    SettingsDivider()
                    SettingsRow(label = "Switch Account", value = null) {
                        model.closeSettings()
                        model.openAccounts()
                    }
                }
            }

            SettingsCard(stringResource(R.string.nui_chat)) {
                SettingsRow(
                    label = stringResource(R.string.nui_default_model),
                    value = model.defaultModel?.name ?: "Server default",
                ) {
                    modelPickerOpen = true
                }
                if (model.supportsWorkspace) {
                    SettingsDivider()
                    SettingsRow(
                        label = "Default tools",
                        value = if (model.defaultToolIds.isEmpty()) {
                            "None"
                        } else {
                            "${model.defaultToolIds.size} on"
                        },
                    ) {
                        if (model.composerTools.isEmpty()) model.loadComposerTools()
                        defaultToolsOpen = true
                    }
                    SettingsDivider()
                    SwitchRow(
                        label = stringResource(R.string.nui_web_search_by_default),
                        checked = model.webSearchByDefault,
                        onCheckedChange = model::updateWebSearchDefault,
                    )
                    Text(
                        stringResource(R.string.nui_web_search_default_description),
                        fontSize = 12.sp,
                        color = colors.textMuted,
                        modifier = Modifier.padding(horizontal = 14.dp, vertical = 10.dp),
                    )
                    SettingsDivider()
                    SwitchRow(
                        label = "Thinking",
                        checked = model.thinkingEnabled,
                        onCheckedChange = model::updateThinkingEnabled,
                    )
                    if (model.thinkingEnabled) {
                        SettingsDivider()
                        Text(
                            "Effort",
                            fontSize = 13.sp,
                            color = colors.textMuted,
                            modifier = Modifier.padding(horizontal = 14.dp, vertical = 8.dp),
                        )
                        Row(
                            modifier = Modifier.padding(horizontal = 14.dp),
                            horizontalArrangement = Arrangement.spacedBy(8.dp),
                        ) {
                            listOf("low" to "Low", "medium" to "Medium", "high" to "High")
                                .forEach { (value, label) ->
                                    TextButton(onClick = { model.updateThinkingEffort(value) }) {
                                        Text(
                                            label,
                                            fontWeight = if (model.thinkingEffort == value) {
                                                FontWeight.Bold
                                            } else {
                                                FontWeight.Normal
                                            },
                                        )
                                    }
                                }
                        }
                    }
                    SettingsDivider()
                    Text(
                        "Tool approval",
                        fontSize = 13.sp,
                        color = colors.textMuted,
                        modifier = Modifier.padding(horizontal = 14.dp, vertical = 8.dp),
                    )
                    Row(
                        modifier = Modifier.padding(horizontal = 14.dp),
                        horizontalArrangement = Arrangement.spacedBy(8.dp),
                    ) {
                        listOf("full" to "Automatic", "ask" to "Ask first").forEach { (value, label) ->
                            TextButton(onClick = { model.updateToolApprovalMode(value) }) {
                                Text(
                                    label,
                                    fontWeight = if (model.toolApprovalMode == value) {
                                        FontWeight.Bold
                                    } else {
                                        FontWeight.Normal
                                    },
                                )
                            }
                        }
                    }
                }
            }

            SettingsCard(stringResource(R.string.nui_voice)) {
                VoiceAdapterPicker(
                    selected = model.voicePreferences.adapter,
                    onSelect = model::setVoiceAdapter,
                )
                SettingsDivider()
                SliderRow(
                    label = stringResource(R.string.nui_silence),
                    valueText = "${model.voicePreferences.silenceHoldMilliseconds} ms",
                    value = model.voicePreferences.silenceHoldMilliseconds.toFloat(),
                    valueRange = 500f..2_000f,
                    steps = 14,
                    onValueChange = { model.setVoiceSilence(it.toInt()) },
                )
                SettingsDivider()
                SliderRow(
                    label = stringResource(R.string.nui_threshold),
                    valueText = "${model.voicePreferences.thresholdDBFS.toInt()} dBFS",
                    value = model.voicePreferences.thresholdDBFS.toFloat(),
                    valueRange = -60f..-25f,
                    steps = 6,
                    onValueChange = { model.setVoiceThreshold(it.toDouble()) },
                )
                SettingsDivider()
                SwitchRow(
                    label = stringResource(R.string.nui_server_read_aloud),
                    checked = model.voicePreferences.serverTTSEnabled,
                    onCheckedChange = { model.toggleServerVoiceTTS() },
                )
                if (model.voicePreferences.serverTTSEnabled) {
                    if (model.supportsWorkspace) {
                        SettingsDivider()
                        SettingsRow(
                            label = stringResource(R.string.nui_server_voice),
                            value = model.serverVoices
                                .firstOrNull { it.id == model.voicePreferences.serverVoiceID }
                                ?.name
                                ?: "Default",
                        ) {
                            voicePickerOpen = true
                        }
                    }
                    SettingsDivider()
                    SliderRow(
                        label = stringResource(R.string.nui_speed),
                        valueText = "%.1f×".format(model.voicePreferences.speed),
                        value = model.voicePreferences.speed.toFloat(),
                        valueRange = 0.5f..2f,
                        steps = 14,
                        onValueChange = { model.setVoiceSpeed(it.toDouble()) },
                    )
                } else {
                    SettingsDivider()
                    SettingsRow(
                        label = "Device voice",
                        value = model.deviceTtsVoice ?: "System default",
                    ) {
                        if (model.deviceVoices.isEmpty()) model.loadDeviceVoices()
                        deviceVoicePickerOpen = true
                    }
                    SettingsDivider()
                    SliderRow(
                        label = "Device rate",
                        valueText = "%.2f".format(model.deviceTtsRate),
                        value = model.deviceTtsRate,
                        valueRange = 0.5f..2f,
                        steps = 14,
                        onValueChange = model::updateDeviceTtsRate,
                    )
                    SettingsDivider()
                    SliderRow(
                        label = "Device pitch",
                        valueText = "%.2f".format(model.deviceTtsPitch),
                        value = model.deviceTtsPitch,
                        valueRange = 0.5f..2f,
                        steps = 14,
                        onValueChange = model::updateDeviceTtsPitch,
                    )
                    SettingsDivider()
                    SliderRow(
                        label = "Device volume",
                        valueText = "%.2f".format(model.deviceTtsVolume),
                        value = model.deviceTtsVolume,
                        valueRange = 0f..1f,
                        steps = 9,
                        onValueChange = model::updateDeviceTtsVolume,
                    )
                }
            }

            SettingsCard(stringResource(R.string.nui_appearance_feedback)) {
                AppearancePicker(
                    selected = model.appearance,
                    onSelect = model::selectAppearance,
                )
                SettingsDivider()
                TextSizePicker(
                    selected = model.chatTextScale,
                    onSelect = model::updateChatTextScale,
                )
                SettingsDivider()
                SwitchRow(
                    label = "Chime on response",
                    checked = model.chimeOnComplete,
                    onCheckedChange = model::updateChimeOnComplete,
                )
                SettingsDivider()
                SwitchRow(
                    label = "Voice mode chimes",
                    checked = model.voiceModeChime,
                    onCheckedChange = model::updateVoiceModeChime,
                )
                SettingsDivider()
                Row(
                    modifier = Modifier
                        .fillMaxWidth()
                        .padding(horizontal = 14.dp, vertical = 2.dp),
                    verticalAlignment = Alignment.CenterVertically,
                ) {
                    Text("Voice chime sound", fontSize = 14.sp, color = colors.text)
                    Spacer(Modifier.weight(1f))
                    IconButton(onClick = model::previewVoiceChime) {
                        Icon(
                            Icons.Rounded.PlayArrow,
                            contentDescription = "Preview voice chime",
                            tint = colors.accent,
                        )
                    }
                }
                VoiceChimeStylePicker(
                    selected = model.voiceChimeStyle,
                    onSelect = model::updateVoiceChimeStyle,
                )
                SettingsDivider()
                SwitchRow(
                    label = "Haptic on response",
                    checked = model.hapticOnComplete,
                    onCheckedChange = model::updateHapticOnComplete,
                )
            }

            if (
                model.supportsBackendAdmin ||
                model.supportsMCP ||
                model.profile?.kind == BackendKind.HERMES_DESKTOP
            ) {
                SettingsCard(stringResource(R.string.nui_server_integrations)) {
                    if (model.supportsBackendAdmin) {
                        SettingsRow(label = stringResource(R.string.nui_backend_administration)) {
                            model.openBackendAdmin()
                            model.closeSettings()
                        }
                    }
                    if (model.supportsMCP) {
                        if (model.supportsBackendAdmin) SettingsDivider()
                        SettingsRow(label = stringResource(R.string.nui_mcp_servers_2)) {
                            model.openMCPServers()
                            model.closeSettings()
                        }
                    }
                    if (model.profile?.kind == BackendKind.HERMES_DESKTOP) {
                        if (model.supportsBackendAdmin || model.supportsMCP) SettingsDivider()
                        SettingsRow(
                            label = if (model.gatewayOAuthConnected) {
                                stringResource(R.string.nui_reconnect_with_oauth)
                            } else {
                                stringResource(R.string.nui_sign_in_with_oauth)
                            },
                        ) {
                            model.startGatewayOAuth()
                        }
                        SettingsDivider()
                        SettingsRow(
                            label = stringResource(R.string.nui_gateway_bots_2),
                            value = null,
                        ) {
                            model.openGatewayBots()
                        }
                    }
                }
            }

            SettingsCard(stringResource(R.string.nui_data_privacy)) {
                model.legacyMigrationSummary?.let { summary ->
                    Text(
                        summary,
                        fontSize = 12.sp,
                        color = colors.textMuted,
                        modifier = Modifier.padding(horizontal = 14.dp, vertical = 10.dp),
                    )
                    SettingsDivider()
                }
                SettingsRow(label = stringResource(R.string.nui_import_legacy_data)) {
                    legacyLauncher.launch("application/json,text/plain")
                }
                if (model.supportsWorkspace) {
                    SettingsDivider()
                    SettingsRow(label = "Archived Chats", value = null) {
                        model.closeSettings()
                        model.openArchived()
                    }
                    SettingsDivider()
                    SettingsRow(
                        label = "Clear Conversation History",
                        value = null,
                        danger = true,
                    ) {
                        confirmClearHistory = true
                    }
                }
            }

            SettingsCard(stringResource(R.string.nui_session)) {
                SettingsRow(label = stringResource(R.string.nui_sign_out), value = null) {
                    confirmSignOut = true
                }
                SettingsDivider()
                SettingsRow(
                    label = stringResource(R.string.nui_change_server_2),
                    value = stringResource(R.string.nui_removes_this_accounts_local_data),
                    danger = true,
                ) {
                    confirmRemove = true
                }
            }

            Text(stringResource(R.string.nui_nui_native),
                fontSize = 11.sp,
                color = colors.textFaint,
                modifier = Modifier
                    .fillMaxWidth()
                    .padding(bottom = 16.dp),
                textAlign = TextAlign.Center,
            )
        }
    }

    if (model.showGatewayBots) {
        GatewayBotsDialog(
            bots = model.gatewayBots,
            onRefresh = { model.loadGatewayBots() },
            onDismiss = { model.closeGatewayBots() },
        )
    }

    if (voicePickerOpen) {
        AlertDialog(
            onDismissRequest = { voicePickerOpen = false },
            title = { Text(stringResource(R.string.nui_server_voice)) },
            text = {
                Column(
                    modifier = Modifier
                        .heightIn(max = 360.dp)
                        .verticalScroll(rememberScrollState()),
                ) {
                    TextButton(
                        onClick = {
                            model.setServerVoice(null)
                            voicePickerOpen = false
                        },
                    ) { Text(stringResource(R.string.nui_default)) }
                    model.serverVoices.forEach { voice ->
                        TextButton(
                            onClick = {
                                model.setServerVoice(voice.id)
                                voicePickerOpen = false
                            },
                        ) {
                            Text(
                                voice.name +
                                    if (voice.id == model.voicePreferences.serverVoiceID) {
                                        "  ✓"
                                    } else {
                                        ""
                                    },
                            )
                        }
                    }
                    if (model.isLoadingServerVoices) {
                        Text(stringResource(R.string.nui_loading_voices),
                            fontSize = 12.sp,
                            color = LocalNuiColors.current.textMuted,
                        )
                    } else if (model.serverVoices.isEmpty()) {
                        Text(stringResource(R.string.nui_no_server_voices_are_available),
                            fontSize = 12.sp,
                            color = LocalNuiColors.current.textMuted,
                        )
                    }
                }
            },
            confirmButton = {
                TextButton(onClick = { voicePickerOpen = false }) { Text(stringResource(R.string.nui_close)) }
            },
        )
    }

    if (deviceVoicePickerOpen) {
        AlertDialog(
            onDismissRequest = { deviceVoicePickerOpen = false },
            title = { Text("Device voice") },
            text = {
                Column(modifier = Modifier.verticalScroll(rememberScrollState())) {
                    TextButton(
                        onClick = {
                            model.updateDeviceTtsVoice(null)
                            deviceVoicePickerOpen = false
                        },
                    ) { Text("System default") }
                    model.deviceVoices.forEach { name ->
                        TextButton(
                            onClick = {
                                model.updateDeviceTtsVoice(name)
                                deviceVoicePickerOpen = false
                            },
                        ) { Text(name) }
                    }
                    if (model.deviceVoices.isEmpty()) {
                        Text("No device voices were reported.", color = colors.textMuted)
                    }
                }
            },
            confirmButton = {
                TextButton(onClick = { deviceVoicePickerOpen = false }) {
                    Text(stringResource(R.string.nui_close))
                }
            },
        )
    }

    if (modelPickerOpen) {
        ModelPickerSheet(
            model = model,
            mode = ModelPickerMode.DefaultModel,
            onDismiss = { modelPickerOpen = false },
        )
    }

    if (confirmSignOut) {
        AlertDialog(
            onDismissRequest = { confirmSignOut = false },
            title = { Text(stringResource(R.string.nui_sign_out_2)) },
            text = { Text(stringResource(R.string.nui_youll_need_your_password_again_to_reconnect)) },
            confirmButton = {
                Button(
                    onClick = {
                        confirmSignOut = false
                        model.signOut()
                    },
                ) { Text(stringResource(R.string.nui_sign_out)) }
            },
            dismissButton = {
                TextButton(onClick = { confirmSignOut = false }) { Text(stringResource(R.string.nui_cancel)) }
            },
        )
    }

    if (confirmRemove) {
        AlertDialog(
            onDismissRequest = { confirmRemove = false },
            title = { Text(stringResource(R.string.nui_change_server)) },
            text = {
                Text(
                    "This signs out and deletes the cached chats, notes and " +
                        "credentials for this account on this device.",
                )
            },
            confirmButton = {
                Button(
                    onClick = {
                        confirmRemove = false
                        model.removeConnection()
                    },
                ) { Text(stringResource(R.string.nui_remove)) }
            },
            dismissButton = {
                TextButton(onClick = { confirmRemove = false }) { Text(stringResource(R.string.nui_cancel)) }
            },
        )
    }

    if (defaultToolsOpen) {
        DefaultToolsDialog(model) { defaultToolsOpen = false }
    }

    if (confirmClearHistory) {
        AlertDialog(
            onDismissRequest = { confirmClearHistory = false },
            title = { Text("Clear conversation history?") },
            text = {
                Text("This deletes all conversations and messages from the server. This cannot be undone.")
            },
            confirmButton = {
                Button(
                    onClick = {
                        confirmClearHistory = false
                        model.clearAllConversationHistory()
                    },
                ) { Text("Clear All") }
            },
            dismissButton = {
                TextButton(onClick = { confirmClearHistory = false }) {
                    Text(stringResource(R.string.nui_cancel))
                }
            },
        )
    }
}

@Composable
private fun SettingsCard(
    title: String,
    content: @Composable ColumnScope.() -> Unit,
) {
    val colors = LocalNuiColors.current
    Column(verticalArrangement = Arrangement.spacedBy(8.dp)) {
        Text(
            title.uppercase(),
            fontSize = 10.sp,
            fontWeight = FontWeight.SemiBold,
            letterSpacing = 0.8.sp,
            color = colors.textFaint,
            modifier = Modifier.padding(start = 4.dp),
        )
        Surface(
            color = colors.surface,
            shape = RoundedCornerShape(14.dp),
            border = BorderStroke(NuiHairline, colors.border),
            modifier = Modifier.fillMaxWidth(),
        ) {
            Column(
                modifier = Modifier.padding(vertical = 2.dp),
                content = content,
            )
        }
    }
}

@Composable
private fun InfoRow(label: String, value: String) {
    val colors = LocalNuiColors.current
    Row(
        modifier = Modifier
            .fillMaxWidth()
            .padding(horizontal = 14.dp, vertical = 11.dp),
        verticalAlignment = Alignment.CenterVertically,
    ) {
        Text(label, fontSize = 14.sp, color = colors.text)
        Spacer(Modifier.weight(1f))
        Text(
            value,
            fontSize = 13.sp,
            color = colors.textMuted,
            textAlign = TextAlign.End,
            maxLines = 2,
            overflow = TextOverflow.Ellipsis,
            modifier = Modifier.widthIn(max = 220.dp),
        )
    }
}

@Composable
private fun SettingsRow(
    label: String,
    value: String? = null,
    danger: Boolean = false,
    onClick: () -> Unit,
) {
    val colors = LocalNuiColors.current
    Row(
        modifier = Modifier
            .fillMaxWidth()
            .clickable(role = Role.Button, onClick = onClick)
            .padding(horizontal = 14.dp, vertical = 14.dp),
        verticalAlignment = Alignment.CenterVertically,
    ) {
        Text(
            label,
            fontSize = 14.sp,
            color = if (danger) colors.danger else colors.text,
        )
        Spacer(Modifier.weight(1f))
        if (value != null) {
            Text(
                value,
                fontSize = 12.sp,
                color = colors.textMuted,
                maxLines = 1,
                overflow = TextOverflow.Ellipsis,
                modifier = Modifier.widthIn(max = 180.dp),
            )
            Spacer(Modifier.width(6.dp))
        }
        Icon(
            Icons.Rounded.KeyboardArrowRight,
            contentDescription = null,
            modifier = Modifier.size(16.dp),
            tint = colors.textFaint,
        )
    }
}

@Composable
private fun SliderRow(
    label: String,
    valueText: String,
    value: Float,
    valueRange: ClosedFloatingPointRange<Float>,
    steps: Int,
    onValueChange: (Float) -> Unit,
) {
    val colors = LocalNuiColors.current
    Column(modifier = Modifier.padding(horizontal = 14.dp, vertical = 8.dp)) {
        Row(verticalAlignment = Alignment.CenterVertically) {
            Text(label, fontSize = 14.sp, color = colors.text)
            Spacer(Modifier.weight(1f))
            Text(valueText, fontSize = 12.sp, color = colors.textMuted)
        }
        Slider(
            value = value,
            onValueChange = onValueChange,
            valueRange = valueRange,
            steps = steps,
            modifier = Modifier.semantics { contentDescription = label },
            colors = SliderDefaults.colors(
                thumbColor = colors.accent,
                activeTrackColor = colors.accent,
                inactiveTrackColor = colors.surfaceStrong,
                activeTickColor = colors.onAccent.copy(alpha = 0.65f),
                inactiveTickColor = colors.textFaint.copy(alpha = 0.45f),
            ),
        )
    }
}

@Composable
private fun SwitchRow(
    label: String,
    checked: Boolean,
    onCheckedChange: (Boolean) -> Unit,
) {
    val colors = LocalNuiColors.current
    Row(
        modifier = Modifier
            .fillMaxWidth()
            .padding(horizontal = 14.dp, vertical = 4.dp),
        verticalAlignment = Alignment.CenterVertically,
    ) {
        Text(label, fontSize = 14.sp, color = colors.text)
        Spacer(Modifier.weight(1f))
        Switch(
            checked = checked,
            onCheckedChange = onCheckedChange,
            modifier = Modifier.semantics { contentDescription = label },
        )
    }
}

@Composable
private fun SettingsDivider() {
    HorizontalDivider(
        thickness = NuiHairline,
        color = LocalNuiColors.current.border,
        modifier = Modifier.padding(start = 14.dp, end = 14.dp),
    )
}

@Composable
private fun VoiceChimeStylePicker(
    selected: VoiceChimeStyle,
    onSelect: (VoiceChimeStyle) -> Unit,
) {
    val colors = LocalNuiColors.current
    Row(
        modifier = Modifier
            .fillMaxWidth()
            .padding(horizontal = 10.dp, vertical = 4.dp),
        horizontalArrangement = Arrangement.spacedBy(6.dp),
    ) {
        VoiceChimeStyle.entries.forEach { style ->
            val isSelected = selected == style
            Box(
                modifier = Modifier
                    .weight(1f)
                    .clip(RoundedCornerShape(9.dp))
                    .background(
                        if (isSelected) colors.accent.copy(alpha = 0.18f) else Color.Transparent,
                    )
                    .clickable { onSelect(style) }
                    .padding(vertical = 9.dp),
                contentAlignment = Alignment.Center,
            ) {
                Text(
                    style.label,
                    fontSize = 12.sp,
                    fontWeight = if (isSelected) FontWeight.SemiBold else FontWeight.Normal,
                    color = if (isSelected) colors.accentText else colors.text,
                )
            }
        }
    }
}

@Composable
private fun AppearancePicker(selected: String, onSelect: (String) -> Unit) {
    val colors = LocalNuiColors.current
    Row(
        modifier = Modifier
            .fillMaxWidth()
            .padding(horizontal = 10.dp, vertical = 10.dp),
        horizontalArrangement = Arrangement.spacedBy(6.dp),
    ) {
        listOf(
            "System" to "system",
            "Light" to "light",
            "Dark" to "dark",
        ).forEach { (label, value) ->
            val isSelected = selected == value
            Box(
                modifier = Modifier
                    .weight(1f)
                    .clip(RoundedCornerShape(9.dp))
                    .background(
                        if (isSelected) colors.accent.copy(alpha = 0.18f) else Color.Transparent,
                    )
                    .clickable { onSelect(value) }
                    .padding(vertical = 9.dp),
                contentAlignment = Alignment.Center,
            ) {
                Text(
                    label,
                    fontSize = 13.sp,
                    fontWeight = if (isSelected) FontWeight.SemiBold else FontWeight.Normal,
                    color = if (isSelected) colors.accentText else colors.text,
                )
            }
        }
    }
}

@Composable
private fun VoiceAdapterPicker(
    selected: StandardVoiceAdapter,
    onSelect: (StandardVoiceAdapter) -> Unit,
) {
    val colors = LocalNuiColors.current
    Row(
        modifier = Modifier
            .fillMaxWidth()
            .padding(horizontal = 10.dp, vertical = 10.dp),
        horizontalArrangement = Arrangement.spacedBy(6.dp),
    ) {
        listOf(
            StandardVoiceAdapter.AUTO to "Automatic",
            StandardVoiceAdapter.DEVICE to "Device",
            StandardVoiceAdapter.SERVER to "Server",
        ).forEach { (adapter, label) ->
            val isSelected = selected == adapter
            Box(
                modifier = Modifier
                    .weight(1f)
                    .clip(RoundedCornerShape(9.dp))
                    .background(
                        if (isSelected) colors.accent.copy(alpha = 0.18f) else Color.Transparent,
                    )
                    .clickable { onSelect(adapter) }
                    .padding(vertical = 9.dp),
                contentAlignment = Alignment.Center,
            ) {
                Text(
                    label,
                    fontSize = 13.sp,
                    fontWeight = if (isSelected) FontWeight.SemiBold else FontWeight.Normal,
                    color = if (isSelected) colors.accentText else colors.text,
                )
            }
        }
    }
}

@Composable
private fun GatewayBotsDialog(
    bots: List<com.morphdev.nui.core.backends.hermesgateway.HermesGatewayBot>,
    onRefresh: () -> Unit,
    onDismiss: () -> Unit,
) {
    val colors = LocalNuiColors.current
    AlertDialog(
        onDismissRequest = onDismiss,
        title = { Text(stringResource(R.string.nui_gateway_bots)) },
        text = {
            Column {
                if (bots.isEmpty()) {
                    Text(stringResource(R.string.nui_no_bots_are_available))
                }
                bots.forEach { bot ->
                    Text(bot.displayName, fontWeight = FontWeight.Medium, color = colors.text)
                    Text(bot.name, fontSize = 11.sp, color = colors.textMuted)
                }
            }
        },
        confirmButton = {
            TextButton(onClick = onRefresh) { Text(stringResource(R.string.nui_refresh)) }
        },
        dismissButton = {
            TextButton(onClick = onDismiss) { Text(stringResource(R.string.nui_close)) }
        },
    )
}

@Composable
private fun TextSizePicker(selected: Float, onSelect: (Float) -> Unit) {
    val colors = LocalNuiColors.current
    Row(
        modifier = Modifier
            .fillMaxWidth()
            .padding(horizontal = 14.dp, vertical = 8.dp),
        horizontalArrangement = Arrangement.spacedBy(8.dp),
    ) {
        listOf(0.9f to "XS", 1.0f to "Small", 1.15f to "Default", 1.3f to "Large")
            .forEach { (value, label) ->
                TextButton(onClick = { onSelect(value) }) {
                    Text(
                        label,
                        color = if (kotlin.math.abs(selected - value) < 0.01f) {
                            colors.accent
                        } else {
                            colors.textMuted
                        },
                        fontWeight = if (kotlin.math.abs(selected - value) < 0.01f) {
                            FontWeight.Bold
                        } else {
                            FontWeight.Normal
                        },
                    )
                }
            }
    }
}

@Composable
private fun DefaultToolsDialog(model: NuiViewModel, onDismiss: () -> Unit) {
    val colors = LocalNuiColors.current
    AlertDialog(
        onDismissRequest = onDismiss,
        title = { Text("Default Tools") },
        text = {
            Column(modifier = Modifier.verticalScroll(rememberScrollState())) {
                Text(
                    "These tools are enabled on every new chat.",
                    fontSize = 12.sp,
                    color = colors.textMuted,
                    modifier = Modifier.padding(bottom = 8.dp),
                )
                model.composerTools.forEach { tool ->
                    Row(
                        modifier = Modifier
                            .fillMaxWidth()
                            .padding(vertical = 2.dp),
                        verticalAlignment = Alignment.CenterVertically,
                    ) {
                        Column(modifier = Modifier.weight(1f)) {
                            Text(tool.name, color = colors.text, fontSize = 14.sp)
                            if (!tool.authenticated) {
                                Text("Needs sign-in", color = colors.textMuted, fontSize = 11.sp)
                            }
                        }
                        Switch(
                            checked = model.isDefaultTool(tool.id),
                            onCheckedChange = { model.toggleDefaultTool(tool.id) },
                            enabled = tool.authenticated,
                        )
                    }
                }
                if (model.composerTools.isEmpty()) {
                    Text("No tools available.", color = colors.textMuted)
                }
            }
        },
        confirmButton = {
            TextButton(onClick = onDismiss) { Text("Done") }
        },
    )
}
