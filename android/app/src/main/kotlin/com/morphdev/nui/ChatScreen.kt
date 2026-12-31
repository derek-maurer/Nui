package com.morphdev.nui

import com.morphdev.nui.core.backends.openwebui.ChatMessage
import android.Manifest
import android.app.Activity
import android.content.ClipData
import android.content.Context
import android.content.Intent
import android.content.pm.PackageManager
import android.net.Uri
import android.os.Build
import android.provider.MediaStore
import android.provider.OpenableColumns
import androidx.activity.compose.BackHandler
import androidx.activity.compose.rememberLauncherForActivityResult
import androidx.activity.result.contract.ActivityResultContract
import androidx.activity.result.contract.ActivityResultContracts
import androidx.compose.animation.AnimatedVisibility
import androidx.compose.animation.animateColorAsState
import androidx.compose.animation.animateContentSize
import androidx.compose.animation.core.Animatable
import androidx.compose.animation.core.LinearEasing
import androidx.compose.animation.core.animateDpAsState
import androidx.compose.animation.core.animateFloat
import androidx.compose.animation.core.animateFloatAsState
import androidx.compose.animation.core.infiniteRepeatable
import androidx.compose.animation.core.rememberInfiniteTransition
import androidx.compose.animation.core.spring
import androidx.compose.animation.core.tween
import androidx.compose.animation.core.updateTransition
import androidx.compose.animation.fadeIn
import androidx.compose.animation.fadeOut
import androidx.compose.animation.scaleIn
import androidx.compose.animation.scaleOut
import androidx.compose.animation.slideInVertically
import androidx.compose.animation.slideOutVertically
import androidx.compose.foundation.BorderStroke
import androidx.compose.foundation.Canvas
import androidx.compose.foundation.Image
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.clickable
import androidx.compose.foundation.gestures.awaitEachGesture
import androidx.compose.foundation.gestures.awaitFirstDown
import androidx.compose.foundation.horizontalScroll
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.BoxWithConstraints
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.PaddingValues
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxHeight
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.offset
import androidx.compose.foundation.layout.WindowInsets
import androidx.compose.foundation.layout.WindowInsetsSides
import androidx.compose.foundation.layout.ime
import androidx.compose.foundation.layout.navigationBars
import androidx.compose.foundation.layout.only
import androidx.compose.foundation.layout.safeDrawing
import androidx.compose.foundation.layout.union
import androidx.compose.foundation.layout.windowInsetsPadding
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.statusBarsPadding
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.layout.widthIn
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.lazy.rememberLazyListState
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.verticalScroll
import androidx.compose.foundation.text.BasicTextField
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.rounded.Add
import androidx.compose.material.icons.rounded.ArrowUpward
import androidx.compose.material.icons.rounded.AttachFile
import androidx.compose.material.icons.rounded.Build
import androidx.compose.material.icons.rounded.Check
import androidx.compose.material.icons.rounded.Close
import androidx.compose.material.icons.rounded.Description
import androidx.compose.material.icons.rounded.Folder
import androidx.compose.material.icons.rounded.KeyboardArrowRight
import androidx.compose.material.icons.rounded.KeyboardArrowDown
import androidx.compose.material.icons.rounded.Menu
import androidx.compose.material.icons.rounded.Mic
import androidx.compose.material.icons.rounded.MicOff
import androidx.compose.material.icons.rounded.Refresh
import androidx.compose.material.icons.rounded.Photo
import androidx.compose.material.icons.rounded.PhotoCamera
import androidx.compose.material.icons.rounded.Phone
import androidx.compose.material.icons.rounded.Public
import androidx.compose.material.icons.rounded.Schedule
import androidx.compose.material.icons.rounded.Settings
import androidx.compose.material.icons.rounded.Stop
import androidx.compose.material.icons.rounded.VolumeUp
import androidx.compose.material3.DropdownMenu
import androidx.compose.material3.DropdownMenuItem
import androidx.compose.material3.HorizontalDivider
import androidx.compose.material3.Icon
import androidx.compose.material3.IconButton
import androidx.compose.material3.ModalDrawerSheet
import androidx.compose.material3.ModalNavigationDrawer
import androidx.compose.material3.Surface
import androidx.compose.material3.Switch
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.material3.rememberDrawerState
import androidx.compose.material3.DrawerValue
import androidx.compose.runtime.Composable
import androidx.compose.runtime.CompositionLocalProvider
import androidx.compose.runtime.derivedStateOf
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.SideEffect
import androidx.compose.runtime.snapshotFlow
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableIntStateOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.rememberUpdatedState
import androidx.compose.runtime.setValue
import androidx.compose.runtime.withFrameNanos
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.alpha
import androidx.compose.ui.draw.clip
import androidx.compose.ui.draw.clipToBounds
import androidx.compose.ui.draw.shadow
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.SolidColor
import androidx.compose.ui.graphics.Brush
import androidx.compose.ui.graphics.TransformOrigin
import androidx.compose.ui.graphics.graphicsLayer
import androidx.compose.ui.graphics.lerp
import androidx.compose.ui.graphics.vector.ImageVector
import androidx.compose.ui.focus.FocusRequester
import androidx.compose.ui.focus.focusRequester
import androidx.compose.ui.geometry.CornerRadius
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.geometry.Rect
import androidx.compose.ui.geometry.Size
import androidx.compose.ui.input.key.Key
import androidx.compose.ui.input.key.KeyEventType
import androidx.compose.ui.input.key.isAltPressed
import androidx.compose.ui.input.key.isCtrlPressed
import androidx.compose.ui.input.key.isMetaPressed
import androidx.compose.ui.input.key.isShiftPressed
import androidx.compose.ui.input.key.key
import androidx.compose.ui.input.key.onPreviewKeyEvent
import androidx.compose.ui.input.key.type
import androidx.compose.ui.input.pointer.pointerInput
import androidx.compose.ui.layout.ContentScale
import androidx.compose.ui.layout.boundsInRoot
import androidx.compose.ui.layout.onGloballyPositioned
import androidx.compose.ui.layout.onSizeChanged
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.platform.LocalHapticFeedback
import androidx.compose.ui.hapticfeedback.HapticFeedbackType
import androidx.compose.ui.platform.LocalClipboardManager
import androidx.compose.ui.platform.LocalConfiguration
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.platform.LocalUriHandler
import androidx.compose.ui.platform.LocalFocusManager
import androidx.compose.ui.platform.LocalSoftwareKeyboardController
import androidx.compose.ui.platform.LocalTextToolbar
import androidx.compose.ui.platform.TextToolbar
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.res.painterResource
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.role
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.AnnotatedString
import androidx.compose.ui.text.TextStyle
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.IntOffset
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import androidx.core.content.ContextCompat
import androidx.core.content.FileProvider
import androidx.lifecycle.Lifecycle
import androidx.lifecycle.compose.LocalLifecycleOwner
import androidx.lifecycle.repeatOnLifecycle
import com.morphdev.nui.core.connections.BackendKind
import com.morphdev.nui.core.backends.hermesgateway.HermesGatewayBot
import com.morphdev.nui.core.backends.hermesgateway.HermesGatewayPendingDecision
import com.morphdev.nui.core.backends.openwebui.ChatAttachment
import com.morphdev.nui.core.voice.DictationGesture
import com.morphdev.nui.core.voice.DictationGestureTarget
import com.morphdev.nui.core.voice.StandardVoiceAdapter
import com.morphdev.nui.core.voice.StandardVoiceStatus
import com.morphdev.nui.ui.DotMatrixScope
import com.morphdev.nui.ui.LocalNuiColors
import com.morphdev.nui.ui.NuiContentMaxWidth
import com.morphdev.nui.ui.LocalNuiToast
import com.morphdev.nui.ui.NuiFieldBloomSpec
import com.morphdev.nui.ui.nuiGlass
import com.morphdev.nui.ui.nuiHoldMorphSizeSpec
import com.morphdev.nui.ui.nuiMorphSizeSpec
import com.morphdev.nui.ui.nuiMorphSpec
import com.morphdev.nui.ui.rememberBounceState
import com.morphdev.nui.ui.rememberReduceMotion
import com.morphdev.nui.ui.iosVerticalBounce
import com.morphdev.nui.ui.NuiHairline
import com.morphdev.nui.ui.NuiRadius
import com.morphdev.nui.voice.VoiceController
import kotlinx.coroutines.Job
import kotlinx.coroutines.delay
import kotlinx.coroutines.flow.first
import kotlinx.coroutines.isActive
import kotlinx.coroutines.launch
import androidx.compose.ui.res.stringResource
import java.io.File
import kotlin.math.hypot
import kotlin.math.roundToInt
import com.morphdev.nui.ui.nuiPointer
import com.morphdev.nui.ui.nuiSwitchColors

internal val WIDE_SHELL_MIN_WIDTH = 840.dp

internal fun useWideShell(width: Dp): Boolean = width >= WIDE_SHELL_MIN_WIDTH

/// `ActivityResultContracts.TakePicture` builds the camera intent without URI
/// grants, so FileProvider output fails on modern Android. Add the read/write
/// flags and ClipData so the camera app can write the captured JPEG.
private class TakePhotoWithPermission : ActivityResultContract<Uri, Boolean>() {
    override fun createIntent(context: Context, input: Uri): Intent =
        Intent(MediaStore.ACTION_IMAGE_CAPTURE).apply {
            putExtra(MediaStore.EXTRA_OUTPUT, input)
            clipData = ClipData.newRawUri("camera-output", input)
            addFlags(
                Intent.FLAG_GRANT_READ_URI_PERMISSION or
                    Intent.FLAG_GRANT_WRITE_URI_PERMISSION,
            )
        }

    override fun parseResult(resultCode: Int, intent: Intent?): Boolean =
        resultCode == Activity.RESULT_OK
}

