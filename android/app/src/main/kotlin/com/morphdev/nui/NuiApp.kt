package com.morphdev.nui

import android.Manifest
import android.app.Activity
import android.content.Context
import android.content.ContextWrapper
import android.content.pm.PackageManager
import android.provider.OpenableColumns
import androidx.activity.compose.rememberLauncherForActivityResult
import androidx.activity.result.contract.ActivityResultContracts
import androidx.compose.foundation.Image
import androidx.compose.foundation.BorderStroke
import androidx.compose.foundation.background
import androidx.compose.foundation.isSystemInDarkTheme
import androidx.compose.foundation.layout.BoxWithConstraints
import androidx.compose.foundation.layout.PaddingValues
import androidx.compose.foundation.layout.WindowInsets
import androidx.compose.foundation.layout.WindowInsetsSides
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.imePadding
import androidx.compose.foundation.layout.only
import androidx.compose.foundation.layout.safeDrawing
import androidx.compose.foundation.layout.windowInsetsPadding
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.text.selection.SelectionContainer
import androidx.compose.foundation.verticalScroll
import androidx.compose.foundation.ScrollState
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.layout.widthIn
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.lazy.rememberLazyListState
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material3.AlertDialog
import androidx.compose.material3.Button
import androidx.compose.material3.OutlinedButton
import androidx.compose.material3.CircularProgressIndicator
import androidx.compose.material3.DropdownMenu
import androidx.compose.material3.DropdownMenuItem
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.rounded.Close
import androidx.compose.material.icons.rounded.ErrorOutline
import androidx.compose.material3.Icon
import androidx.compose.material3.IconButton
import com.morphdev.nui.ui.LocalNuiColors
import com.morphdev.nui.ui.LocalNuiColors
import com.morphdev.nui.ui.NuiHairline
import com.morphdev.nui.ui.NuiHairline
import androidx.compose.material3.MaterialTheme
import androidx.compose.ui.draw.clip
import com.morphdev.nui.ui.NuiTheme
import androidx.compose.material3.OutlinedTextField
import androidx.compose.material3.Scaffold
import androidx.compose.material3.Surface
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.runtime.Composable
import androidx.compose.runtime.CompositionLocalProvider
import androidx.compose.runtime.DisposableEffect
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.SideEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.unit.Density
import androidx.compose.ui.platform.LocalFocusManager
import androidx.compose.ui.platform.LocalSoftwareKeyboardController
import androidx.compose.ui.platform.LocalUriHandler
import androidx.compose.ui.platform.LocalView
import androidx.compose.ui.res.painterResource
import androidx.core.content.ContextCompat
import androidx.core.view.WindowCompat
import com.morphdev.nui.voice.AndroidSpeechDictation
import com.morphdev.nui.voice.AndroidSpeechPlayback
import com.morphdev.nui.voice.VoiceController
import androidx.compose.ui.text.font.FontFamily
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.input.PasswordVisualTransformation
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import androidx.compose.ui.text.style.TextOverflow
import com.morphdev.nui.core.backends.openwebui.ChatMessage
import com.morphdev.nui.core.connections.BackendKind
import com.morphdev.nui.core.voice.StandardVoiceAdapter
import com.morphdev.nui.core.backends.hermesgateway.HermesGatewayBot
import com.morphdev.nui.core.backends.hermesgateway.HermesGatewayPendingDecision
import com.morphdev.nui.core.voice.StandardVoiceStatus
import androidx.compose.ui.res.stringResource

