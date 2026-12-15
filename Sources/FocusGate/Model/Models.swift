import Foundation
import CryptoKit

// MARK: - Decoding helper (tolerant to missing keys, so newer versions can add fields)

extension KeyedDecodingContainer {
    func value<T: Decodable>(_ key: Key, default fallback: T) -> T {
        (try? decodeIfPresent(T.self, forKey: key)) ?? fallback
    }
}

// MARK: - Enums

enum RuleMode: String, Codable, CaseIterable, Identifiable {
    case fullBlock
    case limit

    var id: String { rawValue }

    var title: String {
        switch self {
        case .fullBlock: "Vollständig blockieren"
        case .limit: "Zeitlimit"
        }
    }
}

enum UnlockMode: String, Codable, CaseIterable, Identifiable {
    case preset
    case custom
    case both

    var id: String { rawValue }

    var title: String {
        switch self {
        case .preset: "Vorgegebene Zeiten"
        case .custom: "Selbst festlegen"
        case .both: "Beides"
        }
    }
}

enum Weekdays {
    /// Calendar weekday numbers (1 = Sunday) in German display order (Monday first).
    static let ordered = [2, 3, 4, 5, 6, 7, 1]
    static let all: Set<Int> = [1, 2, 3, 4, 5, 6, 7]

    static func short(_ day: Int) -> String {
        ["So", "Mo", "Di", "Mi", "Do", "Fr", "Sa"][(day - 1 + 7) % 7]
    }
}

// MARK: - Time window (schedule entry)

struct TimeWindow: Codable, Hashable, Identifiable {
    var id = UUID()
    var weekdays: Set<Int> = [2, 3, 4, 5, 6]
    var startMinute: Int = 9 * 60
    var endMinute: Int = 17 * 60
    var allDay = false

    init() {}

    enum CodingKeys: String, CodingKey { case id, weekdays, startMinute, endMinute, allDay }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = c.value(.id, default: UUID())
        weekdays = c.value(.weekdays, default: [2, 3, 4, 5, 6])
        startMinute = c.value(.startMinute, default: 9 * 60)
        endMinute = c.value(.endMinute, default: 17 * 60)
        allDay = c.value(.allDay, default: false)
    }

    func contains(_ date: Date, calendar: Calendar = .current) -> Bool {
        let comps = calendar.dateComponents([.weekday, .hour, .minute], from: date)
        guard let weekday = comps.weekday, let hour = comps.hour, let minute = comps.minute else { return false }
        let m = hour * 60 + minute
        if allDay || startMinute == endMinute {
            return weekdays.contains(weekday)
        }
        if startMinute < endMinute {
            return weekdays.contains(weekday) && m >= startMinute && m < endMinute
        }
        // Over midnight, e.g. 22:00 – 06:00
        let previous = weekday == 1 ? 7 : weekday - 1
        return (weekdays.contains(weekday) && m >= startMinute) || (weekdays.contains(previous) && m < endMinute)
    }

    var summary: String {
        let days: String
        if weekdays == Weekdays.all {
            days = "Täglich"
        } else if weekdays == [2, 3, 4, 5, 6] {
            days = "Mo–Fr"
        } else if weekdays == [1, 7] {
            days = "Wochenende"
        } else {
            days = Weekdays.ordered.filter { weekdays.contains($0) }.map(Weekdays.short).joined(separator: ", ")
        }
        if allDay || startMinute == endMinute { return "\(days), ganztägig" }
        return "\(days), \(Fmt.clock(startMinute))–\(Fmt.clock(endMinute))"
    }
}

// MARK: - Limit configuration

struct LimitConfig: Codable, Hashable {
    var unlockMode: UnlockMode = .preset
    var presetMinutes: [Int] = [5, 10, 15]
    var maxCustomMinutes: Int = 30
    var cooldownMinutes: Int = 180
    var maxUnlocksPerDay: Int = 0 // 0 = unlimited
    var pauseSeconds: Int = 10

    init() {}

    enum CodingKeys: String, CodingKey {
        case unlockMode, presetMinutes, maxCustomMinutes, cooldownMinutes, maxUnlocksPerDay, pauseSeconds
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        unlockMode = c.value(.unlockMode, default: .preset)
        presetMinutes = c.value(.presetMinutes, default: [5, 10, 15])
        maxCustomMinutes = c.value(.maxCustomMinutes, default: 30)
        cooldownMinutes = c.value(.cooldownMinutes, default: 180)
        maxUnlocksPerDay = c.value(.maxUnlocksPerDay, default: 0)
        pauseSeconds = c.value(.pauseSeconds, default: 10)
    }

