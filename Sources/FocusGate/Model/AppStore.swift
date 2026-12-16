import Foundation
import AppKit
import Combine

enum StoreError: LocalizedError {
    case locked(String)
    case invalid(String)

    var errorDescription: String? {
        switch self {
        case .locked(let s), .invalid(let s): s
        }
    }
}

enum LimitStatus: Equatable {
    case unlocked(until: Date)
    case cooldown(until: Date)
    case exhausted
    case available(left: Int?)
}

enum RuleRuntime: Equatable {
    case disabled
    case scheduledOff(next: Date?)
    case blocked(until: Date?)
    case limit(LimitStatus)
}

enum LockOwner: Hashable {
    case rule(UUID)
    case app
}

/// A running "attended" unlock countdown. It only advances while FocusGate is in front.
struct AttendedCountdown: Equatable {
    var start: Date
    var lastBeat: Date
}

struct MonitorIssues: Equatable {
    var automationDenied: [String] = []
    var accessibilityMissing = false
    var terminatedApps: [String] = []
}

/// Central app state. Used from the main thread only.
final class AppStore: ObservableObject {
    static let shared = AppStore()

    @Published private(set) var rules: [BlockRule] = []
    @Published private(set) var settings = AppSettings()
    @Published private(set) var states: [UUID: RuleState] = [:]
    @Published private(set) var now = Date()
    @Published private(set) var tamperDetected = false
    @Published var monitorIssues = MonitorIssues()
    /// Running attended unlock countdowns (never persisted – a restart resets them).
    @Published private(set) var attended: [LockOwner: AttendedCountdown] = [:]
    /// Countdowns that were reset because FocusGate lost focus.
    @Published private(set) var attendedResets: Set<LockOwner> = []
    /// Locks that are temporarily open. In memory only, so a restart engages every lock again.
    @Published private(set) var openLocks: Set<LockOwner> = []
    private var lastAttendedReset: [LockOwner: Date] = [:]

    let decisions = DecisionBox()
    private let storage = SecureStorage()
    private var timer: Timer?
    private var tickCount = 0
    private var lastConfigData: Data?
    private var lastStateData: Data?

    /// Called whenever settings change (dock icon, launch agent …).
    var onSettingsChanged: ((AppSettings, AppSettings) -> Void)?

    private init() {
        now = TrustedClock.shared.now
        load()
        publishDecisions()
    }

    // MARK: Persistence

    private func load() {
        let decoder = JSONDecoder()
        switch storage.load(name: "config.json") {
        case .ok(let data):
            if let cfg = try? decoder.decode(ConfigData.self, from: data) { apply(cfg) }
            lastConfigData = data
        case .recovered(let data):
            if let cfg = try? decoder.decode(ConfigData.self, from: data) { apply(cfg) }
            tamperDetected = true
            storage.save(data, name: "config.json")
            lastConfigData = data
        case .corrupt:
            tamperDetected = true
        case .missing:
            break
        }
        switch storage.load(name: "state.json") {
        case .ok(let data), .recovered(let data):
            if let st = try? decoder.decode(StateData.self, from: data) {
                var map: [UUID: RuleState] = [:]
                for (k, v) in st.states { if let id = UUID(uuidString: k) { map[id] = v } }
                states = map
            }
        default:
            break
        }
    }

    private func apply(_ cfg: ConfigData) {
        rules = cfg.rules
        settings = cfg.settings
        for i in rules.indices where rules[i].lock?.isAttendedCountdown == true {
            rules[i].lock?.unlockRequestedAt = nil
        }
        if settings.appLock?.isAttendedCountdown == true {
            settings.appLock?.unlockRequestedAt = nil
        }
    }

    private func saveConfig() {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        guard let data = try? encoder.encode(ConfigData(rules: rules, settings: settings)) else { return }
        guard data != lastConfigData else { return }
        lastConfigData = data
        storage.save(data, name: "config.json")
    }

    private func saveState() {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        var map: [String: RuleState] = [:]
        for (k, v) in states { map[k.uuidString] = v }
        guard let data = try? encoder.encode(StateData(states: map)) else { return }
        guard data != lastStateData else { return }
        lastStateData = data
        storage.save(data, name: "state.json")
    }

    func saveNow() {
        saveConfig()
        saveState()
        TrustedClock.shared.persist()
    }

    /// Rewrites files that were deleted or edited while the app is running.
    private func verifyIntegrity() {
        if let cfg = lastConfigData, !storage.isIntact(name: "config.json", expected: cfg) {
            storage.save(cfg, name: "config.json")
            tamperDetected = true
        }
        if let st = lastStateData, !storage.isIntact(name: "state.json", expected: st) {
            storage.save(st, name: "state.json")
        }
    }