@Composable
fun ChatScreen(model: NuiViewModel) {
    model.gatewayDecisions.firstOrNull()?.let { decision ->
        GatewayDecisionDialog(
            decision = decision,
            onResolve = { approve, answer ->
                model.resolveGatewayDecision(decision, approve, answer)
            },
        )
    }

    val context = LocalContext.current
    val toast = LocalNuiToast.current
    val oauthContext = context
    LaunchedEffect(model.gatewayOAuthUrl) {
        val url = model.gatewayOAuthUrl
        if (url != null) {
            runCatching {
                oauthContext.startActivity(
                    android.content.Intent(
                        android.content.Intent.ACTION_VIEW,
                        android.net.Uri.parse(url),
                    ),
                )
            }
            model.clearGatewayOAuthUrl()
        }
    }

    val voice = model.voiceController

    var handsFreePending by remember { mutableStateOf(false) }
    val notificationPermission = rememberLauncherForActivityResult(
        ActivityResultContracts.RequestPermission(),
    ) { }

    fun requestNotificationPermission() {
        if (Build.VERSION.SDK_INT >= 33 &&
            ContextCompat.checkSelfPermission(
                context,
                Manifest.permission.POST_NOTIFICATIONS,
            ) != PackageManager.PERMISSION_GRANTED
        ) {
            notificationPermission.launch(Manifest.permission.POST_NOTIFICATIONS)
        }
    }

    val micPermission = rememberLauncherForActivityResult(
        ActivityResultContracts.RequestPermission(),
    ) { granted ->
        if (handsFreePending) {
            handsFreePending = false
            if (granted) {
                requestNotificationPermission()
                model.startVoiceSession()
            } else {
                voice.showStatus("Microphone permission is required.")
            }
        } else if (granted) {
            voice.startDictationBar()
        } else {
            voice.showStatus("Microphone permission is required.")
        }
    }

    fun hasMicPermission(): Boolean = ContextCompat.checkSelfPermission(
        context,
        Manifest.permission.RECORD_AUDIO,
    ) == PackageManager.PERMISSION_GRANTED

    fun startDictation() {
        if (hasMicPermission()) {
            voice.startDictationBar()
        } else {
            micPermission.launch(Manifest.permission.RECORD_AUDIO)
        }
    }

    fun startVoice() {
        if (model.voiceDemoMode != null) {
            if (model.voiceDemoMode?.startsWith("realtime") == true && model.voiceDemoMinimized) {
                model.toggleVoiceDemoMinimize(false)
            } else {
                model.stopVoiceDemo()
            }
            return
        }
        if (model.isRealtimeCallActive) {
            if (model.realtimeMinimized) model.toggleRealtimeMinimize(false)
            else model.stopVoiceSession()
            return
        }
        if (model.isHandsFreeActive) {
            model.stopVoiceSession()
            return
        }
        if (model.isHandsFreeVisible) {
            model.retryHandsFree()
            return
        }
        if (hasMicPermission()) {
            requestNotificationPermission()
            model.startVoiceSession()
        } else {
            handsFreePending = true
            micPermission.launch(Manifest.permission.RECORD_AUDIO)
        }
    }

    fun addFile(uri: android.net.Uri) {
        val resolver = context.contentResolver
        val mime = resolver.getType(uri) ?: "application/octet-stream"
        var name = "attachment"
        resolver.query(
            uri,
            arrayOf(OpenableColumns.DISPLAY_NAME),
            null,
            null,
            null,
        )?.use { cursor ->
            if (cursor.moveToFirst()) {
                name = cursor.getString(0) ?: name
            }
        }
        val bytes = resolver.openInputStream(uri)?.use { it.readBytes() }
        if (bytes != null) model.addAttachment(name, mime, bytes)
    }

    val attachLauncher = rememberLauncherForActivityResult(
        ActivityResultContracts.GetContent(),
    ) { uri -> uri?.let(::addFile) }
    val photoLauncher = rememberLauncherForActivityResult(
        ActivityResultContracts.GetContent(),
    ) { uri -> uri?.let(::addFile) }
    var pendingCameraFile by remember { mutableStateOf<File?>(null) }
    val takePhotoLauncher = rememberLauncherForActivityResult(
        TakePhotoWithPermission(),
    ) { success ->
        val file = pendingCameraFile
        pendingCameraFile = null
        if (file != null) {
            if (success) {
                val uri = FileProvider.getUriForFile(
                    context,
                    "${context.packageName}.fileprovider",
                    file,
                )
                addFile(uri)
            }
            file.delete()
        }
    }
    fun takePhoto() {
        if (!context.packageManager.hasSystemFeature(PackageManager.FEATURE_CAMERA_ANY)) {
            toast.show("No camera is available.")
            return
        }
        val dir = File(context.cacheDir, "attachments").apply { mkdirs() }
        val file = runCatching {
            File.createTempFile("camera-", ".jpg", dir)
        }.getOrNull()
        if (file == null) {
            toast.show("The camera could not be opened.")
            return
        }
        val uri = FileProvider.getUriForFile(
            context,
            "${context.packageName}.fileprovider",
            file,
        )
        pendingCameraFile = file
        runCatching { takePhotoLauncher.launch(uri) }.onFailure {
            pendingCameraFile = null
            file.delete()
            toast.show("No camera app is available.")
        }
    }
    LaunchedEffect(model.pendingVoiceLaunch) {
        if (!model.pendingVoiceLaunch) return@LaunchedEffect
        model.consumeVoiceLaunch()
        if (!model.isVoiceDockVisible) {
            if (hasMicPermission()) {
                requestNotificationPermission()
                model.startVoiceSession()
            } else {
                handsFreePending = true
                micPermission.launch(Manifest.permission.RECORD_AUDIO)
            }
        }
    }

    BoxWithConstraints(modifier = Modifier.fillMaxSize()) {
        val colors = LocalNuiColors.current
        val wide = useWideShell(maxWidth)

        // While the conversation pane is on screen, pick up chats created,
        // renamed or archived on another device. Resuming the app covers the
        // closed-drawer case; the model throttles both to one request.
        val lifecycleOwner = LocalLifecycleOwner.current
        LaunchedEffect(wide, model.showConversationList, lifecycleOwner) {
            if (!wide && !model.showConversationList) return@LaunchedEffect
            lifecycleOwner.repeatOnLifecycle(Lifecycle.State.RESUMED) {
                model.refreshConversationsQuietly()
                while (isActive) {
                    delay(30_000)
                    model.refreshConversationsQuietly()
                }
            }
        }

        if (wide) {
            Row(
                modifier = Modifier
                    .fillMaxSize()
                    .windowInsetsPadding(
                        WindowInsets.safeDrawing.only(WindowInsetsSides.Horizontal),
                    ),
            ) {
                Surface(
                    color = colors.drawerBackground,
                    modifier = Modifier
                        .width(320.dp)
                        .fillMaxHeight(),
                ) {
                    Box(
                        modifier = Modifier
                            .fillMaxSize()
                            .statusBarsPadding(),
                    ) {
                        ConversationPane(
                            model = model,
                            closeDrawer = {},
                        )
                    }
                }
                Box(
                    modifier = Modifier
                        .width(NuiHairline)
                        .fillMaxHeight()
                        .background(colors.border),
                )
                Box(
                    modifier = Modifier
                        .weight(1f)
                        .fillMaxHeight(),
                ) {
                    ChatBody(
                        model = model,
                        voice = voice,
                        onOpenDrawer = null,
                        onAttach = { attachLauncher.launch("*/*") },
                        onPickPhotos = { photoLauncher.launch("image/*") },
                        onTakePhoto = ::takePhoto,
                        onStartDictation = ::startDictation,
                        onHandsFree = ::startVoice,
                    )
                }
            }
        } else {
            val drawerState = rememberDrawerState(DrawerValue.Closed)
            val drawerKeyboard = LocalSoftwareKeyboardController.current
            val drawerFocus = LocalFocusManager.current
            val backScope = rememberCoroutineScope()
            // On the root chat screen, back opens the conversation drawer
            // instead of leaving the app; a second back closes it again.
            BackHandler {
                if (drawerState.isOpen ||
                    drawerState.targetValue == DrawerValue.Open
                ) {
                    model.closeConversationList()
                    backScope.launch { drawerState.close() }
                } else {
                    model.openConversationList()
                }
            }
            LaunchedEffect(drawerState.isOpen) {
                if (drawerState.isOpen) {
                    drawerFocus.clearFocus()
                    drawerKeyboard?.hide()
                }
            }
            LaunchedEffect(model.showConversationList) {
                if (model.showConversationList) drawerState.open() else drawerState.close()
            }
            LaunchedEffect(drawerState.currentValue) {
                if (drawerState.currentValue == DrawerValue.Closed &&
                    model.showConversationList
                ) {
                    model.closeConversationList()
                }
            }

            val screenWidth = LocalConfiguration.current.screenWidthDp
            val drawerWidth = (screenWidth * 0.84f).coerceIn(280f, 380f).dp
            ModalNavigationDrawer(
                drawerState = drawerState,
                scrimColor = Color.Black.copy(alpha = 0.22f),
                drawerContent = {
                    ModalDrawerSheet(
                        modifier = Modifier
                            .width(drawerWidth)
                            .fillMaxHeight(),
                        drawerContainerColor = colors.drawerBackground,
                        drawerShape = RoundedCornerShape(0.dp),
                    ) {
                        ConversationPane(
                            model = model,
                            closeDrawer = { model.closeConversationList() },
                        )
                    }
                },
            ) {
                ChatBody(
                    model = model,
                    voice = voice,
                    onOpenDrawer = { model.openConversationList() },
                    onAttach = { attachLauncher.launch("*/*") },
                    onPickPhotos = { photoLauncher.launch("image/*") },
                    onTakePhoto = ::takePhoto,
                    onStartDictation = ::startDictation,
                    onHandsFree = ::startVoice,
                )
            }
        }
    }
}

@Composable
private fun ConversationPane(
    model: NuiViewModel,
    closeDrawer: () -> Unit,
) {
    val clipboard = LocalClipboardManager.current
    val toast = LocalNuiToast.current
    val shareLinkCopied = stringResource(R.string.nui_share_link_copied)

    ConversationsScreen(
        conversations = model.conversations,
        activeId = model.activeConversationId,
        isLoading = model.isLoadingConversations,
        error = model.error,
        onOpen = {
            model.closeConversationList()
            model.openConversation(it)
        },
        onRename = model::renameConversation,
        onDelete = model::deleteConversation,
        onNewChat = {
            model.closeConversationList()
            model.startNewChat()
        },
        folders = model.folders,
        onMove = model::assignConversation,
        showServerActions = model.supportsWorkspace,
        onTogglePin = model::togglePinned,
        onClone = model::cloneConversation,
        onArchive = model::archiveConversation,
        onShare = { conversation ->
            model.shareConversation(conversation) { link ->
                clipboard.setText(AnnotatedString(link))
                toast.show(shareLinkCopied)
            }
        },
        onInfo = { conversation ->
            closeDrawer()
            model.showConversationInfo(conversation)
        },
        onOpenArchived = if (model.supportsWorkspace) {
            {
                closeDrawer()
                model.openArchived()
            }
        } else {
            null
        },
        hasMore = model.hasMoreConversationsForUi,
        isLoadingMore = model.isLoadingMoreConversations,
        onLoadMore = model::loadMoreConversations,
        onNotes = if (model.supportsWorkspace) {
            {
                closeDrawer()
                model.openNotes()
            }
        } else {
            null
        },
        onFolders = if (model.supportsWorkspace) {
            {
                closeDrawer()
                model.openFolders()
            }
        } else {
            null
        },
        onAutomations = if (model.supportsWorkspace) {
            {
                closeDrawer()
                model.openAutomations()
            }
        } else {
            null
        },
        onOpenFolder = { folder ->
            closeDrawer()
            model.openFolder(folder)
        },
        onSettings = {
            closeDrawer()
            model.openSettings()
        },
    )
}

