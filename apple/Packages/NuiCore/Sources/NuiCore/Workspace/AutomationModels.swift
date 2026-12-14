import Foundation

public struct AutomationTarget: Codable, Sendable, Equatable {
    public var type: String
    public var channelID: String?

    public init(type: String = "chat", channelID: String? = nil) {
        self.type = type
        self.channelID = channelID
    }

    private enum CodingKeys: String, CodingKey {
        case type
        case channelID = "channel_id"
    }
}

public struct AutomationData: Codable, Sendable, Equatable {
    public var prompt: String
    public var modelID: String
    public var rrule: String
    public var target: AutomationTarget?
    public var extra: JSONObject

    public init(
        prompt: String,
        modelID: String,
        rrule: String,
        target: AutomationTarget? = nil
    ) {
        self.prompt = prompt
        self.modelID = modelID
        self.rrule = rrule
        self.target = target
        extra = [:]
    }

    private enum CodingKeys: String, CodingKey {
        case prompt, rrule, target
        case modelID = "model_id"
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        prompt = try container.decodeIfPresent(String.self, forKey: .prompt) ?? ""
        modelID = try container.decodeIfPresent(String.self, forKey: .modelID) ?? ""
        rrule = try container.decodeIfPresent(String.self, forKey: .rrule) ?? ""
        target = try container.decodeIfPresent(AutomationTarget.self, forKey: .target)
        let all = try decoder.container(keyedBy: AnyCodingKey.self)
        let known: Set<String> = ["prompt", "model_id", "rrule", "target"]
        var raw: JSONObject = [:]
        for key in all.allKeys where !known.contains(key.stringValue) {
            raw[key.stringValue] = try all.decode(JSONValue.self, forKey: key)
        }
        extra = raw
    }

    public func encode(to encoder: Encoder) throws {
        var dynamic = encoder.container(keyedBy: AnyCodingKey.self)
        for (key, value) in extra {
            try dynamic.encode(value, forKey: AnyCodingKey(key))
        }
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(prompt, forKey: .prompt)
        try container.encode(modelID, forKey: .modelID)
        try container.encode(rrule, forKey: .rrule)
        try container.encodeIfPresent(target, forKey: .target)
    }
}

public struct AutomationRun: Codable, Identifiable, Sendable, Equatable {
    public var id: String
    public var automationID: String
    public var chatID: String?
    public var status: String
    public var error: String?
    public var createdAt: Int64

    public init(
        id: String,
        automationID: String,
        chatID: String? = nil,
        status: String,
        error: String? = nil,
        createdAt: Int64
    ) {
        self.id = id
        self.automationID = automationID
        self.chatID = chatID
        self.status = status
        self.error = error
        self.createdAt = createdAt
    }

    private enum CodingKeys: String, CodingKey {
        case id, status, error
        case automationID = "automation_id"
        case chatID = "chat_id"
        case createdAt = "created_at"
    }
}

public struct Automation: Codable, Identifiable, Sendable, Equatable {
    public var id: String
    public var userID: String?
    public var folderID: String?
    public var name: String
    public var data: AutomationData
    public var isActive: Bool
    public var lastRunAt: Int64?
    public var nextRunAt: Int64?
    public var createdAt: Int64
    public var updatedAt: Int64
    public var lastRun: AutomationRun?
    public var nextRuns: [Int64]?

    public init(
        id: String,
        userID: String? = nil,
        folderID: String? = nil,
        name: String,
        data: AutomationData,
        isActive: Bool = true,
        lastRunAt: Int64? = nil,
        nextRunAt: Int64? = nil,
        createdAt: Int64 = 0,
        updatedAt: Int64 = 0,
        lastRun: AutomationRun? = nil,
        nextRuns: [Int64]? = nil
    ) {
        self.id = id
        self.userID = userID
        self.folderID = folderID
        self.name = name
        self.data = data
        self.isActive = isActive
        self.lastRunAt = lastRunAt
        self.nextRunAt = nextRunAt
        self.createdAt = createdAt
        self.updatedAt = updatedAt
        self.lastRun = lastRun
        self.nextRuns = nextRuns
    }

    private enum CodingKeys: String, CodingKey {
        case id, name, data
        case userID = "user_id"
        case folderID = "folder_id"
        case isActive = "is_active"
        case lastRunAt = "last_run_at"
        case nextRunAt = "next_run_at"
        case createdAt = "created_at"
        case updatedAt = "updated_at"
        case lastRun = "last_run"
        case nextRuns = "next_runs"
    }
}

public struct AutomationListResponse: Codable, Sendable, Equatable {
    public var items: [Automation]
    public var total: Int
}

public enum AutomationSchedule {
    /// RFC 5545 weekday codes in display order.
    public static let weekdayCodes = ["MO", "TU", "WE", "TH", "FR", "SA", "SU"]

    public enum Frequency: String, CaseIterable, Sendable {
        case once
        case hourly
        case daily
        case weekly
        case monthly
        case custom

