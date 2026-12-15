import Foundation

/// A normalised domain pattern, e.g. "youtube.com" or "youtube.com/shorts".
struct DomainPattern: Hashable {
    let host: String
    let path: String

    init?(_ raw: String) {
        guard let normalized = DomainPattern.normalize(raw) else { return nil }
        if let slash = normalized.firstIndex(of: "/") {
            host = String(normalized[..<slash])
            path = String(normalized[slash...])
        } else {
            host = normalized
            path = ""
        }
    }

    /// Turns user input like "https://www.YouTube.com/" into "youtube.com".
    static func normalize(_ raw: String) -> String? {
        var s = raw.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !s.isEmpty, !s.contains(" ") else { return nil }
        if s.hasPrefix("*.") { s.removeFirst(2) }
        if !s.contains("://") { s = "https://" + s }
        guard let comps = URLComponents(string: s), var host = comps.host, !host.isEmpty else { return nil }
        if host.hasPrefix("*.") { host.removeFirst(2) }
        if host.hasPrefix("www.") { host.removeFirst(4) }
        while host.hasSuffix(".") { host.removeLast() }
        guard host.contains(".") || host == "localhost" else { return nil }
        var path = comps.path
        while path.hasSuffix("/") { path.removeLast() }
        return path.isEmpty ? host : host + path
    }

    func matches(_ url: URLParts) -> Bool {
        guard url.host == host || url.host.hasSuffix("." + host) else { return false }
        if path.isEmpty { return true }
        return url.path == path || url.path.hasPrefix(path + "/") || url.path.hasPrefix(path + "?") || url.path.hasPrefix(path)
    }
}

/// The parts of a browser URL that matter for blocking.
struct URLParts {
    let host: String
    let path: String
    let normalizedURL: String

    init?(_ raw: String) {
        var s = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !s.isEmpty, !s.contains(" ") else { return nil }
        let lower = s.lowercased()
        if !lower.contains("://") {
            // Address bars often hide the scheme ("youtube.com/watch?v=…")
            s = "https://" + s
        } else if !(lower.hasPrefix("http://") || lower.hasPrefix("https://")) {
            return nil
        }
        let comps = URLComponents(string: s)
            ?? URLComponents(string: s.addingPercentEncoding(withAllowedCharacters: .urlFragmentAllowed) ?? "")
        guard let comps, var host = comps.host?.lowercased(), !host.isEmpty else { return nil }
        while host.hasSuffix(".") { host.removeLast() }
        if host.hasPrefix("www.") { host.removeFirst(4) }
        guard host.contains(".") || host == "localhost" else { return nil }
        self.host = host
        self.path = comps.path.lowercased()
        self.normalizedURL = s
    }

    var isLocal: Bool {
        host == "127.0.0.1" || host == "localhost" || host == "[::1]" || host == "::1"
    }
}

/// Immutable, thread-safe snapshot used by the browser monitor threads.
struct DecisionSnapshot {
    struct CompiledRule {
        let id: UUID
        let mode: RuleMode
        let patterns: [DomainPattern]
        let rule: BlockRule
    }

    let fullBlocks: [CompiledRule]
    let limits: [CompiledRule]
    let states: [UUID: RuleState]
    let strictMode: Bool
    let excludedBundleIDs: Set<String>

    static let empty = DecisionSnapshot(rules: [], states: [:], settings: AppSettings())

    init(rules: [BlockRule], states: [UUID: RuleState], settings: AppSettings) {
        let compiled = rules.filter { $0.isEnabled }.map {
            CompiledRule(id: $0.id, mode: $0.mode, patterns: $0.domains.compactMap(DomainPattern.init), rule: $0)
        }
        fullBlocks = compiled.filter { $0.mode == .fullBlock }
        limits = compiled.filter { $0.mode == .limit }
        self.states = states
        strictMode = settings.strictMode
        excludedBundleIDs = Set(settings.excludedBundleIDs)
    }

    var hasRules: Bool { !fullBlocks.isEmpty || !limits.isEmpty }

    /// Returns the id of the rule that blocks this URL right now, or nil if the URL is allowed.
    func blockingRule(for url: URLParts, now: Date) -> UUID? {
        if url.isLocal { return nil }
        for r in fullBlocks where r.patterns.contains(where: { $0.matches(url) }) {
            if r.rule.isScheduleActive(at: now) { return r.id }
        }
        for r in limits where r.patterns.contains(where: { $0.matches(url) }) {
            guard r.rule.isScheduleActive(at: now) else { continue }
            if let until = states[r.id]?.unlockedUntil, until > now { continue }
            return r.id
        }
        return nil
    }
}

final class DecisionBox {
    private let lock = NSLock()
    private var snapshot = DecisionSnapshot.empty

    func get() -> DecisionSnapshot {
        lock.lock(); defer { lock.unlock() }
        return snapshot
    }

    func set(_ new: DecisionSnapshot) {
        lock.lock(); snapshot = new; lock.unlock()
    }
}
