import Foundation
import Network

/// Maps short random tokens to the original URL of a blocked page.
final class TokenRegistry {
    struct Entry {
        let url: String
        let ruleID: UUID
        let created: Date
        var shownAt: Date?
    }

    private let lock = NSLock()
    private var entries: [String: Entry] = [:]
    private var _port: UInt16 = 47615

    var port: UInt16 {
        get { lock.lock(); defer { lock.unlock() }; return _port }
        set { lock.lock(); _port = newValue; lock.unlock() }
    }

    func blockURL(original: String, ruleID: UUID) -> String {
        lock.lock(); defer { lock.unlock() }
        let now = Date()
        if entries.count > 300 {
            entries = entries.filter { now.timeIntervalSince($0.value.created) < 12 * 3600 }
        }
        if let existing = entries.first(where: { $0.value.url == original && $0.value.ruleID == ruleID && now.timeIntervalSince($0.value.created) < 30 }) {
            return "http://127.0.0.1:\(_port)/b/\(existing.key)"
        }
        let alphabet = Array("abcdefghijkmnopqrstuvwxyz23456789")
        let token = String((0..<10).map { _ in alphabet.randomElement()! })
        entries[token] = Entry(url: original, ruleID: ruleID, created: now)
        return "http://127.0.0.1:\(_port)/b/\(token)"
    }

    /// Returns the entry and whether this is the first time the page is shown; resets the "shown" time.
    func touch(_ token: String) -> (entry: Entry, first: Bool)? {
        lock.lock(); defer { lock.unlock() }
        guard var e = entries[token] else { return nil }
        let first = e.shownAt == nil
        e.shownAt = Date()
        entries[token] = e
        return (e, first)
    }

    func entry(_ token: String) -> Entry? {
        lock.lock(); defer { lock.unlock() }
        return entries[token]
    }
}

struct HTTPRequest {
    let method: String
    let path: String
    let headers: [String: String]
    let body: Data

    static func parse(_ data: Data) -> HTTPRequest? {
        guard let headerEnd = data.range(of: Data("\r\n\r\n".utf8)) else { return nil }
        let head = String(decoding: data[data.startIndex..<headerEnd.lowerBound], as: UTF8.self)
        var lines = head.components(separatedBy: "\r\n")
        guard !lines.isEmpty else { return nil }
        let requestLine = lines.removeFirst().split(separator: " ")
        guard requestLine.count >= 2 else { return nil }
        var headers: [String: String] = [:]
        for line in lines {
            guard let colon = line.firstIndex(of: ":") else { continue }
            let name = line[..<colon].trimmingCharacters(in: .whitespaces).lowercased()
            let value = line[line.index(after: colon)...].trimmingCharacters(in: .whitespaces)
            headers[name] = value
        }
        let length = Int(headers["content-length"] ?? "0") ?? 0
        let bodyStart = headerEnd.upperBound
        guard data.endIndex - bodyStart >= length else { return nil }
        let body = data.subdata(in: bodyStart..<(bodyStart + length))
        let target = String(requestLine[1])
        let path = target.split(separator: "?", maxSplits: 1).first.map(String.init) ?? target
        return HTTPRequest(method: String(requestLine[0]).uppercased(), path: path, headers: headers, body: body)
    }
}

/// Tiny HTTP server on 127.0.0.1 that serves the "blocked" page and the unlock API.
final class BlockServer {
    private let registry: TokenRegistry
    private let store: AppStore
    private var listener: NWListener?

    init(registry: TokenRegistry, store: AppStore) {
        self.registry = registry
        self.store = store
    }

    @discardableResult
    func start() -> Bool {
        for port: UInt16 in [47615, 47616, 47617, 47618, 47619, 47620, 51615, 52615] where BlockServer.portIsFree(port) {
            if startListener(port: port) {
                registry.port = port
                return true
            }
        }
        NSLog("FocusGate: could not start block page server")
        return false
    }

    private func startListener(port: UInt16) -> Bool {
        guard let nwPort = NWEndpoint.Port(rawValue: port) else { return false }
        let params = NWParameters.tcp
        params.allowLocalEndpointReuse = true
        params.requiredLocalEndpoint = .hostPort(host: .ipv4(.loopback), port: nwPort)
        guard let l = try? NWListener(using: params) else { return false }
        l.newConnectionHandler = { [weak self] connection in
            self?.accept(connection)
        }
        l.stateUpdateHandler = { state in
            if case .failed(let error) = state { NSLog("FocusGate server failed: \(error)") }
        }
        l.start(queue: .main)
        listener = l
        return true
    }

