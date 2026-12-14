package com.morphdev.OpenNativeUI

import androidx.activity.compose.BackHandler
import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.PaddingValues
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.widthIn
import androidx.compose.foundation.layout.imePadding
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.text.KeyboardOptions
import androidx.compose.foundation.verticalScroll
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.rounded.Close
import androidx.compose.material3.AlertDialog
import androidx.compose.material3.DatePicker
import androidx.compose.material3.DatePickerDialog
import androidx.compose.material3.DropdownMenu
import androidx.compose.material3.DropdownMenuItem
import androidx.compose.material3.ExperimentalMaterial3Api
import androidx.compose.material3.Icon
import androidx.compose.material3.IconButton
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.OutlinedButton
import androidx.compose.material3.OutlinedTextField
import androidx.compose.material3.Scaffold
import androidx.compose.material3.Surface
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.material3.TimePicker
import androidx.compose.material3.TopAppBar
import androidx.compose.material3.rememberDatePickerState
import androidx.compose.material3.rememberTimePickerState
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Modifier
import androidx.compose.ui.Alignment
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.text.input.KeyboardType
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import androidx.compose.ui.window.Dialog
import androidx.compose.ui.window.DialogProperties
import com.morphdev.OpenNativeUI.core.backends.openwebui.Automation
import com.morphdev.OpenNativeUI.core.backends.openwebui.AutomationFrequency
import com.morphdev.OpenNativeUI.core.backends.openwebui.AutomationSchedule
import com.morphdev.OpenNativeUI.core.backends.openwebui.AutomationScheduleState
import com.morphdev.OpenNativeUI.core.backends.openwebui.AutomationTarget
import com.morphdev.OpenNativeUI.ui.LocalNuiColors
import java.text.SimpleDateFormat
import java.util.Date
import java.util.Locale
import java.util.TimeZone