@Composable
private fun ChatBody(
    model: NuiViewModel,
    voice: VoiceController,
    onOpenDrawer: (() -> Unit)?,
    onAttach: () -> Unit,
    onPickPhotos: () -> Unit,
    onTakePhoto: () -> Unit,
    onStartDictation: () -> Unit,
    onHandsFree: () -> Unit,
) {
    val colors = LocalNuiColors.current
    val density = LocalDensity.current
    val holdState = remember { DictationHoldState() }
    var composerHeight by remember { mutableIntStateOf(0) }
    var transcriptViewportHeight by remember { mutableIntStateOf(0) }
    var lastAssistantHeight by remember { mutableIntStateOf(0) }
    var anchoredUserMessageId by remember { mutableStateOf<String?>(null) }
    var handledChatScrollSequence by remember { mutableStateOf<Int?>(null) }
    val listState = rememberLazyListState()
    val chatScope = rememberCoroutineScope()
    val showScrollToLatest by remember {
        derivedStateOf {
            listState.canScrollForward && listState.layoutInfo.totalItemsCount > 0
        }
    }
    val cardCount = listOfNotNull(
        model.pendingAskUser,
        model.pendingApproval,
        model.pendingMCPConsent,
    ).size
    val focusManager = LocalFocusManager.current
    val keyboard = LocalSoftwareKeyboardController.current
    val lastAssistantId = model.messages.lastOrNull { it.role == "assistant" }?.id
    var infoMessage by remember { mutableStateOf<ChatMessage?>(null) }
    var retryPickerOpen by remember { mutableStateOf(false) }
    var viewingAttachment by remember { mutableStateOf<Pair<String, String>?>(null) }
    val bounce = rememberBounceState()

    LaunchedEffect(model.supportsWorkspace) {
        if (model.supportsWorkspace && model.folders.isEmpty()) model.loadFolders()
    }

    LaunchedEffect(
        model.messages.size,
        model.isStreaming,
        model.chatScrollRequest?.sequence,
    ) {
        val request = model.chatScrollRequest
        val lastUser = model.messages.lastOrNull { it.role == "user" }
        if (request != null && lastUser?.id == request.messageId) {
            anchoredUserMessageId = request.messageId
            if (handledChatScrollSequence != request.sequence) {
                handledChatScrollSequence = request.sequence
                val index = model.messages.indexOfFirst { it.id == request.messageId }
                if (index >= 0) {
                    withFrameNanos { }
                    runCatching { listState.animateScrollToItem(index) }
                }
            }
            return@LaunchedEffect
        }
        val parked = anchoredUserMessageId?.let { id ->
            lastUser?.id == id && model.messages.any { it.id == id }
        } == true
        if (parked) {
            // Keep the spoken turn anchored at the top while its answer grows.
            return@LaunchedEffect
        }
        anchoredUserMessageId = null
        val count = model.messages.size + cardCount
        if (count > 0) {
            // On first launch the transcript is laid out before the composer
            // reports its height. Wait for that measurement so the initial
            // bottom anchor includes the composer inset instead of leaving
            // the last answer under the composer.
            if (composerHeight == 0) {
                snapshotFlow { composerHeight }.first { it > 0 }
            }
            withFrameNanos { }
            listState.animateScrollToItem(count - 1)
        }
    }

    Box(
        modifier = Modifier
            .fillMaxSize()
            .background(colors.background)
            .windowInsetsPadding(
                WindowInsets.safeDrawing.only(WindowInsetsSides.Horizontal),
            )
            .windowInsetsPadding(
                WindowInsets.ime
                    .union(WindowInsets.navigationBars)
                    .only(WindowInsetsSides.Bottom),
            ),
    ) {
        Column(modifier = Modifier.fillMaxSize()) {
            ChatTopBar(
                model = model,
                onOpenDrawer = onOpenDrawer,
            )
            HorizontalDivider(thickness = NuiHairline, color = colors.border)
            ErrorBanner(model.error, onDismiss = model::clearError)
            Box(modifier = Modifier.fillMaxWidth().weight(1f)) {
                if (model.messages.isEmpty()) {
                    ChatEmptyState(
                        model = model,
                        bottomPadding = with(density) { composerHeight.toDp() } + 12.dp,
                    )
                } else {
                    LazyColumn(
                        state = listState,
                        modifier = Modifier
                            .align(Alignment.TopCenter)
                            .widthIn(max = NuiContentMaxWidth)
                            .fillMaxWidth()
                            .fillMaxHeight()
                            .clipToBounds()
                            .onSizeChanged { transcriptViewportHeight = it.height }
                            .iosVerticalBounce(bounce, listState),
                        overscrollEffect = null,
                        contentPadding = PaddingValues(
                            start = 12.dp,
                            end = 12.dp,
                            top = 12.dp,
                            bottom = with(density) { composerHeight.toDp() } + 28.dp,
                        ),
                        verticalArrangement = Arrangement.spacedBy(8.dp),
                    ) {
                        items(model.messages, key = { it.id }) { message ->
                            Box(
                                modifier = Modifier
                                    .fillMaxWidth()
                                    .onSizeChanged {
                                        if (message.id == lastAssistantId) {
                                            lastAssistantHeight = it.height
                                        }
                                    },
                            ) {
                                MessageRow(
                                    message = message,
                                    isSpeaking = voice.isSpeaking &&
                                        voice.speakingMessageId == message.id,
                                    onRead = {
                                        val wasActiveForMessage = voice.isSpeaking &&
                                            voice.speakingMessageId == message.id
                                        model.stopDictationSpeech()
                                        if (!wasActiveForMessage || voice.isSpeaking) {
                                            voice.toggleSpeak(
                                                message.content,
                                                message.id,
                                                readAloudTitle(message.content),
                                            )
                                        }
                                    },
                                    onRetry = if (message.id == lastAssistantId) {
                                        { retryPickerOpen = true }
                                    } else {
                                        null
                                    },
                                    onInfo = { infoMessage = message },
                                    onAttachment = if (
                                        message.attachments.isNotEmpty() ||
                                        message.files.isNotEmpty()
                                    ) {
                                        { attachment ->
                                            viewingAttachment =
                                                attachment.name to attachment.id
                                        }
                                    } else {
                                        null
                                    },
                                    loadAttachment = { fileId ->
                                        model.fetchAttachmentBytes(fileId)
                                    },
                                )
                            }
                        }
                        model.pendingAskUser?.let { prompt ->
                            item {
                                AskUserCard(
                                    prompt = prompt,
                                    selections = model.askSelections,
                                    otherAnswers = model.askOtherAnswers,
                                    onSelect = model::selectAskOption,
                                    onOther = model::setAskOther,
                                    onSubmit = { model.submitAskUser() },
                                    onCancel = { model.submitAskUser(cancelled = true) },
                                )
                            }
                        }
                        model.pendingApproval?.let { approval ->
                            item {
                                ApprovalCard(
                                    approval = approval,
                                    onAllow = { model.resolveApproval(true) },
                                    onDeny = { model.resolveApproval(false) },
                                )
                            }
                        }
                        model.pendingMCPConsent?.let { consent ->
                            item {
                                MCPConsentCard(
                                    request = consent,
                                    onAllow = { model.resolveMCPConsent(true) },
                                    onDeny = { model.resolveMCPConsent(false) },
                                )
                            }
                        }
                        val parked = anchoredUserMessageId != null &&
                            model.messages.lastOrNull { it.role == "user" }?.id ==
                            anchoredUserMessageId
                        if (parked && transcriptViewportHeight > 0) {
                            val viewportDp = with(density) {
                                transcriptViewportHeight.toDp()
                            }
                            val composerDp = with(density) { composerHeight.toDp() }
                            val assistantDp = with(density) {
                                lastAssistantHeight.toDp()
                            }
                            val spacer = (
                                viewportDp - composerDp - assistantDp - 24.dp
                                ).coerceAtLeast(0.dp)
                            item(key = "voice-turn-spacer") {
                                Spacer(Modifier.height(spacer))
                            }
                        }
                    }
                }

                RealtimeDockHost(
                    model = model,
                    onDockHeight = { composerHeight = it },
                    bottomOffset = composerHeight,
                )

            }
        }

        VoiceDockOverlay(
            model = model,
            modifier = Modifier
                .align(Alignment.BottomCenter)
                .widthIn(max = NuiContentMaxWidth)
                .fillMaxWidth()
                .onSizeChanged { size ->
                    if (model.isHandsFreeVisible &&
                        !model.isRealtimeDockVisible &&
                        size.height > 0
                    ) {
                        composerHeight = size.height
                    }
                },
        )

        val reduceMotion = rememberReduceMotion()
        AnimatedVisibility(
            visible = !model.isVoiceDockVisible,
            enter = if (reduceMotion) {
                fadeIn(tween(120))
            } else {
                fadeIn(tween(220)) +
                    scaleIn(
                        animationSpec = tween(240),
                        initialScale = 0.94f,
                        transformOrigin = TransformOrigin(0.5f, 1f),
                    ) +
                    slideInVertically(
                        animationSpec = tween(320),
                        initialOffsetY = { with(density) { 14.dp.roundToPx() } },
                    )
            },
            exit = if (reduceMotion) {
                fadeOut(tween(120))
            } else {
                fadeOut(tween(180)) +
                    scaleOut(
                        animationSpec = tween(200),
                        targetScale = 0.94f,
                        transformOrigin = TransformOrigin(0.5f, 1f),
                    ) +
                    slideOutVertically(
                        animationSpec = tween(220),
                        targetOffsetY = { with(density) { 14.dp.roundToPx() } },
                    )
            },
            modifier = Modifier
                .align(Alignment.BottomCenter)
                .widthIn(max = NuiContentMaxWidth)
                .fillMaxWidth(),
        ) {
            ChatComposerBar(
                model = model,
                voice = voice,
                holdState = holdState,
                onAttach = onAttach,
                onPickPhotos = onPickPhotos,
                onTakePhoto = onTakePhoto,
                onStartDictation = onStartDictation,
                onHandsFree = {
                    voice.stopSpeaking()
                    focusManager.clearFocus()
                    keyboard?.hide()
                    onHandsFree()
                },
                onSend = {
                    focusManager.clearFocus()
                    keyboard?.hide()
                },
                modifier = Modifier
                    .fillMaxWidth()
                    .onSizeChanged { composerHeight = it.height },
            )
        }

        Box(
            modifier = Modifier
                .align(Alignment.BottomCenter)
                .widthIn(max = NuiContentMaxWidth)
                .fillMaxWidth()
                .padding(horizontal = 12.dp)
                .padding(bottom = with(density) { composerHeight.toDp() } + 4.dp),
        ) {
            if (voice.isSpeaking) {
                ReadAloudFloatingControls(
                    voice = voice,
                    modifier = Modifier.align(Alignment.CenterStart),
                )
            }
            AnimatedVisibility(
                visible = showScrollToLatest,
                enter = fadeIn(tween(durationMillis = 140)) +
                    scaleIn(tween(durationMillis = 180), initialScale = 0.7f),
                exit = fadeOut(tween(durationMillis = 110)) +
                    scaleOut(tween(durationMillis = 150), targetScale = 0.7f),
                modifier = Modifier.align(Alignment.CenterEnd),
            ) {
                ChatScrollToLatestButton(
                    onClick = {
                        val count = model.messages.size + cardCount
                        if (count > 0) {
                            chatScope.launch {
                                listState.animateScrollToItem(count - 1)
                            }
                        }
                    },
                )
            }
        }

        viewingAttachment?.let { (name, fileId) ->
            AttachmentPreviewDialog(
                model = model,
                name = name,
                fileId = fileId,
                onDismiss = { viewingAttachment = null },
            )
        }

        infoMessage?.let { message ->
            androidx.compose.material3.AlertDialog(
                onDismissRequest = { infoMessage = null },
                title = { Text("Message Info") },
                text = {
                    Column(verticalArrangement = Arrangement.spacedBy(4.dp)) {
                        Text("Role: ${message.role}")
                        Text("Model: ${message.model ?: "Unknown"}")
                        Text("Status: ${if (message.done) "Complete" else "Streaming"}")
                        Text("Characters: ${message.content.length}")
                        Text("Approx. tokens: ~${(message.content.split(Regex("\\s+")).size / 0.75).toInt()}")
                        Text("Message ID: ${message.id}", fontSize = 11.sp)
                    }
                },
                confirmButton = {
                    TextButton(onClick = { infoMessage = null }) { Text("Done") }
                },
            )
        }

        if (retryPickerOpen) {
            androidx.compose.material3.AlertDialog(
                onDismissRequest = { retryPickerOpen = false },
                title = { Text("Retry with model") },
                text = {
                    Column {
                        model.models.forEach { chatModel ->
                            TextButton(
                                onClick = {
                                    retryPickerOpen = false
                                    model.retryLastTurn(chatModel.id)
                                },
                            ) { Text(chatModel.name) }
                        }
                    }
                },
                confirmButton = {
                    TextButton(onClick = { retryPickerOpen = false }) { Text("Cancel") }
                },
            )
        }
    }
}

@Composable
private fun ChatTopBar(
    model: NuiViewModel,
    onOpenDrawer: (() -> Unit)?,
) {
    val colors = LocalNuiColors.current
    val title = model.conversations
        .firstOrNull { it.id == model.activeConversationId }
        ?.title
        ?: stringResource(R.string.shortcut_new_chat)
    val blankConversation = model.messages.isEmpty()

    Row(
        modifier = Modifier
            .fillMaxWidth()
            .statusBarsPadding()
            .heightIn(min = 56.dp)
            .padding(horizontal = 7.dp),
        verticalAlignment = Alignment.CenterVertically,
    ) {
        if (onOpenDrawer != null) {
            ToolbarCircleButton(
                onClick = onOpenDrawer,
                icon = Icons.Rounded.Menu,
                label = stringResource(R.string.nui_open_conversations),
            )
        } else {
            Spacer(Modifier.width(48.dp))
        }
        Text(
            title,
            modifier = Modifier
                .weight(1f)
                .padding(horizontal = 10.dp),
            fontSize = 17.sp,
            fontWeight = FontWeight.SemiBold,
            color = colors.text,
            textAlign = TextAlign.Center,
            maxLines = 1,
            overflow = TextOverflow.Ellipsis,
        )
        if (blankConversation) {
            // Already on a blank conversation; a second New Chat action is noise.
            Spacer(Modifier.width(48.dp))
        } else {
            ToolbarCircleButton(
                onClick = { model.startNewChat() },
                icon = Icons.Rounded.Add,
                label = stringResource(R.string.nui_new_chat),
            )
        }
    }
}

@Composable
private fun ChatScrollToLatestButton(onClick: () -> Unit) {
    val colors = LocalNuiColors.current
    Box(
        modifier = Modifier
            .size(44.dp)
            .nuiPointer()
            .clickable(role = Role.Button, onClick = onClick)
            .semantics { contentDescription = "Scroll to latest" }
            .testTag("chat.scrollToLatest"),
        contentAlignment = Alignment.Center,
    ) {
        Box(
            modifier = Modifier
                .size(36.dp)
                .nuiGlass(CircleShape, shadowElevation = 10.dp),
            contentAlignment = Alignment.Center,
        ) {
            Icon(
                imageVector = Icons.Rounded.KeyboardArrowDown,
                contentDescription = null,
                modifier = Modifier.size(20.dp),
                tint = colors.text,
            )
        }
    }
}

@Composable
private fun ToolbarCircleButton(
    onClick: () -> Unit,
    icon: ImageVector,
    label: String,
) {
    val colors = LocalNuiColors.current
    IconButton(onClick = onClick, modifier = Modifier.size(48.dp)) {
        Box(
            modifier = Modifier
                .size(42.dp)
                .clip(CircleShape)
                .background(colors.surface.copy(alpha = 0.6f))
                .border(0.5.dp, colors.border, CircleShape),
            contentAlignment = Alignment.Center,
        ) {
            Icon(icon, contentDescription = label, modifier = Modifier.size(19.dp), tint = colors.text)
        }
    }
}