    func clearTamperWarning() { tamperDetected = false }

    // MARK: Lifecycle

    func start() {
        tick()
        let t = Timer(timeInterval: 1, repeats: true) { [weak self] _ in self?.tick() }
        RunLoop.main.add(t, forMode: .common)
        timer = t
    }

    private func publishDecisions() {
        decisions.set(DecisionSnapshot(rules: rules, states: states, settings: settings))
    }

    private func tick() {
        tickCount += 1
        now = TrustedClock.shared.now
        let today = Fmt.dayKey(now)
        var stateChanged = false
        _ = processAttendedCountdowns()

        for (id, var st) in states {
            var changed = false
            if st.dayKey != today {
                st.dayKey = today
                st.unlocksToday = 0
                st.attemptsToday = 0
                changed = true
            }
            if let until = st.unlockedUntil {
                if until <= now {
                    st.unlockedUntil = nil
                    st.warned = false
                    changed = true
                    if let rule = rule(id) {
                        Notifier.post("\(rule.name): Zeit abgelaufen",
                                      st.cooldownUntil.map { "Wieder verfügbar \(Fmt.smart($0, now: now))." } ?? "Die Seite ist wieder gesperrt.")
                    }
                } else if !st.warned && until.timeIntervalSince(now) <= 60 {
                    st.warned = true
                    changed = true
                    if let rule = rule(id) {
                        Notifier.post("\(rule.name): noch 1 Minute", "Danach wird die Seite wieder gesperrt.")
                    }
                }
            }
            if let cd = st.cooldownUntil, cd <= now {
                st.cooldownUntil = nil
                changed = true
            }
            if changed {
                states[id] = st
                stateChanged = true
            }
        }

        // Locks are never removed automatically. Once their condition is met they can be opened
        // temporarily (see `openLocks`); removing them for good is an explicit action.
        for owner in openLocks where lock(for: owner) == nil { openLocks.remove(owner) }

        if stateChanged { publishDecisions() }
        if stateChanged { saveState() }

        if tickCount % 10 == 0 { TrustedClock.shared.persist() }
        if tickCount % 30 == 0 { verifyIntegrity() }
        if tickCount % 1800 == 0 { TrustedClock.shared.syncWithNetwork() }
    }

    // MARK: Queries

    func rule(_ id: UUID) -> BlockRule? { rules.first { $0.id == id } }

    private func state(_ id: UUID) -> RuleState {
        var st = states[id] ?? RuleState()
        if st.dayKey != Fmt.dayKey(now) {
            st.unlocksToday = 0
            st.attemptsToday = 0
        }
        return st
    }

    func attemptsToday(_ id: UUID) -> Int { state(id).attemptsToday }
    func unlocksToday(_ id: UUID) -> Int { state(id).unlocksToday }

    func limitStatus(for rule: BlockRule, at time: Date? = nil) -> LimitStatus {
        let t = time ?? now
        let st = state(rule.id)
        if let u = st.unlockedUntil, u > t { return .unlocked(until: u) }
        if let c = st.cooldownUntil, c > t { return .cooldown(until: c) }
        let max = rule.limit.maxUnlocksPerDay
        if max > 0 && st.unlocksToday >= max { return .exhausted }
        return .available(left: max > 0 ? max - st.unlocksToday : nil)
    }

    func runtime(of rule: BlockRule) -> RuleRuntime {
        guard rule.isEnabled else { return .disabled }
        guard rule.isScheduleActive(at: now) else { return .scheduledOff(next: rule.nextScheduleStart(after: now)) }
        switch rule.mode {
        case .fullBlock: return .blocked(until: rule.nextScheduleEnd(after: now))
        case .limit: return .limit(limitStatus(for: rule))
        }
    }

    struct ActiveSession: Identifiable {
        let rule: BlockRule
        let until: Date
        var id: UUID { rule.id }
    }

    var activeSessions: [ActiveSession] {
        rules.compactMap { r in
            guard r.mode == .limit, let u = states[r.id]?.unlockedUntil, u > now else { return nil }
            return ActiveSession(rule: r, until: u)
        }
    }

    var hasActiveSession: Bool { !activeSessions.isEmpty }

    var isAppLocked: Bool { isLockEngaged(.app) }

    var lockedRules: [BlockRule] { rules.filter { $0.isEnabled && isRuleLocked($0) } }

    /// True if the rule has a lock that is not temporarily opened.
    func isRuleLocked(_ rule: BlockRule) -> Bool { isLockEngaged(.rule(rule.id)) }

