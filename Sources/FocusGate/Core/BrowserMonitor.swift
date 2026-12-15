import AppKit

/// Watches all running browsers and redirects tabs that show a blocked site
/// to FocusGate's local block page – inside the very same tab.
final class BrowserMonitor {
    private let decisions: DecisionBox
    private let registry: TokenRegistry
    private var timer: Timer?
    private var tickCount = 0

    private let scriptQueue = DispatchQueue(label: "focusgate.monitor.applescript", qos: .userInitiated)
    private let axQueue = DispatchQueue(label: "focusgate.monitor.ax", qos: .userInitiated)

    // main thread only
    private var busy = Set<String>()
    private var httpHandlers = Set<String>()
    private var handlersRefreshedAt = Date.distantPast
    private var deniedAutomation: [String: String] = [:] // bundleID -> name
    private var axNeeded = false
    private var terminated: [String] = []
    private var appleScriptFallbackToAX = Set<String>()

    // scriptQueue only
    private var scripters: [String: AppleScriptBrowser] = [:]
    // axQueue only
    private var axBrowsers: [pid_t: AXBrowser] = [:]
    // per queue throttles
    private var scriptRedirects: [String: Date] = [:]
    private var axRedirects: [String: Date] = [:]

    var onIssues: ((MonitorIssues) -> Void)?

    private let ownBundleID = Bundle.main.bundleIdentifier ?? "com.focusgate.app"

    init(decisions: DecisionBox, registry: TokenRegistry) {
        self.decisions = decisions
        self.registry = registry
    }

    func start() {
        let t = Timer(timeInterval: 0.25, repeats: true) { [weak self] _ in self?.tick() }
        RunLoop.main.add(t, forMode: .common)
        timer = t
    }

    private func tick() {
        tickCount += 1
        let snapshot = decisions.get()
        if Date().timeIntervalSince(handlersRefreshedAt) > 300 {
            handlersRefreshedAt = Date()
            httpHandlers = BrowserCatalog.httpHandlers()
        }
        let frontPID = NSWorkspace.shared.frontmostApplication?.processIdentifier
        var axBrowserRunning = false

        for app in NSWorkspace.shared.runningApplications {
            guard let bid = app.bundleIdentifier, !app.isTerminated, bid != ownBundleID else { continue }
            guard !snapshot.excludedBundleIDs.contains(bid) else { continue }
            var info = BrowserCatalog.info(for: bid)
            if info == nil, httpHandlers.contains(bid), app.activationPolicy == .regular {
                info = BrowserInfo(bundleID: bid, name: app.localizedName ?? bid, engine: .accessibility)
            }
            guard let found = info else { continue }
            let browser = found.engine.usesAppleScript && appleScriptFallbackToAX.contains(bid)
                ? BrowserInfo(bundleID: bid, name: found.name, engine: .accessibility)
                : found
            if !browser.engine.usesAppleScript { axBrowserRunning = true }

            guard snapshot.hasRules else { continue }
            let isFront = app.processIdentifier == frontPID
            // Foreground browser: every 0.25 s. Background browsers: every 1.5 s.
            guard isFront || tickCount % 6 == 0 else { continue }

            if !browser.engine.usesAppleScript && !AX.isTrusted {
                if snapshot.strictMode { terminate(app, name: browser.name, reason: "Die Bedienungshilfen-Berechtigung fehlt, daher kann FocusGate diesen Browser nicht überwachen.") }
                continue
            }

            let key = "\(bid)#\(app.processIdentifier)"
            guard !busy.contains(key) else { continue }
            busy.insert(key)
            if browser.engine.usesAppleScript {
                scriptQueue.async { [weak self] in
                    self?.scanAppleScript(browser, app: app, key: key)
                }
            } else {
                let pid = app.processIdentifier
                axQueue.async { [weak self] in
                    self?.scanAX(browser, pid: pid, key: key)
                }
            }
        }

        if tickCount % 8 == 0 {
            let issues = MonitorIssues(
                automationDenied: Array(deniedAutomation.values).sorted(),
                accessibilityMissing: axBrowserRunning && !AX.isTrusted,
                terminatedApps: terminated
            )
            onIssues?(issues)
        }
    }

