import XCTest
@testable import FocusGate

final class CoreLogicTests: XCTestCase {
    private func date(_ y: Int, _ m: Int, _ d: Int, _ h: Int, _ min: Int) -> Date {
        var c = DateComponents()
        c.year = y; c.month = m; c.day = d; c.hour = h; c.minute = min
        return Calendar.current.date(from: c)!
    }

    func testDomainNormalization() {
        XCTAssertEqual(DomainPattern.normalize("https://www.YouTube.com/"), "youtube.com")
        XCTAssertEqual(DomainPattern.normalize("*.reddit.com"), "reddit.com")
        XCTAssertEqual(DomainPattern.normalize("youtube.com/shorts/"), "youtube.com/shorts")
        XCTAssertNil(DomainPattern.normalize("not a domain"))
        XCTAssertNil(DomainPattern.normalize("foo"))
    }

    func testDomainMatching() {
        let p = DomainPattern("youtube.com")!
        XCTAssertTrue(p.matches(URLParts("https://m.youtube.com/watch?v=1")!))
        XCTAssertTrue(p.matches(URLParts("youtube.com/feed")!))
        XCTAssertFalse(p.matches(URLParts("https://notyoutube.com")!))
        let shorts = DomainPattern("youtube.com/shorts")!
        XCTAssertTrue(shorts.matches(URLParts("https://www.youtube.com/shorts/abc")!))
        XCTAssertFalse(shorts.matches(URLParts("https://www.youtube.com/watch?v=1")!))
        XCTAssertNil(URLParts("about:blank"))
        XCTAssertTrue(URLParts("http://127.0.0.1:47615/b/abc")!.isLocal)
    }

    func testScheduleWindows() {
        var w = TimeWindow()
        w.weekdays = [2] // Monday
        w.startMinute = 22 * 60
        w.endMinute = 6 * 60
        // 2026-12-14 is a Monday
        XCTAssertTrue(w.contains(date(2026, 12, 14, 23, 0)))
        XCTAssertTrue(w.contains(date(2026, 12, 15, 5, 59))) // Tuesday early morning
        XCTAssertFalse(w.contains(date(2026, 12, 15, 6, 0)))
        XCTAssertFalse(w.contains(date(2026, 12, 14, 21, 59)))
    }

    func testNextScheduleEnd() {
        var rule = BlockRule(name: "t", domains: ["x.com"])
        rule.useSchedule = true
        var w = TimeWindow()
        w.weekdays = Weekdays.all
        w.startMinute = 9 * 60
        w.endMinute = 17 * 60
        rule.schedule = [w]
        let now = date(2026, 12, 15, 10, 0)
        XCTAssertEqual(rule.nextScheduleEnd(after: now), date(2026, 12, 15, 17, 0))
        XCTAssertEqual(rule.nextScheduleStart(after: date(2026, 12, 15, 18, 0)), date(2026, 12, 16, 9, 0))
    }

    func testDecisionFullBlockWinsAndUnlock() {
        let now = date(2026, 12, 15, 12, 0)
        var limit = BlockRule(name: "yt", domains: ["youtube.com"], mode: .limit)
        limit.limit.cooldownMinutes = 180
        let url = URLParts("https://youtube.com/watch")!

        var state = RuleState()
        state.unlockedUntil = now.addingTimeInterval(600)
        let snap = DecisionSnapshot(rules: [limit], states: [limit.id: state], settings: AppSettings())
        XCTAssertNil(snap.blockingRule(for: url, now: now))
        XCTAssertEqual(snap.blockingRule(for: url, now: now.addingTimeInterval(601)), limit.id)

        let full = BlockRule(name: "full", domains: ["youtube.com"], mode: .fullBlock)
        let snap2 = DecisionSnapshot(rules: [limit, full], states: [limit.id: state], settings: AppSettings())
        XCTAssertEqual(snap2.blockingRule(for: url, now: now), full.id)
    }

    func testLimitValidation() {
        var l = LimitConfig()
        l.unlockMode = .preset
        l.presetMinutes = [5, 10]
        XCTAssertTrue(l.isValid(minutes: 10))
        XCTAssertFalse(l.isValid(minutes: 7))
        l.unlockMode = .custom
        l.maxCustomMinutes = 20
        XCTAssertTrue(l.isValid(minutes: 7))
        XCTAssertFalse(l.isValid(minutes: 21))
        l.unlockMode = .both
        XCTAssertTrue(l.isValid(minutes: 5))
        XCTAssertFalse(l.isValid(minutes: 0))
    }

