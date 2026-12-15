import AppKit

enum BrowserEngine {
    /// Controlled through Safari's AppleScript dictionary.
    case safari
    /// Controlled through the Chromium AppleScript dictionary (Chrome, Brave, Edge, Arc, …).
    case chromium
    /// Gecko based (Firefox, Zen, LibreWolf, …) – read via the Accessibility API.
    case gecko
    /// Any other browser – read via the Accessibility API.
    case accessibility

    var usesAppleScript: Bool { self == .safari || self == .chromium }
}

struct BrowserInfo: Hashable {
    let bundleID: String
    let name: String
    let engine: BrowserEngine
}

enum BrowserCatalog {
    static let known: [BrowserInfo] = [
        BrowserInfo(bundleID: "com.apple.Safari", name: "Safari", engine: .safari),
        BrowserInfo(bundleID: "com.apple.SafariTechnologyPreview", name: "Safari Technology Preview", engine: .safari),

        BrowserInfo(bundleID: "com.google.Chrome", name: "Google Chrome", engine: .chromium),
        BrowserInfo(bundleID: "com.google.Chrome.beta", name: "Google Chrome Beta", engine: .chromium),
        BrowserInfo(bundleID: "com.google.Chrome.dev", name: "Google Chrome Dev", engine: .chromium),
        BrowserInfo(bundleID: "com.google.Chrome.canary", name: "Google Chrome Canary", engine: .chromium),
        BrowserInfo(bundleID: "org.chromium.Chromium", name: "Chromium", engine: .chromium),
        BrowserInfo(bundleID: "com.brave.Browser", name: "Brave", engine: .chromium),
        BrowserInfo(bundleID: "com.brave.Browser.beta", name: "Brave Beta", engine: .chromium),
        BrowserInfo(bundleID: "com.brave.Browser.nightly", name: "Brave Nightly", engine: .chromium),
        BrowserInfo(bundleID: "com.microsoft.edgemac", name: "Microsoft Edge", engine: .chromium),
        BrowserInfo(bundleID: "com.microsoft.edgemac.Beta", name: "Microsoft Edge Beta", engine: .chromium),
        BrowserInfo(bundleID: "com.microsoft.edgemac.Dev", name: "Microsoft Edge Dev", engine: .chromium),
        BrowserInfo(bundleID: "com.microsoft.edgemac.Canary", name: "Microsoft Edge Canary", engine: .chromium),
        BrowserInfo(bundleID: "com.vivaldi.Vivaldi", name: "Vivaldi", engine: .chromium),
        BrowserInfo(bundleID: "com.operasoftware.Opera", name: "Opera", engine: .chromium),
        BrowserInfo(bundleID: "com.operasoftware.OperaGX", name: "Opera GX", engine: .chromium),
        BrowserInfo(bundleID: "company.thebrowser.Browser", name: "Arc", engine: .chromium),
        BrowserInfo(bundleID: "company.thebrowser.dia", name: "Dia", engine: .chromium),
        BrowserInfo(bundleID: "net.imput.helium", name: "Helium", engine: .chromium),
        BrowserInfo(bundleID: "org.chromium.Thorium", name: "Thorium", engine: .chromium),
        BrowserInfo(bundleID: "com.coccoc.Coccoc", name: "Cốc Cốc", engine: .chromium),
        BrowserInfo(bundleID: "ru.yandex.desktop.yandex-browser", name: "Yandex", engine: .chromium),

        BrowserInfo(bundleID: "org.mozilla.firefox", name: "Firefox", engine: .gecko),
        BrowserInfo(bundleID: "org.mozilla.firefoxdeveloperedition", name: "Firefox Developer Edition", engine: .gecko),
        BrowserInfo(bundleID: "org.mozilla.nightly", name: "Firefox Nightly", engine: .gecko),
        BrowserInfo(bundleID: "app.zen-browser.zen", name: "Zen", engine: .gecko),
        BrowserInfo(bundleID: "org.mozilla.librewolf", name: "LibreWolf", engine: .gecko),
        BrowserInfo(bundleID: "io.gitlab.librewolf-community", name: "LibreWolf", engine: .gecko),
        BrowserInfo(bundleID: "net.waterfox.waterfox", name: "Waterfox", engine: .gecko),
        BrowserInfo(bundleID: "one.ablaze.floorp", name: "Floorp", engine: .gecko),
        BrowserInfo(bundleID: "org.torproject.torbrowser", name: "Tor Browser", engine: .gecko),
        BrowserInfo(bundleID: "net.mullvad.mullvadbrowser", name: "Mullvad Browser", engine: .gecko),

        BrowserInfo(bundleID: "com.kagi.kagimacOS", name: "Orion", engine: .accessibility),
        BrowserInfo(bundleID: "com.kagi.kagimacOS.RC", name: "Orion RC", engine: .accessibility),
        BrowserInfo(bundleID: "com.sigmaos.sigmaos.macos", name: "SigmaOS", engine: .accessibility),
        BrowserInfo(bundleID: "de.icab.iCab", name: "iCab", engine: .accessibility),
    ]

    private static let byID: [String: BrowserInfo] = {
        var map: [String: BrowserInfo] = [:]
        for b in known { map[b.bundleID] = b }
        return map
    }()

    static func info(for bundleID: String) -> BrowserInfo? { byID[bundleID] }

    /// All apps that can open https:// links (used to detect unknown browsers).
    static func httpHandlers() -> Set<String> {
        guard let url = URL(string: "https://example.com") else { return [] }
        let apps = NSWorkspace.shared.urlsForApplications(toOpen: url)
        return Set(apps.compactMap { Bundle(url: $0)?.bundleIdentifier })
    }

    static func installed() -> [BrowserInfo] {
        var seen = Set<String>()
        return known.filter { b in
            guard NSWorkspace.shared.urlForApplication(withBundleIdentifier: b.bundleID) != nil else { return false }
            return seen.insert(b.bundleID).inserted
        }
    }
}