@Composable
private fun ChatComposerBar(
    model: NuiViewModel,
    voice: VoiceController,
    holdState: DictationHoldState,
    onAttach: () -> Unit,
    onPickPhotos: () -> Unit,
    onTakePhoto: () -> Unit,
    onStartDictation: () -> Unit,
    onHandsFree: () -> Unit,
    onSend: () -> Unit,
    modifier: Modifier = Modifier,
) {
    val colors = LocalNuiColors.current
    val context = LocalContext.current
    val toast = LocalNuiToast.current
    val haptic = LocalHapticFeedback.current
    val scope = rememberCoroutineScope()
    val currentOnStartDictation = rememberUpdatedState(onStartDictation)
    val currentOnSend = rememberUpdatedState(onSend)
    val focusRequester = remember { FocusRequester() }
    val keyboard = LocalSoftwareKeyboardController.current
    val blankChat = model.activeConversationId == null && model.messages.isEmpty()
    val pasteHandler = remember(context, scope) {
        ComposerPasteHandler(
            context = context,
            scope = scope,
            onAttach = { attachment ->
                model.addAttachment(attachment.name, attachment.mimeType, attachment.bytes)
            },
            onError = { message -> toast.show(message) },
        )
    }
    val pasteLabel = stringResource(R.string.nui_paste)
    // Keep the legacy toolbar path paste-aware too; the context menu modifiers
    // below handle the default (new) context menu.
    val defaultToolbar = LocalTextToolbar.current
    val pasteToolbar = remember(defaultToolbar, pasteHandler) {
        object : TextToolbar {
            override val status get() = defaultToolbar.status

            private fun show(
                rect: Rect,
                onCopyRequested: (() -> Unit)?,
                onPasteRequested: (() -> Unit)?,
                onCutRequested: (() -> Unit)?,
                onSelectAllRequested: (() -> Unit)?,
                onAutofillRequested: (() -> Unit)?,
            ) {
                defaultToolbar.showMenu(
                    rect,
                    onCopyRequested,
                    if (pasteHandler.hasAttachments()) {
                        {
                            if (pasteHandler.pasteAttachments()) {
                                defaultToolbar.hide()
                            } else {
                                onPasteRequested?.invoke()
                            }
                            Unit
                        }
                    } else {
                        onPasteRequested
                    },
                    onCutRequested,
                    onSelectAllRequested,
                    onAutofillRequested,
                )
            }

            override fun showMenu(
                rect: Rect,
                onCopyRequested: (() -> Unit)?,
                onPasteRequested: (() -> Unit)?,
                onCutRequested: (() -> Unit)?,
                onSelectAllRequested: (() -> Unit)?,
            ) {
                show(
                    rect,
                    onCopyRequested,
                    onPasteRequested,
                    onCutRequested,
                    onSelectAllRequested,
                    null,
                )
            }

            override fun showMenu(
                rect: Rect,
                onCopyRequested: (() -> Unit)?,
                onPasteRequested: (() -> Unit)?,
                onCutRequested: (() -> Unit)?,
                onSelectAllRequested: (() -> Unit)?,
                onAutofillRequested: (() -> Unit)?,
            ) {
                show(
                    rect,
                    onCopyRequested,
                    onPasteRequested,
                    onCutRequested,
                    onSelectAllRequested,
                    onAutofillRequested,
                )
            }

            override fun hide() = defaultToolbar.hide()
        }
    }
    var optionsExpanded by remember { mutableStateOf(false) }
    var toolsSheetOpen by remember { mutableStateOf(false) }
    var folderSheetOpen by remember { mutableStateOf(false) }
    var modelPickerOpen by remember { mutableStateOf(false) }
    val uriHandler = LocalUriHandler.current
    val hasDraft = model.composerText.isNotBlank() || model.pendingAttachments.isNotEmpty()
    val composerFolderName = model.composerFolderId?.let { id ->
        model.folders.firstOrNull { it.id == id }?.name
    } ?: stringResource(R.string.nui_none)
    val toolsValue = if (model.selectedToolIds.isEmpty()) {
        stringResource(R.string.nui_none)
    } else {
        stringResource(R.string.nui_tools_on_count, model.selectedToolIds.size)
    }
    val reduceMotion = rememberReduceMotion()
    val holdPressed = holdState.isPressed || holdState.finishing
    val dictationSurfaceActive = voice.barActive || holdPressed
    val barMode = voice.barActive && !holdPressed
    val density = LocalDensity.current.density
    val holdHint: String? = when (holdState.target) {
        DictationGestureTarget.SEND -> "Release to send"
        DictationGestureTarget.SEND_AND_SPEAK -> "Release to send & speak"
        null -> null
    }
    val textFieldAlpha by animateFloatAsState(
        targetValue = if (dictationSurfaceActive) 0f else 1f,
        animationSpec = tween(durationMillis = if (reduceMotion) 80 else if (holdPressed) 80 else 140),
        label = "composerTextAlpha",
    )
    val morph = updateTransition(
        targetState = barMode,
        label = "dictationMorph",
    )
    val controlsAlpha by morph.animateFloat(
        transitionSpec = { nuiMorphSpec(reduceMotion) },
        label = "composerControlsAlpha",
    ) { if (it) 0f else 1f }
    val controlsScale by morph.animateFloat(
        transitionSpec = { nuiMorphSpec(reduceMotion) },
        label = "composerControlsScale",
    ) { if (it) 0.94f else 1f }
    val barAlpha by morph.animateFloat(
        transitionSpec = { nuiMorphSpec(reduceMotion) },
        label = "dictationBarAlpha",
    ) { if (it) 1f else 0f }
    val barScaleX by morph.animateFloat(
        transitionSpec = { nuiMorphSpec(reduceMotion) },
        label = "dictationBarScaleX",
    ) { if (it) 1f else 0.35f }

    LaunchedEffect(voice.barActive, holdState.isPressed) {
        if (voice.barActive && !holdState.isPressed) {
            focusRequester.requestFocus()
        }
    }

    // A fresh launch or New Chat lands on a blank conversation: focus the
    // composer so the IME opens ready to type. Consume the request after
    // focusing so returning from another screen does not re-open the keyboard.
    LaunchedEffect(model.composerFocusPending, blankChat, model.isLoadingConversation) {
        if (!model.composerFocusPending || !blankChat || model.isLoadingConversation) {
            return@LaunchedEffect
        }
        // Let the launch or drawer transition settle before asking for focus.
        delay(350)
        if (!model.composerFocusPending ||
            model.activeConversationId != null ||
            model.messages.isNotEmpty() ||
            model.isLoadingConversation
        ) {
            return@LaunchedEffect
        }
        focusRequester.requestFocus()
        keyboard?.show()
        model.consumeComposerFocus()
    }

    fun insertDictation(spoken: String) {
        model.composerText = joinDictation(model.composerText, spoken)
    }

    fun beginHold(): Boolean {
        if (holdState.isPressed || holdState.finishing) return false
        // Do not enter hold mode while the microphone permission dialog is
        // pending: the system dialog cancels the touch stream, which would
        // otherwise leave the hold controls stuck on screen. Fall through to
        // the normal tap/permission path instead.
        if (ContextCompat.checkSelfPermission(context, Manifest.permission.RECORD_AUDIO) !=
            PackageManager.PERMISSION_GRANTED
        ) {
            currentOnStartDictation.value.invoke()
            return false
        }
        optionsExpanded = false
        holdState.baseText = model.composerText
        holdState.resetVisuals()
        holdState.confirmingTarget = null
        holdState.dragTranslation = Offset.Zero
        holdState.finishing = false
        holdState.suppressMicRelease = false
        // Flip the hold UI immediately, then stop speech and start the mic on
        // the next frame so activation never waits behind cleanup work.
        holdState.isPressed = true
        haptic.performHapticFeedback(HapticFeedbackType.LongPress)
        scope.launch {
            model.interruptDictationSpeechForInput()
            currentOnStartDictation.value.invoke()
        }
        return true
    }

    fun updateHoldTarget(translation: Offset): DictationGestureTarget? {
        if (!holdState.isPressed) return null
        holdState.dragTranslation = translation
        val target = holdState.targetAt(translation, density)
        if (target != holdState.target) {
            holdState.target = target
            if (target != null) {
                haptic.performHapticFeedback(HapticFeedbackType.TextHandleMove)
            }
        }
        return target
    }

    fun sendHold(target: DictationGestureTarget?) {
        if (!holdState.isPressed || holdState.finishing) return
        holdState.finishing = true
        holdState.target = null
        holdState.confirmingTarget = target
        val baseText = holdState.baseText
        scope.launch {
            val spoken = voice.finishDictationBar()
            if (target != null) {
                // Let the confirmation pop finish before the buttons fold away.
                delay(140)
            }
            holdState.finishing = false
            holdState.reset()
            if (spoken.isNotBlank()) {
                if (target == DictationGestureTarget.SEND ||
                    target == DictationGestureTarget.SEND_AND_SPEAK
                ) {
                    val joined = joinDictation(baseText, spoken)
                    if (model.isStreaming) {
                        model.composerText = joined
                        toast.show("Reply still streaming")
                    } else {
                        model.composerText = ""
                        voice.stopSpeaking()
                        focusRequester.requestFocus()
                        currentOnSend.value.invoke()
                        model.send(
                            joined,
                            // Send & speak is one-off; Send follows the saved setting.
                            autoSpeakDictationReply = target == DictationGestureTarget.SEND_AND_SPEAK ||
                                model.autoSpeakDictationReplies,
                        )
                    }
                } else {
                    model.composerText = joinDictation(baseText, spoken)
                    focusRequester.requestFocus()
                }
            }
        }
    }

    fun commitHold(target: DictationGestureTarget) {
        if (!holdState.isPressed || holdState.finishing) return
        holdState.suppressMicRelease = true
        holdState.target = target
        sendHold(target)
    }

    fun cancelHold() {
        if (!holdState.isPressed || holdState.finishing) return
        holdState.suppressMicRelease = true
        holdState.finishing = true
        holdState.target = null
        holdState.confirmingTarget = null
        holdState.dragTranslation = Offset.Zero
        scope.launch {
            voice.cancelDictationBar()
            holdState.finishing = false
            holdState.reset()
            focusRequester.requestFocus()
        }
    }

    val micGestureModifier = Modifier
        .pointerInput(voice) {
            awaitEachGesture {
                var settled = false
                var started = false
                try {
                    val down = awaitFirstDown(requireUnconsumed = false)
                    val startTime = System.currentTimeMillis()
                    val downPosition = down.position
                    var moved = false
                    started = beginHold()
                    down.consume()
                    if (!started) {
                        // Permission is missing or another hold is still
                        // finishing; let that flow own the touch.
                        settled = true
                        return@awaitEachGesture
                    }
                    var releaseTranslation = Offset.Zero
                    while (true) {
                        val event = awaitPointerEvent()
                        val change = event.changes.firstOrNull { it.id == down.id } ?: break
                        val translation = change.position - downPosition
                        if (!change.pressed) {
                            releaseTranslation = translation
                            holdState.dragTranslation = translation
                            change.consume()
                            break
                        }
                        if (hypot(translation.x, translation.y) / density >
                            DictationGesture.TAP_MAX_MOVEMENT
                        ) {
                            moved = true
                        }
                        updateHoldTarget(translation)
                        change.consume()
                    }
                    if (holdState.suppressMicRelease) {
                        holdState.suppressMicRelease = false
                        settled = true
                        return@awaitEachGesture
                    }
                    if (holdState.finishing) {
                        settled = true
                        return@awaitEachGesture
                    }
                    val elapsed = System.currentTimeMillis() - startTime
                    val distance = hypot(releaseTranslation.x, releaseTranslation.y) / density
                    val finalTarget = updateHoldTarget(releaseTranslation)
                    val wasTap = !moved &&
                        distance < DictationGesture.TAP_MAX_MOVEMENT &&
                        elapsed < DictationGesture.TAP_MAX_DURATION_MILLIS &&
                        finalTarget == null
                    if (wasTap) {
                        holdState.resetVisuals()
                        holdState.isPressed = false
                        focusRequester.requestFocus()
                    } else {
                        sendHold(finalTarget)
                    }
                    settled = true
                } finally {
                    if (!settled && started && (holdState.isPressed || holdState.finishing)) {
                        holdState.suppressMicRelease = false
                        holdState.finishing = false
                        holdState.reset()
                        scope.launch { voice.cancelDictationBar() }
                    }
                }
            }
        }

    Box(
        modifier = modifier.onGloballyPositioned {
            holdState.composerOriginInRoot = it.boundsInRoot().topLeft
        },
    ) {
    Column(
        modifier = Modifier
            .fillMaxWidth()
            .padding(horizontal = 12.dp)
            .padding(top = 6.dp, bottom = 4.dp),
    ) {
        model.queuedMessage?.let { queued ->
            Row(
                modifier = Modifier.padding(horizontal = 6.dp, vertical = 2.dp),
                verticalAlignment = Alignment.CenterVertically,
            ) {
                Text(
                    stringResource(R.string.nui_queued_prefix, queued.content.take(40)),
                    fontSize = 11.sp,
                    color = colors.textMuted,
                    modifier = Modifier.weight(1f),
                )
                TextButton(onClick = { model.sendQueuedMessageNow() }) {
                    Text(stringResource(R.string.nui_send_now), fontSize = 12.sp)
                }
                TextButton(onClick = { model.discardQueuedMessage() }) {
                    Text(stringResource(R.string.nui_discard), fontSize = 12.sp)
                }
            }
        }

        model.legacyMigrationSummary?.let { summary ->
            Text(
                summary,
                fontSize = 11.sp,
                color = colors.textMuted,
                modifier = Modifier.padding(horizontal = 6.dp, vertical = 2.dp),
            )
        }

        val composerShape = RoundedCornerShape(22.dp)
        Box(
            modifier = Modifier
                .fillMaxWidth()
                .nuiGlass(composerShape, shadowElevation = 12.dp, opaque = true)
                .animateContentSize(
                    animationSpec = if (holdPressed) {
                        nuiHoldMorphSizeSpec(reduceMotion)
                    } else {
                        nuiMorphSizeSpec(reduceMotion)
                    },
                    alignment = Alignment.BottomCenter,
                ),
        ) {
            Column(modifier = Modifier.padding(horizontal = 14.dp, vertical = 12.dp)) {
                if (model.pendingAttachments.isNotEmpty()) {
                    Row(
                        modifier = Modifier
                            .fillMaxWidth()
                            .horizontalScroll(rememberScrollState())
                            .padding(bottom = 6.dp),
                        horizontalArrangement = Arrangement.spacedBy(6.dp),
                        verticalAlignment = Alignment.CenterVertically,
                    ) {
                        model.pendingAttachments.forEach { attachment ->
                            ComposerAttachmentChip(
                                attachment = attachment,
                                onRemove = { model.removeAttachment(attachment.id) },
                            )
                        }
                    }
                }

                CompositionLocalProvider(LocalTextToolbar provides pasteToolbar) {
                    BasicTextField(
                        value = model.composerText,
                        onValueChange = { model.composerText = it.take(10_000) },
                        textStyle = TextStyle(
                            fontSize = 16.sp,
                            lineHeight = 22.sp,
                            color = colors.text,
                        ),
                        cursorBrush = SolidColor(colors.accent),
                        maxLines = 8,
                        modifier = Modifier
                            .fillMaxWidth()
                            .focusRequester(focusRequester)
                            .composerPasteContextMenu(pasteLabel, pasteHandler)
                            .onPreviewKeyEvent { event ->
                                event.type == KeyEventType.KeyDown &&
                                    event.key == Key.V &&
                                    (event.isCtrlPressed || event.isMetaPressed) &&
                                    !event.isShiftPressed &&
                                    !event.isAltPressed &&
                                    pasteHandler.pasteAttachments()
                            }
                            .graphicsLayer {
                                alpha = textFieldAlpha
                                translationY = if (dictationSurfaceActive && !reduceMotion) {
                                    -8.dp.toPx() * (1f - textFieldAlpha)
                                } else {
                                    0f
                                }
                            }
                            .then(
                                if (dictationSurfaceActive) {
                                    Modifier.height(0.dp)
                                } else {
                                    Modifier
                                        .heightIn(min = 26.dp)
                                        .padding(horizontal = 2.dp, vertical = 2.dp)
                                },
                            ),
                        decorationBox = { inner ->
                            Box {
                                if (model.composerText.isEmpty()) {
                                    Text(stringResource(R.string.nui_chat_with_nui),
                                        fontSize = 16.sp,
                                        color = colors.textFaint,
                                    )
                                }
                                inner()
                            }
                        },
                    )
                }

                if (holdPressed) {
                    Row(
                        modifier = Modifier
                            .fillMaxWidth()
                            .padding(horizontal = 4.dp, vertical = 2.dp),
                        verticalAlignment = Alignment.Bottom,
                        horizontalArrangement = Arrangement.spacedBy(8.dp),
                    ) {
                        Text(
                            if (voice.partialText.isBlank()) "Listening…" else voice.partialText,
                            fontSize = 15.sp,
                            color = if (voice.partialText.isBlank()) colors.textFaint else colors.text,
                            maxLines = 1,
                            overflow = TextOverflow.Ellipsis,
                            modifier = Modifier.weight(1f),
                        )
                        holdHint?.let { hint ->
                            Text(
                                hint,
                                fontSize = 11.sp,
                                fontWeight = FontWeight.SemiBold,
                                color = colors.accentText,
                                maxLines = 1,
                            )
                        }
                    }
                }

                Box(modifier = Modifier.fillMaxWidth()) {
                    if (!barMode || controlsAlpha > 0.001f) {
                        Column(
                            modifier = Modifier
                                .fillMaxWidth()
                                .graphicsLayer {
                                    alpha = controlsAlpha
                                    scaleX = controlsScale
                                    scaleY = controlsScale
                                    transformOrigin = TransformOrigin(0.5f, 0.5f)
                                },
                        ) {
                            Spacer(Modifier.height(8.dp))

                            Row(
                                modifier = Modifier.fillMaxWidth(),
                                verticalAlignment = Alignment.CenterVertically,
                            ) {
                        if (holdPressed) {
                            HoldCancelButton(
                                enabled = !holdState.finishing,
                                onClick = { cancelHold() },
                            )
                            Spacer(Modifier.width(6.dp))
                            HoldWaveform(
                                levelSource = { voice.latestLevel },
                                modifier = Modifier.weight(1f),
                            )
                        } else {
                        Box {
                            ComposerIconButton(
                                icon = Icons.Rounded.Add,
                                contentDescription = stringResource(R.string.nui_add_attachment_or_option),
                                background = if (model.webSearchEnabled) {
                                    colors.accent
                                } else {
                                    colors.text.copy(alpha = 0.08f)
                                },
                                tint = if (model.webSearchEnabled) {
                                    colors.onAccent
                                } else {
                                    colors.text
                                },
                                onClick = { optionsExpanded = true },
                            )
                            DropdownMenu(
                                expanded = optionsExpanded,
                                onDismissRequest = { optionsExpanded = false },
                            ) {
                                DropdownMenuItem(
                                    text = {
                                        Column {
                                            Text("Speak dictated replies")
                                            Text(
                                                "Starts when the first sentence streams in",
                                                fontSize = 11.sp,
                                                color = colors.textMuted,
                                            )
                                        }
                                    },
                                    leadingIcon = { Icon(Icons.Rounded.VolumeUp, null) },
                                    trailingIcon = {
                                        ComposerMenuSwitch(
                                            checked = model.autoSpeakDictationReplies,
                                            onCheckedChange = model::setAutoSpeakDictationReplies,
                                        )
                                    },
                                    onClick = {
                                        model.setAutoSpeakDictationReplies(
                                            !model.autoSpeakDictationReplies,
                                        )
                                    },
                                )
                                HorizontalDivider()
                                DropdownMenuItem(
                                    text = { Text(stringResource(R.string.nui_choose_file)) },
                                    leadingIcon = { Icon(Icons.Rounded.AttachFile, null) },
                                    onClick = {
                                        optionsExpanded = false
                                        onAttach()
                                    },
                                )
                                DropdownMenuItem(
                                    text = { Text(stringResource(R.string.nui_add_photo)) },
                                    leadingIcon = { Icon(Icons.Rounded.Photo, null) },
                                    onClick = {
                                        optionsExpanded = false
                                        onPickPhotos()
                                    },
                                )
                                DropdownMenuItem(
                                    text = { Text(stringResource(R.string.nui_take_photo)) },
                                    leadingIcon = { Icon(Icons.Rounded.PhotoCamera, null) },
                                    onClick = {
                                        optionsExpanded = false
                                        onTakePhoto()
                                    },
                                )
                                if (model.webSearchAvailable) {
                                    DropdownMenuItem(
                                        text = { Text(stringResource(R.string.nui_web_search)) },
                                        leadingIcon = { Icon(Icons.Rounded.Public, null) },
                                        trailingIcon = {
                                            ComposerMenuSwitch(
                                                checked = model.webSearchEnabled,
                                                onCheckedChange = { model.toggleWebSearch() },
                                            )
                                        },
                                        onClick = { model.toggleWebSearch() },
                                    )
                                }
                                if (model.supportsWorkspace) {
                                    DropdownMenuItem(
                                        text = { Text("Thinking") },
                                        leadingIcon = { Icon(Icons.Rounded.Build, null) },
                                        trailingIcon = {
                                            ComposerMenuSwitch(
                                                checked = model.thinkingEnabled,
                                                onCheckedChange = model::updateThinkingEnabled,
                                            )
                                        },
                                        onClick = {
                                            model.updateThinkingEnabled(!model.thinkingEnabled)
                                        },
                                    )
                                    if (model.thinkingEnabled) {
                                        listOf("low" to "Low", "medium" to "Medium", "high" to "High")
                                            .forEach { (value, label) ->
                                                DropdownMenuItem(
                                                    text = {
                                                        Text(
                                                            "Thinking: $label",
                                                            fontWeight = if (model.thinkingEffort == value) {
                                                                FontWeight.Bold
                                                            } else {
                                                                FontWeight.Normal
                                                            },
                                                        )
                                                    },
                                                    onClick = { model.updateThinkingEffort(value) },
                                                )
                                            }
                                    }
                                }
                                if (model.supportsWorkspace) {
                                    DropdownMenuItem(
                                        text = {
                                            ComposerMenuValueRow(
                                                label = stringResource(R.string.nui_tools),
                                                value = toolsValue,
                                            )
                                        },
                                        leadingIcon = { Icon(Icons.Rounded.Build, null) },
                                        trailingIcon = {
                                            Icon(
                                                Icons.Rounded.KeyboardArrowRight,
                                                contentDescription = null,
                                                modifier = Modifier.size(18.dp),
                                                tint = colors.textMuted,
                                            )
                                        },
                                        onClick = {
                                            optionsExpanded = false
                                            model.loadComposerTools()
                                            toolsSheetOpen = true
                                        },
                                    )
                                    DropdownMenuItem(
                                        text = {
                                            ComposerMenuValueRow(
                                                label = stringResource(R.string.nui_folder),
                                                value = composerFolderName,
                                            )
                                        },
                                        leadingIcon = { Icon(Icons.Rounded.Folder, null) },
                                        trailingIcon = {
                                            Icon(
                                                Icons.Rounded.KeyboardArrowRight,
                                                contentDescription = null,
                                                modifier = Modifier.size(18.dp),
                                                tint = colors.textMuted,
                                            )
                                        },
                                        onClick = {
                                            optionsExpanded = false
                                            if (model.folders.isEmpty()) model.loadFolders()
                                            folderSheetOpen = true
                                        },
                                    )
                                }
                            }
                        }

                        Spacer(Modifier.width(8.dp))

                        Box(
                            modifier = Modifier
                                .weight(1f)
                                .height(48.dp)
                                .padding(end = 16.dp),
                            contentAlignment = Alignment.CenterStart,
                        ) {
                            Row(
                                modifier = Modifier
                                    .widthIn(max = 220.dp)
                                    .height(40.dp)
                                    .clip(RoundedCornerShape(NuiRadius.pill))
                                    .background(colors.surfaceMuted)
                                    .nuiPointer().clickable { modelPickerOpen = true }
                                    .padding(horizontal = 14.dp),
                                verticalAlignment = Alignment.CenterVertically,
                            ) {
                                Text(
                                    model.selectedModel?.name ?: "Select model",
                                    fontSize = 14.sp,
                                    fontWeight = FontWeight.Medium,
                                    color = colors.text,
                                    maxLines = 1,
                                    overflow = TextOverflow.Ellipsis,
                                    modifier = Modifier.weight(1f, fill = false),
                                )
                                Spacer(Modifier.width(4.dp))
                                Icon(
                                    Icons.Rounded.KeyboardArrowDown,
                                    contentDescription = null,
                                    modifier = Modifier.size(16.dp),
                                    tint = colors.textMuted,
                                )
                            }
                        }
                        }

                        Box(
                            modifier = Modifier
                                .size(48.dp)
                                .clip(CircleShape)
                                .onGloballyPositioned {
                                    holdState.micCenterInRoot = it.boundsInRoot().center
                                }
                                .nuiPointer()
                                .then(micGestureModifier)
                                .semantics {
                                    contentDescription =
                                        "Start dictation. Hold and release to stop, swipe up to send, or swipe up-left to send and speak."
                                    role = Role.Button
                                }
                                .testTag("chat.dictate"),
                            contentAlignment = Alignment.Center,
                        ) {
                            Box(
                                modifier = Modifier
                                    .size(40.dp)
                                    .clip(CircleShape)
                                    .background(
                                        if (holdPressed) {
                                            colors.accent.copy(alpha = 0.18f)
                                        } else {
                                            colors.text.copy(alpha = 0.08f)
                                        },
                                    ),
                                contentAlignment = Alignment.Center,
                            ) {
                                Icon(
                                    Icons.Rounded.Mic,
                                    contentDescription = null,
                                    modifier = Modifier.size(18.dp),
                                    tint = colors.text,
                                )
                            }
                        }

                        Spacer(Modifier.width(6.dp))

                        if (holdPressed) {
                            Spacer(Modifier.width(48.dp))
                        } else {
                        Row(
                            verticalAlignment = Alignment.CenterVertically,
                        ) {
                        when {
                            model.isStreaming -> {
                                if (hasDraft) {
                                    ComposerIconButton(
                                        icon = Icons.Rounded.Schedule,
                                        contentDescription = stringResource(R.string.nui_queue_message),
                                        onClick = { model.queueCurrentMessage() },
                                    )
                                    Spacer(Modifier.width(6.dp))
                                }
                                ComposerIconButton(
                                    icon = Icons.Rounded.Stop,
                                    contentDescription = stringResource(R.string.nui_stop_response),
                                    background = colors.surfaceStrong,
                                    onClick = { model.stop() },
                                )
                            }

                            hasDraft -> {
                                ComposerIconButton(
                                    icon = Icons.Rounded.ArrowUpward,
                                    contentDescription = stringResource(R.string.nui_send_message),
                                    enabled = model.selectedModel != null,
                                    background = if (model.selectedModel != null) {
                                        colors.actionBackground
                                    } else {
                                        colors.text.copy(alpha = 0.08f)
                                    },
                                    tint = if (model.selectedModel != null) {
                                        colors.actionIcon
                                    } else {
                                        colors.textFaint
                                    },
                                    onClick = {
                                        val text = model.composerText
                                        model.composerText = ""
                                        onSend()
                                        model.send(text)
                                    },
                                )
                            }

                            else -> {
                                ComposerIconButton(
                                    icon = Icons.Rounded.Phone,
                                    contentDescription = stringResource(
                                        R.string.nui_start_hands_free_voice
                                    ),
                                    background = colors.accent,
                                    tint = colors.onAccent,
                                    onClick = onHandsFree,
                                )
                            }
                        }
                        }
                        }
                            }
                        }
                    }
                    if (barMode || barAlpha > 0.001f) {
                        Box(
                            modifier = Modifier
                                .fillMaxWidth()
                                .graphicsLayer {
                                    alpha = barAlpha
                                    scaleX = barScaleX
                                    transformOrigin = TransformOrigin(0.5f, 0.5f)
                                },
                        ) {
                            DictationBar(
                                partialText = voice.partialText,
                                levelSource = { voice.latestLevel },
                                onCancel = {
                                    voice.cancelDictationBar()
                                    focusRequester.requestFocus()
                                },
                                onStop = {
                                    scope.launch {
                                        val spoken = voice.finishDictationBar()
                                        insertDictation(spoken)
                                        focusRequester.requestFocus()
                                    }
                                },
                                onSend = {
                                    scope.launch {
                                        val spoken = voice.finishDictationBar()
                                        val joined = joinDictation(model.composerText, spoken)
                                        if (model.isStreaming) {
                                            model.composerText = joined
                                            focusRequester.requestFocus()
                                            toast.show("Reply still streaming")
                                        } else {
                                            model.composerText = ""
                                            voice.stopSpeaking()
                                            focusRequester.requestFocus()
                                            onSend()
                                            model.send(
                                                joined,
                                                autoSpeakDictationReply = model.autoSpeakDictationReplies,
                                            )
                                        }
                                    }
                                },
                            )
                        }
                    }
                }
            }
        }

        if (voice.status.isNotBlank()) {
            Text(
                voice.status,
                fontSize = 11.sp,
                color = colors.textMuted,
                modifier = Modifier.padding(horizontal = 8.dp, vertical = 4.dp),
            )
        }
    }

    val composerOrigin = holdState.composerOriginInRoot
    val micCenter = holdState.micCenterInRoot
    if (composerOrigin != null && micCenter != null) {
        HoldFloatingActions(
            micCenter = micCenter - composerOrigin,
            holdState = holdState,
            onCommit = { target -> commitHold(target) },
        )
    }
    }

    if (modelPickerOpen) {
        ModelPickerSheet(
            model = model,
            mode = ModelPickerMode.Chat,
            onDismiss = { modelPickerOpen = false },
        )
    }

    if (toolsSheetOpen) {
        ComposerToolsSheet(
            tools = model.composerTools,
            selectedIds = model.selectedToolIds,
            isLoading = model.isLoadingComposerTools,
            error = model.composerToolsError,
            onToggle = model::toggleComposerTool,
            onConnect = { tool ->
                model.hostedMCPOAuthUrl(tool.id)?.let { url ->
                    toolsSheetOpen = false
                    uriHandler.openUri(url)
                }
            },
            onRefresh = model::loadComposerTools,
            onDismiss = { toolsSheetOpen = false },
        )
    }

    if (folderSheetOpen) {
        ComposerFolderSheet(
            folders = model.folders,
            selectedId = model.composerFolderId,
            onSelect = {
                model.setComposerFolder(it)
                folderSheetOpen = false
            },
            onDismiss = { folderSheetOpen = false },
        )
    }
}

