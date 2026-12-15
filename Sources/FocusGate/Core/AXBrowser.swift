import AppKit
import ApplicationServices
import Carbon.HIToolbox

enum AX {
    static func attr(_ el: AXUIElement, _ name: String) -> AnyObject? {
        var value: CFTypeRef?
        guard AXUIElementCopyAttributeValue(el, name as CFString, &value) == .success else { return nil }
        return value
    }

    static func string(_ el: AXUIElement, _ name: String) -> String? {
        attr(el, name) as? String
    }

    static func bool(_ el: AXUIElement, _ name: String) -> Bool {
        (attr(el, name) as? NSNumber)?.boolValue ?? false
    }

    static func elements(_ el: AXUIElement, _ name: String) -> [AXUIElement] {
        guard let array = attr(el, name) as? [AnyObject] else { return [] }
        return array.compactMap { obj in
            CFGetTypeID(obj) == AXUIElementGetTypeID() ? (obj as! AXUIElement) : nil
        }
    }

    static func url(_ el: AXUIElement) -> String? {
        let v = attr(el, "AXURL")
        if let u = v as? URL { return u.absoluteString }
        if let s = v as? String { return s }
        return nil
    }

    static var isTrusted: Bool { AXIsProcessTrusted() }

    static func requestTrust() {
        let key = kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String
        _ = AXIsProcessTrustedWithOptions([key: true] as CFDictionary)
    }
}

/// Synthetic keyboard input (requires the Accessibility permission).
enum Keys {
    private static let source = CGEventSource(stateID: .hidSystemState)

    static func press(_ key: Int, flags: CGEventFlags = []) {
        let code = CGKeyCode(key)
        if let down = CGEvent(keyboardEventSource: source, virtualKey: code, keyDown: true) {
            down.flags = flags
            down.post(tap: .cghidEventTap)
        }
        usleep(8_000)
        if let up = CGEvent(keyboardEventSource: source, virtualKey: code, keyDown: false) {
            up.flags = flags
            up.post(tap: .cghidEventTap)
        }
        usleep(8_000)
    }

    static func type(_ text: String) {
        let units = Array(text.utf16)
        var index = 0
        while index < units.count {
            let chunk = Array(units[index..<min(index + 18, units.count)])
            index += chunk.count
            chunk.withUnsafeBufferPointer { buffer in
                if let down = CGEvent(keyboardEventSource: source, virtualKey: 0, keyDown: true) {
                    down.flags = []
                    down.keyboardSetUnicodeString(stringLength: buffer.count, unicodeString: buffer.baseAddress)
                    down.post(tap: .cghidEventTap)
                }
                if let up = CGEvent(keyboardEventSource: source, virtualKey: 0, keyDown: false) {
                    up.flags = []
                    up.keyboardSetUnicodeString(stringLength: buffer.count, unicodeString: buffer.baseAddress)
                    up.post(tap: .cghidEventTap)
                }
            }
            usleep(10_000)
        }
    }
}

/// Reads the URLs shown in a browser through the Accessibility API and redirects
/// a window by typing into its address bar. Used for Firefox-based and unknown browsers.
/// All methods must be called on the same serial queue.
final class AXBrowser {
    struct WindowScan {
        let window: AXUIElement
        var webURLs: [String] = []
        var urlBar: AXUIElement?
        var urlBarValue: String?
        var urlBarFocused = false

        /// URLs that should be checked against the rules.
        var candidates: [String] {
            var result = webURLs
            if let v = urlBarValue, !urlBarFocused, !v.isEmpty { result.append(v) }
            return result
        }
    }

    let info: BrowserInfo
    let pid: pid_t
    private let app: AXUIElement
    private var enabledAccessibility = false
    private var cachedBars: [(window: AXUIElement, bar: AXUIElement)] = []
    private var lastFullWalk = Date.distantPast

    init(info: BrowserInfo, pid: pid_t) {
        self.info = info
        self.pid = pid
        app = AXUIElementCreateApplication(pid)
        AXUIElementSetMessagingTimeout(app, 1.0)
    }