    var isQuitBlocked: Bool { isAppLocked || !lockedRules.isEmpty }

    var quitBlockedReason: String {
        if isAppLocked, let lock = settings.appLock {
            return "App-Schutz aktiv – \(lock.statusText(at: now))."
        }
        if let r = lockedRules.first {
            return "Der Blocker „\(r.name)“ ist gesperrt. Solange ein Blocker gesperrt ist, kann FocusGate nicht beendet werden."
        }
        return ""
    }

    // MARK: Rules

    func addRule(_ rule: BlockRule) {
        rules.append(rule)
        configDidChange()
    }

    func updateRule(_ updated: BlockRule) throws {
        guard let i = rules.firstIndex(where: { $0.id == updated.id }) else { throw StoreError.invalid("Blocker nicht gefunden.") }
        if isRuleLocked(rules[i]) {
            throw StoreError.locked("Dieser Blocker ist gesperrt und kann nicht geändert werden.")
        }
        var r = updated
        r.lock = rules[i].lock
        try validate(r)
        rules[i] = r
        configDidChange()
    }

    private func validate(_ r: BlockRule) throws {
        if r.name.trimmingCharacters(in: .whitespaces).isEmpty { throw StoreError.invalid("Bitte einen Namen eingeben.") }
        if r.domains.isEmpty { throw StoreError.invalid("Bitte mindestens eine Webseite hinzufügen.") }
        if r.useSchedule && r.schedule.isEmpty {
            throw StoreError.invalid("Zeitplan ist aktiviert, aber es gibt kein Zeitfenster.")
        }
        if r.useSchedule && r.schedule.contains(where: { $0.weekdays.isEmpty }) {
            throw StoreError.invalid("Jedes Zeitfenster braucht mindestens einen Wochentag.")
        }
        if r.mode == .limit {
            if r.limit.allowsPreset && r.limit.presetMinutes.isEmpty {
                throw StoreError.invalid("Bitte mindestens eine vorgegebene Entsperrdauer angeben.")
            }
            if r.limit.allowsCustom && r.limit.maxCustomMinutes < 1 {
                throw StoreError.invalid("Die maximale Dauer muss mindestens 1 Minute sein.")
            }
        }
    }

    func deleteRule(_ id: UUID) throws {
        guard let r = rule(id) else { return }
        if isRuleLocked(r) { throw StoreError.locked("Dieser Blocker ist gesperrt und kann nicht gelöscht werden.") }
        rules.removeAll { $0.id == id }
        openLocks.remove(.rule(id))
        attended[.rule(id)] = nil
        states[id] = nil
        configDidChange()
        saveState()
    }

    func lockRule(_ id: UUID, with lock: LockConfig) throws {
        guard let i = rules.firstIndex(where: { $0.id == id }) else { return }
        if rules[i].lock != nil { throw StoreError.locked("Der Blocker ist bereits gesperrt.") }
        guard rules[i].isEnabled else { throw StoreError.invalid("Nur aktivierte Blocker können gesperrt werden.") }
        rules[i].lock = lock
        configDidChange()
    }

    func unlockRule(_ id: UUID, password: String) -> Bool {
        guard let lock = rule(id)?.lock, lock.verify(password: password) else { return false }
        openLock(.rule(id))
        return true
    }

    func requestDelayedUnlock(_ id: UUID) {
        guard let i = rules.firstIndex(where: { $0.id == id }), let lock = rules[i].lock else { return }
        if lock.isAttendedCountdown {
            startAttended(.rule(id))
            return
        }
        guard lock.kind == .delay else { return }
        rules[i].lock?.unlockRequestedAt = now
        configDidChange()
    }

    func cancelDelayedUnlock(_ id: UUID) {
        attended[.rule(id)] = nil
        guard let i = rules.firstIndex(where: { $0.id == id }), rules[i].lock?.kind == .delay else { return }
        if rules[i].lock?.unlockRequestedAt != nil {
            rules[i].lock?.unlockRequestedAt = nil
            configDidChange()
        }
    }

    // MARK: Temporarily opened locks
    //
    // Unlocking (password, countdown, date reached) only opens a lock temporarily. It engages again as
    // soon as the FocusGate window is no longer active, another blocker is opened, or the app restarts.
    // Only while a lock is open can it be removed for good – and only explicitly.

    func isLockOpen(_ owner: LockOwner) -> Bool { openLocks.contains(owner) && lock(for: owner) != nil }

    func isLockEngaged(_ owner: LockOwner) -> Bool { lock(for: owner) != nil && !openLocks.contains(owner) }