@Composable
fun NuiApp(model: NuiViewModel) {
    val uriHandler = LocalUriHandler.current
    LaunchedEffect(model.mcpOAuthUrl) {
        model.mcpOAuthUrl?.let { url ->
            uriHandler.openUri(url)
            model.consumeMCPOAuthUrl()
        }
    }
    val darkTheme = when (model.appearance) {
        "light" -> false
        "dark" -> true
        else -> isSystemInDarkTheme()
    }
    val view = LocalView.current
    SideEffect {
        val window = view.context.findActivity()?.window ?: return@SideEffect
        WindowCompat.getInsetsController(window, view).apply {
            isAppearanceLightStatusBars = !darkTheme
            isAppearanceLightNavigationBars = !darkTheme
        }
    }

    val density = LocalDensity.current
    CompositionLocalProvider(
        LocalDensity provides Density(
            density = density.density,
            fontScale = density.fontScale * model.chatTextScale,
        ),
    ) {
        NuiTheme(darkTheme = darkTheme) {
            Surface(modifier = Modifier.fillMaxSize(), color = MaterialTheme.colorScheme.background) {
                when (model.phase) {
                    NuiViewModel.Phase.Loading -> LoadingScreen()
                    NuiViewModel.Phase.Setup -> SetupScreen(model)
                    NuiViewModel.Phase.SignIn -> SignInScreen(model)
                    NuiViewModel.Phase.Chat -> {
                        if (model.showArchived) {
                            ArchivedConversationsScreen(model)
                        } else if (model.conversationInfo != null) {
                            ConversationInfoScreen(model, model.conversationInfo!!)
                        } else if (model.showAccounts) {
                            AccountsScreen(model)
                        } else if (model.showSettings) {
                            SettingsScreen(model)
                        } else if (model.showBackendAdmin) {
                            BackendSettingsScreen(model)
                        } else if (model.showMCPServers) {
                            MCPServersScreen(
                                servers = model.mcpServers,
                                error = model.error,
                                onSave = model::saveMCPServer,
                                onDelete = model::deleteMCPServer,
                                onClose = model::closeMCPServers,
                                onOAuth = model::startMCPOAuth,
                            )
                        } else if (model.showAutomations) {
                            AutomationsWorkspace(model)
                        } else if (model.showNotes) {
                            NotesWorkspace(model)
                        } else if (model.showFolders && model.activeFolder != null) {
                            FolderDetailScreen(
                                folder = model.activeFolder!!,
                                conversations = model.folderConversations,
                                error = model.error,
                                onOpenConversation = model::openConversation,
                                onBack = model::closeFolderDetail,
                                model = model,
                            )
                        } else if (model.showFolders) {
                            FoldersScreen(
                                folders = model.folders,
                                isLoading = model.isLoadingFolders,
                                error = model.error,
                                onOpen = model::openFolder,
                                onCreate = model::createFolder,
                                onRename = model::renameFolder,
                                onDelete = model::deleteFolder,
                                onClose = model::closeFolders,
                            )
                        } else {
                            ChatScreen(model)
                        }
                    }
                }
            }
            if (model.showAutomationEditor) {
                AutomationEditDialog(
                    model = model,
                    onDismiss = model::closeAutomationEditor,
                )
            }
        }
    }
}


private fun Context.findActivity(): Activity? = when (this) {
    is Activity -> this
    is ContextWrapper -> baseContext.findActivity()
    else -> null
}

@Composable
private fun LoadingScreen() {
    Box(modifier = Modifier.fillMaxSize(), contentAlignment = Alignment.Center) {
        CircularProgressIndicator()
    }
}

/**
 * The auth screens must remain usable while the keyboard is open. The viewport
 * shrinks by the IME inset, the content scrolls, and short content stays
 * vertically centered.
 */
@Composable
private fun AuthScrollColumn(
    scrollState: ScrollState,
    content: @Composable androidx.compose.foundation.layout.ColumnScope.() -> Unit,
) {
    BoxWithConstraints(
        modifier = Modifier
            .fillMaxSize()
            .windowInsetsPadding(
                WindowInsets.safeDrawing.only(
                    WindowInsetsSides.Top + WindowInsetsSides.Horizontal,
                ),
            )
            .imePadding(),
        contentAlignment = Alignment.TopCenter,
    ) {
        Column(
            modifier = Modifier
                .widthIn(max = 440.dp)
                .fillMaxWidth()
                .heightIn(min = maxHeight)
                .verticalScroll(scrollState)
                .padding(horizontal = 28.dp, vertical = 24.dp),
            verticalArrangement = Arrangement.Center,
            content = content,
        )
    }
}

