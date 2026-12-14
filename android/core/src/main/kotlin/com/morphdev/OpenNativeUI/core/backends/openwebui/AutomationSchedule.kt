package com.morphdev.OpenNativeUI.core.backends.openwebui

import java.text.SimpleDateFormat
import java.util.Calendar
import java.util.Date
import java.util.Locale

enum class AutomationFrequency(val label: String) {
    ONCE("Once"),
    HOURLY("Hourly"),
    DAILY("Daily"),
    WEEKLY("Weekly"),
    MONTHLY("Monthly"),
    CUSTOM("Custom RRULE"),
}

/**
 * Editable representation of the RRULE subset the web editor authors.
 *
 * One-shot schedules are encoded as `DTSTART:<date>T<time>00` followed by
 * `RRULE:FREQ=DAILY;COUNT=1`, matching the shared web clients.
 */
data class AutomationScheduleState(
    val frequency: AutomationFrequency = AutomationFrequency.DAILY,
    val interval: Int = 1,
    val hour: Int = 9,
    val minute: Int = 0,
    val weekdays: List<String> = emptyList(),
    val monthDay: Int = 1,
    val onceDate: String = "",
    val onceTime: String = "",
    val customRrule: String = "",
)

object AutomationSchedule {
    val weekdayCodes = listOf("MO", "TU", "WE", "TH", "FR", "SA", "SU")

    private val dateFormat: SimpleDateFormat
        get() = SimpleDateFormat("yyyy-MM-dd", Locale.US).apply { isLenient = false }
    private val timeFormat: SimpleDateFormat
        get() = SimpleDateFormat("HH:mm", Locale.US).apply { isLenient = false }

    fun weekdayLabel(code: String): String = when (code.uppercase(Locale.US)) {
        "MO" -> "Mon"
        "TU" -> "Tue"
        "WE" -> "Wed"
        "TH" -> "Thu"
        "FR" -> "Fri"
        "SA" -> "Sat"
        "SU" -> "Sun"
        else -> ""
    }

    fun defaultState(now: Date = Date()): AutomationScheduleState {
        val soon = Calendar.getInstance().apply {
            time = now
            add(Calendar.MINUTE, 5)
        }.time
        return AutomationScheduleState(
            onceDate = dateFormat.format(soon),
            onceTime = timeFormat.format(soon),
        )
    }

    fun parse(rrule: String): AutomationScheduleState {
        val base = defaultState()
        val rule = rrule.trim()
        if (rule.isEmpty()) return base

        if (isOneShot(rule)) {
            val match = Regex("DTSTART:(\\d{4})(\\d{2})(\\d{2})T(\\d{2})(\\d{2})")
                .find(rule)
            return if (match != null) {
                base.copy(
                    frequency = AutomationFrequency.ONCE,
                    onceDate = "${match.groupValues[1]}-${match.groupValues[2]}-${match.groupValues[3]}",
                    onceTime = "${match.groupValues[4]}:${match.groupValues[5]}",
                )
            } else {
                base.copy(frequency = AutomationFrequency.ONCE)
            }
        }

        val parts = parts(rule)
        val frequency = when (parts["FREQ"]?.uppercase(Locale.US)) {
            "HOURLY" -> AutomationFrequency.HOURLY
            "DAILY" -> AutomationFrequency.DAILY
            "WEEKLY" -> AutomationFrequency.WEEKLY
            "MONTHLY" -> AutomationFrequency.MONTHLY
            else -> AutomationFrequency.CUSTOM
        }
        if (frequency == AutomationFrequency.CUSTOM) {
            return base.copy(
                frequency = AutomationFrequency.CUSTOM,
                customRrule = rule,
            )
        }
        return base.copy(
            frequency = frequency,
            interval = (parts["INTERVAL"]?.toIntOrNull() ?: 1).coerceIn(1, 999),
            hour = (parts["BYHOUR"]?.toIntOrNull() ?: 9).coerceIn(0, 23),
            minute = (parts["BYMINUTE"]?.toIntOrNull() ?: 0).coerceIn(0, 59),
            weekdays = parts["BYDAY"]
                ?.uppercase(Locale.US)
                ?.split(",")
                ?.filter { it in weekdayCodes }
                ?: emptyList(),
            monthDay = (parts["BYMONTHDAY"]?.toIntOrNull() ?: 1).coerceIn(1, 31),
        )
    }

    fun build(state: AutomationScheduleState): String {
        if (state.frequency == AutomationFrequency.CUSTOM) {
            return state.customRrule.trim()
        }
        if (state.frequency == AutomationFrequency.ONCE) {
            val date = runCatching { dateFormat.parse(state.onceDate) }.getOrNull()
                ?: Date()
            val time = runCatching { timeFormat.parse(state.onceTime) }.getOrNull()
                ?: Date()
            val dateCalendar = Calendar.getInstance().apply { this.time = date }
            val timeCalendar = Calendar.getInstance().apply { this.time = time }
            val calendar = Calendar.getInstance().apply {
                set(Calendar.YEAR, dateCalendar.get(Calendar.YEAR))
                set(Calendar.MONTH, dateCalendar.get(Calendar.MONTH))
                set(Calendar.DAY_OF_MONTH, dateCalendar.get(Calendar.DAY_OF_MONTH))
                set(Calendar.HOUR_OF_DAY, timeCalendar.get(Calendar.HOUR_OF_DAY))
                set(Calendar.MINUTE, timeCalendar.get(Calendar.MINUTE))
                set(Calendar.SECOND, 0)
            }
            val formattedDate = dateFormat.format(calendar.time).replace("-", "")
            val formattedTime = timeFormat.format(calendar.time).replace(":", "")
            return "DTSTART:${formattedDate}T${formattedTime}00\nRRULE:FREQ=DAILY;COUNT=1"
        }

        val parts = mutableListOf("FREQ=${state.frequency.name}")
        if (state.interval > 1) parts += "INTERVAL=${state.interval}"
        if (state.frequency == AutomationFrequency.WEEKLY && state.weekdays.isNotEmpty()) {
            val ordered = weekdayCodes.filter { it in state.weekdays }
            parts += "BYDAY=${ordered.joinToString(",")}"
        }
        if (state.frequency == AutomationFrequency.MONTHLY) {
            parts += "BYMONTHDAY=${state.monthDay}"
        }
        if (state.frequency != AutomationFrequency.HOURLY) {
            parts += "BYHOUR=${state.hour}"
        }
        parts += "BYMINUTE=${state.minute}"
        return "RRULE:${parts.joinToString(";")}"
    }

