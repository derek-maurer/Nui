package com.morphdev.nui

import androidx.activity.compose.BackHandler
import androidx.compose.foundation.BorderStroke
import androidx.compose.foundation.background
import androidx.compose.foundation.layout.Arrangement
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
import androidx.compose.material.icons.rounded.Delete
import androidx.compose.material.icons.rounded.Refresh
import androidx.compose.material3.Button
import androidx.compose.material3.ExperimentalMaterial3Api
import androidx.compose.material3.HorizontalDivider
import androidx.compose.material3.Icon
import androidx.compose.material3.IconButton
import androidx.compose.material3.LinearProgressIndicator
import androidx.compose.material3.OutlinedTextField
import androidx.compose.material3.Scaffold
import androidx.compose.material3.Surface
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
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import com.morphdev.nui.core.connections.BackendKind
import com.morphdev.nui.core.backends.direct.OllamaPullProgress
import com.morphdev.nui.ui.LocalNuiColors
import com.morphdev.nui.ui.NuiCenteredContent
import com.morphdev.nui.ui.NuiHairline
import androidx.compose.ui.res.stringResource

@OptIn(ExperimentalMaterial3Api::class)
@Composable
fun BackendSettingsScreen(model: NuiViewModel) {
    val colors = LocalNuiColors.current
    var oauthServerID by remember { mutableStateOf("") }
    var pullName by remember { mutableStateOf("") }

    BackHandler { model.closeBackendAdmin() }
    LaunchedEffect(Unit) { model.loadBackendAdmin() }

    Scaffold(
        containerColor = colors.background,
        topBar = {
            TopAppBar(
                title = {
                    Text(stringResource(R.string.nui_backend_administration),
                        fontSize = 18.sp,
                        fontWeight = FontWeight.SemiBold,
                        color = colors.text,
                    )
                },
                navigationIcon = {
                    IconButton(onClick = { model.closeBackendAdmin() }) {
                        Icon(
                            Icons.AutoMirrored.Rounded.ArrowBack,
                            contentDescription = stringResource(R.string.nui_back),
                            tint = colors.text,
                        )
                    }
                },
                actions = {
                    IconButton(onClick = { model.loadBackendAdmin() }) {
                        Icon(
                            Icons.Rounded.Refresh,
                            contentDescription = stringResource(R.string.nui_refresh),
                            tint = colors.text,
                        )
                    }
                },
            )
        },
    ) { padding ->
        NuiCenteredContent(modifier = Modifier.padding(padding)) {
            Column(
                modifier = Modifier
                    .fillMaxSize()
                    .verticalScroll(rememberScrollState())
                    .padding(horizontal = 16.dp, vertical = 12.dp),
                verticalArrangement = Arrangement.spacedBy(20.dp),
            ) {
                if (model.backendError != null) {
                    ErrorBanner(model.backendError)
                }
                if (model.backendLoading) {
                    LinearProgressIndicator(modifier = Modifier.fillMaxWidth())
                }

                when (model.profile?.kind) {
                    BackendKind.OPEN_WEB_UI -> {
                        AdminCard(stringResource(R.string.nui_tools_and_mcp)) {
                            if (model.backendTools.isEmpty()) {
                                AdminEmpty("No tools or MCP servers are available.")
                            }
                            model.backendTools.forEach { tool ->
                                Row(
                                    modifier = Modifier
                                        .fillMaxWidth()
                                        .padding(horizontal = 14.dp, vertical = 11.dp),
                                    verticalAlignment = Alignment.CenterVertically,
                                ) {
                                    Column(modifier = Modifier.weight(1f)) {
                                        Text(
                                            tool.name,
                                            fontSize = 14.sp,
                                            color = colors.text,
                                            maxLines = 2,
                                            overflow = TextOverflow.Ellipsis,
                                        )
                                        Text(
                                            tool.id,
                                            fontSize = 11.sp,
                                            color = colors.textMuted,
                                            maxLines = 1,
                                            overflow = TextOverflow.Ellipsis,
                                        )
                                    }
                                    Text(
                                        stringResource(if (tool.authenticated) R.string.nui_authenticated else R.string.nui_needs_auth),
                                        fontSize = 11.sp,
                                        color = if (tool.authenticated) {
                                            colors.textMuted
                                        } else {
                                            colors.accentText
                                        },
                                    )
                                }
                                HorizontalDivider(
                                    thickness = NuiHairline,
                                    color = colors.border,
                                    modifier = Modifier.padding(horizontal = 14.dp),
                                )
                            }
                            Column(modifier = Modifier.padding(14.dp)) {
                                OutlinedTextField(
                                    value = oauthServerID,
                                    onValueChange = { oauthServerID = it },
                                    label = { Text(stringResource(R.string.nui_mcp_server_id)) },
                                    singleLine = true,
                                    modifier = Modifier.fillMaxWidth(),
                                )
                                Spacer(Modifier.height(8.dp))
                                Button(
                                    onClick = {
                                        model.removeHostedOAuth(oauthServerID)
                                        oauthServerID = ""
                                    },
                                    enabled = oauthServerID.isNotBlank(),
                                ) {
                                    Text(stringResource(R.string.nui_remove_hosted_oauth))
                                }
                            }
                        }
                    }

                    BackendKind.OLLAMA -> {
                        AdminCard(stringResource(R.string.nui_running_models)) {
                            if (model.backendOllamaModels.isEmpty()) {
                                AdminEmpty("No models are loaded.")
                            }
                            model.backendOllamaModels.forEach { info ->
                                Row(
                                    modifier = Modifier
                                        .fillMaxWidth()
                                        .padding(start = 14.dp, end = 4.dp, top = 6.dp, bottom = 6.dp),
                                    verticalAlignment = Alignment.CenterVertically,
                                ) {
                                    Column(modifier = Modifier.weight(1f)) {
                                        Text(
                                            info.id,
                                            fontSize = 14.sp,
                                            color = colors.text,
                                            maxLines = 1,
                                            overflow = TextOverflow.Ellipsis,
                                        )
                                        Text(
                                            buildString {
                                                append(formatSize(info.size))
                                                if (info.vramSize > 0) {
                                                    append(" · ${formatSize(info.vramSize)} VRAM")
                                                }
                                                info.expiresAt?.let { append(" · $it") }
                                            },
                                            fontSize = 11.sp,
                                            color = colors.textMuted,
                                            maxLines = 1,
                                            overflow = TextOverflow.Ellipsis,
                                        )
                                    }
                                    IconButton(onClick = { model.deleteOllamaModel(info.id) }) {
                                        Icon(
                                            Icons.Rounded.Delete,
                                            contentDescription = stringResource(R.string.nui_delete_model, info.id),
                                            tint = colors.textMuted,
                                            modifier = Modifier.size(18.dp),
                                        )
                                    }
                                }
                                HorizontalDivider(
                                    thickness = NuiHairline,
                                    color = colors.border,
                                    modifier = Modifier.padding(horizontal = 14.dp),
                                )
                            }
                        }

                        AdminCard(stringResource(R.string.nui_pull_a_model)) {
                            Column(modifier = Modifier.padding(14.dp)) {
                                OutlinedTextField(
                                    value = pullName,
                                    onValueChange = { pullName = it },
                                    label = { Text(stringResource(R.string.nui_model_name)) },
                                    singleLine = true,
                                    modifier = Modifier.fillMaxWidth(),
                                )
                                Spacer(Modifier.height(8.dp))
                                Button(
                                    onClick = {
                                        model.pullOllamaModel(pullName)
                                        pullName = ""
                                    },
                                    enabled = pullName.isNotBlank() && !model.isPullingModel,
                                ) {
                                    Text(stringResource(R.string.nui_pull_model))
                                }
                                model.ollamaPull?.let { progress ->
                                    Spacer(Modifier.height(10.dp))
                                    PullProgress(progress)
                                }
                            }
                        }
                    }

                    BackendKind.HERMES -> {
                        AdminCard(stringResource(R.string.nui_jobs)) {
                            if (model.backendHermesJobs.isEmpty()) {
                                AdminEmpty(stringResource(R.string.nui_no_jobs))
                            }
                            model.backendHermesJobs.forEach { job ->
                                Row(
                                    modifier = Modifier
                                        .fillMaxWidth()
                                        .padding(horizontal = 14.dp, vertical = 11.dp),
                                    verticalAlignment = Alignment.CenterVertically,
                                ) {
                                    Column(modifier = Modifier.weight(1f)) {
                                        Text(
                                            job.name,
                                            fontSize = 14.sp,
                                            color = colors.text,
                                            maxLines = 2,
                                            overflow = TextOverflow.Ellipsis,
                                        )
                                        Text(
                                            listOf(job.schedule, job.id)
                                                .filter { it.isNotBlank() }
                                                .joinToString(" · "),
                                            fontSize = 11.sp,
                                            color = colors.textMuted,
                                            maxLines = 1,
                                            overflow = TextOverflow.Ellipsis,
                                        )
                                    }
                                    Text(
                                        stringResource(
                                            if (job.disabled) {
                                                R.string.nui_disabled
                                            } else {
                                                R.string.nui_enabled
                                            },
                                        ),
                                        fontSize = 11.sp,
                                        color = if (job.disabled) {
                                            colors.textMuted
                                        } else {
                                            colors.accentText
                                        },
                                    )
                                }
                                HorizontalDivider(
                                    thickness = NuiHairline,
                                    color = colors.border,
                                    modifier = Modifier.padding(horizontal = 14.dp),
                                )
                            }
                        }
                        AdminCard(stringResource(R.string.nui_skills)) {
                            if (model.backendHermesSkills.isEmpty()) {
                                AdminEmpty(stringResource(R.string.nui_no_skills))
                            }
                            model.backendHermesSkills.forEach { skill ->
                                AdminNamedRow(skill.name)
                            }
                        }
                        AdminCard(stringResource(R.string.nui_toolsets)) {
                            if (model.backendHermesToolsets.isEmpty()) {
                                AdminEmpty(stringResource(R.string.nui_no_toolsets))
                            }
                            model.backendHermesToolsets.forEach { toolset ->
                                AdminNamedRow(toolset.name)
                            }
                        }
                    }

                    else -> {
                        Text(
                            stringResource(R.string.nui_no_backend_administration),
                            fontSize = 14.sp,
                            color = colors.textMuted,
                        )
                    }
                }

                Spacer(Modifier.height(8.dp))
            }
        }
    }
}