    var allowsPreset: Bool { unlockMode != .custom }
    var allowsCustom: Bool { unlockMode != .preset }

    func isValid(minutes: Int) -> Bool {
        guard minutes >= 1 else { return false }
        if allowsPreset && presetMinutes.contains(minutes) { return true }
        if allowsCustom && minutes <= maxCustomMinutes { return true }
        return false
    }
}

// MARK: - Lock

enum LockKind: String, Codable, CaseIterable, Identifiable {
    case password
    case timer
    case date
    case delay

    var id: String { rawValue }

    var title: String {
        switch self {
        case .password: "Passwort"
        case .timer: "Timer"
        case .date: "Zeitpunkt"
        case .delay: "Wartezeit"
        }
    }

    var explanation: String {
        switch self {
        case .password:
            "Nur mit Passwort entsperrbar. Tipp: Lass eine andere Person das Passwort festlegen."
        case .timer:
            "Gesperrt für eine feste Dauer ab jetzt. Danach wird die Sperre automatisch aufgehoben."
        case .date:
            "Gesperrt bis zu einem festen Zeitpunkt in der Zukunft. Stärkste Variante – es gibt keinen Weg, früher zu entsperren."
        case .delay:
            "Zum Entsperren läuft ein Countdown – aber nur, solange FocusGate im Vordergrund ist und du nichts anderes machst. Wechselst du die App oder das Fenster, beginnt der Countdown von vorne."
        }
    }
}

struct LockConfig: Codable, Hashable {
    var kind: LockKind
    var passwordHash: String?
    var salt: String?
    var until: Date?
    var delayMinutes: Int?
    var unlockRequestedAt: Date?
    /// Delay locks: the countdown only runs while FocusGate is frontmost and restarts otherwise.
    var requiresAttention = true
    var createdAt: Date

    init(kind: LockKind, createdAt: Date) {
        self.kind = kind
        self.createdAt = createdAt
    }

    enum CodingKeys: String, CodingKey { case kind, passwordHash, salt, until, delayMinutes, unlockRequestedAt, requiresAttention, createdAt }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        kind = try c.decode(LockKind.self, forKey: .kind)
        passwordHash = c.value(.passwordHash, default: nil)
        salt = c.value(.salt, default: nil)
        until = c.value(.until, default: nil)
        delayMinutes = c.value(.delayMinutes, default: nil)
        unlockRequestedAt = c.value(.unlockRequestedAt, default: nil)
        requiresAttention = c.value(.requiresAttention, default: true)
        createdAt = c.value(.createdAt, default: Date())
    }

    static func password(_ password: String, now: Date) -> LockConfig {
        var lock = LockConfig(kind: .password, createdAt: now)
        let salt = UUID().uuidString
        lock.salt = salt
        lock.passwordHash = hash(password, salt: salt)
        return lock
    }

    static func timer(seconds: TimeInterval, now: Date) -> LockConfig {
        var lock = LockConfig(kind: .timer, createdAt: now)
        lock.until = now.addingTimeInterval(seconds)
        return lock
    }

    static func date(_ date: Date, now: Date) -> LockConfig {
        var lock = LockConfig(kind: .date, createdAt: now)
        lock.until = date
        return lock
    }

    static func delay(minutes: Int, now: Date) -> LockConfig {
        var lock = LockConfig(kind: .delay, createdAt: now)
        lock.delayMinutes = minutes
        return lock
    }

    static func hash(_ password: String, salt: String) -> String {
        SHA256.hash(data: Data((salt + "|" + password).utf8)).map { String(format: "%02x", $0) }.joined()
    }

    func verify(password: String) -> Bool {
        guard kind == .password, let salt, let passwordHash else { return false }
        return LockConfig.hash(password, salt: salt) == passwordHash
    }

    /// Point in time at which a delayed unlock becomes effective.
    var delayedUnlockAt: Date? {
        guard kind == .delay, let requested = unlockRequestedAt else { return nil }
        return requested.addingTimeInterval(TimeInterval((delayMinutes ?? 0) * 60))
    }

    func isActive(at now: Date) -> Bool {
        switch kind {
        case .password:
            return true
        case .timer, .date:
            guard let until else { return false }
            return now < until
        case .delay:
            if requiresAttention { return true } // released only by AppStore after an attended countdown
            guard let unlockAt = delayedUnlockAt else { return true }
            return now < unlockAt
        }
    }

    func statusText(at now: Date) -> String {
        switch kind {
        case .password:
            return "Gesperrt mit Passwort"
        case .timer, .date:
            guard let until else { return "Gesperrt" }
            return "Gesperrt bis \(Fmt.dateTime(until)) (noch \(Fmt.longDuration(until.timeIntervalSince(now))))"
        case .delay:
            if let unlockAt = delayedUnlockAt {
                return "Entsperrung angefordert – wirksam in \(Fmt.countdown(unlockAt.timeIntervalSince(now)))"
            }
            return "Gesperrt (Entsperren dauert \(Fmt.minutes(delayMinutes ?? 0))\(requiresAttention ? " im Vordergrund" : ""))"
        }
    }
}