@OptIn(ExperimentalMaterial3Api::class)
@Composable
fun AutomationEditDialog(model: NuiViewModel, onDismiss: () -> Unit) {
    val colors = LocalNuiColors.current
    val target = model.automationEditorTarget
    var name by remember(target?.id) { mutableStateOf(target?.name ?: "") }
    var prompt by remember(target?.id) { mutableStateOf(target?.data?.prompt ?: "") }
    var modelId by remember(target?.id) {
        mutableStateOf(target?.data?.modelId ?: model.selectedModel?.id ?: "")
    }
    var schedule by remember(target?.id) {
        mutableStateOf(
            target
                ?.data
                ?.rrule
                ?.takeIf { it.isNotBlank() }
                ?.let(AutomationSchedule::parse)
                ?: AutomationSchedule.defaultState()
        )
    }
    var timeText by remember(target?.id) {
        mutableStateOf(String.format(Locale.US, "%02d:%02d", schedule.hour, schedule.minute))
    }
    var minuteText by remember(target?.id) { mutableStateOf(schedule.minute.toString()) }
    var intervalText by remember(target?.id) { mutableStateOf(schedule.interval.toString()) }
    var monthDayText by remember(target?.id) { mutableStateOf(schedule.monthDay.toString()) }
    var folderId by remember(target?.id) { mutableStateOf(target?.folderId) }
    var destination by remember(target?.id) {
        mutableStateOf(if (target?.data?.target?.type == "channel") "channel" else "chat")
    }
    var channelId by remember(target?.id) {
        mutableStateOf(target?.data?.target?.channelId ?: "")
    }
    var modelMenu by remember { mutableStateOf(false) }
    var folderMenu by remember { mutableStateOf(false) }
    var channelMenu by remember { mutableStateOf(false) }
    var frequencyMenu by remember { mutableStateOf(false) }
    var onceDatePickerOpen by remember { mutableStateOf(false) }
    var onceTimePickerOpen by remember { mutableStateOf(false) }
    var scheduleTimePickerOpen by remember { mutableStateOf(false) }
    var saving by remember { mutableStateOf(false) }
    var saveError by remember { mutableStateOf<String?>(null) }

    BackHandler(onBack = { if (!saving) onDismiss() })

    val timeValue = parseClock(timeText)
    val minuteValue = minuteText.toIntOrNull()?.takeIf { it in 0..59 }
    val intervalValue = intervalText.toIntOrNull()?.takeIf { it in 1..999 } ?: 1
    val monthDayValue = monthDayText.toIntOrNull()?.takeIf { it in 1..31 } ?: 1
    val scheduleReady = when (schedule.frequency) {
        AutomationFrequency.ONCE ->
            AutomationSchedule.isValidDate(schedule.onceDate) &&
                AutomationSchedule.isValidTime(schedule.onceTime) &&
                AutomationSchedule.isFutureOnce(schedule.onceDate, schedule.onceTime)
        AutomationFrequency.HOURLY -> minuteValue != null
        AutomationFrequency.DAILY,
        AutomationFrequency.WEEKLY,
        AutomationFrequency.MONTHLY,
        -> timeValue != null
        AutomationFrequency.CUSTOM -> schedule.customRrule.isNotBlank()
    }

    val saveFailedMessage = stringResource(R.string.nui_automation_save_failed)
    val canSave = !saving &&
        name.isNotBlank() &&
        prompt.isNotBlank() &&
        modelId.isNotBlank() &&
        scheduleReady &&
        (destination == "chat" || channelId.isNotBlank())

    val saveAutomation: () -> Unit = {
        if (!saving && canSave) {
            val resolvedTarget = if (destination == "channel") {
                AutomationTarget(type = "channel", channelId = channelId)
            } else {
                AutomationTarget(type = "chat")
            }
            val resolved = AutomationScheduleState(
                frequency = schedule.frequency,
                interval = intervalValue,
                hour = timeValue?.first ?: schedule.hour,
                minute = when (schedule.frequency) {
                    AutomationFrequency.HOURLY -> minuteValue ?: schedule.minute
                    else -> timeValue?.second ?: schedule.minute
                },
                weekdays = schedule.weekdays,
                monthDay = monthDayValue,
                onceDate = schedule.onceDate,
                onceTime = schedule.onceTime,
                customRrule = schedule.customRrule,
            )
            val rrule = AutomationSchedule.build(resolved)
            saving = true
            saveError = null
            val complete: (Boolean) -> Unit = { success ->
                saving = false
                if (success) {
                    onDismiss()
                } else {
                    saveError = model.error ?: saveFailedMessage
                }
            }
            if (target == null) {
                model.createAutomation(
                    name = name,
                    prompt = prompt,
                    rrule = rrule,
                    modelId = modelId,
                    folderId = if (destination == "chat") folderId else null,
                    target = resolvedTarget,
                    onComplete = complete,
                )
            } else {
                model.updateAutomation(
                    id = target.id,
                    name = name,
                    prompt = prompt,
                    rrule = rrule,
                    modelId = modelId,
                    folderId = if (destination == "chat") folderId else null,
                    target = resolvedTarget,
                    onComplete = complete,
                )
            }
        }
    }

    Dialog(
        onDismissRequest = { if (!saving) onDismiss() },
        properties = DialogProperties(
            usePlatformDefaultWidth = false,
            decorFitsSystemWindows = false,
        ),
    ) {
        Surface(
            modifier = Modifier.fillMaxSize(),
            color = MaterialTheme.colorScheme.background,
        ) {
            Scaffold(
                topBar = {
                    TopAppBar(
                        title = {
                            Text(stringResource(if (target == null) R.string.nui_new_automation else R.string.nui_edit_automation))
                        },
                        navigationIcon = {
                            IconButton(
                                onClick = { if (!saving) onDismiss() },
                                enabled = !saving,
                            ) {
                                Icon(
                                    Icons.Rounded.Close,
                                    contentDescription = stringResource(R.string.nui_cancel),
                                )
                            }
                        },
                        actions = {
                            TextButton(
                                onClick = saveAutomation,
                                enabled = canSave,
                            ) {
                                Text(stringResource(if (saving) R.string.nui_saving else R.string.nui_save))
                            }
                        },
                    )
                },
            ) { padding ->
                androidx.compose.foundation.layout.Box(
                    modifier = Modifier
                        .fillMaxSize()
                        .padding(padding),
                    contentAlignment = androidx.compose.ui.Alignment.TopCenter,
                ) {
                    Column(
                        modifier = Modifier
                            .widthIn(max = 760.dp)
                            .fillMaxWidth()
                            .verticalScroll(rememberScrollState())
                            .imePadding()
                            .padding(horizontal = 16.dp, vertical = 8.dp),
                        verticalArrangement = Arrangement.spacedBy(8.dp),
                    ) {
                saveError?.let {
                    Text(it, color = colors.danger, fontSize = 13.sp)
                }
                OutlinedTextField(
                    value = name,
                    onValueChange = { name = it },
                    label = { Text(stringResource(R.string.nui_name)) },
                    singleLine = true,
                    modifier = Modifier.fillMaxWidth(),
                )
                OutlinedTextField(
                    value = prompt,
                    onValueChange = { prompt = it },
                    label = { Text(stringResource(R.string.nui_prompt)) },
                    minLines = 3,
                    maxLines = 6,
                    modifier = Modifier.fillMaxWidth(),
                )
                Row(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                    TextButton(onClick = { modelMenu = true }) {
                        Text(stringResource(R.string.nui_model_value, model.models.firstOrNull { it.id == modelId }?.name ?: stringResource(R.string.nui_select)))
                    }
                    DropdownMenu(expanded = modelMenu, onDismissRequest = { modelMenu = false }) {
                        model.models.forEach { chatModel ->
                            DropdownMenuItem(
                                text = { Text(chatModel.name) },
                                onClick = {
                                    modelId = chatModel.id
                                    modelMenu = false
                                },
                            )
                        }
                    }
                }

                Text("Schedule", fontSize = 13.sp, color = colors.textMuted)
                TextButton(
                    onClick = { frequencyMenu = true },
                    modifier = Modifier.testTag("automation.frequency"),
                ) { Text(stringResource(R.string.nui_repeat_value, schedule.frequency.label)) }
                DropdownMenu(expanded = frequencyMenu, onDismissRequest = { frequencyMenu = false }) {
                    AutomationFrequency.entries.forEach { option ->
                        DropdownMenuItem(
                            text = { Text(option.label) },
                            onClick = {
                                val updated = schedule.copy(frequency = option)
                                schedule = if (
                                    option == AutomationFrequency.WEEKLY &&
                                    updated.weekdays.isEmpty()
                                ) {
                                    updated.copy(weekdays = listOf("MO"))
                                } else {
                                    updated
                                }
                                frequencyMenu = false
                            },
                        )
                    }
                }

                when (schedule.frequency) {
                    AutomationFrequency.ONCE -> {
                        Row(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                            OutlinedButton(
                                onClick = { onceDatePickerOpen = true },
                                modifier = Modifier
                                    .weight(1f)
                                    .testTag("automation.once.date"),
                            ) {
                                Text(
                                    if (schedule.onceDate.isBlank()) "Pick date" else schedule.onceDate,
                                )
                            }
                            OutlinedButton(
                                onClick = { onceTimePickerOpen = true },
                                modifier = Modifier
                                    .weight(1f)
                                    .testTag("automation.once.time"),
                            ) {
                                Text(schedule.onceTime.ifBlank { "Pick time" })
                            }
                        }
                    }

                    AutomationFrequency.HOURLY -> {
                        OutlinedTextField(
                            value = minuteText,
                            onValueChange = { minuteText = it.filter(Char::isDigit).take(2) },
                            label = { Text(stringResource(R.string.nui_minute_range)) },
                            singleLine = true,
                            keyboardOptions = KeyboardOptions(keyboardType = KeyboardType.Number),
                            modifier = Modifier.fillMaxWidth(),
                        )
                    }

                    AutomationFrequency.DAILY -> {
                        timeButton(
                            value = timeText,
                            onClick = { scheduleTimePickerOpen = true },
                        )
                    }

                    AutomationFrequency.WEEKLY -> {
                        timeButton(
                            value = timeText,
                            onClick = { scheduleTimePickerOpen = true },
                        )
                        weekdayChips(
                            selected = schedule.weekdays,
                            accent = colors.accent,
                            muted = colors.textMuted,
                            onToggle = { code ->
                                schedule = schedule.copy(
                                    weekdays = if (code in schedule.weekdays) {
                                        schedule.weekdays - code
                                    } else {
                                        schedule.weekdays + code
                                    },
                                )
                            },
                        )
                    }

                    AutomationFrequency.MONTHLY -> {
                        Row(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                            OutlinedTextField(
                                value = monthDayText,
                                onValueChange = { monthDayText = it.filter(Char::isDigit).take(2) },
                                label = { Text(stringResource(R.string.nui_day_of_month)) },
                                singleLine = true,
                                keyboardOptions = KeyboardOptions(keyboardType = KeyboardType.Number),
                                modifier = Modifier.weight(1f),
                            )
                            OutlinedButton(
                                onClick = { scheduleTimePickerOpen = true },
                                modifier = Modifier
                                    .weight(1f)
                                    .align(Alignment.CenterVertically),
                                contentPadding = PaddingValues(horizontal = 12.dp, vertical = 10.dp),
                            ) {
                                Text(stringResource(R.string.nui_time_value, timeText))
                            }
                        }
                    }

                    AutomationFrequency.CUSTOM -> {
                        OutlinedTextField(
                            value = schedule.customRrule,
                            onValueChange = { schedule = schedule.copy(customRrule = it) },
                            label = { Text(stringResource(R.string.nui_rrule)) },
                            minLines = 3,
                            maxLines = 5,
                            modifier = Modifier
                                .fillMaxWidth()
                                .testTag("automation.rrule"),
                        )
                    }
                }

                if (schedule.frequency != AutomationFrequency.ONCE &&
                    schedule.frequency != AutomationFrequency.CUSTOM
                ) {
                    OutlinedTextField(
                        value = intervalText,
                        onValueChange = { intervalText = it.filter(Char::isDigit).take(3) },
                        label = { Text(stringResource(R.string.nui_repeat_every_n)) },
                        singleLine = true,
                        keyboardOptions = KeyboardOptions(keyboardType = KeyboardType.Number),
                        modifier = Modifier.fillMaxWidth(),
                    )
                }

                val preview = AutomationScheduleState(
                    frequency = schedule.frequency,
                    interval = intervalValue,
                    hour = timeValue?.first ?: schedule.hour,
                    minute = when (schedule.frequency) {
                        AutomationFrequency.HOURLY -> minuteValue ?: schedule.minute
                        else -> timeValue?.second ?: schedule.minute
                    },
                    weekdays = schedule.weekdays,
                    monthDay = monthDayValue,
                    onceDate = schedule.onceDate,
                    onceTime = schedule.onceTime,
                    customRrule = schedule.customRrule,
                )
                Text(
                    AutomationSchedule.summary(AutomationSchedule.build(preview)),
                    fontSize = 12.sp,
                    color = colors.textMuted,
                )

                Row(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                    TextButton(onClick = { destination = "chat" }) {
                        Text(
                            "New Chat",
                            color = if (destination == "chat") colors.accent else colors.textMuted,
                        )
                    }
                    TextButton(onClick = { destination = "channel" }) {
                        Text(
                            "Channel",
                            color = if (destination == "channel") colors.accent else colors.textMuted,
                        )
                    }
                }
                if (destination == "chat") {
                    TextButton(onClick = { folderMenu = true }) {
                        Text(
                            "Folder: ${model.folders.firstOrNull { it.id == folderId }?.name ?: "None"}",
                        )
                    }
                    DropdownMenu(expanded = folderMenu, onDismissRequest = { folderMenu = false }) {
                        DropdownMenuItem(
                            text = { Text(stringResource(R.string.nui_no_folder)) },
                            onClick = {
                                folderId = null
                                folderMenu = false
                            },
                        )
                        model.folders.forEach { folder ->
                            DropdownMenuItem(
                                text = { Text(folder.name) },
                                onClick = {
                                    folderId = folder.id
                                    folderMenu = false
                                },
                            )
                        }
                    }
                } else {
                    TextButton(onClick = { channelMenu = true }) {
                        Text(
                            "Channel: ${model.channels.firstOrNull { it.id == channelId }?.name ?: "Select"}",
                        )
                    }
                    DropdownMenu(expanded = channelMenu, onDismissRequest = { channelMenu = false }) {
                        model.channels.forEach { channel ->
                            DropdownMenuItem(
                                text = { Text(channel.name) },
                                onClick = {
                                    channelId = channel.id
                                    channelMenu = false
                                },
                            )
                        }
                    }
                    }
                }
            }
        }
    }
}

    if (onceDatePickerOpen) {
        val pickerState = rememberDatePickerState(
            initialSelectedDateMillis = parseDateMillis(schedule.onceDate),
        )
        DatePickerDialog(
            onDismissRequest = { onceDatePickerOpen = false },
            confirmButton = {
                TextButton(
                    onClick = {
                        pickerState.selectedDateMillis?.let { selected ->
                            schedule = schedule.copy(onceDate = formatDateMillis(selected))
                        }
                        onceDatePickerOpen = false
                    },
                ) { Text(stringResource(R.string.nui_ok)) }
            },
            dismissButton = {
                TextButton(onClick = { onceDatePickerOpen = false }) { Text("Cancel") }
            },
        ) {
            DatePicker(state = pickerState)
        }
    }

    if (onceTimePickerOpen) {
        val parsed = parseClock(schedule.onceTime) ?: (9 to 0)
        val timeState = rememberTimePickerState(
            initialHour = parsed.first,
            initialMinute = parsed.second,
            is24Hour = false,
        )
        AlertDialog(
            onDismissRequest = { onceTimePickerOpen = false },
            confirmButton = {
                TextButton(
                    onClick = {
                        schedule = schedule.copy(
                            onceTime = formatClock(timeState.hour, timeState.minute),
                        )
                        onceTimePickerOpen = false
                    },
                ) { Text(stringResource(R.string.nui_ok)) }
            },
            dismissButton = {
                TextButton(onClick = { onceTimePickerOpen = false }) { Text("Cancel") }
            },
            text = { TimePicker(state = timeState) },
        )
    }

    if (scheduleTimePickerOpen) {
        val parsed = parseClock(timeText) ?: (schedule.hour to schedule.minute)
        val timeState = rememberTimePickerState(
            initialHour = parsed.first,
            initialMinute = parsed.second,
            is24Hour = false,
        )
        AlertDialog(
            onDismissRequest = { scheduleTimePickerOpen = false },
            confirmButton = {
                TextButton(
                    onClick = {
                        timeText = formatClock(timeState.hour, timeState.minute)
                        schedule = schedule.copy(
                            hour = timeState.hour,
                            minute = timeState.minute,
                        )
                        scheduleTimePickerOpen = false
                    },
                ) { Text(stringResource(R.string.nui_ok)) }
            },
            dismissButton = {
                TextButton(onClick = { scheduleTimePickerOpen = false }) { Text("Cancel") }
            },
            text = { TimePicker(state = timeState) },
        )
    }
}

