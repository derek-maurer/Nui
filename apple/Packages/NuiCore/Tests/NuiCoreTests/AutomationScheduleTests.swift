import Foundation
import Testing
@testable import NuiCore

@Suite("Automation schedules")
struct AutomationScheduleTests {
    @Test func buildsDailyState() {
        let state = AutomationSchedule.State(
            frequency: .daily,
            interval: 1,
            hour: 14,
            minute: 30
        )
        #expect(
            AutomationSchedule.rrule(for: state)
                == "RRULE:FREQ=DAILY;BYHOUR=14;BYMINUTE=30"
        )
    }

    @Test func buildsWeeklyDaysInDisplayOrder() {
        let state = AutomationSchedule.State(
            frequency: .weekly,
            hour: 9,
            minute: 0,
            weekdays: ["WE", "MO"]
        )
        #expect(
            AutomationSchedule.rrule(for: state)
                == "RRULE:FREQ=WEEKLY;BYDAY=MO,WE;BYHOUR=9;BYMINUTE=0"
        )
    }

    @Test func buildsMonthlyDay() {
        let state = AutomationSchedule.State(
            frequency: .monthly,
            hour: 8,
            minute: 15,
            monthDay: 12
        )
        #expect(
            AutomationSchedule.rrule(for: state)
                == "RRULE:FREQ=MONTHLY;BYMONTHDAY=12;BYHOUR=8;BYMINUTE=15"
        )
    }

    @Test func roundTripsOneShot() throws {
        let calendar = Calendar.current
        let once = try #require(
            calendar.date(from: DateComponents(
                year: 2027,
                month: 2,
                day: 3,
                hour: 16,
                minute: 45
            ))
        )
        let rule = AutomationSchedule.rrule(
            for: AutomationSchedule.State(frequency: .once, once: once)
        )
        #expect(rule.hasPrefix("DTSTART:20270203T164500"))
        #expect(rule.contains("RRULE:FREQ=DAILY;COUNT=1"))

        let parsed = AutomationSchedule.State(rrule: rule)
        #expect(parsed.frequency == .once)
        let components = calendar.dateComponents(
            [.year, .month, .day, .hour, .minute],
            from: parsed.once
        )
        #expect(components.year == 2027)
        #expect(components.month == 2)
        #expect(components.day == 3)
        #expect(components.hour == 16)
        #expect(components.minute == 45)
    }

    @Test func parsesExistingRule() {
        let state = AutomationSchedule.State(
            rrule: "RRULE:FREQ=WEEKLY;INTERVAL=2;BYDAY=TU,TH;BYHOUR=7;BYMINUTE=5"
        )
        #expect(state.frequency == .weekly)
        #expect(state.interval == 2)
        #expect(state.hour == 7)
        #expect(state.minute == 5)
        #expect(state.weekdays == ["TU", "TH"])
    }

    @Test func unknownRuleIsPreservedAsCustom() {
        let raw = "RRULE:FREQ=YEARLY;BYMONTH=6"
        let state = AutomationSchedule.State(rrule: raw)
        #expect(state.frequency == .custom)
        #expect(state.customRrule == raw)
        #expect(AutomationSchedule.rrule(for: state) == raw)
    }

    @Test func summaryUsesReadableSchedule() {
        #expect(
            AutomationSchedule.summary("RRULE:FREQ=DAILY;BYHOUR=9;BYMINUTE=0")
                .hasPrefix("Daily at")
        )
        #expect(
            AutomationSchedule.summary(
                "RRULE:FREQ=WEEKLY;BYDAY=MO,WE;BYHOUR=9;BYMINUTE=0"
            )
                .hasPrefix("Mon, Wed at")
        )
        #expect(
            AutomationSchedule.summary(
                "RRULE:FREQ=MONTHLY;BYMONTHDAY=5;BYHOUR=9;BYMINUTE=0"
            )
                .hasPrefix("Monthly on day 5")
        )
        #expect(AutomationSchedule.summary("") == "Not scheduled")
    }
}