    private func terminate(_ app: NSRunningApplication, name: String, reason: String) {
        guard !app.isTerminated else { return }
        app.forceTerminate()
        if !terminated.contains(name) { terminated.append(name) }
        Notifier.post("\(name) wurde beendet (strenger Modus)", reason, throttleKey: "terminate-\(name)", interval: 20)
    }

    // MARK: AppleScript browsers (Safari & Chromium)

    private func scanAppleScript(_ browser: BrowserInfo, app: NSRunningApplication, key: String) {
        let scripter: AppleScriptBrowser
        if let existing = scripters[browser.bundleID] {
            scripter = existing
        } else {
            scripter = AppleScriptBrowser(info: browser)
            scripters[browser.bundleID] = scripter
        }
        let result = scripter.scan()
        var redirected = 0
        switch result {
        case .ok(let windows):
            let snapshot = decisions.get()
            let now = TrustedClock.shared.now
            for window in windows {
                for (index, raw) in window.urls.enumerated() {
                    guard let raw, let parts = URLParts(raw), !parts.isLocal,
                          let ruleID = snapshot.blockingRule(for: parts, now: now) else { continue }
                    let throttleKey = "\(browser.bundleID)|\(window.windowID)|\(index)|\(raw)"
                    if let last = scriptRedirects[throttleKey], Date().timeIntervalSince(last) < 1.0 { continue }
                    scriptRedirects[throttleKey] = Date()
                    let target = registry.blockURL(original: raw, ruleID: ruleID)
                    scripter.redirect(windowID: window.windowID, tabIndex: index + 1, to: target)
                    redirected += 1
                }
            }
            if scriptRedirects.count > 500 { scriptRedirects.removeAll() }
        default:
            break
        }
        let failures = scripter.consecutiveFailures
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            self.busy.remove(key)
            switch result {
            case .ok:
                self.deniedAutomation[browser.bundleID] = nil
            case .notAuthorized:
                self.deniedAutomation[browser.bundleID] = browser.name
                if self.decisions.get().strictMode {
                    self.terminate(app, name: browser.name, reason: "FocusGate darf \(browser.name) nicht steuern (Automation-Berechtigung fehlt).")
                }
            case .failed:
                // The browser does not speak the expected AppleScript dialect: fall back to Accessibility.
                if failures >= 8 { self.appleScriptFallbackToAX.insert(browser.bundleID) }
            }
        }
    }

    // MARK: Accessibility browsers (Firefox & others)

    private func scanAX(_ browser: BrowserInfo, pid: pid_t, key: String) {
        let ax: AXBrowser
        if let existing = axBrowsers[pid] {
            ax = existing
        } else {
            ax = AXBrowser(info: browser, pid: pid)
            axBrowsers[pid] = ax
            if axBrowsers.count > 20 {
                axBrowsers = axBrowsers.filter { NSRunningApplication(processIdentifier: $0.key) != nil }
            }
        }
        let scans = ax.scan()
        let snapshot = decisions.get()
        let now = TrustedClock.shared.now
        outer: for scan in scans {
            for candidate in scan.candidates {
                guard let parts = URLParts(candidate), !parts.isLocal,
                      let ruleID = snapshot.blockingRule(for: parts, now: now) else { continue }
                let throttleKey = "\(pid)|\(CFHash(scan.window))"
                if let last = axRedirects[throttleKey], Date().timeIntervalSince(last) < 2.0 { continue outer }
                axRedirects[throttleKey] = Date()
                let target = registry.blockURL(original: parts.normalizedURL, ruleID: ruleID)
                ax.redirect(window: scan.window, to: target)
                continue outer
            }
        }
        if axRedirects.count > 500 { axRedirects.removeAll() }
        DispatchQueue.main.async { [weak self] in
            self?.busy.remove(key)
        }
    }
}
