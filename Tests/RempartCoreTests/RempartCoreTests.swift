import XCTest
@testable import RempartCore

final class ScheduleTests: XCTestCase {
    var calendar: Calendar = {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = TimeZone(identifier: "Europe/Zurich")!
        return c
    }()

    /// Wednesday 25 November 2026 at hh:mm.
    func wednesday(_ hour: Int, _ minute: Int = 0) -> Date {
        calendar.date(from: DateComponents(year: 2026, month: 11, day: 25, hour: hour, minute: minute))!
    }

    func week(_ slots: [TimeSlot], days: [Int] = [1, 2, 3, 4, 5, 6, 7]) -> [DayPlan] {
        DayPlan.displayOrder.map { DayPlan(id: $0, enabled: days.contains($0), slots: slots) }
    }

    func testActiveWindowInsideSlot() {
        let w = week([TimeSlot(start: 9 * 60, end: 12 * 60)])
        let window = ScheduleEngine.activeWindow(at: wednesday(10), week: w, calendar: calendar)
        XCTAssertEqual(window?.start, wednesday(9))
        XCTAssertEqual(window?.end, wednesday(12))
        XCTAssertNil(ScheduleEngine.activeWindow(at: wednesday(12), week: w, calendar: calendar))
        XCTAssertNil(ScheduleEngine.activeWindow(at: wednesday(8, 59), week: w, calendar: calendar))
    }

    func testDisabledDayIsIgnored() {
        let w = week([TimeSlot(start: 9 * 60, end: 12 * 60)], days: [2]) // Monday only
        XCTAssertNil(ScheduleEngine.activeWindow(at: wednesday(10), week: w, calendar: calendar))
    }

    func testAdjacentSlotsAreMerged() {
        let w = week([TimeSlot(start: 7 * 60, end: 12 * 60), TimeSlot(start: 12 * 60, end: 19 * 60)])
        let window = ScheduleEngine.activeWindow(at: wednesday(8), week: w, calendar: calendar)
        XCTAssertEqual(window?.end, wednesday(19))
    }

    func testOvernightSlot() {
        let w = week([TimeSlot(start: 22 * 60, end: 7 * 60)], days: [3]) // Tuesday night → Wednesday morning
        let window = ScheduleEngine.activeWindow(at: wednesday(6), week: w, calendar: calendar)
        XCTAssertEqual(window?.end, wednesday(7))
        XCTAssertNil(ScheduleEngine.activeWindow(at: wednesday(23), week: w, calendar: calendar))
    }

    func testNextWindow() {
        let w = week([TimeSlot(start: 9 * 60, end: 12 * 60)], days: [5]) // Thursday
        let next = ScheduleEngine.nextWindow(after: wednesday(10), week: w, calendar: calendar)
        XCTAssertEqual(next?.start, calendar.date(byAdding: .day, value: 1, to: wednesday(9)))
    }

    func testSlotEndingAtMidnight() {
        // Created by dragging to the end of the row: 22:00 → 24:00, stored as end = 0.
        let w = week([TimeSlot(start: 22 * 60, end: 0)], days: [4]) // Wednesday
        let window = ScheduleEngine.activeWindow(at: wednesday(23), week: w, calendar: calendar)
        XCTAssertEqual(window?.start, wednesday(22))
        XCTAssertEqual(window?.end, calendar.date(byAdding: .day, value: 1, to: wednesday(0)))
        XCTAssertTrue(RempartConfig(week: w).sanitized().week.first { $0.id == 4 }!.slots.count == 1)
    }

    func testOverlappingSlotsMerge() {
        let w = week([TimeSlot(start: 9 * 60, end: 12 * 60), TimeSlot(start: 11 * 60, end: 14 * 60)])
        XCTAssertEqual(ScheduleEngine.activeWindow(at: wednesday(10), week: w, calendar: calendar)?.end, wednesday(14))
    }

    func testInvalidSlotIgnored() {
        let w = week([TimeSlot(start: 600, end: 600)])
        XCTAssertNil(ScheduleEngine.activeWindow(at: wednesday(10), week: w, calendar: calendar))
    }
}

final class SessionPolicyTests: XCTestCase {
    let now = Date(timeIntervalSince1970: 1_800_000_000)

    func testExtendNeverShortens() {
        let config = RempartConfig(blocklist: ["a.com"])
        let s1 = SessionPolicy.extend(nil, until: now + 3600, config: config, now: now)
        let s2 = SessionPolicy.extend(s1, until: now + 600, config: config, now: now)
        XCTAssertEqual(s2.endDate, now + 3600)
        let s3 = SessionPolicy.extend(s2, until: now + 7200, config: config, now: now)
        XCTAssertEqual(s3.endDate, now + 7200)
    }