    static func portIsFree(_ port: UInt16) -> Bool {
        let fd = socket(AF_INET, SOCK_STREAM, 0)
        guard fd >= 0 else { return false }
        defer { close(fd) }
        var yes: Int32 = 1
        setsockopt(fd, SOL_SOCKET, SO_REUSEADDR, &yes, socklen_t(MemoryLayout<Int32>.size))
        var addr = sockaddr_in()
        addr.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
        addr.sin_family = sa_family_t(AF_INET)
        addr.sin_port = port.bigEndian
        addr.sin_addr.s_addr = inet_addr("127.0.0.1")
        let result = withUnsafePointer(to: &addr) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                bind(fd, $0, socklen_t(MemoryLayout<sockaddr_in>.size))
            }
        }
        return result == 0
    }

    private func accept(_ connection: NWConnection) {
        connection.start(queue: .main)
        receive(connection, buffer: Data())
    }

    private func receive(_ connection: NWConnection, buffer: Data) {
        connection.receive(minimumIncompleteLength: 1, maximumLength: 65536) { [weak self] data, _, isComplete, error in
            guard let self else { connection.cancel(); return }
            var buf = buffer
            if let data { buf.append(data) }
            if let request = HTTPRequest.parse(buf) {
                let response = self.handle(request)
                connection.send(content: response, completion: .contentProcessed { _ in connection.cancel() })
            } else if isComplete || error != nil || buf.count > 1_000_000 {
                connection.cancel()
            } else {
                self.receive(connection, buffer: buf)
            }
        }
    }

    // MARK: Routing

    private func handle(_ req: HTTPRequest) -> Data {
        if req.method == "GET" && req.path.hasPrefix("/b/") {
            let token = String(req.path.dropFirst(3))
            return Self.response(200, "text/html; charset=utf-8", Data(blockPage(token: token).utf8))
        }
        if req.method == "POST" && req.path == "/api/unlock" {
            return Self.json(unlock(req))
        }
        if req.method == "GET" && req.path == "/" {
            return Self.response(200, "text/html; charset=utf-8", Data(BlockPage.render(BlockPage.Model(host: nil, ruleName: nil, status: .generic, token: "", attempts: 0)).utf8))
        }
        if req.path == "/favicon.ico" {
            return Self.response(204, "image/x-icon", Data())
        }
        return Self.response(404, "text/plain; charset=utf-8", Data("Not found".utf8))
    }

    private func blockPage(token: String) -> String {
        guard let touched = registry.touch(token) else {
            return BlockPage.render(.init(host: nil, ruleName: nil, status: .generic, token: token, attempts: 0))
        }
        let entry = touched.entry
        let first = touched.first
        let now = TrustedClock.shared.now
        let parts = URLParts(entry.url)
        let snapshot = store.decisions.get()
        guard let parts, let blockingID = snapshot.blockingRule(for: parts, now: now), let rule = store.rule(blockingID) else {
            return BlockPage.render(.init(host: parts?.host, ruleName: nil, status: .free(url: entry.url), token: token, attempts: 0))
        }
        if first { store.recordAttempt(rule.id) }
        let attempts = store.attemptsToday(rule.id)
        let status: BlockPage.Status
        switch rule.mode {
        case .fullBlock:
            status = .fullBlock(until: rule.nextScheduleEnd(after: now), now: now)
        case .limit:
            switch store.limitStatus(for: rule, at: now) {
            case .unlocked:
                status = .free(url: entry.url)
            case .cooldown(let until):
                status = .cooldown(remaining: until.timeIntervalSince(now), until: until, now: now)
            case .exhausted:
                status = .exhausted(max: rule.limit.maxUnlocksPerDay)
            case .available(let left):
                status = .available(limit: rule.limit, left: left)
            }
        }
        return BlockPage.render(.init(host: parts.host, ruleName: rule.name, status: status, token: token, attempts: attempts))
    }

    private func unlock(_ req: HTTPRequest) -> [String: Any] {
        guard req.headers["content-type"]?.contains("application/json") == true,
              let obj = try? JSONSerialization.jsonObject(with: req.body) as? [String: Any],
              let token = obj["token"] as? String,
              let minutes = (obj["minutes"] as? NSNumber)?.intValue else {
            return ["ok": false, "error": "Ungültige Anfrage."]
        }
        guard let entry = registry.entry(token), let parts = URLParts(entry.url) else {
            return ["ok": false, "error": "Diese Seite ist abgelaufen. Bitte die Webseite neu aufrufen."]
        }
        let now = TrustedClock.shared.now
        guard let blockingID = store.decisions.get().blockingRule(for: parts, now: now) else {
            return ["ok": true, "redirect": entry.url]
        }
        guard let rule = store.rule(blockingID), rule.mode == .limit else {
            return ["ok": false, "error": "Diese Seite ist vollständig blockiert."]
        }
        let pause = TimeInterval(rule.limit.pauseSeconds)
        if let shown = entry.shownAt, Date().timeIntervalSince(shown) + 0.75 < pause {
            return ["ok": false, "error": "Bitte warte die Bedenkzeit ab."]
        }
        do {
            try store.startSession(rule.id, minutes: minutes)
        } catch {
            return ["ok": false, "error": error.localizedDescription]
        }
        // Another limit rule might still block the URL – then the page will simply show again.
        return ["ok": true, "redirect": entry.url]
    }

    // MARK: Responses

    private static func json(_ object: [String: Any]) -> Data {
        let body = (try? JSONSerialization.data(withJSONObject: object)) ?? Data("{}".utf8)
        return response(200, "application/json; charset=utf-8", body)
    }

    private static func response(_ status: Int, _ contentType: String, _ body: Data) -> Data {
        let reason: String
        switch status {
        case 200: reason = "OK"
        case 204: reason = "No Content"
        case 404: reason = "Not Found"
        default: reason = "Status"
        }
        var head = "HTTP/1.1 \(status) \(reason)\r\n"
        head += "Content-Type: \(contentType)\r\n"
        head += "Content-Length: \(body.count)\r\n"
        head += "Cache-Control: no-store\r\n"
        head += "Referrer-Policy: no-referrer\r\n"
        head += "X-Frame-Options: DENY\r\n"
        head += "Connection: close\r\n\r\n"
        var data = Data(head.utf8)
        data.append(body)
        return data
    }
}