@Composable
private fun PullProgress(progress: OllamaPullProgress) {
    val colors = LocalNuiColors.current
    val pulling = stringResource(R.string.nui_pulling)
    Column(verticalArrangement = Arrangement.spacedBy(6.dp)) {
        if (progress.total > 0) {
            LinearProgressIndicator(
                progress = { progress.fraction.toFloat() },
                modifier = Modifier.fillMaxWidth(),
            )
        }
        Text(
            buildString {
                append(progress.status.ifBlank { pulling })
                if (progress.total > 0) {
                    append(" · ${(progress.fraction * 100).toInt()}%")
                }
            },
            fontSize = 12.sp,
            color = colors.textMuted,
        )
    }
}

@Composable
private fun AdminCard(title: String, content: @Composable ColumnScope.() -> Unit) {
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
private fun AdminNamedRow(name: String) {
    Text(
        name,
        fontSize = 14.sp,
        color = LocalNuiColors.current.text,
        modifier = Modifier
            .fillMaxWidth()
            .padding(horizontal = 14.dp, vertical = 11.dp),
    )
}

@Composable
private fun AdminEmpty(message: String) {
    Text(
        message,
        fontSize = 13.sp,
        color = LocalNuiColors.current.textMuted,
        modifier = Modifier.padding(horizontal = 14.dp, vertical = 14.dp),
    )
}

private fun formatSize(bytes: Long): String = when {
    bytes <= 0 -> "—"
    bytes >= 1_073_741_824 -> "%.1f GB".format(bytes / 1_073_741_824.0)
    bytes >= 1_048_576 -> "%.1f MB".format(bytes / 1_048_576.0)
    else -> "$bytes B"
}