    func testExpiredSessionIsReplaced() {
        let config = RempartConfig(blocklist: ["a.com"])
        let old = SessionPolicy.extend(nil, until: now - 10, config: RempartConfig(blocklist: ["old.com"]), now: now - 100)
        let fresh = SessionPolicy.extend(old, until: now + 60, config: config, now: now)
        XCTAssertEqual(fresh.entries, ["a.com"])
    }

    func testBlocklistOnlyGrowsDuringSession() {
        let session = SessionPolicy.extend(nil, until: now + 3600, config: RempartConfig(blocklist: ["a.com", "b.com"]), now: now)
        let merged = SessionPolicy.merge(session, with: RempartConfig(blocklist: ["b.com", "c.com"]))
        XCTAssertEqual(merged.entries, ["a.com", "b.com", "c.com"])
    }

    func testAllowlistOnlyShrinksDuringSession() {
        let session = SessionPolicy.extend(nil, until: now + 3600,
                                           config: RempartConfig(blocklist: ["a.com", "b.com"], allowlistMode: true), now: now)
        let merged = SessionPolicy.merge(session, with: RempartConfig(blocklist: ["b.com", "c.com"], allowlistMode: true))
        XCTAssertEqual(merged.entries, ["b.com"])
    }

    func testModeChangeIgnoredDuringSession() {
        let session = SessionPolicy.extend(nil, until: now + 3600, config: RempartConfig(blocklist: ["a.com"]), now: now)
        let merged = SessionPolicy.merge(session, with: RempartConfig(blocklist: [], allowlistMode: true))
        XCTAssertEqual(merged, session)
    }
}

final class BlockEntryTests: XCTestCase {
    func parse(_ s: String) -> String? { BlockEntry.parse(s)?.description }

    func testParsing() {
        XCTAssertEqual(parse("Example.com"), "example.com")
        XCTAssertEqual(parse("https://www.example.com/some/path?q=1"), "www.example.com")
        XCTAssertEqual(parse("*.example.com"), "example.com")
        XCTAssertEqual(parse("example.com:443"), "example.com:443")
        XCTAssertEqual(parse("1.2.3.4"), "1.2.3.4")
        XCTAssertEqual(parse("10.0.0.0/8"), "10.0.0.0/8")
        XCTAssertEqual(parse("10.0.0.0/8:80"), "10.0.0.0/8:80")
        XCTAssertEqual(parse("2001:db8::1"), "2001:db8::1")
        XCTAssertEqual(parse("[2001:db8::1]:443"), "[2001:db8::1]:443")
        XCTAssertEqual(parse("example.com."), "example.com")
    }

    func testRejects() {
        XCTAssertNil(parse(""))
        XCTAssertNil(parse("# comment"))
        XCTAssertNil(parse("localhost"))
        XCTAssertNil(parse("exa mple.com"))
        XCTAssertNil(parse("example.com:99999"))
        XCTAssertNil(parse("1.2.3.4/40"))
        XCTAssertNil(parse("-bad.com"))
    }

    func testNormalizedListDeduplicates() {
        XCTAssertEqual(BlockEntry.normalizedList(["a.com", "A.com", "https://a.com/x", "bad", "b.com"]), ["a.com", "b.com"])
    }

    func testDomainExpansion() {
        XCTAssertEqual(DomainExpander.domains(for: "example.com", includeCommon: true), ["example.com", "www.example.com"])
        XCTAssertEqual(DomainExpander.domains(for: "www.example.com", includeCommon: true), ["www.example.com", "example.com"])
        XCTAssertEqual(DomainExpander.domains(for: "example.com", includeCommon: false), ["example.com"])
        XCTAssertTrue(DomainExpander.domains(for: "twitter.com", includeCommon: true).contains("api.twitter.com"))
    }

    func testGoogleDetection() {
        XCTAssertTrue(DomainExpander.isGoogle("google.com"))
        XCTAssertTrue(DomainExpander.isGoogle("mail.google.co.uk"))
        XCTAssertFalse(DomainExpander.isGoogle("youtube.com"))
        XCTAssertFalse(DomainExpander.isGoogle("googleusercontent.com"))
    }
}

final class SystemFilesTests: XCTestCase {
    let hosts = "##\n# Host Database\n##\n127.0.0.1\tlocalhost\n::1 localhost\n10.0.0.5 nas.local\n"