@Composable
private fun DictationBar(
    partialText: String,
    levelSource: () -> Float,
    onCancel: () -> Unit,
    onStop: () -> Unit,
    onSend: () -> Unit,
) {
    val colors = LocalNuiColors.current
    Column(modifier = Modifier.padding(top = 8.dp)) {
        if (partialText.isNotBlank()) {
            Text(
                partialText,
                fontSize = 14.sp,
                lineHeight = 20.sp,
                color = colors.text,
                maxLines = 2,
                overflow = TextOverflow.Ellipsis,
                modifier = Modifier.padding(horizontal = 2.dp, vertical = 2.dp),
            )
            Spacer(Modifier.height(6.dp))
        }
        Box(
            modifier = Modifier
                .fillMaxWidth()
                .height(48.dp),
        ) {
            DotMatrixScope(
                youLevel = 0f,
                agentLevel = 0f,
                useAgentPalette = false,
                levelSource = levelSource,
                leadingInset = 58.dp,
                trailingInset = 106.dp,
                modifier = Modifier.matchParentSize(),
            )
            Row(
                modifier = Modifier
                    .fillMaxWidth()
                    .height(48.dp),
                verticalAlignment = Alignment.CenterVertically,
                horizontalArrangement = Arrangement.spacedBy(10.dp),
            ) {
                ComposerIconButton(
                    icon = Icons.Rounded.Close,
                    contentDescription = stringResource(R.string.nui_cancel_dictation),
                    onClick = onCancel,
                )
                Spacer(Modifier.weight(1f))
                ComposerIconButton(
                    icon = Icons.Rounded.Stop,
                    contentDescription = stringResource(R.string.nui_stop_dictation),
                    onClick = onStop,
                )
                ComposerIconButton(
                    icon = Icons.Rounded.ArrowUpward,
                    contentDescription = stringResource(R.string.nui_send_dictation),
                    background = colors.accent,
                    tint = colors.onAccent,
                    onClick = onSend,
                )
            }
        }
    }
}