// MARK: - Rule

struct BlockRule: Codable, Hashable, Identifiable {
    var id = UUID()
    var name: String
    var domains: [String]
    var isEnabled = true
    var mode: RuleMode = .fullBlock
    var useSchedule = false
    var schedule: [TimeWindow] = []
    var limit = LimitConfig()
    var lock: LockConfig?

    init(name: String, domains: [String], mode: RuleMode = .fullBlock) {
        self.name = name
        self.domains = domains
        self.mode = mode
    }

    enum CodingKeys: String, CodingKey { case id, name, domains, isEnabled, mode, useSchedule, schedule, limit, lock }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = c.value(.id, default: UUID())
        name = c.value(.name, default: "Blocker")
        domains = c.value(.domains, default: [])
        isEnabled = c.value(.isEnabled, default: true)
        mode = c.value(.mode, default: .fullBlock)
        useSchedule = c.value(.useSchedule, default: false)
        schedule = c.value(.schedule, default: [])
        limit = c.value(.limit, default: LimitConfig())
        lock = c.value(.lock, default: nil)
    }

    func isScheduleActive(at date: Date) -> Bool {
        guard useSchedule else { return true }
        return schedule.contains { $0.contains(date) }
    }

    func isLocked(at date: Date) -> Bool {
        lock?.isActive(at: date) ?? false
    }

    /// Candidate instants at which the schedule state may change.
    private func boundaries(after now: Date) -> [Date] {
        let cal = Calendar.current
        let today = cal.startOfDay(for: now)
        var result: [Date] = []
        for offset in 0...8 {
            guard let day = cal.date(byAdding: .day, value: offset, to: today) else { continue }
            result.append(day)
            for window in schedule {
                for m in [window.startMinute, window.endMinute] {
                    if let t = cal.date(byAdding: .minute, value: m, to: day) { result.append(t) }
                }
            }
        }
        return result.filter { $0 > now }.sorted()
    }

    /// When the currently active schedule ends (nil = never / no schedule).
    func nextScheduleEnd(after now: Date) -> Date? {
        guard useSchedule, isScheduleActive(at: now) else { return nil }
        return boundaries(after: now).first { !isScheduleActive(at: $0) }
    }

    /// When the schedule becomes active next (nil = not within the next week).
    func nextScheduleStart(after now: Date) -> Date? {
        guard useSchedule, !isScheduleActive(at: now) else { return nil }
        return boundaries(after: now).first { isScheduleActive(at: $0) }
    }
}

// MARK: - Settings

struct AppSettings: Codable, Hashable {
    var showInDock = false
    var launchAtLogin = true
    var strictMode = false
    var appLock: LockConfig?
    var excludedBundleIDs: [String] = AppSettings.defaultExclusions
    var onboardingDone = false

    static let defaultExclusions = [
        "com.johnste.finicky",
        "com.sindresorhus.Velja",
        "com.choosyosx.Choosy",
        "com.browserosaurus",
        "net.kassett.Browserosaurus",
    ]

    init() {}

    enum CodingKeys: String, CodingKey { case showInDock, launchAtLogin, strictMode, appLock, excludedBundleIDs, onboardingDone }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        showInDock = c.value(.showInDock, default: false)
        launchAtLogin = c.value(.launchAtLogin, default: true)
        strictMode = c.value(.strictMode, default: false)
        appLock = c.value(.appLock, default: nil)
        excludedBundleIDs = c.value(.excludedBundleIDs, default: AppSettings.defaultExclusions)
        onboardingDone = c.value(.onboardingDone, default: false)
    }
}

// MARK: - Runtime state per rule

struct RuleState: Codable, Hashable {
    var unlockedUntil: Date?
    var cooldownUntil: Date?
    var unlocksToday = 0
    var attemptsToday = 0
    var dayKey = ""
    var warned = false

    init() {}

    enum CodingKeys: String, CodingKey { case unlockedUntil, cooldownUntil, unlocksToday, attemptsToday, dayKey, warned }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        unlockedUntil = c.value(.unlockedUntil, default: nil)
        cooldownUntil = c.value(.cooldownUntil, default: nil)
        unlocksToday = c.value(.unlocksToday, default: 0)
        attemptsToday = c.value(.attemptsToday, default: 0)
        dayKey = c.value(.dayKey, default: "")
        warned = c.value(.warned, default: false)
    }
}