@Composable
internal fun SetupScreen(model: NuiViewModel) {
    var kind by remember { mutableStateOf(BackendKind.OPEN_WEB_UI) }
    var name by remember { mutableStateOf("Open WebUI") }
    var url by remember { mutableStateOf("") }
    var apiKey by remember { mutableStateOf("") }
    var providerMenu by remember { mutableStateOf(false) }
    val needsKey = kind == BackendKind.OPEN_AI || kind == BackendKind.OPEN_ROUTER
    val scrollState = rememberScrollState()

    AuthScrollColumn(scrollState) {
        Image(
            painter = painterResource(R.drawable.splash_logo),
            contentDescription = null,
            modifier = Modifier.size(88.dp),
        )
        Spacer(Modifier.height(24.dp))
        Text(stringResource(R.string.nui_nui),
            fontSize = 34.sp,
            fontWeight = FontWeight.Bold,
            color = MaterialTheme.colorScheme.onBackground,
        )
        Spacer(Modifier.height(6.dp))
        Text(stringResource(R.string.nui_your_ai_workspace_natively),
            style = MaterialTheme.typography.titleMedium,
            color = MaterialTheme.colorScheme.onBackground,
        )
        Spacer(Modifier.height(10.dp))
        Text(stringResource(R.string.nui_connect_to_your_own_backend_your_accounts_an),
            style = MaterialTheme.typography.bodyMedium,
            color = MaterialTheme.colorScheme.onSurfaceVariant,
        )
        Spacer(Modifier.height(28.dp))
        Box {
            OutlinedButton(
                onClick = { providerMenu = true },
                shape = RoundedCornerShape(999.dp),
            ) {
                Text(stringResource(R.string.nui_provider_label, kind.displayName))
            }
            DropdownMenu(expanded = providerMenu, onDismissRequest = { providerMenu = false }) {
                BackendKind.values().forEach { option ->
                    DropdownMenuItem(
                        text = { Text(option.displayName) },
                        onClick = {
                            kind = option
                            name = option.displayName
                            providerMenu = false
                        },
                    )
                }
            }
        }
        OutlinedTextField(
            value = name,
            onValueChange = { name = it },
            label = { Text(stringResource(R.string.nui_display_name)) },
            modifier = Modifier.fillMaxWidth(),
            singleLine = true,
        )
        Spacer(Modifier.height(12.dp))
        OutlinedTextField(
            value = url,
            onValueChange = { url = it },
            label = { Text(stringResource(R.string.nui_server_url)) },
            placeholder = {
                Text(
                    when (kind) {
                        BackendKind.OPEN_AI -> "https://api.openai.com/v1"
                        BackendKind.OPEN_ROUTER -> "https://openrouter.ai/api/v1"
                        BackendKind.OLLAMA -> "http://127.0.0.1:11434"
                        BackendKind.HERMES -> "https://hermes.example.com"
                        BackendKind.HERMES_DESKTOP -> "https://gateway.example.com"
                        BackendKind.OPEN_WEB_UI -> "https://openwebui.example.com"
                    },
                )
            },
            modifier = Modifier.fillMaxWidth(),
            singleLine = true,
        )
        if (kind != BackendKind.OPEN_WEB_UI) {
            Spacer(Modifier.height(12.dp))
            OutlinedTextField(
                value = apiKey,
                onValueChange = { apiKey = it },
                label = {
                    Text(stringResource(if (kind == BackendKind.OLLAMA) R.string.nui_api_key_optional else R.string.nui_api_key))
                },
                modifier = Modifier.fillMaxWidth(),
                singleLine = true,
                visualTransformation = PasswordVisualTransformation(),
            )
        }
        ErrorBanner(model.error)
        Spacer(Modifier.height(16.dp))
        Button(
            onClick = { model.saveConnection(name, url, kind, apiKey) },
            enabled = !model.isWorking && name.isNotBlank() && url.isNotBlank() &&
                (!needsKey || apiKey.isNotBlank()),
            modifier = Modifier
                .fillMaxWidth()
                .height(54.dp),
            shape = RoundedCornerShape(999.dp),
        ) {
            if (model.isWorking) {
                CircularProgressIndicator(modifier = Modifier.size(18.dp))
            } else {
                Text(stringResource(if (kind == BackendKind.OPEN_WEB_UI) R.string.nui_continue else R.string.nui_connect))
            }
        }
    }
}

internal val BackendKind.displayName: String
    get() = when (this) {
        BackendKind.OPEN_WEB_UI -> "Open WebUI"
        BackendKind.OPEN_AI -> "OpenAI compatible"
        BackendKind.OPEN_ROUTER -> "OpenRouter"
        BackendKind.OLLAMA -> "Ollama"
        BackendKind.HERMES -> "Hermes"
        BackendKind.HERMES_DESKTOP -> "Hermes Desktop Gateway"
    }

