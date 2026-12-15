import Foundation

/// Manages ~/Library/LaunchAgents/com.focusgate.app.agent.plist.
///
/// The agent starts FocusGate at login and – thanks to `KeepAlive { SuccessfulExit = false }` –
/// restarts it immediately if it gets force-quit or killed. A normal quit (exit code 0) is respected.
enum LaunchAgent {
    static let label = "com.focusgate.app.agent"
    static let envKey = "FOCUSGATE_AGENT"

    static var plistURL: URL {
        FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/LaunchAgents/\(label).plist")
    }

    static var isRunningUnderAgent: Bool {
        ProcessInfo.processInfo.environment[envKey] == "1"
    }

    static var isTranslocated: Bool {
        Bundle.main.bundlePath.contains("/AppTranslocation/")
    }

    static var executablePath: String {
        Bundle.main.executablePath ?? CommandLine.arguments[0]
    }

    private static var domain: String { "gui/\(getuid())" }

    static func plistData() -> Data? {
        let dict: [String: Any] = [
            "Label": label,
            "ProgramArguments": [executablePath],
            "RunAtLoad": true,
            "KeepAlive": ["SuccessfulExit": false],
            "ThrottleInterval": 2,
            "ProcessType": "Interactive",
            "LimitLoadToSessionType": "Aqua",
            "EnvironmentVariables": [envKey: "1"],
        ]
        return try? PropertyListSerialization.data(fromPropertyList: dict, format: .xml, options: 0)
    }

    /// Writes the plist. Returns true if its content changed.
    @discardableResult
    static func install() -> Bool {
        guard let data = plistData() else { return false }
        if let existing = try? Data(contentsOf: plistURL), existing == data { return false }
        try? FileManager.default.createDirectory(at: plistURL.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? data.write(to: plistURL, options: .atomic)
        return true
    }

    static func uninstall() {
        try? FileManager.default.removeItem(at: plistURL)
    }

    static var isInstalled: Bool { FileManager.default.fileExists(atPath: plistURL.path) }

    @discardableResult
    static func launchctl(_ args: [String]) -> Int32 {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/bin/launchctl")
        p.arguments = args
        p.standardOutput = FileHandle.nullDevice
        p.standardError = FileHandle.nullDevice
        do {
            try p.run()
            p.waitUntilExit()
            return p.terminationStatus
        } catch {
            return -1
        }
    }

    static var isLoaded: Bool { launchctl(["print", "\(domain)/\(label)"]) == 0 }

    /// Starts a new instance of the app through launchd. Returns true on success;
    /// the caller should then exit so the launchd-managed instance takes over.
    static func handOff(plistChanged: Bool) -> Bool {
        if isLoaded {
            if !plistChanged {
                return launchctl(["kickstart", "\(domain)/\(label)"]) == 0
            }
            launchctl(["bootout", "\(domain)/\(label)"])
            usleep(400_000)
        }
        for _ in 0..<3 {
            if launchctl(["bootstrap", domain, plistURL.path]) == 0 { return true }
            usleep(400_000)
        }
        return false
    }
}
