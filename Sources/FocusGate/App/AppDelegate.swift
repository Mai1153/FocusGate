import AppKit
import SwiftUI

final class Services {
    static let shared = Services()
    let registry = TokenRegistry()
    lazy var server = BlockServer(registry: registry, store: AppStore.shared)
    lazy var monitor = BrowserMonitor(decisions: AppStore.shared.decisions, registry: registry)
}

final class AppDelegate: NSObject, NSApplicationDelegate {
    static let showNotification = Notification.Name("com.focusgate.app.show")

    private var allowTermination = false
    private var activity: NSObjectProtocol?

    func applicationWillFinishLaunching(_ notification: Notification) {
        ensureSingleInstance()
        handOffToLaunchAgentIfNeeded()
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        let store = AppStore.shared
        applyDockPolicy(store.settings.showInDock)

        // Keep timers precise even when the app is in the background (no App Nap).
        activity = ProcessInfo.processInfo.beginActivity(
            options: [.userInitiatedAllowingIdleSystemSleep],
            reason: "FocusGate überwacht Browser-Tabs"
        )

        Notifier.setup()
        TrustedClock.shared.syncWithNetwork()
        store.onSettingsChanged = { [weak self] old, new in
            self?.settingsChanged(old: old, new: new)
        }
        store.start()

        let services = Services.shared
        services.server.start()
        services.monitor.onIssues = { issues in
            if AppStore.shared.monitorIssues != issues { AppStore.shared.monitorIssues = issues }
        }
        services.monitor.start()

        NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.willPowerOffNotification, object: nil, queue: .main
        ) { [weak self] _ in
            self?.allowTermination = true
        }
        NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didWakeNotification, object: nil, queue: .main
        ) { _ in
            TrustedClock.shared.syncWithNetwork()
        }
        DistributedNotificationCenter.default().addObserver(
            forName: AppDelegate.showNotification, object: nil, queue: .main
        ) { _ in
            WindowOpener.shared.open()
        }

        // Attended lock countdowns start over and temporarily opened locks engage again
        // as soon as FocusGate is no longer in front.
        let resetCountdowns: (Notification) -> Void = { _ in
            AppStore.shared.resetAllAttended()
            AppStore.shared.relockAll()
        }
        NotificationCenter.default.addObserver(forName: NSApplication.didResignActiveNotification, object: nil, queue: .main, using: resetCountdowns)
        NotificationCenter.default.addObserver(forName: NSApplication.didHideNotification, object: nil, queue: .main, using: resetCountdowns)
        NotificationCenter.default.addObserver(forName: NSWindow.didResignKeyNotification, object: nil, queue: .main) { _ in
            AppStore.shared.resetAllAttended()
            // A sheet of the main window (e.g. a confirmation) keeps an open lock open; anything else re-locks.
            AppStore.shared.relockIfFocusLeft()
        }
        NotificationCenter.default.addObserver(forName: NSWindow.didMiniaturizeNotification, object: nil, queue: .main, using: resetCountdowns)
        for name in [NSWorkspace.willSleepNotification, NSWorkspace.screensDidSleepNotification,
                     NSWorkspace.sessionDidResignActiveNotification, NSWorkspace.activeSpaceDidChangeNotification] {
            NSWorkspace.shared.notificationCenter.addObserver(forName: name, object: nil, queue: .main, using: resetCountdowns)
        }
        DistributedNotificationCenter.default().addObserver(
            forName: Notification.Name("com.apple.screenIsLocked"), object: nil, queue: .main, using: resetCountdowns
        )

        if !store.settings.onboardingDone {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) {
                WindowOpener.shared.open()
            }
        }
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        WindowOpener.shared.open()
        return true
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        false
    }

    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        let store = AppStore.shared
        if allowTermination || !store.isQuitBlocked {
            return .terminateNow
        }
        let reason = store.quitBlockedReason
        DispatchQueue.main.async {
            NSApp.activate()
            let alert = NSAlert()
            alert.messageText = "FocusGate kann gerade nicht beendet werden"
            alert.informativeText = reason
            alert.alertStyle = .warning
            alert.addButton(withTitle: "OK")
            alert.runModal()
        }
        return .terminateCancel
    }

    func applicationWillTerminate(_ notification: Notification) {
        AppStore.shared.saveNow()
    }

    // MARK: Startup helpers

    private func ensureSingleInstance() {
        guard let bundleID = Bundle.main.bundleIdentifier else { return }
        let myPID = ProcessInfo.processInfo.processIdentifier
        func others() -> [NSRunningApplication] {
            NSRunningApplication.runningApplications(withBundleIdentifier: bundleID)
                .filter { $0.processIdentifier != myPID && !$0.isTerminated }
        }
        guard !others().isEmpty else { return }
        if LaunchAgent.isRunningUnderAgent {
            // A manually started instance is handing over to us – give it a moment to exit.
            for _ in 0..<50 {
                usleep(100_000)
                if others().isEmpty { return }
            }
        }
        DistributedNotificationCenter.default().postNotificationName(
            AppDelegate.showNotification, object: nil, userInfo: nil, deliverImmediately: true
        )
        exit(0)
    }

    private func handOffToLaunchAgentIfNeeded() {
        let settings = AppStore.shared.settings
        guard !LaunchAgent.isTranslocated else { return }
        guard settings.launchAtLogin else {
            LaunchAgent.uninstall()
            return
        }
        let changed = LaunchAgent.install()
        if !LaunchAgent.isRunningUnderAgent {
            // Restart through launchd so that a force-quit gets undone automatically.
            if LaunchAgent.handOff(plistChanged: changed) {
                exit(0)
            }
        }
    }

    private func settingsChanged(old: AppSettings, new: AppSettings) {
        if old.showInDock != new.showInDock {
            applyDockPolicy(new.showInDock)
        }
        if old.launchAtLogin != new.launchAtLogin, !LaunchAgent.isTranslocated {
            if new.launchAtLogin {
                let changed = LaunchAgent.install()
                if !LaunchAgent.isRunningUnderAgent {
                    AppStore.shared.saveNow()
                    if LaunchAgent.handOff(plistChanged: changed) {
                        exit(0)
                    }
                }
            } else {
                LaunchAgent.uninstall()
            }
        }
    }

    private func applyDockPolicy(_ showInDock: Bool) {
        NSApp.setActivationPolicy(showInDock ? .regular : .accessory)
        if showInDock {
            DispatchQueue.main.async { NSApp.activate() }
        }
    }
}