@Composable
private fun SignInScreen(model: NuiViewModel) {
    var email by remember { mutableStateOf("") }
    var password by remember { mutableStateOf("") }
    val scrollState = rememberScrollState()

    AuthScrollColumn(scrollState) {
        Image(
            painter = painterResource(R.drawable.splash_logo),
            contentDescription = null,
            modifier = Modifier.size(72.dp),
        )
        Spacer(Modifier.height(20.dp))
        Text(stringResource(R.string.nui_welcome_back),
            fontSize = 28.sp,
            fontWeight = FontWeight.Bold,
        )
        Spacer(Modifier.height(6.dp))
        Text(
            stringResource(
                R.string.nui_sign_in_to,
                model.profile?.name.orEmpty().ifBlank {
                    stringResource(R.string.nui_your_server)
                },
                model.profile?.baseUrl.orEmpty(),
            ),
            style = MaterialTheme.typography.bodyMedium,
            color = MaterialTheme.colorScheme.onSurfaceVariant,
        )
        Spacer(Modifier.height(24.dp))
        OutlinedTextField(
            value = email,
            onValueChange = { email = it },
            label = { Text(stringResource(R.string.nui_email)) },
            modifier = Modifier.fillMaxWidth(),
            singleLine = true,
        )
        Spacer(Modifier.height(12.dp))
        OutlinedTextField(
            value = password,
            onValueChange = { password = it },
            label = { Text(stringResource(R.string.nui_password)) },
            modifier = Modifier.fillMaxWidth(),
            singleLine = true,
            visualTransformation = PasswordVisualTransformation(),
        )
        ErrorBanner(model.error)
        Spacer(Modifier.height(16.dp))
        Button(
            onClick = { model.signIn(email, password) },
            enabled = !model.isWorking && email.isNotBlank() && password.isNotEmpty(),
            modifier = Modifier
                .fillMaxWidth()
                .height(54.dp),
            shape = RoundedCornerShape(999.dp),
        ) {
            if (model.isWorking) {
                CircularProgressIndicator(modifier = Modifier.size(18.dp))
            } else {
                Text(stringResource(R.string.nui_sign_in))
            }
        }
    }
}

@Composable
internal fun ErrorBanner(
    message: String?,
    onDismiss: (() -> Unit)? = null,
) {
    if (message.isNullOrBlank()) return
    val colors = LocalNuiColors.current
    val normalized = message.trim().trimEnd('.', '!').lowercase()
    val generic = normalized == "something went wrong" ||
        normalized == "an error occurred" ||
        normalized == "unknown error"
    val detail = if (generic) {
        stringResource(R.string.nui_error_generic)
    } else {
        message
    }
    val isLong = detail.length > 100 || detail.contains('\n')
    var detailsOpen by remember(detail) { mutableStateOf(false) }

    Surface(
        color = colors.danger.copy(alpha = 0.08f),
        shape = RoundedCornerShape(12.dp),
        border = BorderStroke(NuiHairline, colors.danger.copy(alpha = 0.25f)),
        modifier = Modifier
            .fillMaxWidth()
            .padding(horizontal = 12.dp, vertical = 8.dp),
    ) {
        Column(modifier = Modifier.padding(horizontal = 12.dp, vertical = 10.dp)) {
            Row(verticalAlignment = Alignment.Top) {
                Icon(
                    Icons.Rounded.ErrorOutline,
                    contentDescription = null,
                    modifier = Modifier.size(18.dp),
                    tint = colors.danger,
                )
                Spacer(Modifier.width(8.dp))
                Text(
                    detail,
                    fontSize = 13.sp,
                    lineHeight = 18.sp,
                    color = colors.text,
                    maxLines = if (isLong) 3 else Int.MAX_VALUE,
                    overflow = TextOverflow.Ellipsis,
                    modifier = Modifier.weight(1f),
                )
                if (onDismiss != null) {
                    IconButton(
                        onClick = onDismiss,
                        modifier = Modifier.size(28.dp),
                    ) {
                        Icon(
                            Icons.Rounded.Close,
                            contentDescription = "Dismiss error",
                            modifier = Modifier.size(14.dp),
                            tint = colors.textMuted,
                        )
                    }
                }
            }
            if (isLong) {
                TextButton(
                    onClick = { detailsOpen = true },
                    contentPadding = PaddingValues(0.dp),
                    modifier = Modifier.padding(start = 26.dp),
                ) {
                    Text(
                        "Show details",
                        fontSize = 12.sp,
                        fontWeight = FontWeight.SemiBold,
                        color = colors.accentText,
                    )
                }
            }
        }
    }

    if (detailsOpen) {
        AlertDialog(
            onDismissRequest = { detailsOpen = false },
            title = { Text("Error details") },
            text = {
                SelectionContainer {
                    Text(
                        detail,
                        fontSize = 13.sp,
                        lineHeight = 19.sp,
                        color = colors.text,
                    )
                }
            },
            confirmButton = {
                TextButton(onClick = { detailsOpen = false }) { Text("Done") }
            },
        )
    }
}