private data class StandardVoiceDockSnapshot(
    val demo: Boolean,
    val status: StandardVoiceStatus,
    val muted: Boolean,
    val level: Float,
    val failedMessage: String?,
    val paused: Boolean,
    val speaking: Boolean,
    val listening: Boolean,
    val caption: String?,
    val statusText: String,
)

@Composable
private fun VoiceDockOverlay(
    model: NuiViewModel,
    modifier: Modifier = Modifier,
) {
    val demo = model.voiceDemoMode?.startsWith("standard") == true
    val handsFree = model.handsFree
    val visible = model.isHandsFreeVisible && !model.isRealtimeDockVisible
    val current = if (demo || handsFree != null) {
        val status = if (demo) model.voiceDemoStatus else handsFree!!.status
        if (status == StandardVoiceStatus.Off) {
            null
        } else {
            val muted = if (demo) model.voiceDemoMuted else handsFree!!.isMuted
            val level = if (demo) model.voiceDemoLevel else handsFree!!.level
            val failed = status as? StandardVoiceStatus.Failed
            val paused = status == StandardVoiceStatus.Paused
            val speaking = status == StandardVoiceStatus.Speaking
            StandardVoiceDockSnapshot(
                demo = demo,
                status = status,
                muted = muted,
                level = level,
                failedMessage = failed?.message,
                paused = paused,
                speaking = speaking,
                listening = status == StandardVoiceStatus.Listening && !muted,
                caption = when {
                    failed != null -> failed.message
                    speaking -> "Tap the field to interrupt"
                    paused -> "Tap the mic to resume."
                    else -> null
                },
                statusText = when {
                    muted && (speaking || status == StandardVoiceStatus.Thinking) ->
                        "Mic muted · replying"
                    muted -> "Mic muted"
                    else -> voiceStatusLabel(status)
                },
            )
        }
    } else {
        null
    }
    var lastSnapshot by remember { mutableStateOf(current) }
    SideEffect {
        if (current != null) lastSnapshot = current
    }
    val snapshot = if (visible) current else lastSnapshot
    val reduceMotion = rememberReduceMotion()
    val density = LocalDensity.current

    var heardTurn by remember { mutableStateOf(false) }
    var wasListening by remember { mutableStateOf(false) }
    LaunchedEffect(current?.status, demo) {
        val status = current?.status ?: return@LaunchedEffect
        if (demo) return@LaunchedEffect
        if (status == StandardVoiceStatus.Thinking || status == StandardVoiceStatus.Speaking) {
            heardTurn = true
        }
        if (status == StandardVoiceStatus.Listening && heardTurn && !wasListening) {
            model.playVoiceTurnChime()
        }
        wasListening = status == StandardVoiceStatus.Listening
    }

    AnimatedVisibility(
        visible = visible,
        enter = if (reduceMotion) {
            fadeIn(tween(120))
        } else {
            fadeIn(tween(180)) + slideInVertically(
                animationSpec = tween(320),
                initialOffsetY = { with(density) { 8.dp.roundToPx() } },
            )
        },
        exit = if (reduceMotion) {
            fadeOut(tween(120))
        } else {
            fadeOut(tween(180)) + slideOutVertically(
                animationSpec = tween(220),
                targetOffsetY = { with(density) { 8.dp.roundToPx() } },
            )
        },
        modifier = modifier,
    ) {
        snapshot?.let { state ->
            VoiceDock(
                status = state.statusText,
                caption = state.caption,
                muted = state.muted,
                level = state.level,
                listening = state.listening,
                speaking = state.speaking,
                error = state.failedMessage,
                onMute = {
                    if (state.demo) {
                        if (state.paused) {
                            model.resumeVoiceDemo()
                        } else {
                            model.toggleVoiceDemoMute()
                        }
                    } else if (state.paused) {
                        model.resumeHandsFree()
                    } else {
                        model.toggleHandsFreeMute()
                    }
                },
                onInterrupt = {
                    if (state.demo) model.interruptVoiceDemo() else model.interruptHandsFree()
                },
                onRetry = {
                    if (state.demo) model.retryVoiceDemo() else model.retryHandsFree()
                },
                onStop = {
                    if (state.demo) model.stopVoiceDemo() else model.stopHandsFree()
                },
                modifier = Modifier.fillMaxWidth(),
            )
        }
    }
}

@Composable
internal fun VoiceDock(
    status: String,
    caption: String?,
    muted: Boolean,
    level: Float,
    listening: Boolean,
    speaking: Boolean,
    error: String?,
    onMute: () -> Unit,
    onInterrupt: () -> Unit,
    onRetry: () -> Unit,
    onStop: () -> Unit,
    onStopTurn: (() -> Unit)? = null,
    footer: @Composable () -> Unit = {},
    modifier: Modifier = Modifier,
) {
    val colors = LocalNuiColors.current
    val reduceMotion = rememberReduceMotion()
    var fieldRevealed by remember { mutableStateOf(false) }
    var statusRevealed by remember { mutableStateOf(false) }
    LaunchedEffect(Unit) {
        if (reduceMotion) {
            fieldRevealed = true
            statusRevealed = true
            return@LaunchedEffect
        }
        withFrameNanos { }
        fieldRevealed = true
        delay(70)
        statusRevealed = true
    }
    val fieldShown = reduceMotion || fieldRevealed
    val statusShown = reduceMotion || statusRevealed
    val dockAlpha by animateFloatAsState(
        targetValue = if (fieldShown) 1f else 0f,
        animationSpec = tween(durationMillis = if (reduceMotion) 120 else 180),
        label = "voiceDockAlpha",
    )
    val dockOffset by animateDpAsState(
        targetValue = if (fieldShown) 0.dp else 8.dp,
        animationSpec = if (reduceMotion) {
            tween(0)
        } else {
            spring(dampingRatio = 0.86f, stiffness = 320f)
        },
        label = "voiceDockOffset",
    )
    val fieldScale by animateFloatAsState(
        targetValue = if (fieldShown) 1f else 0.42f,
        animationSpec = if (reduceMotion) tween(0) else NuiFieldBloomSpec,
        label = "voiceFieldBloom",
    )
    val statusAlpha by animateFloatAsState(
        targetValue = if (statusShown) 1f else 0f,
        animationSpec = tween(durationMillis = if (reduceMotion) 120 else 240),
        label = "voiceStatusAlpha",
    )
    val statusOffset by animateDpAsState(
        targetValue = if (statusShown) 0.dp else 10.dp,
        animationSpec = if (reduceMotion) {
            tween(0)
        } else {
            spring(dampingRatio = 0.86f, stiffness = 320f)
        },
        label = "voiceStatusOffset",
    )

    BoxWithConstraints(modifier = modifier.fillMaxWidth()) {
        val tight = maxWidth < 320.dp
        val compact = maxWidth < 380.dp
        val circleSize = when {
            tight -> 40.dp
            compact -> 44.dp
            else -> 50.dp
        }
        val fieldGap = if (tight) 4.dp else 6.dp
        val iconSize = when {
            tight -> 18.dp
            compact -> 20.dp
            else -> 22.dp
        }
        val fieldHeight = circleSize + 14.dp
        val showStop = speaking || onStopTurn != null
        val trailingButtons = if (showStop) 2 else 1
        val leadingClear = 8.dp + circleSize
        val trailingClear = 8.dp + circleSize * trailingButtons +
            fieldGap * (trailingButtons - 1)
        val rawLevel = level.coerceIn(0f, 1f)
        val youRaw = when {
            error != null || muted -> 0f
            speaking -> 0.04f
            listening -> maxOf(rawLevel, 0.05f)
            else -> 0.16f
        }
        val agentRaw = when {
            error != null || muted -> 0f
            speaking -> maxOf(rawLevel, 0.34f)
            listening -> 0.04f
            else -> 0.16f
        }

        Box(
            modifier = Modifier
                .fillMaxWidth()
                .graphicsLayer {
                    alpha = dockAlpha
                    translationY = dockOffset.toPx()
                },
        ) {
            Box(
                modifier = Modifier
                    .matchParentSize()
                    .background(
                        Brush.verticalGradient(
                            listOf(
                                colors.background.copy(alpha = 0f),
                                colors.background.copy(alpha = 0.82f),
                                colors.background.copy(alpha = 0.96f),
                            ),
                        ),
                    ),
            )
            Column(
                modifier = Modifier
                    .fillMaxWidth()
                    .padding(horizontal = 12.dp)
                    .padding(bottom = 10.dp),
                horizontalAlignment = Alignment.CenterHorizontally,
                verticalArrangement = Arrangement.spacedBy(8.dp),
            ) {
                footer()

                Surface(
                    color = colors.surface.copy(alpha = 0.9f),
                    shape = CircleShape,
                    border = BorderStroke(NuiHairline, colors.border),
                    modifier = Modifier.graphicsLayer {
                        alpha = statusAlpha
                        translationY = statusOffset.toPx()
                    },
                ) {
                    Row(
                        modifier = Modifier.padding(horizontal = 12.dp, vertical = 7.dp),
                        verticalAlignment = Alignment.CenterVertically,
                        horizontalArrangement = Arrangement.spacedBy(6.dp),
                    ) {
                        Box(
                            modifier = Modifier
                                .size(7.dp)
                                .background(
                                    when {
                                        error != null -> colors.danger
                                        muted -> colors.textFaint
                                        listening -> Color(0xFF34D399)
                                        else -> colors.accent
                                    },
                                    CircleShape,
                                ),
                        )
                        Text(
                            status,
                            fontSize = 12.sp,
                            fontWeight = FontWeight.SemiBold,
                            color = if (error != null) colors.danger else colors.textMuted,
                            maxLines = 2,
                            modifier = Modifier.testTag("voice.status"),
                        )
                    }
                }

                if (!speaking) {
                    caption?.let {
                        Text(
                            it,
                            fontSize = 12.sp,
                            color = if (error != null) colors.danger else colors.textFaint,
                            textAlign = TextAlign.Center,
                            maxLines = 2,
                            modifier = Modifier.testTag("voice.caption"),
                        )
                    }
                }

                Box(
                    modifier = Modifier
                        .fillMaxWidth()
                        .height(fieldHeight)
                        .graphicsLayer {
                            scaleX = fieldScale
                            transformOrigin = TransformOrigin(0.5f, 1f)
                        }
                        .shadow(
                            elevation = 12.dp,
                            shape = CircleShape,
                            ambientColor = Color.Black.copy(alpha = 0.30f),
                            spotColor = Color.Black.copy(alpha = 0.34f),
                        )
                        .clip(CircleShape)
                        .background(colors.voiceFieldBackground)
                        .border(0.75.dp, colors.voiceFieldBorder, CircleShape),
                ) {
                    DotMatrixScope(
                        youLevel = youRaw,
                        agentLevel = agentRaw,
                        useAgentPalette = true,
                        active = error == null,
                        leadingInset = leadingClear,
                        trailingInset = trailingClear,
                        modifier = Modifier.matchParentSize(),
                    )

                    val interruptModifier = if (error == null) {
                        Modifier
                            .nuiPointer().clickable(enabled = speaking) { onInterrupt() }
                            .semantics {
                                contentDescription = if (speaking) {
                                    "Interrupt the assistant"
                                } else {
                                    "Voice input"
                                }
                            }
                            .testTag("voice.interrupt")
                    } else {
                        Modifier
                    }
                    Box(
                        modifier = Modifier
                            .matchParentSize()
                            .then(interruptModifier),
                    )

                    if (speaking) {
                        caption?.takeIf { it.isNotBlank() }?.let {
                            Text(
                                it,
                                fontSize = 9.5.sp,
                                fontWeight = FontWeight.Medium,
                                color = colors.text.copy(alpha = 0.46f),
                                maxLines = 1,
                                modifier = Modifier
                                    .align(Alignment.BottomCenter)
                                    .padding(bottom = 4.dp)
                                    .testTag("voice.caption"),
                            )
                        }
                    }

                    Row(
                        modifier = Modifier
                            .matchParentSize()
                            .padding(horizontal = 8.dp),
                        verticalAlignment = Alignment.CenterVertically,
                        horizontalArrangement = Arrangement.spacedBy(fieldGap),
                    ) {
                        if (error != null) {
                            DockCircleButton(
                                icon = Icons.Rounded.Refresh,
                                label = "Retry voice mode",
                                tag = "voice.retry",
                                size = circleSize,
                                iconSize = iconSize,
                                background = colors.accent.copy(alpha = 0.18f),
                                border = colors.accent.copy(alpha = 0.4f),
                                tint = colors.accent,
                                onClick = onRetry,
                            )
                        } else {
                            DockCircleButton(
                                icon = if (muted) Icons.Rounded.MicOff else Icons.Rounded.Mic,
                                label = if (muted) "Unmute microphone" else "Mute microphone",
                                tag = "voice.mute",
                                size = circleSize,
                                iconSize = iconSize,
                                background = if (muted) {
                                    colors.accent.copy(alpha = 0.2f)
                                } else {
                                    colors.surface.copy(alpha = 0.82f)
                                },
                                border = if (muted) {
                                    colors.accent.copy(alpha = 0.45f)
                                } else {
                                    colors.border
                                },
                                tint = if (muted) colors.accent else colors.text,
                                onClick = onMute,
                            )
                        }

                        Spacer(Modifier.weight(1f))

                        if (showStop) {
                            DockCircleButton(
                                icon = Icons.Rounded.Stop,
                                label = if (speaking) {
                                    "Stop speaking"
                                } else {
                                    "Stop the assistant's pending turn"
                                },
                                tag = "voice.stopTurn",
                                size = circleSize,
                                iconSize = iconSize,
                                background = colors.surface.copy(alpha = 0.82f),
                                border = colors.border,
                                tint = colors.text,
                                onClick = {
                                    if (speaking) onInterrupt() else onStopTurn?.invoke()
                                },
                            )
                        }

                        DockCircleButton(
                            icon = Icons.Rounded.Close,
                            label = stringResource(R.string.nui_end_hands_free),
                            tag = "voice.end",
                            size = circleSize,
                            iconSize = iconSize,
                            background = colors.danger.copy(alpha = 0.18f),
                            border = colors.danger.copy(alpha = 0.4f),
                            tint = colors.danger,
                            onClick = onStop,
                        )
                    }
                }
            }
        }
    }
}