struct ConfigData: Codable {
    var rules: [BlockRule]
    var settings: AppSettings

    init(rules: [BlockRule], settings: AppSettings) {
        self.rules = rules
        self.settings = settings
    }

    enum CodingKeys: String, CodingKey { case rules, settings }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        rules = c.value(.rules, default: [])
        settings = c.value(.settings, default: AppSettings())
    }
}

struct StateData: Codable {
    var states: [String: RuleState] = [:]
}

// MARK: - Presets

struct SitePreset: Identifiable {
    let name: String
    let domains: [String]
    var id: String { name }

    static let all: [SitePreset] = [
        SitePreset(name: "YouTube", domains: ["youtube.com", "youtu.be", "youtube-nocookie.com"]),
        SitePreset(name: "Instagram", domains: ["instagram.com"]),
        SitePreset(name: "TikTok", domains: ["tiktok.com"]),
        SitePreset(name: "Facebook", domains: ["facebook.com", "fb.com", "messenger.com"]),
        SitePreset(name: "X / Twitter", domains: ["x.com", "twitter.com"]),
        SitePreset(name: "Reddit", domains: ["reddit.com", "redd.it"]),
        SitePreset(name: "Twitch", domains: ["twitch.tv"]),
        SitePreset(name: "Netflix", domains: ["netflix.com"]),
        SitePreset(name: "Snapchat", domains: ["snapchat.com"]),
        SitePreset(name: "Pinterest", domains: ["pinterest.com", "pinterest.de"]),
        SitePreset(name: "LinkedIn", domains: ["linkedin.com"]),
        SitePreset(name: "Social Media (alles)", domains: [
            "youtube.com", "youtu.be", "instagram.com", "tiktok.com", "facebook.com",
            "x.com", "twitter.com", "reddit.com", "snapchat.com", "threads.net", "bsky.app",
        ]),
    ]
}

// MARK: - Formatting

enum Fmt {
    static func clock(_ minuteOfDay: Int) -> String {
        let m = ((minuteOfDay % 1440) + 1440) % 1440
        return String(format: "%02d:%02d", m / 60, m % 60)
    }

    static func countdown(_ seconds: TimeInterval) -> String {
        let s = max(0, Int(seconds.rounded(.up)))
        let h = s / 3600, m = (s % 3600) / 60, sec = s % 60
        if h > 0 { return String(format: "%d:%02d:%02d", h, m, sec) }
        return String(format: "%d:%02d", m, sec)
    }

    static func longDuration(_ seconds: TimeInterval) -> String {
        let total = max(0, Int(seconds.rounded(.up)))
        let d = total / 86400, h = (total % 86400) / 3600, m = (total % 3600) / 60
        if d > 0 { return "\(d) T \(h) Std" }
        if h > 0 { return "\(h) Std \(m) Min" }
        if m > 0 { return "\(m) Min" }
        return "\(total) Sek"
    }

    static func minutes(_ m: Int) -> String {
        if m >= 60 {
            return m % 60 == 0 ? "\(m / 60) Std" : "\(m / 60) Std \(m % 60) Min"
        }
        return "\(m) Min"
    }

    private static let dateTimeFormatter: DateFormatter = {
        let f = DateFormatter()
        f.locale = Locale(identifier: "de_DE")
        f.dateFormat = "EE dd.MM.yyyy, HH:mm"
        return f
    }()

    private static let weekdayTimeFormatter: DateFormatter = {
        let f = DateFormatter()
        f.locale = Locale(identifier: "de_DE")
        f.dateFormat = "EE HH:mm"
        return f
    }()

    private static let timeFormatter: DateFormatter = {
        let f = DateFormatter()
        f.locale = Locale(identifier: "de_DE")
        f.dateFormat = "HH:mm"
        return f
    }()

    static func dateTime(_ d: Date) -> String { dateTimeFormatter.string(from: d) }

    /// "16:30" if today, otherwise "Mo 16:30"
    static func smart(_ d: Date, now: Date) -> String {
        if Calendar.current.isDate(d, inSameDayAs: now) { return "heute " + timeFormatter.string(from: d) }
        return weekdayTimeFormatter.string(from: d)
    }

    static func dayKey(_ d: Date) -> String {
        let c = Calendar.current.dateComponents([.year, .month, .day], from: d)
        return String(format: "%04d-%02d-%02d", c.year ?? 0, c.month ?? 0, c.day ?? 0)
    }
}