        public var label: String {
            switch self {
            case .once: "Once"
            case .hourly: "Hourly"
            case .daily: "Daily"
            case .weekly: "Weekly"
            case .monthly: "Monthly"
            case .custom: "Custom RRULE"
            }
        }
    }

    /// Editable representation of the RRULE subset the web editor authors.
    public struct State: Equatable, Sendable {
        public var frequency: Frequency
        public var interval: Int
        public var hour: Int
        public var minute: Int
        public var weekdays: [String]
        public var monthDay: Int
        public var once: Date
        public var customRrule: String

        public init(
            frequency: Frequency = .daily,
            interval: Int = 1,
            hour: Int = 9,
            minute: Int = 0,
            weekdays: [String] = [],
            monthDay: Int = 1,
            once: Date = Date().addingTimeInterval(300),
            customRrule: String = ""
        ) {
            self.frequency = frequency
            self.interval = max(1, interval)
            self.hour = min(23, max(0, hour))
            self.minute = min(59, max(0, minute))
            self.weekdays = weekdays.filter { AutomationSchedule.weekdayCodes.contains($0) }
            self.monthDay = min(31, max(1, monthDay))
            self.once = once
            self.customRrule = customRrule
        }

        /// Parse an existing RRULE into editor state. Unknown rules become
        /// `.custom` so the raw text is preserved.
        public init(rrule: String, now: Date = Date()) {
            self.init(once: now.addingTimeInterval(300))
            let rule = rrule.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !rule.isEmpty else { return }

            let parts = AutomationSchedule.parts(rule)
            if AutomationSchedule.isOneShot(rule) {
                frequency = .once
                if let date = AutomationSchedule.parseStart(rule) { once = date }
                return
            }

            let freq = (parts["FREQ"] ?? "").uppercased()
            guard let frequency = AutomationSchedule.Frequency(rawValue: freq.lowercased()),
                  frequency != .once,
                  frequency != .custom
            else {
                self.frequency = .custom
                customRrule = rule
                return
            }
            self.frequency = frequency
            interval = min(999, max(1, Int(parts["INTERVAL"] ?? "") ?? 1))
            hour = min(23, max(0, Int(parts["BYHOUR"] ?? "") ?? 9))
            minute = min(59, max(0, Int(parts["BYMINUTE"] ?? "") ?? 0))
            if let byDay = parts["BYDAY"] {
                weekdays = byDay
                    .split(separator: ",")
                    .map(String.init)
                    .filter { AutomationSchedule.weekdayCodes.contains($0) }
            }
            monthDay = min(31, max(1, Int(parts["BYMONTHDAY"] ?? "") ?? 1))
            if frequency == .custom {
                customRrule = rule
            }
        }
    }

    public static func state(for rrule: String) -> State {
        State(rrule: rrule)
    }

    public static func rrule(for state: State) -> String {
        switch state.frequency {
        case .custom:
            return state.customRrule.trimmingCharacters(in: .whitespacesAndNewlines)

        case .once:
            let components = Calendar.current.dateComponents(
                [.year, .month, .day, .hour, .minute],
                from: state.once
            )
            let date = String(
                format: "%04d%02d%02d",
                components.year ?? 1970,
                components.month ?? 1,
                components.day ?? 1
            )
            let time = String(
                format: "%02d%02d00",
                components.hour ?? 0,
                components.minute ?? 0
            )
            return "DTSTART:\(date)T\(time)\nRRULE:FREQ=DAILY;COUNT=1"

        default:
            var parts = ["FREQ=\(state.frequency.rawValue.uppercased())"]
            if state.interval > 1 {
                parts.append("INTERVAL=\(state.interval)")
            }
            if state.frequency == .weekly, !state.weekdays.isEmpty {
                let ordered = weekdayCodes.filter { state.weekdays.contains($0) }
                parts.append("BYDAY=\(ordered.joined(separator: ","))")
            }
            if state.frequency == .monthly {
                parts.append("BYMONTHDAY=\(state.monthDay)")
            }
            if state.frequency == .daily
                || state.frequency == .weekly
                || state.frequency == .monthly {
                parts.append("BYHOUR=\(state.hour)")
            }
            parts.append("BYMINUTE=\(state.minute)")
            return "RRULE:\(parts.joined(separator: ";"))"
        }
    }

    public static func daily(hour: Int = 9, minute: Int = 0) -> String {
        "RRULE:FREQ=DAILY;BYHOUR=\(hour);BYMINUTE=\(minute)"
    }

    public static func hourly(minute: Int = 0) -> String {
        "RRULE:FREQ=HOURLY;BYMINUTE=\(minute)"
    }

    public static func weekly(days: [String] = ["MO"], hour: Int = 9, minute: Int = 0) -> String {
        "RRULE:FREQ=WEEKLY;BYDAY=\(days.joined(separator: ","));BYHOUR=\(hour);BYMINUTE=\(minute)"
    }

