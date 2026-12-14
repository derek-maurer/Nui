package com.morphdev.OpenNativeUI.core.backends.openwebui

import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test

class AutomationScheduleTest {
    @Test
    fun buildsDailyState() {
        val rule = AutomationSchedule.build(
            AutomationScheduleState(
                frequency = AutomationFrequency.DAILY,
                hour = 14,
                minute = 30,
            ),
        )
        assertEquals("RRULE:FREQ=DAILY;BYHOUR=14;BYMINUTE=30", rule)
    }

    @Test
    fun buildsWeeklyDaysInDisplayOrder() {
        val rule = AutomationSchedule.build(
            AutomationScheduleState(
                frequency = AutomationFrequency.WEEKLY,
                weekdays = listOf("WE", "MO"),
            ),
        )
        assertEquals("RRULE:FREQ=WEEKLY;BYDAY=MO,WE;BYHOUR=9;BYMINUTE=0", rule)
    }

    @Test
    fun roundTripsOneShot() {
        val rule = AutomationSchedule.build(
            AutomationScheduleState(
                frequency = AutomationFrequency.ONCE,
                onceDate = "2027-02-03",
                onceTime = "16:45",
            ),
        )
        assertTrue(rule.startsWith("DTSTART:20270203T164500"))
        assertTrue(rule.contains("RRULE:FREQ=DAILY;COUNT=1"))

        val parsed = AutomationSchedule.parse(rule)
        assertEquals(AutomationFrequency.ONCE, parsed.frequency)
        assertEquals("2027-02-03", parsed.onceDate)
        assertEquals("16:45", parsed.onceTime)
    }

    @Test
    fun parsesExistingRule() {
        val state = AutomationSchedule.parse(
            "RRULE:FREQ=WEEKLY;INTERVAL=2;BYDAY=TU,TH;BYHOUR=7;BYMINUTE=5",
        )
        assertEquals(AutomationFrequency.WEEKLY, state.frequency)
        assertEquals(2, state.interval)
        assertEquals(7, state.hour)
        assertEquals(5, state.minute)
        assertEquals(listOf("TU", "TH"), state.weekdays)
    }

    @Test
    fun unknownRuleIsPreservedAsCustom() {
        val raw = "RRULE:FREQ=YEARLY;BYMONTH=6"
        val state = AutomationSchedule.parse(raw)
        assertEquals(AutomationFrequency.CUSTOM, state.frequency)
        assertEquals(raw, state.customRrule)
        assertEquals(raw, AutomationSchedule.build(state))
    }

    @Test
    fun summaryUsesReadableSchedule() {
        assertTrue(
            AutomationSchedule.summary("RRULE:FREQ=DAILY;BYHOUR=9;BYMINUTE=0")
                .startsWith("Daily at"),
        )
        assertTrue(
            AutomationSchedule.summary("RRULE:FREQ=WEEKLY;BYDAY=MO,WE;BYHOUR=9;BYMINUTE=0")
                .startsWith("Mon, Wed at"),
        )
        assertTrue(
            AutomationSchedule.summary("RRULE:FREQ=MONTHLY;BYMONTHDAY=5;BYHOUR=9;BYMINUTE=0")
                .startsWith("Monthly on day 5"),
        )
        assertEquals("Not scheduled", AutomationSchedule.summary(""))
    }

    @Test
    fun oneShotValidationRequiresAFutureTime() {
        assertTrue(AutomationSchedule.isFutureOnce("2099-01-01", "12:00"))
        assertFalse(AutomationSchedule.isFutureOnce("2000-01-01", "12:00"))
        assertFalse(AutomationSchedule.isFutureOnce("not-a-date", "12:00"))
    }
}
