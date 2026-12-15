import Foundation

/// A clock that cannot be fooled by changing the system time.
///
/// Time is anchored to a monotonic counter (which keeps running while the Mac sleeps)
/// and, whenever the network is available, corrected using the HTTP `Date` header of a
/// well-known server. The anchor survives app restarts within the same boot session.
final class TrustedClock {
    static let shared = TrustedClock()

    private let lock = NSLock()
    private var anchorDate: Date
    private var anchorMono: UInt64
    private(set) var lastNetworkSync: Date?
    private let defaultsKey = "trustedClock.anchor"

    private init() {
        let mono = TrustedClock.monotonicNanos()
        let boot = TrustedClock.bootSessionID()
        var date = Date()
        if let saved = UserDefaults.standard.dictionary(forKey: defaultsKey),
           let savedBoot = saved["boot"] as? String,
           let savedDate = (saved["date"] as? NSNumber)?.doubleValue,
           let savedMono = (saved["mono"] as? NSNumber)?.uint64Value {
            let stored = Date(timeIntervalSince1970: savedDate)
            if savedBoot == boot, mono >= savedMono {
                // Same boot: continue the trusted timeline, ignore any system clock changes.
                date = stored.addingTimeInterval(Double(mono - savedMono) / 1_000_000_000)
            } else if stored > date {
                // New boot but system clock is behind the last trusted time – never go backwards.
                date = stored
            }
        }
        anchorDate = date
        anchorMono = mono
    }

    var now: Date {
        lock.lock(); defer { lock.unlock() }
        let delta = Double(TrustedClock.monotonicNanos() &- anchorMono) / 1_000_000_000
        return anchorDate.addingTimeInterval(delta)
    }

    /// Difference between trusted time and the system clock (positive = system clock is behind).
    var systemClockOffset: TimeInterval {
        now.timeIntervalSince(Date())
    }

    func persist() {
        let n = now
        let dict: [String: Any] = [
            "boot": TrustedClock.bootSessionID(),
            "date": n.timeIntervalSince1970,
            "mono": NSNumber(value: TrustedClock.monotonicNanos()),
        ]
        UserDefaults.standard.set(dict, forKey: defaultsKey)
    }

    func syncWithNetwork() {
        let servers = ["https://www.apple.com", "https://www.google.com", "https://www.cloudflare.com"]
        trySync(servers: servers[...])
    }

    private func trySync(servers: ArraySlice<String>) {
        guard let first = servers.first, let url = URL(string: first) else { return }
        var request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalAndRemoteCacheData, timeoutInterval: 8)
        request.httpMethod = "HEAD"
        let sentMono = TrustedClock.monotonicNanos()
        URLSession.shared.dataTask(with: request) { [weak self] _, response, _ in
            guard let self else { return }
            guard let http = response as? HTTPURLResponse,
                  let header = http.value(forHTTPHeaderField: "Date"),
                  let serverDate = TrustedClock.httpDateFormatter.date(from: header) else {
                self.trySync(servers: servers.dropFirst())
                return
            }
            let receivedMono = TrustedClock.monotonicNanos()
            let rtt = Double(receivedMono &- sentMono) / 1_000_000_000
            // The Date header has 1 s resolution: add half a second plus half the round trip.
            let estimate = serverDate.addingTimeInterval(0.5 + rtt / 2)
            self.lock.lock()
            self.anchorDate = estimate
            self.anchorMono = receivedMono
            self.lastNetworkSync = estimate
            self.lock.unlock()
            self.persist()
        }.resume()
    }

    private static let httpDateFormatter: DateFormatter = {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.timeZone = TimeZone(identifier: "GMT")
        f.dateFormat = "EEE, dd MMM yyyy HH:mm:ss zzz"
        return f
    }()

    static func monotonicNanos() -> UInt64 {
        // CLOCK_MONOTONIC_RAW keeps counting while the system sleeps and is not affected by clock changes.
        clock_gettime_nsec_np(CLOCK_MONOTONIC_RAW)
    }

    static func bootSessionID() -> String {
        var size = 0
        guard sysctlbyname("kern.bootsessionuuid", nil, &size, nil, 0) == 0, size > 0 else { return "unknown" }
        var buffer = [CChar](repeating: 0, count: size)
        guard sysctlbyname("kern.bootsessionuuid", &buffer, &size, nil, 0) == 0 else { return "unknown" }
        return String(cString: buffer)
    }
}
