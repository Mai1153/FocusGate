import Foundation

/// Reads and redirects tabs of Safari- and Chromium-based browsers via AppleScript.
/// All methods must be called on the same serial queue.
final class AppleScriptBrowser {
    struct WindowTabs {
        let windowID: Int
        let urls: [String?]
    }

    enum ScanResult {
        case ok([WindowTabs])
        case notAuthorized
        case failed(Int)
    }

    let info: BrowserInfo
    private var readScript: NSAppleScript?
    private(set) var consecutiveFailures = 0

    init(info: BrowserInfo) {
        self.info = info
    }

    private var readSource: String {
        """
        with timeout of 3 seconds
            tell application id "\(info.bundleID)"
                set out to {}
                repeat with w in windows
                    try
                        set end of out to {id of w, URL of every tab of w}
                    end try
                end repeat
                return out
            end tell
        end timeout
        """
    }

    private static func errorCode(_ dict: NSDictionary?) -> Int {
        (dict?[NSAppleScript.errorNumber] as? NSNumber)?.intValue ?? -1
    }

    func scan() -> ScanResult {
        if readScript == nil {
            let script = NSAppleScript(source: readSource)
            var err: NSDictionary?
            if script?.compileAndReturnError(&err) != true {
                consecutiveFailures += 1
                return .failed(Self.errorCode(err))
            }
            readScript = script
        }
        guard let script = readScript else { return .failed(-1) }
        var err: NSDictionary?
        let result = script.executeAndReturnError(&err)
        if err != nil {
            let code = Self.errorCode(err)
            if code == -1743 { return .notAuthorized }
            if code != -1712 { consecutiveFailures += 1 } // -1712 = timeout (e.g. permission dialog open)
            // Force recompilation next time (the app may have been relaunched).
            if code == -600 || code == -609 { readScript = nil }
            return .failed(code)
        }
        consecutiveFailures = 0

        var windows: [WindowTabs] = []
        let count = result.numberOfItems
        guard count > 0 else { return .ok([]) }
        for i in 1...count {
            guard let item = result.atIndex(i), item.numberOfItems >= 2,
                  let idDesc = item.atIndex(1), let urlList = item.atIndex(2) else { continue }
            var urls: [String?] = []
            let tabCount = urlList.numberOfItems
            if tabCount > 0 {
                for j in 1...tabCount {
                    urls.append(urlList.atIndex(j)?.stringValue)
                }
            } else if let single = urlList.stringValue {
                urls.append(single)
            }
            windows.append(WindowTabs(windowID: Int(idDesc.int32Value), urls: urls))
        }
        return .ok(windows)
    }

    @discardableResult
    func redirect(windowID: Int, tabIndex: Int, to url: String) -> Bool {
        let safeURL = url.replacingOccurrences(of: "\\", with: "").replacingOccurrences(of: "\"", with: "")
        let source = """
        with timeout of 3 seconds
            tell application id "\(info.bundleID)" to set URL of tab \(tabIndex) of window id \(windowID) to "\(safeURL)"
        end timeout
        """
        var err: NSDictionary?
        NSAppleScript(source: source)?.executeAndReturnError(&err)
        return err == nil
    }
}