    public static func monthly(day: Int = 1, hour: Int = 9, minute: Int = 0) -> String {
        "RRULE:FREQ=MONTHLY;BYMONTHDAY=\(day);BYHOUR=\(hour);BYMINUTE=\(minute)"
    }

    public static func summary(_ rrule: String) -> String {
        let rule = rrule.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !rule.isEmpty else { return "Not scheduled" }

        if isOneShot(rule) {
            guard let date = parseStart(rule) else { return "Once" }
            let day = date.formatted(.dateTime.month(.abbreviated).day())
            return "Once · \(day) at \(timeLabel(hour: hour(of: date), minute: minute(of: date)))"
        }

        let parts = parts(rule)
        let frequency = (parts["FREQ"] ?? "").uppercased()
        let interval = min(999, max(1, Int(parts["INTERVAL"] ?? "") ?? 1))
        let hour = Int(parts["BYHOUR"] ?? "")
        let minute = Int(parts["BYMINUTE"] ?? "") ?? 0
        let time = hour.map { timeLabel(hour: $0, minute: minute) }
        let suffix = time.map { " at \($0)" } ?? ""

        switch frequency {
        case "HOURLY":
            return interval > 1 ? "Every \(interval) hours" : "Hourly"
        case "MINUTELY":
            return interval > 1 ? "Every \(interval) minutes" : "Every minute"
        case "SECONDLY":
            return interval > 1 ? "Every \(interval) seconds" : "Every second"
        case "DAILY":
            return interval > 1 ? "Every \(interval) days\(suffix)" : "Daily\(suffix)"
        case "WEEKLY":
            let labels = (parts["BYDAY"] ?? "")
                .split(separator: ",")
                .map { weekdayLabel(String($0)) }
                .filter { !$0.isEmpty }
            if labels.isEmpty {
                return interval > 1 ? "Every \(interval) weeks\(suffix)" : "Weekly\(suffix)"
            }
            return "\(labels.joined(separator: ", "))\(suffix)"
        case "MONTHLY":
            let day = parts["BYMONTHDAY"] ?? "1"
            let prefix = interval > 1 ? "Every \(interval) months on day \(day)" : "Monthly on day \(day)"
            return "\(prefix)\(suffix)"
        default:
            return rule
        }
    }

    public static func weekdayLabel(_ code: String) -> String {
        switch code.uppercased() {
        case "MO": "Mon"
        case "TU": "Tue"
        case "WE": "Wed"
        case "TH": "Thu"
        case "FR": "Fri"
        case "SA": "Sat"
        case "SU": "Sun"
        default: ""
        }
    }

    private static func timeLabel(hour: Int, minute: Int) -> String {
        let components = DateComponents(hour: hour, minute: minute)
        guard let date = Calendar.current.date(from: components) else {
            return String(format: "%02d:%02d", hour, minute)
        }
        return date.formatted(date: .omitted, time: .shortened)
    }

    private static func hour(of date: Date) -> Int {
        Calendar.current.component(.hour, from: date)
    }

    private static func minute(of date: Date) -> Int {
        Calendar.current.component(.minute, from: date)
    }

    private static func parts(_ rrule: String) -> [String: String] {
        let normalized = rrule.replacingOccurrences(of: "\n", with: ";")
        let body: String
        if let marker = normalized.range(of: "RRULE:", options: [.caseInsensitive]) {
            body = String(normalized[marker.upperBound...])
        } else {
            body = normalized
        }
        var result: [String: String] = [:]
        for part in body.split(separator: ";") {
            let pieces = part.split(separator: "=", maxSplits: 1)
            guard pieces.count == 2 else { continue }
            let key = pieces[0]
                .trimmingCharacters(in: .whitespaces)
                .uppercased()
            let value = String(pieces[1])
                .trimmingCharacters(in: .whitespaces)
            result[key] = value
        }
        return result
    }

    private static func isOneShot(_ rrule: String) -> Bool {
        rrule.range(of: #"COUNT=1(?!\d)"#, options: .regularExpression) != nil
    }

    /// Parse the `DTSTART:YYYYMMDDTHHMMSS` prefix of a one-shot rule in the
    /// device's current time zone.
    private static func parseStart(_ rrule: String) -> Date? {
        guard let marker = rrule.range(of: "DTSTART:", options: [.caseInsensitive]) else {
            return nil
        }
        let value = rrule[marker.upperBound...]
            .prefix { !$0.isWhitespace && $0 != ";" }
        guard value.count >= 15 else { return nil }
        let digits = Array(value)
        func number(_ range: Range<Int>) -> Int? {
            Int(String(digits[range.lowerBound..<range.upperBound]))
        }
        guard let year = number(0..<4),
              let month = number(4..<6),
              let day = number(6..<8),
              let hour = number(9..<11),
              let minute = number(11..<13)
        else { return nil }
        var components = DateComponents()
        components.year = year
        components.month = month
        components.day = day
        components.hour = hour
        components.minute = minute
        return Calendar.current.date(from: components)
    }
}
