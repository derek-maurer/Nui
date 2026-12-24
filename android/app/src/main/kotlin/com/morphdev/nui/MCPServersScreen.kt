package com.morphdev.nui

import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Column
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
import androidx.compose.material3.Card
import androidx.compose.material3.CardDefaults
import androidx.compose.material3.HorizontalDivider
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.OutlinedTextField
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.text.font.FontFamily
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.input.PasswordVisualTransformation
import androidx.compose.ui.unit.dp
import com.morphdev.nui.core.backends.mcp.MCPConsentRequest
import com.morphdev.nui.core.connections.MCPServerConfig
import com.morphdev.nui.ui.NuiCenteredContent
import androidx.compose.ui.res.stringResource

@Composable
fun MCPServersScreen(
    servers: List<MCPServerConfig>,
    error: String?,
    onSave: (String?, String, String, String?) -> Unit,
    onDelete: (String) -> Unit,
    onClose: () -> Unit,
    onOAuth: (String) -> Unit = {},
) {
    var editing by remember { mutableStateOf<MCPServerConfig?>(null) }
    var adding by remember { mutableStateOf(false) }
    var name by remember { mutableStateOf("") }
    var url by remember { mutableStateOf("") }
    var token by remember { mutableStateOf("") }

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
                Text(stringResource(R.string.nui_mcp_servers), style = MaterialTheme.typography.titleLarge)
                Spacer(Modifier.weight(1f))
                TextButton(
                    onClick = {
                        editing = null
                        name = ""
                        url = ""
                        token = ""
                        adding = true
                    },
                    modifier = Modifier.testTag("mcp.new"),
                ) { Text(stringResource(R.string.nui_new)) }
                TextButton(onClick = onClose) { Text(stringResource(R.string.nui_done)) }
            }
            ErrorBanner(error)
            if (servers.isEmpty()) {
                Text(stringResource(R.string.nui_no_mcp_servers_configured),
                    modifier = Modifier.padding(12.dp),
                    style = MaterialTheme.typography.bodyMedium,
                )
            } else {
                LazyColumn(modifier = Modifier.fillMaxSize()) {
                    items(servers, key = { it.id }) { server ->
                        Column(modifier = Modifier.padding(horizontal = 12.dp, vertical = 8.dp)) {
                            Row(verticalAlignment = Alignment.CenterVertically) {
                                Text(
                                    server.name,
                                    modifier = Modifier.weight(1f),
                                    fontWeight = FontWeight.SemiBold,
                                )
                                if (server.useOAuth) {
                                    Text(stringResource(R.string.nui_oauth), style = MaterialTheme.typography.labelSmall)
                                }
                            }
                            Text(server.url, style = MaterialTheme.typography.bodySmall)
                            Row(horizontalArrangement = Arrangement.spacedBy(4.dp)) {
                                TextButton(
                                    onClick = {
                                        editing = server
                                        name = server.name
                                        url = server.url
                                        token = ""
                                        adding = true
                                    },
                                ) { Text(stringResource(R.string.nui_edit)) }
                                TextButton(
                                    onClick = { onOAuth(server.id) },
                                    modifier = Modifier.testTag("mcp.oauth.${server.id}"),
                                ) { Text(stringResource(R.string.nui_oauth)) }
                                TextButton(onClick = { onDelete(server.id) }) {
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

    if (adding) {
        AlertDialog(
            onDismissRequest = { adding = false },
            title = { Text(stringResource(if (editing == null) R.string.nui_add_mcp_server else R.string.nui_edit_mcp_server)) },
            text = {
                Column(verticalArrangement = Arrangement.spacedBy(8.dp)) {
                    OutlinedTextField(
                        value = name,
                        onValueChange = { name = it },
                        label = { Text(stringResource(R.string.nui_name)) },
                        modifier = Modifier.testTag("mcp.name"),
                        singleLine = true,
                    )
                    OutlinedTextField(
                        value = url,
                        onValueChange = { url = it },
                        label = { Text(stringResource(R.string.nui_streamable_http_url)) },
                        modifier = Modifier.testTag("mcp.url"),
                        singleLine = true,
                    )
                    OutlinedTextField(
                        value = token,
                        onValueChange = { token = it },
                        label = { Text(stringResource(R.string.nui_bearer_token_optional)) },
                        modifier = Modifier.testTag("mcp.token"),
                        singleLine = true,
                        visualTransformation = PasswordVisualTransformation(),
                    )
                }
            },
            confirmButton = {
                Button(
                    onClick = {
                        val targetId = editing?.id
                        adding = false
                        onSave(targetId, name, url, token.ifBlank { null })
                    },
                ) { Text(stringResource(R.string.nui_save)) }
            },
            dismissButton = {
                TextButton(onClick = { adding = false }) { Text(stringResource(R.string.nui_cancel)) }
            },
        )
    }
}

@Composable
fun MCPConsentCard(
    request: MCPConsentRequest,
    onAllow: () -> Unit,
    onDeny: () -> Unit,
) {
    Card(
        modifier = Modifier
            .fillMaxWidth()
            .padding(vertical = 6.dp),
        colors = CardDefaults.cardColors(
            containerColor = MaterialTheme.colorScheme.secondaryContainer,
        ),
    ) {
        Column(modifier = Modifier.padding(12.dp)) {
            Text(stringResource(R.string.nui_mcp_tool_permission), fontWeight = FontWeight.SemiBold)
            Text(request.serverName, style = MaterialTheme.typography.labelMedium)
            Text(request.remoteName, fontWeight = FontWeight.SemiBold)
            Text(
                request.call.arguments.toString(),
                style = MaterialTheme.typography.bodySmall,
                fontFamily = FontFamily.Monospace,
                maxLines = 6,
            )
            Spacer(Modifier.padding(2.dp))
            Row(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                Button(onClick = onAllow) { Text(stringResource(R.string.nui_allow)) }
                TextButton(onClick = onDeny) { Text(stringResource(R.string.nui_deny)) }
            }
        }
    }
}