    private func openLock(_ owner: LockOwner) {
        attended[owner] = nil
        attendedResets.remove(owner)
        openLocks.insert(owner)
    }

    /// Opens a lock whose condition is already met (date reached, requested delay elapsed).
    func openFulfilledLock(_ owner: LockOwner) {
        guard let lock = lock(for: owner), !lock.isAttendedCountdown, lock.kind != .password,
              !lock.isActive(at: TrustedClock.shared.now) else { return }
        openLock(owner)
    }

    func relock(_ owner: LockOwner) {
        guard openLocks.remove(owner) != nil else { return }
        attended[owner] = nil
        // A requested delay has to be requested (and waited for) again.
        switch owner {
        case .rule(let id):
            if let i = rules.firstIndex(where: { $0.id == id }), rules[i].lock?.kind == .delay, rules[i].lock?.unlockRequestedAt != nil {
                rules[i].lock?.unlockRequestedAt = nil
                configDidChange()
            }
        case .app:
            if settings.appLock?.kind == .delay, settings.appLock?.unlockRequestedAt != nil {
                settings.appLock?.unlockRequestedAt = nil
                configDidChange()
            }
        }
    }

    func relockAll(except keep: LockOwner? = nil) {
        for owner in openLocks where owner != keep { relock(owner) }
    }

