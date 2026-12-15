import Foundation
import Compression

/// Reads the session file of Firefox-based browsers (recovery.jsonlz4), which lists
/// *all* open tabs – including background tabs that the Accessibility API cannot see.
/// Firefox rewrites this file about every 15 seconds. Private windows are not stored.
enum FirefoxSession {
    struct Tab {
        let url: String
        let title: String
        /// 0-based position in its window's tab strip
        let index: Int
        let selected: Bool
    }

    struct Window {
        let tabs: [Tab]
        var selectedTitle: String { tabs.first(where: { $0.selected })?.title ?? "" }
    }

    /// Folder names below ~/Library/Application Support per browser.
    private static func appSupportFolders(for bundleID: String) -> [String] {
        switch bundleID {
        case "org.mozilla.firefox", "org.mozilla.firefoxdeveloperedition", "org.mozilla.nightly":
            return ["Firefox"]
        case "app.zen-browser.zen":
            return ["zen", "Zen"]
        case "org.mozilla.librewolf", "io.gitlab.librewolf-community":
            return ["librewolf", "LibreWolf"]
        case "net.waterfox.waterfox":
            return ["Waterfox"]
        case "one.ablaze.floorp":
            return ["Floorp", "floorp"]
        default:
            return []
        }
    }

    /// The most recently written session file of the browser (the running profile).
    static func newestSessionFile(for bundleID: String) -> (url: URL, modified: Date)? {
        let fm = FileManager.default
        let support = fm.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        var best: (URL, Date)?
        for folder in appSupportFolders(for: bundleID) {
            let profiles = support.appendingPathComponent(folder).appendingPathComponent("Profiles")
            guard let entries = try? fm.contentsOfDirectory(at: profiles, includingPropertiesForKeys: nil) else { continue }
            for profile in entries {
                let file = profile.appendingPathComponent("sessionstore-backups/recovery.jsonlz4")
                guard let attrs = try? fm.attributesOfItem(atPath: file.path),
                      let modified = attrs[.modificationDate] as? Date else { continue }
                if best == nil || modified > best!.1 { best = (file, modified) }
            }
        }
        return best.map { (url: $0.0, modified: $0.1) }
    }

    static func load(_ url: URL) -> [Window]? {
        guard let raw = try? Data(contentsOf: url), let json = decodeMozLz4(raw) else { return nil }
        guard let root = try? JSONSerialization.jsonObject(with: json) as? [String: Any],
              let windows = root["windows"] as? [[String: Any]] else { return nil }
        return windows.map { w in
            let tabsRaw = w["tabs"] as? [[String: Any]] ?? []
            let selected = ((w["selected"] as? NSNumber)?.intValue ?? 1) - 1
            var tabs: [Tab] = []
            for (i, t) in tabsRaw.enumerated() {
                let entries = t["entries"] as? [[String: Any]] ?? []
                guard !entries.isEmpty else { continue }
                let current = min(max(((t["index"] as? NSNumber)?.intValue ?? entries.count) - 1, 0), entries.count - 1)
                let entry = entries[current]
                guard let url = entry["url"] as? String else { continue }
                tabs.append(Tab(url: url, title: entry["title"] as? String ?? "", index: i, selected: i == selected))
            }
            return Window(tabs: tabs)
        }
    }

    /// mozLz4 = "mozLz40\0" + UInt32 (little endian) decompressed size + raw LZ4 block.
    static func decodeMozLz4(_ data: Data) -> Data? {
        let magic = Data("mozLz40\0".utf8)
        guard data.count > 12, data.prefix(8) == magic else { return nil }
        let sizeBytes = [UInt8](data[data.startIndex + 8 ..< data.startIndex + 12])
        let size = Int(sizeBytes[0]) | Int(sizeBytes[1]) << 8 | Int(sizeBytes[2]) << 16 | Int(sizeBytes[3]) << 24
        guard size > 0, size < 200_000_000 else { return nil }
        let payload = data.subdata(in: (data.startIndex + 12) ..< data.endIndex)
        var output = Data(count: size)
        let written = output.withUnsafeMutableBytes { (dst: UnsafeMutableRawBufferPointer) -> Int in
            payload.withUnsafeBytes { (src: UnsafeRawBufferPointer) -> Int in
                guard let d = dst.bindMemory(to: UInt8.self).baseAddress,
                      let s = src.bindMemory(to: UInt8.self).baseAddress else { return 0 }
                return compression_decode_buffer(d, size, s, payload.count, nil, COMPRESSION_LZ4_RAW)
            }
        }
        guard written > 0 else { return nil }
        return output.prefix(written)
    }
}