    func testHostsRoundTrip() {
        let blocked = HostsFileEditor.addingBlock(domains: ["a.com", "www.a.com"], to: hosts)
        XCTAssertTrue(HostsFileEditor.containsBlock(blocked))
        XCTAssertTrue(blocked.contains("0.0.0.0\ta.com\n"))
        XCTAssertTrue(blocked.contains("::\twww.a.com\n"))
        XCTAssertTrue(blocked.hasPrefix(hosts))
        XCTAssertEqual(HostsFileEditor.removingBlock(from: blocked), hosts)
    }

    func testHostsReapplyReplacesBlock() {
        let once = HostsFileEditor.addingBlock(domains: ["a.com"], to: hosts)
        let twice = HostsFileEditor.addingBlock(domains: ["b.com"], to: once)
        XCTAssertFalse(twice.contains("a.com"))
        XCTAssertEqual(twice.components(separatedBy: HostsFileEditor.beginMarker).count, 2)
    }

    func testPFConfRoundTrip() {
        let conf = "scrub-anchor \"com.apple/*\"\nanchor \"com.apple/*\"\nload anchor \"com.apple\" from \"/etc/pf.anchors/com.apple\"\n"
        let added = PFConfigEditor.addingAnchor(to: conf, name: "rempart", path: "/etc/pf.anchors/rempart")
        XCTAssertTrue(PFConfigEditor.containsAnchor(added, name: "rempart", path: "/etc/pf.anchors/rempart"))
        XCTAssertEqual(PFConfigEditor.addingAnchor(to: added, name: "rempart", path: "/etc/pf.anchors/rempart"), added)
        XCTAssertEqual(PFConfigEditor.removingAnchor(from: added, name: "rempart", path: "/etc/pf.anchors/rempart"), conf)
    }

    func testBlocklistRules() {
        let rules = PFConfigEditor.anchorRules(
            targets: [PFTarget(address: "1.2.3.4"), PFTarget(address: "10.0.0.0/8"), PFTarget(address: "5.6.7.8", port: 443)],
            allowlist: false, allowLocalNetworks: true)
        XCTAssertTrue(rules.contains("table <rempart_targets> persist { 1.2.3.4 10.0.0.0/8 }"))
        XCTAssertTrue(rules.contains("block return out quick proto { tcp udp } from any to <rempart_targets>"))
        XCTAssertTrue(rules.contains("block return out quick proto { tcp udp } from any to 5.6.7.8 port 443"))
        XCTAssertFalse(rules.contains("from any to any\n"))
    }

    func testAllowlistRulesEndWithBlockAll() {
        let rules = PFConfigEditor.anchorRules(targets: [PFTarget(address: "1.2.3.4")], allowlist: true, allowLocalNetworks: true)
        let lines = rules.split(separator: "\n")
        XCTAssertEqual(lines.last, "block return out quick proto { tcp udp } from any to any")
        XCTAssertTrue(rules.contains("pass out quick proto { tcp udp } from any to <rempart_targets>"))
        XCTAssertTrue(rules.contains("192.168.0.0/16"))
        // The table must be declared before it is used.
        XCTAssertTrue(lines[1].hasPrefix("table"))
    }
}

final class ConfigTests: XCTestCase {
    func testDecodesLegacySchedulerWeek() throws {
        let json = """
        [{"id":2,"name":"Monday","enabled":true,"slots":[{"id":"\(UUID().uuidString)","start":420,"end":720}]}]
        """
        let week = try JSONDecoder().decode([DayPlan].self, from: Data(json.utf8))
        XCTAssertEqual(week.first?.slots.first?.end, 720)
    }

    func testSanitizedFillsWeekAndNormalizes() {
        let config = RempartConfig(week: [DayPlan(id: 2, enabled: true, slots: [TimeSlot(start: 5, end: 5)])],
                                   blocklist: ["A.com", "a.com", "nope"]).sanitized()
        XCTAssertEqual(config.week.map(\.id), DayPlan.displayOrder)
        XCTAssertEqual(config.week.first?.slots, [])
        XCTAssertEqual(config.blocklist, ["a.com"])
    }

    func testRequestRoundTrip() throws {
        let request = DaemonRequest.startBlock(minutes: 45)
        let data = try RempartJSON.encoder.encode(request)
        XCTAssertFalse(data.contains(0x0A))
        XCTAssertEqual(try RempartJSON.decoder.decode(DaemonRequest.self, from: data), request)
    }

    func testDefaultConfigNeverStartsABlock() {
        XCTAssertFalse(RempartConfig().scheduleEnabled)
    }
}