    /// Re-locks every open lock unless the key window is still FocusGate's main window (or one of its sheets,
    /// e.g. a confirmation dialog). The menu bar panel and alerts are NSPanels and do not count.
    func relockIfFocusLeft() {
        guard !openLocks.isEmpty else { return }
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            if NSApp.isActive, !NSApp.isHidden, let key = NSApp.keyWindow, key.isVisible {
                let root = key.sheetParent ?? key
                if !(root is NSPanel), root.isVisible, !root.isMiniaturized { return }
            }
            self.relockAll()
        }
    }

    /// Removes an open lock for good.
    func removeLock(_ owner: LockOwner) throws {
        guard isLockOpen(owner) else { throw StoreError.locked("Die Sperre muss zuerst entsperrt werden.") }
        switch owner {
        case .rule(let id):
            guard let i = rules.firstIndex(where: { $0.id == id }) else { return }
            rules[i].lock = nil
        case .app:
            settings.appLock = nil
        }
        openLocks.remove(owner)
        attended[owner] = nil
        configDidChange()
    }

    // MARK: Attended countdowns (lock countdown only runs while FocusGate is in front)

    func lock(for owner: LockOwner) -> LockConfig? {
        switch owner {
        case .rule(let id): return rule(id)?.lock
        case .app: return settings.appLock
        }
    }

    /// Starts (or restarts from the beginning) the foreground countdown of a lock.
    func startAttended(_ owner: LockOwner) {
        let t = TrustedClock.shared.now
        guard attended[owner] == nil, lock(for: owner)?.isAttendedCountdown == true else { return }
        guard NSApp.isActive, let window = NSApp.keyWindow, window.isVisible,
              window.occlusionState.contains(.visible) else { return }
        attended[owner] = AttendedCountdown(start: t, lastBeat: t)
        attendedResets.remove(owner)
    }

    /// Called every second by the visible lock view while its window is key and FocusGate is active.
    func attendBeat(_ owner: LockOwner) {
        guard var c = attended[owner] else { return }
        guard NSApp.isActive, !NSApp.isHidden,
              let window = NSApp.keyWindow, window.isVisible, window.occlusionState.contains(.visible) else {
            resetAttended(owner)
            return
        }
        c.lastBeat = TrustedClock.shared.now
        attended[owner] = c
    }

    /// Stops a running countdown; it has to be started again from the beginning.
    func resetAttended(_ owner: LockOwner) {
        guard attended[owner] != nil else { return }
        attended[owner] = nil
        attendedResets.insert(owner)
        lastAttendedReset[owner] = TrustedClock.shared.now
    }

    /// True for a few seconds after a countdown was reset (to show a hint).
    func wasRecentlyReset(_ owner: LockOwner) -> Bool {
        guard let at = lastAttendedReset[owner] else { return false }
        return TrustedClock.shared.now.timeIntervalSince(at) < 8
    }

    func resetAllAttended() {
        for owner in attended.keys { resetAttended(owner) }
    }

    func attendedRemaining(_ owner: LockOwner) -> TimeInterval? {
        guard let c = attended[owner], let lock = lock(for: owner) else { return nil }
        return max(0, lock.countdownSeconds - TrustedClock.shared.now.timeIntervalSince(c.start))
    }

    /// Returns true if a lock was opened.
    private func processAttendedCountdowns() -> Bool {
        guard !attended.isEmpty else { return false }
        let t = TrustedClock.shared.now
        var released = false
        for (owner, c) in attended {
            guard let lock = lock(for: owner), lock.isAttendedCountdown else {
                attended[owner] = nil
                continue
            }
            // No heartbeat for a moment (app in background, window switched, Mac asleep …) → start over.
            if t.timeIntervalSince(c.lastBeat) > 2.5 {
                resetAttended(owner)
                continue
            }
            if c.lastBeat.timeIntervalSince(c.start) >= lock.countdownSeconds {
                openLock(owner)
                released = true
            }
        }
        return released
    }

    private func configDidChange() {
        publishDecisions()
        saveConfig()
    }

    // MARK: Limits / sessions

    func recordAttempt(_ id: UUID) {
        var st = state(id)
        st.dayKey = Fmt.dayKey(now)
        st.attemptsToday += 1
        states[id] = st
        saveState()
    }

    func startSession(_ id: UUID, minutes: Int) throws {
        now = TrustedClock.shared.now
        guard let r = rule(id), r.mode == .limit else { throw StoreError.invalid("Kein Limit-Blocker.") }
        guard r.limit.isValid(minutes: minutes) else { throw StoreError.invalid("Diese Dauer ist nicht erlaubt.") }
        switch limitStatus(for: r) {
        case .unlocked: return
        case .cooldown(let until): throw StoreError.invalid("Cooldown läuft noch bis \(Fmt.smart(until, now: now)).")
        case .exhausted: throw StoreError.invalid("Maximale Anzahl an Entsperrungen für heute erreicht.")
        case .available: break
        }
        var st = state(id)
        let until = now.addingTimeInterval(TimeInterval(minutes * 60))
        st.dayKey = Fmt.dayKey(now)
        st.unlockedUntil = until
        st.cooldownUntil = r.limit.cooldownMinutes > 0 ? until.addingTimeInterval(TimeInterval(r.limit.cooldownMinutes * 60)) : nil
        st.unlocksToday += 1
        st.warned = minutes <= 1
        states[id] = st
        publishDecisions()
        saveState()
    }

    func endSession(_ id: UUID) {
        guard let r = rule(id), var st = states[id], let u = st.unlockedUntil, u > now else { return }
        st.unlockedUntil = now
        st.warned = false
        st.cooldownUntil = r.limit.cooldownMinutes > 0 ? now.addingTimeInterval(TimeInterval(r.limit.cooldownMinutes * 60)) : nil
        states[id] = st
        publishDecisions()
        saveState()
    }

    // MARK: Settings

    func updateSettings(_ new: AppSettings) throws {
        var s = new
        s.appLock = settings.appLock
        if isAppLocked {
            if settings.launchAtLogin && !s.launchAtLogin {
                throw StoreError.locked("Der App-Schutz ist aktiv – Autostart kann nicht deaktiviert werden.")
            }
            if settings.strictMode && !s.strictMode {
                throw StoreError.locked("Der App-Schutz ist aktiv – der strenge Modus kann nicht deaktiviert werden.")
            }
            if Set(s.excludedBundleIDs) != Set(settings.excludedBundleIDs) {
                throw StoreError.locked("Der App-Schutz ist aktiv – Ausnahmen können nicht geändert werden.")
            }
        }
        let old = settings
        settings = s
        configDidChange()
        onSettingsChanged?(old, s)
    }

    func setOnboardingDone() {
        settings.onboardingDone = true
        saveConfig()
    }

    func lockApp(_ lock: LockConfig) throws {
        if settings.appLock != nil { throw StoreError.locked("Der App-Schutz ist bereits aktiv.") }
        settings.appLock = lock
        configDidChange()
    }

    func unlockApp(password: String) -> Bool {
        guard let lock = settings.appLock, lock.verify(password: password) else { return false }
        openLock(.app)
        return true
    }

    func requestDelayedAppUnlock() {
        guard let lock = settings.appLock else { return }
        if lock.isAttendedCountdown {
            startAttended(.app)
            return
        }
        guard lock.kind == .delay else { return }
        settings.appLock?.unlockRequestedAt = now
        configDidChange()
    }

    func cancelDelayedAppUnlock() {
        attended[.app] = nil
        guard settings.appLock?.kind == .delay, settings.appLock?.unlockRequestedAt != nil else { return }
        settings.appLock?.unlockRequestedAt = nil
        configDidChange()
    }

    // MARK: Quit

    func requestQuit() {
        if isQuitBlocked {
            NSSound.beep()
            return
        }
        NSApp.terminate(nil)
    }
}