@Composable
private fun WaveformPill(
    listening: Boolean,
    speaking: Boolean,
    muted: Boolean,
    level: Float,
    height: Dp,
    barHeight: Dp,
    minWidth: Dp,
    onInterrupt: () -> Unit,
    modifier: Modifier = Modifier,
) {
    val colors = LocalNuiColors.current
    Box(
        modifier = modifier
            .widthIn(min = minWidth, max = 220.dp)
            .height(height)
            .clip(CircleShape)
            .background(
                if (muted) {
                    Brush.horizontalGradient(
                        listOf(
                            lerp(colors.background, colors.textMuted, 0.22f),
                            lerp(colors.background, colors.textMuted, 0.30f),
                            lerp(colors.background, colors.textMuted, 0.20f),
                        ),
                    )
                } else {
                    Brush.horizontalGradient(
                        listOf(
                            colors.accent.copy(alpha = 0.72f),
                            colors.accent,
                            colors.accent.copy(alpha = 0.55f),
                        ),
                    )
                },
            )
            .nuiPointer().clickable(enabled = speaking) { onInterrupt() }
            .semantics {
                contentDescription = if (speaking) {
                    "Interrupt the assistant"
                } else {
                    "Voice input"
                }
            }
            .testTag("voice.interrupt"),
        contentAlignment = Alignment.Center,
    ) {
        VoiceMeter(
            listening = listening,
            speaking = speaking,
            muted = muted,
            level = level,
            modifier = Modifier
                .fillMaxWidth()
                .height(barHeight)
                .padding(horizontal = 12.dp),
        )
    }
}

@Composable
private fun VoiceMeter(
    listening: Boolean,
    speaking: Boolean,
    muted: Boolean,
    level: Float,
    modifier: Modifier = Modifier,
) {
    val colors = LocalNuiColors.current
    val energy by animateFloatAsState(
        targetValue = if (muted) 0f else level.coerceIn(0f, 1f),
        animationSpec = tween(durationMillis = 120),
        label = "voice-level",
    )
    val transition = rememberInfiniteTransition(label = "voice-meter")
    val phase by transition.animateFloat(
        initialValue = 0f,
        targetValue = (2f * Math.PI).toFloat(),
        animationSpec = infiniteRepeatable(
            animation = tween(durationMillis = 1200, easing = LinearEasing),
        ),
        label = "voice-meter-phase",
    )
    Canvas(modifier = modifier) {
        val bars = 9
        val shape = listOf(0.32f, 0.52f, 0.8f, 0.58f, 1f, 0.58f, 0.8f, 0.52f, 0.32f)
        val step = size.width / bars
        for (index in 0 until bars) {
            val wave = 0.5f + 0.5f * kotlin.math.sin(phase + index * 0.9f)
            val target = when {
                speaking -> 0.16f + (0.32f + wave * 0.52f) * shape[index]
                listening -> 0.16f + (energy * 1.8f).coerceAtMost(1f) *
                    (0.7f + wave * 0.55f) * shape[index]
                else -> 0.08f + wave * 0.05f
            }.coerceIn(0.08f, 1f)
            val barHeight = size.height * target
            drawRoundRect(
                color = if (muted) {
                    colors.background.copy(alpha = 0.35f)
                } else {
                    Color.Black.copy(alpha = 0.55f)
                },
                topLeft = Offset(
                    index * step + (step - 3.5f) / 2f,
                    (size.height - barHeight) / 2f,
                ),
                size = Size(3.5f, barHeight),
                cornerRadius = CornerRadius(2f, 2f),
            )
        }
    }
}

@Composable
private fun DockCircleButton(
    icon: ImageVector,
    label: String,
    tag: String,
    size: Dp,
    iconSize: Dp,
    background: Color,
    border: Color,
    tint: Color,
    onClick: () -> Unit,
) {
    Box(
        modifier = Modifier
            .size(size)
            .clip(CircleShape)
            .background(background)
            .border(NuiHairline, border, CircleShape)
            .nuiPointer().clickable(onClick = onClick)
            .semantics { contentDescription = label }
            .testTag(tag),
        contentAlignment = Alignment.Center,
    ) {
        Icon(icon, contentDescription = null, modifier = Modifier.size(iconSize * 0.9f), tint = tint)
    }
}

private fun voiceStatusLabel(status: StandardVoiceStatus): String = when (status) {
    StandardVoiceStatus.Off -> ""
    StandardVoiceStatus.Starting -> "Connecting…"
    StandardVoiceStatus.Listening -> "Listening"
    StandardVoiceStatus.Thinking -> "Thinking…"
    StandardVoiceStatus.Speaking -> "Speaking"
    StandardVoiceStatus.Paused -> "Tap the mic to resume"
    StandardVoiceStatus.WaitingForDecision -> "Waiting for your decision"
    is StandardVoiceStatus.Failed -> "Something went wrong"
}

private fun readAloudTitle(content: String): String {
    val line = content.lineSequence()
        .map { it.trim() }
        .firstOrNull { it.isNotEmpty() }
        ?: "Reading aloud"
    val cleaned = line
        .replace("**", "")
        .replace("__", "")
        .replace("#", "")
        .trim()
    return (cleaned.ifEmpty { "Reading aloud" }).take(90)
}

private fun joinDictation(base: String, spoken: String): String {
    val left = base.trimEnd()
    val right = spoken.trim()
    if (left.isEmpty()) return right
    if (right.isEmpty()) return base
    return "$left $right"
}


@Composable
private fun ComposerMenuSwitch(
    checked: Boolean,
    onCheckedChange: (Boolean) -> Unit,
) {
    Switch(
        checked = checked,
        onCheckedChange = onCheckedChange,
        colors = nuiSwitchColors(),
    )
}

@Composable
private fun ComposerMenuValueRow(label: String, value: String) {
    val colors = LocalNuiColors.current
    Row(
        modifier = Modifier.width(210.dp),
        verticalAlignment = Alignment.CenterVertically,
    ) {
        Text(label, fontSize = 14.sp, color = colors.text)
        Spacer(Modifier.weight(1f))
        Text(
            value,
            fontSize = 13.sp,
            color = colors.textMuted,
            maxLines = 1,
            overflow = TextOverflow.Ellipsis,
        )
    }
}

@Composable
private fun ComposerIconButton(
    icon: ImageVector,
    contentDescription: String,
    onClick: () -> Unit,
    enabled: Boolean = true,
    background: Color = LocalNuiColors.current.surfaceMuted,
    tint: Color = LocalNuiColors.current.text,
    size: Dp = 40.dp,
    iconSize: Dp = 18.dp,
) {
    Box(
        modifier = Modifier
            .size(48.dp)
            .clip(CircleShape)
            .nuiPointer().clickable(enabled = enabled, role = Role.Button, onClick = onClick)
            .semantics { this.contentDescription = contentDescription },
        contentAlignment = Alignment.Center,
    ) {
        Box(
            modifier = Modifier
                .size(size)
                .clip(CircleShape)
                .background(background),
            contentAlignment = Alignment.Center,
        ) {
            Icon(
                icon,
                contentDescription = null,
                modifier = Modifier.size(iconSize),
                tint = tint,
            )
        }
    }
}

@Composable
private fun HoldCancelButton(
    enabled: Boolean,
    onClick: () -> Unit,
) {
    val colors = LocalNuiColors.current
    Box(
        modifier = Modifier
            .size(48.dp)
            .clip(CircleShape)
            .nuiPointer().clickable(
                enabled = enabled,
                role = Role.Button,
                onClick = onClick,
            )
            .semantics { contentDescription = "Cancel dictation" }
            .testTag("dictation.holdCancel"),
        contentAlignment = Alignment.Center,
    ) {
        Box(
            modifier = Modifier
                .size(40.dp)
                .clip(CircleShape)
                .background(colors.text.copy(alpha = 0.08f)),
            contentAlignment = Alignment.Center,
        ) {
            Icon(
                Icons.Rounded.Close,
                contentDescription = null,
                modifier = Modifier.size(18.dp),
                tint = colors.text,
            )
        }
    }
}

@Composable
private fun HoldWaveform(
    levelSource: () -> Float,
    modifier: Modifier = Modifier,
) {
    val colors = LocalNuiColors.current
    val shape = RoundedCornerShape(999.dp)
    Box(
        modifier = modifier
            .height(40.dp)
            .clip(shape)
            .background(colors.voiceFieldBackground)
            .border(0.75.dp, colors.voiceFieldBorder, shape),
    ) {
        DotMatrixScope(
            youLevel = 0f,
            agentLevel = 0f,
            useAgentPalette = false,
            levelSource = levelSource,
            leadingInset = 10.dp,
            trailingInset = 10.dp,
            modifier = Modifier.matchParentSize(),
        )
    }
}

