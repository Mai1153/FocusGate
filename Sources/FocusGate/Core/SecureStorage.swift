import Foundation
import CryptoKit
import IOKit

/// Stores data signed with an HMAC in three places (file, hidden backup, user defaults).
/// Manual edits of the files are detected and the last valid copy is restored.
final class SecureStorage {
    struct Envelope: Codable {
        var data: Data
        var mac: String
    }

    enum LoadResult {
        case ok(Data)
        case recovered(Data)
        case missing
        case corrupt
    }

    let directory: URL
    private let backupDirectory: URL
    private let key: SymmetricKey

    init() {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("FocusGate", isDirectory: true)
        directory = base
        backupDirectory = base.appendingPathComponent(".backup", isDirectory: true)
        try? FileManager.default.createDirectory(at: backupDirectory, withIntermediateDirectories: true)
        let seed = "FocusGate|integrity|v1|" + SecureStorage.platformUUID()
        key = SymmetricKey(data: SHA256.hash(data: Data(seed.utf8)))
    }

    private func primaryURL(_ name: String) -> URL { directory.appendingPathComponent(name) }
    private func backupURL(_ name: String) -> URL { backupDirectory.appendingPathComponent(name + ".bak") }
    private func defaultsKey(_ name: String) -> String { "secure." + name }

    private func mac(for data: Data) -> String {
        Data(HMAC<SHA256>.authenticationCode(for: data, using: key)).base64EncodedString()
    }

    private func encode(_ data: Data) -> Data? {
        try? JSONEncoder().encode(Envelope(data: data, mac: mac(for: data)))
    }

    private func verify(_ raw: Data?) -> Data? {
        guard let raw, let env = try? JSONDecoder().decode(Envelope.self, from: raw) else { return nil }
        guard let expected = Data(base64Encoded: mac(for: env.data)),
              let given = Data(base64Encoded: env.mac),
              expected.count == given.count else { return nil }
        var diff: UInt8 = 0
        for (a, b) in zip(expected, given) { diff |= a ^ b }
        return diff == 0 ? env.data : nil
    }

    func save(_ data: Data, name: String) {
        guard let encoded = encode(data) else { return }
        try? FileManager.default.createDirectory(at: backupDirectory, withIntermediateDirectories: true)
        try? encoded.write(to: primaryURL(name), options: .atomic)
        try? encoded.write(to: backupURL(name), options: .atomic)
        UserDefaults.standard.set(encoded, forKey: defaultsKey(name))
    }

    func load(name: String) -> LoadResult {
        let primary = try? Data(contentsOf: primaryURL(name))
        if let data = verify(primary) { return .ok(data) }
        let backup = try? Data(contentsOf: backupURL(name))
        let defaults = UserDefaults.standard.data(forKey: defaultsKey(name))
        for candidate in [backup, defaults] {
            if let data = verify(candidate) { return .recovered(data) }
        }
        if primary == nil && backup == nil && defaults == nil { return .missing }
        return .corrupt
    }

    /// True if the primary file still contains exactly `expected`.
    func isIntact(name: String, expected: Data) -> Bool {
        let primary = try? Data(contentsOf: primaryURL(name))
        return verify(primary) == expected
    }

    static func platformUUID() -> String {
        let service = IOServiceGetMatchingService(kIOMainPortDefault, IOServiceMatching("IOPlatformExpertDevice"))
        guard service != 0 else { return "unknown" }
        defer { IOObjectRelease(service) }
        let value = IORegistryEntryCreateCFProperty(service, "IOPlatformUUID" as CFString, kCFAllocatorDefault, 0)
        return (value?.takeRetainedValue() as? String) ?? "unknown"
    }
}