    fun summary(rrule: String): String {
        val rule = rrule.trim()
        if (rule.isEmpty()) return "Not scheduled"

        if (isOneShot(rule)) {
            val match = Regex("DTSTART:(\\d{4})(\\d{2})(\\d{2})T(\\d{2})(\\d{2})")
                .find(rule)
            if (match == null) return "Once"
            val calendar = Calendar.getInstance().apply {
                set(
                    match.groupValues[1].toInt(),
                    match.groupValues[2].toInt() - 1,
                    match.groupValues[3].toInt(),
                    match.groupValues[4].toInt(),
                    match.groupValues[5].toInt(),
                    0,
                )
            }
            val day = SimpleDateFormat("MMM d", Locale.getDefault()).format(calendar.time)
            val time = SimpleDateFormat("h:mm a", Locale.getDefault()).format(calendar.time)
            return "Once · $day at $time"
        }

        val parts = parts(rule)
        val frequency = parts["FREQ"]?.uppercase(Locale.US) ?: return rule
        val interval = (parts["INTERVAL"]?.toIntOrNull() ?: 1).coerceIn(1, 999)
        val hour = parts["BYHOUR"]?.toIntOrNull()
        val minute = (parts["BYMINUTE"]?.toIntOrNull() ?: 0).coerceIn(0, 59)
        val time = hour?.let { formatTime(it, minute) }
        val suffix = if (time != null) " at $time" else ""

        return when (frequency) {
            "HOURLY" -> if (interval > 1) "Every $interval hours" else "Hourly"
            "MINUTELY" -> if (interval > 1) "Every $interval minutes" else "Every minute"
            "SECONDLY" -> if (interval > 1) "Every $interval seconds" else "Every second"
            "DAILY" -> if (interval > 1) "Every $interval days$suffix" else "Daily$suffix"
            "WEEKLY" -> {
                val days = parts["BYDAY"]
                    ?.split(",")
                    ?.map(::weekdayLabel)
                    ?.filter { it.isNotEmpty() }
                    .orEmpty()
                when {
                    days.isNotEmpty() -> "${days.joinToString(", ")}$suffix"
                    interval > 1 -> "Every $interval weeks$suffix"
                    else -> "Weekly$suffix"
                }
            }
            "MONTHLY" -> {
                val day = parts["BYMONTHDAY"] ?: "1"
                if (interval > 1) {
                    "Every $interval months on day $day$suffix"
                } else {
                    "Monthly on day $day$suffix"
                }
            }
            else -> rule
        }
    }

    fun isOneShot(rrule: String): Boolean =
        Regex("COUNT=1(?!\\d)").containsMatchIn(rrule)

    fun formatTime(hour: Int, minute: Int): String {
        val calendar = Calendar.getInstance().apply {
            set(Calendar.HOUR_OF_DAY, hour.coerceIn(0, 23))
            set(Calendar.MINUTE, minute.coerceIn(0, 59))
        }
        return SimpleDateFormat("h:mm a", Locale.getDefault()).format(calendar.time)
    }

    fun isValidDate(text: String): Boolean =
        runCatching { dateFormat.parse(text.trim()) }.getOrNull() != null

    fun isValidTime(text: String): Boolean =
        runCatching { timeFormat.parse(text.trim()) }.getOrNull() != null

    /** A ONCE schedule must fire in the future, matching the web editor. */
    fun isFutureOnce(dateText: String, timeText: String): Boolean {
        val date = runCatching { dateFormat.parse(dateText.trim()) }.getOrNull()
            ?: return false
        val time = runCatching { timeFormat.parse(timeText.trim()) }.getOrNull()
            ?: return false
        val dateCalendar = Calendar.getInstance().apply { this.time = date }
        val timeCalendar = Calendar.getInstance().apply { this.time = time }
        val combined = Calendar.getInstance().apply {
            set(Calendar.YEAR, dateCalendar.get(Calendar.YEAR))
            set(Calendar.MONTH, dateCalendar.get(Calendar.MONTH))
            set(Calendar.DAY_OF_MONTH, dateCalendar.get(Calendar.DAY_OF_MONTH))
            set(Calendar.HOUR_OF_DAY, timeCalendar.get(Calendar.HOUR_OF_DAY))
            set(Calendar.MINUTE, timeCalendar.get(Calendar.MINUTE))
            set(Calendar.SECOND, 0)
            set(Calendar.MILLISECOND, 0)
        }
        return combined.timeInMillis > System.currentTimeMillis()
    }

    private fun parts(rrule: String): Map<String, String> {
        val normalized = rrule.replace("\n", ";")
        val body = normalized.substringAfter("RRULE:", normalized)
        return body.split(";")
            .mapNotNull { part ->
                val pieces = part.split("=", limit = 2)
                if (pieces.size == 2) {
                    pieces[0].trim().uppercase(Locale.US) to pieces[1].trim()
                } else {
                    null
                }
            }
            .toMap()
    }
}