@Composable
private fun HoldFloatingActions(
    micCenter: Offset,
    holdState: DictationHoldState,
    onCommit: (DictationGestureTarget) -> Unit,
) {
    val density = LocalDensity.current
    val densityValue = density.density
    val reduceMotion = rememberReduceMotion()
    val visible = holdState.isPressed &&
        (!holdState.finishing || holdState.confirmingTarget != null)
    val fingerDp = Offset(
        holdState.dragTranslation.x / densityValue,
        holdState.dragTranslation.y / densityValue,
    )
    val buttonPx = with(density) { 48.dp.toPx() }

    listOf(
        DictationGestureTarget.SEND,
        DictationGestureTarget.SEND_AND_SPEAK,
    ).forEach { target ->
        val isSend = target == DictationGestureTarget.SEND
        val offset = if (isSend) {
            Offset(
                DictationGesture.SEND_TARGET_OFFSET_X,
                DictationGesture.SEND_TARGET_OFFSET_Y,
            )
        } else {
            Offset(
                DictationGesture.SEND_AND_SPEAK_TARGET_OFFSET_X,
                DictationGesture.SEND_AND_SPEAK_TARGET_OFFSET_Y,
            )
        }
        val dx = fingerDp.x - offset.x
        val dy = fingerDp.y - offset.y
        val distance = hypot(dx, dy)
        val proximity = ((96f - distance) / 76f).coerceIn(0f, 1f)
        val magnet = Offset(
            dx * 0.16f * proximity * densityValue,
            dy * 0.16f * proximity * densityValue,
        )
        val active = holdState.target == target && !holdState.finishing
        val confirming = holdState.confirmingTarget == target
        val centerX = micCenter.x + offset.x * densityValue + magnet.x
        val centerY = micCenter.y + offset.y * densityValue + magnet.y
        val delayMillis = if (isSend) 0 else 15
        AnimatedVisibility(
            visible = visible,
            enter = fadeIn(
                animationSpec = tween(durationMillis = if (reduceMotion) 70 else 100, delayMillis = delayMillis),
            ) + scaleIn(
                animationSpec = tween(durationMillis = if (reduceMotion) 70 else 130, delayMillis = delayMillis),
                initialScale = 0.65f,
            ),
            exit = fadeOut(tween(durationMillis = if (reduceMotion) 80 else 120)) +
                scaleOut(
                    animationSpec = tween(durationMillis = if (reduceMotion) 100 else 160),
                    targetScale = 0.55f,
                ),
            modifier = Modifier.offset {
                IntOffset(
                    (centerX - buttonPx / 2f).roundToInt(),
                    (centerY - buttonPx / 2f).roundToInt(),
                )
            },
        ) {
            HoldFloatingActionButton(
                title = if (isSend) "Send" else "Send & speak",
                icon = if (isSend) Icons.Rounded.ArrowUpward else Icons.Rounded.VolumeUp,
                primary = isSend,
                active = active,
                confirming = confirming,
                proximity = proximity,
                enabled = !holdState.finishing,
                onClick = { onCommit(target) },
            )
        }
    }
}

@Composable
private fun HoldFloatingActionButton(
    title: String,
    icon: ImageVector,
    primary: Boolean,
    active: Boolean,
    confirming: Boolean,
    proximity: Float,
    enabled: Boolean,
    onClick: () -> Unit,
) {
    val colors = LocalNuiColors.current
    val reduceMotion = rememberReduceMotion()
    val targetScale = when {
        confirming -> 1.24f
        active -> 1.16f
        else -> 0.92f + 0.10f * proximity
    }
    val scale by animateFloatAsState(
        targetValue = targetScale,
        animationSpec = if (reduceMotion) {
            tween(durationMillis = 100)
        } else {
            spring(dampingRatio = 0.64f, stiffness = 520f)
        },
        label = "holdFloatScale",
    )
    val burst = remember { Animatable(0f) }
    LaunchedEffect(confirming) {
        if (confirming) {
            burst.snapTo(0f)
            burst.animateTo(1f, tween(durationMillis = 340))
        } else {
            burst.snapTo(0f)
        }
    }
    val foreground = if (active || confirming) colors.onAccent else colors.accentText

    Box(
        modifier = Modifier
            .size(48.dp)
            .graphicsLayer {
                scaleX = scale
                scaleY = scale
            },
        contentAlignment = Alignment.Center,
    ) {
        if (confirming && !reduceMotion) {
            Box(
                modifier = Modifier
                    .matchParentSize()
                    .graphicsLayer {
                        val progress = burst.value
                        scaleX = 1f + 0.85f * progress
                        scaleY = 1f + 0.85f * progress
                        alpha = 1f - progress
                    }
                    .border(2.dp, colors.accent, CircleShape),
            )
        }
        Box(
            modifier = Modifier
                .size(48.dp)
                .nuiGlass(
                    shape = CircleShape,
                    accentTint = active || confirming,
                    shadowElevation = if (active || confirming) 14.dp else 8.dp,
                )
                .border(
                    width = if (active || confirming) 1.75.dp else 0.75.dp,
                    color = colors.accent.copy(
                        alpha = if (primary || active || confirming) 0.55f else 0.22f,
                    ),
                    shape = CircleShape,
                )
                .nuiPointer()
                .clickable(enabled = enabled, role = Role.Button, onClick = onClick)
                .semantics { contentDescription = title }
                .testTag(if (primary) "dictation.holdSend" else "dictation.holdSendSpeak"),
            contentAlignment = Alignment.Center,
        ) {
            Icon(
                imageVector = if (confirming) Icons.Rounded.Check else icon,
                contentDescription = null,
                modifier = Modifier.size(if (primary) 19.dp else 16.dp),
                tint = foreground,
            )
        }
        Box(
            modifier = Modifier
                .align(Alignment.BottomCenter)
                .offset(y = 18.dp)
                .clip(RoundedCornerShape(999.dp))
                .background(colors.surface.copy(alpha = 0.92f))
                .border(0.75.dp, colors.border, RoundedCornerShape(999.dp))
                .padding(horizontal = 8.dp, vertical = 3.dp),
        ) {
            Text(
                title,
                fontSize = 10.5.sp,
                fontWeight = FontWeight.SemiBold,
                color = if (active || confirming) colors.text else colors.textMuted,
                maxLines = 1,
            )
        }
    }
}

@Composable
private fun ChatEmptyState(
    model: NuiViewModel,
    bottomPadding: Dp = 0.dp,
) {
    val colors = LocalNuiColors.current
    val hour = remember {
        java.util.Calendar.getInstance().get(java.util.Calendar.HOUR_OF_DAY)
    }
    val late = hour < 5 || hour >= 21
    val heading = when {
        hour in 5..11 -> stringResource(R.string.nui_good_morning)
        hour in 12..16 -> stringResource(R.string.nui_good_afternoon)
        hour in 17..20 -> stringResource(R.string.nui_good_evening)
        else -> ""
    }
    val subtitle = when {
        hour in 5..11 -> stringResource(R.string.nui_what_can_i_help_you_with_today)
        hour in 12..16 -> stringResource(R.string.nui_whats_on_your_mind)
        hour in 17..20 -> stringResource(R.string.nui_what_can_i_help_you_with)
        else -> stringResource(R.string.nui_im_here_whenever_you_need_me)
    }
    val name = model.account?.user?.name?.trim()?.takeIf { it.isNotEmpty() }
        ?: model.account?.label?.trim()?.takeIf { it.isNotEmpty() }
    val firstName = name?.substringBefore(' ') ?: stringResource(R.string.nui_there)
    val greeting = if (late) {
        stringResource(R.string.nui_greeting_late_named, firstName)
    } else {
        stringResource(R.string.nui_greeting_named, heading, firstName)
    }

    BoxWithConstraints(
        modifier = Modifier
            .fillMaxSize()
            .padding(bottom = bottomPadding),
    ) {
        Column(
            modifier = Modifier
                .fillMaxWidth()
                .heightIn(min = maxHeight)
                .verticalScroll(rememberScrollState())
                .padding(horizontal = 24.dp),
            horizontalAlignment = Alignment.CenterHorizontally,
            verticalArrangement = Arrangement.Center,
        ) {
            Image(
                painter = painterResource(R.drawable.splash_logo),
                contentDescription = null,
                modifier = Modifier.size(64.dp),
            )
            Spacer(Modifier.height(18.dp))
            Text(
                greeting,
                fontSize = 22.sp,
                fontWeight = FontWeight.Bold,
                letterSpacing = (-0.3).sp,
                color = colors.text,
                textAlign = TextAlign.Center,
            )
            Spacer(Modifier.height(4.dp))
            Text(
                subtitle,
                fontSize = 14.sp,
                color = colors.textMuted,
                textAlign = TextAlign.Center,
            )
        }
    }
}

@Composable
private fun GatewayDecisionDialog(
    decision: HermesGatewayPendingDecision,
    onResolve: (Boolean, String) -> Unit,
) {
    var answer by remember(decision.id) { mutableStateOf("") }
    androidx.compose.material3.AlertDialog(
        onDismissRequest = {},
        title = { Text(stringResource(R.string.nui_gateway_title, decision.displayName)) },
        text = {
            Column {
                Text(decision.prompt)
                if (decision.kind == "clarify" || decision.kind == "sudo" || decision.kind == "secret") {
                    Spacer(Modifier.height(8.dp))
                    androidx.compose.material3.OutlinedTextField(
                        value = answer,
                        onValueChange = { answer = it },
                        label = {
                            Text(
                                when (decision.kind) {
                                    "sudo" -> "Password"
                                    "secret" -> "Secret"
                                    else -> "Answer"
                                },
                            )
                        },
                        singleLine = true,
                    )
                }
            }
        },
        confirmButton = {
            TextButton(
                onClick = { onResolve(true, answer) },
                enabled = decision.kind in setOf("approval", "mcp-setup") ||
                    answer.isNotBlank(),
            ) {
                Text(
                    if (decision.kind in setOf("approval", "mcp-setup")) "Approve" else "Submit",
                )
            }
        },
        dismissButton = {
            if (decision.kind in setOf("approval", "mcp-setup")) {
                TextButton(onClick = { onResolve(false, "") }) { Text(stringResource(R.string.nui_deny)) }
            }
        },
    )
}

@Composable
private fun voiceAdapterLabel(adapter: StandardVoiceAdapter): String = when (adapter) {
    StandardVoiceAdapter.AUTO -> stringResource(R.string.nui_voice_automatic)
    StandardVoiceAdapter.DEVICE -> stringResource(R.string.nui_voice_device)
    StandardVoiceAdapter.SERVER -> stringResource(R.string.nui_voice_server)
}

@Composable
private fun handsFreeLabel(status: StandardVoiceStatus): String = when (status) {
    StandardVoiceStatus.Off -> stringResource(R.string.nui_hands_free_off)
    StandardVoiceStatus.Starting -> stringResource(R.string.nui_starting_hands_free)
    StandardVoiceStatus.Listening -> stringResource(R.string.nui_listening)
    StandardVoiceStatus.Thinking -> stringResource(R.string.nui_thinking)
    StandardVoiceStatus.Speaking -> stringResource(R.string.nui_speaking)
    StandardVoiceStatus.Paused -> stringResource(R.string.nui_paused_resume)
    StandardVoiceStatus.WaitingForDecision -> stringResource(R.string.nui_waiting_decision)
    is StandardVoiceStatus.Failed -> status.message
}

@Composable
private fun ComposerAttachmentChip(
    attachment: ChatAttachment,
    onRemove: () -> Unit,
) {
    val colors = LocalNuiColors.current
    if (attachment.isImage) {
        val thumbnail = rememberAttachmentThumbnail(attachment, maxEdge = 240)
        Box(
            modifier = Modifier
                .size(96.dp)
                .clip(RoundedCornerShape(14.dp)),
        ) {
            if (thumbnail != null) {
                Image(
                    bitmap = thumbnail,
                    contentDescription = attachment.name,
                    contentScale = ContentScale.Crop,
                    modifier = Modifier.fillMaxSize(),
                )
            } else {
                Box(
                    modifier = Modifier
                        .fillMaxSize()
                        .background(colors.text.copy(alpha = 0.08f)),
                    contentAlignment = Alignment.Center,
                ) {
                    Icon(
                        Icons.Rounded.Photo,
                        contentDescription = null,
                        modifier = Modifier.size(22.dp),
                        tint = colors.textMuted,
                    )
                }
            }
            Box(
                modifier = Modifier
                    .align(Alignment.TopEnd)
                    .padding(4.dp)
                    .size(20.dp)
                    .background(Color.Black.copy(alpha = 0.55f), CircleShape)
                    .nuiPointer().clickable(role = Role.Button, onClick = onRemove)
                    .semantics {
                        contentDescription = "Remove ${attachment.name}"
                    },
                contentAlignment = Alignment.Center,
            ) {
                Icon(
                    Icons.Rounded.Close,
                    contentDescription = null,
                    modifier = Modifier.size(12.dp),
                    tint = Color.White,
                )
            }
        }
        return
    }

    Row(
        modifier = Modifier
            .clip(RoundedCornerShape(NuiRadius.pill))
            .background(colors.text.copy(alpha = 0.06f))
            .padding(start = 6.dp, end = 4.dp),
        verticalAlignment = Alignment.CenterVertically,
    ) {
        Icon(
            Icons.Rounded.Description,
            contentDescription = null,
            modifier = Modifier.size(14.dp),
            tint = colors.textMuted,
        )
        Spacer(Modifier.width(6.dp))
        Text(
            attachment.name,
            fontSize = 12.sp,
            color = colors.text,
            maxLines = 1,
            overflow = TextOverflow.Ellipsis,
            modifier = Modifier.widthIn(max = 150.dp),
        )
        IconButton(
            onClick = onRemove,
            modifier = Modifier.size(48.dp),
        ) {
            Icon(
                Icons.Rounded.Close,
                contentDescription = stringResource(
                    R.string.nui_remove_attachment,
                    attachment.name,
                ),
                modifier = Modifier.size(14.dp),
                tint = colors.textMuted,
            )
        }
    }
}
