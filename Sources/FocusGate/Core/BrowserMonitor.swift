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
    /// After a redirect, picture-in-picture windows of that browser are closed for a few seconds.
    private var pipSweeps: [pid_t: (until: Date, systemPiP: Bool)] = [:]

    // scriptQueue only
    private var scripters: [String: AppleScriptBrowser] = [:]
    // axQueue only
    private var axBrowsers: [pid_t: AXBrowser] = [:]
    // per queue throttles
    private var scriptRedirects: [String: Date] = [:]
    private var axRedirects: [String: Date] = [:]
    // axQueue only: Firefox session files
    private var sessionCache: [String: (modified: Date, windows: [FirefoxSession.Window])] = [:]
    private var backgroundTabActions: [String: Date] = [:]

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

            if browser.engine == .gecko && tickCount % 16 == 0 {
                let pid = app.processIdentifier
                axQueue.async { [weak self] in self?.checkFirefoxBackgroundTabs(browser, pid: pid) }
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

        if tickCount % 2 == 0 { runPiPSweeps() }

        if tickCount % 8 == 0 {
            let issues = MonitorIssues(
                automationDenied: Array(deniedAutomation.values).sorted(),
                accessibilityMissing: axBrowserRunning && !AX.isTrusted,
                terminatedApps: terminated
            )
            onIssues?(issues)
        }
    }

    /// Remember to close PiP windows of a browser that just had a tab redirected (main thread).
    private func schedulePiPSweep(pid: pid_t, engine: BrowserEngine) {
        pipSweeps[pid] = (Date().addingTimeInterval(6), engine == .safari)
    }

    private func runPiPSweeps() {
        let now = Date()
        pipSweeps = pipSweeps.filter { $0.value.until > now }
        guard !pipSweeps.isEmpty, AX.isTrusted else { return }
        let targets = pipSweeps
        let pipAgent = NSRunningApplication.runningApplications(withBundleIdentifier: "com.apple.PIPAgent").first?.processIdentifier
        axQueue.async {
            for (pid, sweep) in targets {
                PiPCloser.close(pid: pid, all: false)
                if sweep.systemPiP, let agent = pipAgent {
                    // Safari & other WebKit browsers use the system PiP window.
                    PiPCloser.close(pid: agent, all: true)
                }
            }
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
        let redirectedCount = redirected
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            self.busy.remove(key)
            if redirectedCount > 0 { self.schedulePiPSweep(pid: app.processIdentifier, engine: browser.engine) }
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
        var redirected = 0
        outer: for scan in scans {
            for candidate in scan.candidates {
                guard let parts = URLParts(candidate), !parts.isLocal,
                      let ruleID = snapshot.blockingRule(for: parts, now: now) else { continue }
                let throttleKey = "\(pid)|\(CFHash(scan.window))"
                if let last = axRedirects[throttleKey], Date().timeIntervalSince(last) < 2.0 { continue outer }
                axRedirects[throttleKey] = Date()
                let target = registry.blockURL(original: parts.normalizedURL, ruleID: ruleID)
                ax.redirect(window: scan.window, to: target)
                redirected += 1
                continue outer
            }
        }
        if axRedirects.count > 500 { axRedirects.removeAll() }
        let redirectedCount = redirected
        DispatchQueue.main.async { [weak self] in
            self?.busy.remove(key)
            if redirectedCount > 0 { self?.schedulePiPSweep(pid: pid, engine: browser.engine) }
        }
    }

    /// Firefox only exposes the visible tab via Accessibility. Background tabs (e.g. a YouTube
    /// video playing behind another tab or in picture-in-picture) are found in the session file;
    /// such a tab is brought to the front so the regular scan redirects it.
    private func checkFirefoxBackgroundTabs(_ browser: BrowserInfo, pid: pid_t) {
        guard AX.isTrusted, let file = FirefoxSession.newestSessionFile(for: browser.bundleID) else { return }
        let windows: [FirefoxSession.Window]
        if let cached = sessionCache[browser.bundleID], cached.modified == file.modified {
            windows = cached.windows
        } else {
            guard let loaded = FirefoxSession.load(file.url) else { return }
            sessionCache[browser.bundleID] = (file.modified, loaded)
            windows = loaded
        }
        let snapshot = decisions.get()
        guard snapshot.hasRules else { return }
        let now = TrustedClock.shared.now
        backgroundTabActions = backgroundTabActions.filter { Date().timeIntervalSince($0.value) < 60 }
        for window in windows {
            for tab in window.tabs where !tab.selected {
                guard let parts = URLParts(tab.url), !parts.isLocal,
                      snapshot.blockingRule(for: parts, now: now) != nil else { continue }
                let actionKey = "\(browser.bundleID)|\(tab.url)|\(tab.index)"
                // The session file lags up to ~15 s behind; don't act on the same tab twice.
                guard backgroundTabActions[actionKey] == nil else { continue }
                backgroundTabActions[actionKey] = Date()
                let ax = axBrowsers[pid] ?? AXBrowser(info: browser, pid: pid)
                axBrowsers[pid] = ax
                if ax.selectTab(windowTitleHint: window.selectedTitle, tabTitle: tab.title, index: tab.index) {
                    DispatchQueue.main.async { [weak self] in self?.schedulePiPSweep(pid: pid, engine: browser.engine) }
                    return // one tab per round; the regular scan redirects it right away
                }
            }
        }
    }
}