    private func enableAccessibilityIfNeeded() {
        guard !enabledAccessibility else { return }
        enabledAccessibility = true
        // Chromium/Electron and Gecko only build their accessibility tree when asked to.
        AXUIElementSetAttributeValue(app, "AXManualAccessibility" as CFString, kCFBooleanTrue)
        if info.engine == .gecko {
            AXUIElementSetAttributeValue(app, "AXEnhancedUserInterface" as CFString, kCFBooleanTrue)
        }
    }

    func scan() -> [WindowScan] {
        enableAccessibilityIfNeeded()
        let windows = AX.elements(app, kAXWindowsAttribute)
        let walkInterval: TimeInterval = info.engine == .gecko ? 2.0 : 0.8
        let fullWalk = Date().timeIntervalSince(lastFullWalk) >= walkInterval
        if fullWalk {
            lastFullWalk = Date()
            cachedBars.removeAll()
        }
        var result: [WindowScan] = []
        for window in windows {
            var scan = WindowScan(window: window)
            if !fullWalk, let bar = cachedBars.first(where: { CFEqual($0.window, window) })?.bar {
                scan.urlBar = bar
                scan.urlBarValue = AX.string(bar, kAXValueAttribute)
                scan.urlBarFocused = AX.bool(bar, kAXFocusedAttribute)
                if scan.urlBarValue != nil {
                    result.append(scan)
                    continue
                }
            }
            if !fullWalk && info.engine == .gecko {
                // No cached address bar yet: wait for the next full walk.
                result.append(scan)
                continue
            }
            var budget = 4000
            walk(window, depth: 0, budget: &budget, into: &scan)
            if let bar = scan.urlBar { cachedBars.append((window, bar)) }
            result.append(scan)
        }
        return result
    }

    private func walk(_ el: AXUIElement, depth: Int, budget: inout Int, into scan: inout WindowScan) {
        guard depth < 45, budget > 0 else { return }
        budget -= 1
        let role = AX.string(el, kAXRoleAttribute) ?? ""
        if role == "AXWebArea" {
            if let url = AX.url(el) {
                let lower = url.lowercased()
                if lower.hasPrefix("http://") || lower.hasPrefix("https://") {
                    scan.webURLs.append(url)
                    return
                }
                if !(lower.hasPrefix("chrome:") || lower.hasPrefix("about:") || lower.hasPrefix("resource:")) {
                    return
                }
                // Browser UI documents (chrome://) – keep descending.
            } else {
                return
            }
        }
        if role == kAXTextFieldRole || role == kAXComboBoxRole || role == "AXSearchField" {
            let domID = AX.string(el, "AXDOMIdentifier")
            if domID == "urlbar-input" || (scan.urlBar == nil && info.engine != .gecko && looksLikeAddressBar(el)) {
                scan.urlBar = el
                scan.urlBarValue = AX.string(el, kAXValueAttribute)
                scan.urlBarFocused = AX.bool(el, kAXFocusedAttribute)
            }
        }
        for child in AX.elements(el, kAXChildrenAttribute) {
            walk(child, depth: depth + 1, budget: &budget, into: &scan)
            if budget <= 0 { return }
        }
    }

    private func looksLikeAddressBar(_ el: AXUIElement) -> Bool {
        let desc = [AX.string(el, kAXDescriptionAttribute), AX.string(el, kAXTitleAttribute), AX.string(el, kAXIdentifierAttribute)]
            .compactMap { $0?.lowercased() }.joined(separator: " ")
        return desc.contains("address") || desc.contains("adresse") || desc.contains("url") || desc.contains("search or enter")
    }

    /// Selects a (background) tab so that it becomes visible to the regular scan.
    /// Used for Firefox-based browsers, whose background tabs are not exposed via Accessibility.
    @discardableResult
    func selectTab(windowTitleHint: String, tabTitle: String, index: Int) -> Bool {
        enableAccessibilityIfNeeded()
        let windows = AX.elements(app, kAXWindowsAttribute).filter { !PiPCloser.isPiPWindow($0) }
        var target: AXUIElement?
        if !windowTitleHint.isEmpty {
            target = windows.first { (AX.string($0, kAXTitleAttribute) ?? "").hasPrefix(windowTitleHint) }
        }
        if target == nil && windows.count == 1 { target = windows.first }
        guard let window = target else { return false }
        var tabs: [AXUIElement] = []
        var budget = 3000
        collectTabs(window, depth: 0, budget: &budget, into: &tabs)
        let match = tabs.first { !tabTitle.isEmpty && AX.string($0, kAXTitleAttribute) == tabTitle }
            ?? (index < tabs.count ? tabs[index] : nil)
        guard let tab = match else { return false }
        return AXUIElementPerformAction(tab, kAXPressAction as CFString) == .success
    }