    func testLocks() {
        let now = Date()
        let pw = LockConfig.password("geheim123", now: now)
        XCTAssertTrue(pw.isActive(at: now))
        XCTAssertTrue(pw.verify(password: "geheim123"))
        XCTAssertFalse(pw.verify(password: "falsch"))

        // Timer: a foreground countdown – it never runs out in the background.
        let timer = LockConfig.timer(seconds: 3600, now: now)
        XCTAssertTrue(timer.isAttendedCountdown)
        XCTAssertEqual(timer.countdownSeconds, 3600)
        XCTAssertTrue(timer.isActive(at: now.addingTimeInterval(10 * 3600)))

        let date = LockConfig.date(now.addingTimeInterval(3600), now: now)
        XCTAssertFalse(date.isAttendedCountdown)
        XCTAssertTrue(date.isActive(at: now.addingTimeInterval(3599)))
        XCTAssertFalse(date.isActive(at: now.addingTimeInterval(3601)))

        // Attended (default): never expires by wall-clock time, only via the foreground countdown.
        var attended = LockConfig.delay(minutes: 30, now: now)
        XCTAssertTrue(attended.requiresAttention)
        attended.unlockRequestedAt = now
        XCTAssertTrue(attended.isActive(at: now.addingTimeInterval(99999)))

        var delay = LockConfig.delay(minutes: 30, now: now)
        delay.requiresAttention = false
        XCTAssertTrue(delay.isActive(at: now.addingTimeInterval(99999)))
        delay.unlockRequestedAt = now
        XCTAssertTrue(delay.isActive(at: now.addingTimeInterval(29 * 60)))
        XCTAssertFalse(delay.isActive(at: now.addingTimeInterval(31 * 60)))
    }

    func testConfigDecodingIsTolerant() throws {
        let json = #"{"rules":[{"name":"Old","domains":["x.com"]}]}"#
        let cfg = try JSONDecoder().decode(ConfigData.self, from: Data(json.utf8))
        XCTAssertEqual(cfg.rules.first?.mode, .fullBlock)
        XCTAssertEqual(cfg.rules.first?.limit.cooldownMinutes, 180)
        XCTAssertTrue(cfg.settings.launchAtLogin)
    }

    func testHTTPParsing() {
        let raw = "POST /api/unlock HTTP/1.1\r\nHost: x\r\nContent-Type: application/json\r\nContent-Length: 2\r\n\r\n{}"
        let req = HTTPRequest.parse(Data(raw.utf8))
        XCTAssertEqual(req?.method, "POST")
        XCTAssertEqual(req?.path, "/api/unlock")
        XCTAssertEqual(req?.body, Data("{}".utf8))
        XCTAssertNil(HTTPRequest.parse(Data("POST / HTTP/1.1\r\nContent-Length: 5\r\n\r\n{}".utf8)))
    }

    /// Builds an LZ4 block that only contains literals (valid input for COMPRESSION_LZ4_RAW).
    private func mozLz4(_ text: String) -> Data {
        let bytes = Array(text.utf8)
        var block: [UInt8] = []
        if bytes.count < 15 {
            block.append(UInt8(bytes.count << 4))
        } else {
            block.append(0xF0)
            var rest = bytes.count - 15
            while rest >= 255 { block.append(255); rest -= 255 }
            block.append(UInt8(rest))
        }
        block += bytes
        var data = Data("mozLz40\0".utf8)
        let n = UInt32(bytes.count)
        data += [UInt8(n & 0xff), UInt8((n >> 8) & 0xff), UInt8((n >> 16) & 0xff), UInt8(n >> 24)]
        data += block
        return data
    }

    func testMozLz4Decoding() {
        XCTAssertEqual(FirefoxSession.decodeMozLz4(mozLz4("hello")), Data("hello".utf8))
        XCTAssertNil(FirefoxSession.decodeMozLz4(Data("not lz4".utf8)))
    }

    func testFirefoxSessionParsing() throws {
        let json = """
        {"windows":[{"selected":2,"tabs":[
          {"index":2,"entries":[{"url":"https://example.com","title":"Ex"},{"url":"https://www.youtube.com/watch?v=1","title":"Video - YouTube"}]},
          {"index":1,"entries":[{"url":"https://news.example.org","title":"News"}]}
        ]}]}
        """
        let file = FileManager.default.temporaryDirectory.appendingPathComponent("fg-test-recovery.jsonlz4")
        try mozLz4(json).write(to: file)
        defer { try? FileManager.default.removeItem(at: file) }
        let windows = try XCTUnwrap(FirefoxSession.load(file))
        XCTAssertEqual(windows.count, 1)
        let tabs = windows[0].tabs
        XCTAssertEqual(tabs.count, 2)
        XCTAssertEqual(tabs[0].url, "https://www.youtube.com/watch?v=1") // current history entry
        XCTAssertFalse(tabs[0].selected)
        XCTAssertTrue(tabs[1].selected)
        XCTAssertEqual(windows[0].selectedTitle, "News")
    }

    func testOldLocksDecodeAsAttended() throws {
        let json = #"{"kind":"delay","delayMinutes":10,"createdAt":0}"#
        let lock = try JSONDecoder().decode(LockConfig.self, from: Data(json.utf8))
        XCTAssertTrue(lock.requiresAttention)
    }

    func testLegacyTimerLockBecomesForegroundCountdown() throws {
        // Written by version 1.2: timer with an end date, 2 hours after creation.
        let json = #"{"kind":"timer","until":7200,"createdAt":0}"#
        let lock = try JSONDecoder().decode(LockConfig.self, from: Data(json.utf8))
        XCTAssertTrue(lock.isAttendedCountdown)
        XCTAssertEqual(lock.countdownSeconds, 7200)
        XCTAssertNil(lock.until)
        XCTAssertTrue(lock.isActive(at: Date(timeIntervalSinceReferenceDate: 99_999)))
    }
}