@Composable
private fun timeButton(
    value: String,
    onClick: () -> Unit,
) {
    OutlinedButton(
        onClick = onClick,
        contentPadding = PaddingValues(horizontal = 12.dp, vertical = 10.dp),
        modifier = Modifier.testTag("automation.time"),
    ) {
        Text(if (value.isBlank()) "Pick time" else "Time: $value")
    }
}

private fun parseDateMillis(text: String): Long? {
    val formatter = SimpleDateFormat("yyyy-MM-dd", Locale.US).apply {
        timeZone = TimeZone.getTimeZone("UTC")
        isLenient = false
    }
    return runCatching { formatter.parse(text)?.time }.getOrNull()
}

private fun formatDateMillis(millis: Long): String {
    val formatter = SimpleDateFormat("yyyy-MM-dd", Locale.US).apply {
        timeZone = TimeZone.getTimeZone("UTC")
    }
    return formatter.format(Date(millis))
}

private fun formatClock(hour: Int, minute: Int): String =
    String.format(Locale.US, "%02d:%02d", hour, minute)

@Composable
private fun weekdayChips(
    selected: List<String>,
    accent: Color,
    muted: Color,
    onToggle: (String) -> Unit,
) {
    Row(
        modifier = Modifier.fillMaxWidth(),
        horizontalArrangement = Arrangement.spacedBy(4.dp),
    ) {
        AutomationSchedule.weekdayCodes.forEach { code ->
            val isSelected = code in selected
            Text(
                AutomationSchedule.weekdayLabel(code),
                modifier = Modifier
                    .weight(1f)
                    .clip(RoundedCornerShape(50))
                    .background(if (isSelected) accent else muted.copy(alpha = 0.12f))
                    .clickable { onToggle(code) }
                    .padding(vertical = 6.dp)
                    .testTag("automation.weekday.$code"),
                color = if (isSelected) Color.White else muted,
                fontSize = 10.sp,
                textAlign = TextAlign.Center,
            )
        }
    }
}

private fun parseClock(text: String): Pair<Int, Int>? {
    val match = Regex("^([01]?\\d|2[0-3]):([0-5]\\d)$").find(text.trim()) ?: return null
    return match.groupValues[1].toInt() to match.groupValues[2].toInt()
}