    private func collectTabs(_ el: AXUIElement, depth: Int, budget: inout Int, into tabs: inout [AXUIElement]) {
        guard depth < 30, budget > 0 else { return }
        budget -= 1
        let role = AX.string(el, kAXRoleAttribute) ?? ""
        if role == "AXWebArea" { return }
        if role == kAXRadioButtonRole && AX.string(el, kAXSubroleAttribute) == "AXTabButton" {
            tabs.append(el)
            return
        }
        for child in AX.elements(el, kAXChildrenAttribute) {
            collectTabs(child, depth: depth + 1, budget: &budget, into: &tabs)
        }
    }

    /// Navigates the given window to `url` by typing into the address bar.
    func redirect(window: AXUIElement, to url: String) {
        guard let running = NSRunningApplication(processIdentifier: pid) else { return }
        DispatchQueue.main.sync { _ = running.activate() }
        AXUIElementPerformAction(window, kAXRaiseAction as CFString)
        AXUIElementSetAttributeValue(window, kAXMainAttribute as CFString, kCFBooleanTrue)
        usleep(150_000)
        let frontPID = DispatchQueue.main.sync { NSWorkspace.shared.frontmostApplication?.processIdentifier }
        guard frontPID == pid else { return }
        Keys.press(kVK_ANSI_L, flags: .maskCommand)
        usleep(90_000)
        Keys.press(kVK_ANSI_A, flags: .maskCommand)
        Keys.type(url)
        usleep(40_000)
        Keys.press(kVK_ForwardDelete) // removes an autofill suggestion, if any
        Keys.press(kVK_Return)
        cachedBars.removeAll()
    }
}

/// Finds and closes picture-in-picture windows, so videos of blocked sites cannot keep playing.
enum PiPCloser {
    private static let titles = ["picture-in-picture", "picture in picture", "bild-im-bild", "bild im bild", "bild-in-bild"]
    private static let closeWords = ["close", "schließen", "schliessen"]

    static func isPiPWindow(_ window: AXUIElement) -> Bool {
        let title = (AX.string(window, kAXTitleAttribute) ?? "").lowercased()
        return titles.contains { title.contains($0) }
    }

    /// Closes PiP windows of the process. With `all`, every window of the process is closed
    /// (used for Apple's PIPAgent, which only hosts PiP windows).
    @discardableResult
    static func close(pid: pid_t, all: Bool) -> Int {
        let app = AXUIElementCreateApplication(pid)
        AXUIElementSetMessagingTimeout(app, 1.0)
        var closed = 0
        for window in AX.elements(app, kAXWindowsAttribute) where all || isPiPWindow(window) {
            if let raw = AX.attr(window, kAXCloseButtonAttribute), CFGetTypeID(raw) == AXUIElementGetTypeID(),
               AXUIElementPerformAction(raw as! AXUIElement, kAXPressAction as CFString) == .success {
                closed += 1
                continue
            }
            var budget = 300
            if let button = findCloseButton(window, depth: 0, budget: &budget),
               AXUIElementPerformAction(button, kAXPressAction as CFString) == .success {
                closed += 1
            }
        }
        return closed
    }

    private static func findCloseButton(_ el: AXUIElement, depth: Int, budget: inout Int) -> AXUIElement? {
        guard depth < 8, budget > 0 else { return nil }
        budget -= 1
        if AX.string(el, kAXRoleAttribute) == kAXButtonRole {
            let label = [AX.string(el, kAXDescriptionAttribute), AX.string(el, kAXTitleAttribute), AX.string(el, kAXHelpAttribute)]
                .compactMap { $0?.lowercased() }.joined(separator: " ")
            if closeWords.contains(where: { label.contains($0) }) { return el }
        }
        for child in AX.elements(el, kAXChildrenAttribute) {
            if let found = findCloseButton(child, depth: depth + 1, budget: &budget) { return found }
        }
        return nil
    }
}
