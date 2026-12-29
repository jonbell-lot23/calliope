import XCTest
@testable import Calliope

final class SittingTests: XCTestCase {
    private let t0 = Date(timeIntervalSince1970: 1_800_000_000)

    private func session(_ startMin: Double, active: Double, mode: ActivityMode = .read, estimated: Bool = false,
                         title: String = "A Book") -> ReadingSession {
        let start = t0.addingTimeInterval(startMin * 60)
        var s = ReadingSession(id: UUID(), bookID: UUID(), bookTitle: title, device: .iphone, mode: mode, start: start,
                               end: start.addingTimeInterval(active), timeZone: "UTC")
        s.activeSeconds = active
        s.estimated = estimated
        return s
    }

    func testJoinsCloseSessionsAndDropsGlancesAndEstimates() {
        let sessions = [
            session(0, active: 300),                     // 0–5 min
            session(6, active: 240, title: "Other"),     // starts 1 min after: same sitting
            session(60, active: 10),                     // a glance
            session(120, active: 600, estimated: true),  // reconstructed history
            session(200, active: 420, mode: .listen),
        ]
        let snap = SittingSnapshot.build(sessions, now: t0.addingTimeInterval(300 * 60))
        XCTAssertEqual(snap.sittings.count, 2)
        XCTAssertEqual(snap.sittings[0].seconds, 540)
        XCTAssertEqual(snap.sittings[0].book, "Other")
        XCTAssertFalse(snap.sittings[0].listening)
        XCTAssertTrue(snap.sittings[1].listening)
    }

    func testStatsWindowsAndListeningFilter() {
        let now = t0.addingTimeInterval(14 * 86400)
        let sittings = [
            Sitting(start: now.addingTimeInterval(-10 * 86400), end: now, seconds: 120, listening: false),
            Sitting(start: now.addingTimeInterval(-9 * 86400), end: now, seconds: 240, listening: false),
            Sitting(start: now.addingTimeInterval(-2 * 86400), end: now, seconds: 300, listening: false),
            Sitting(start: now.addingTimeInterval(-1 * 86400), end: now, seconds: 900, listening: false),
            Sitting(start: now.addingTimeInterval(-3600), end: now, seconds: 3600, listening: true),
        ]
        let snap = SittingSnapshot(updated: now, sittings: sittings)
        let reading = SittingStats(snap, includeListening: false, now: now)
        XCTAssertEqual(reading.weekAverage, 10)       // (5 + 15) / 2
        XCTAssertEqual(reading.priorWeekAverage, 3)   // (2 + 4) / 2
        XCTAssertEqual(reading.weekReached(goal: 10), 1)
        XCTAssertEqual(SittingStats(snap, includeListening: true, now: now).weekCount, 3)
        XCTAssertEqual(reading.shape(), [0, 2, 1, 1, 0, 0])
    }

    func testNextTargetGrowsButStopsAtGoal() {
        let now = t0
        func stats(_ m: [Double]) -> SittingStats {
            let s = m.enumerated().map { i, v in
                Sitting(start: now.addingTimeInterval(Double(i - m.count) * 3600), end: now, seconds: v * 60, listening: false)
            }
            return SittingStats(SittingSnapshot(updated: now, sittings: s), includeListening: false, now: now)
        }
        XCTAssertEqual(stats([2, 2, 2]).nextTarget(goal: 15), 3)
        XCTAssertEqual(stats([8, 8, 8]).nextTarget(goal: 15), 10)
        XCTAssertEqual(stats([30, 30]).nextTarget(goal: 15), 15)
        XCTAssertEqual(stats([]).nextTarget(goal: 15), 2)
    }

    func testFormat() {
        XCTAssertEqual(SittingFormat.short(0.5), "30s")
        XCTAssertEqual(SittingFormat.short(4), "4m")
        XCTAssertEqual(SittingFormat.short(4.3), "4.3m")
        XCTAssertEqual(SittingFormat.short(12.4), "12m")
        XCTAssertEqual(SittingFormat.short(65), "1h 05m")
        XCTAssertEqual(SittingFormat.number(4), "4")
        XCTAssertEqual(SittingFormat.number(4.2), "4.2")
        XCTAssertEqual(SittingFormat.number(75), "1:15")
    }
}

final class FragmentDayTests: XCTestCase {
    func testTodayAndYesterdayFragments() {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = TimeZone(identifier: "UTC")!
        let now = Date(timeIntervalSince1970: 1_800_000_000)   // a moment inside "today"
        func session(_ offsetHours: Double, _ minutes: Double) -> ReadingSession {
            let start = now.addingTimeInterval(offsetHours * 3600)
            var s = ReadingSession(id: UUID(), bookID: UUID(), bookTitle: "B", device: .iphone, mode: .read, start: start,
                                   end: start.addingTimeInterval(minutes * 60), timeZone: "UTC")
            s.activeSeconds = minutes * 60
            return s
        }
        let todayStart = TodayTimeline.bounds(now, calendar: cal).lowerBound
        let hoursIn = now.timeIntervalSince(todayStart) / 3600
        let sessions = [session(-hoursIn + 0.5, 10), session(-hoursIn + 1, 5), session(-hoursIn - 2, 30)]
        let snap = SittingSnapshot(updated: now, sittings: []).withFragments(sessions, now: now, calendar: cal)
        XCTAssertEqual(snap.fragments(at: now)?.seconds, [600, 300])
        XCTAssertEqual(snap.fragments(at: now)?.key, ReadingDay.key(now, calendar: cal))
        XCTAssertEqual(snap.days?.first?.seconds, [1800])
        XCTAssertEqual(snap.bestDayMinutes, 30)
    }

    /// Reading that runs on into listening is one fragment that knows how much of it was heard, and when.
    func testFragmentsKeepListeningApart() throws {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = TimeZone(identifier: "UTC")!
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        let t = TodayTimeline.bounds(now, calendar: cal).lowerBound.addingTimeInterval(1800)
        func session(_ from: Double, _ minutes: Double, _ mode: ActivityMode) -> ReadingSession {
            let start = t.addingTimeInterval(from * 60)
            var s = ReadingSession(id: UUID(), bookID: UUID(), bookTitle: "B", device: .iphone, mode: mode, start: start,
                                   end: start.addingTimeInterval(minutes * 60), timeZone: "UTC")
            s.activeSeconds = minutes * 60
            return s
        }
        let sessions = [session(0, 30, .read), session(30, 10, .listen), session(60, 5, .listen), session(90, 5, .read)]
        let visits = TodayTimeline.visits(sessions, day: now, now: now, calendar: cal)
        XCTAssertEqual(visits.map(\.listenShare), [0.25, 1, 0])
        XCTAssertEqual(visits[0].listened, [t.addingTimeInterval(1800)...t.addingTimeInterval(2400)])
        let l = TodayTimeline.listenFrames(visits[0], in: t...t.addingTimeInterval(4000), width: 400)
        XCTAssertEqual(l.map(\.x), [180]); XCTAssertEqual(l.map(\.width), [60])
        let day = try XCTUnwrap(SittingSnapshot(updated: now, sittings: []).withFragments(sessions, now: now, calendar: cal).fragments(at: now))
        XCTAssertEqual((0..<3).map(day.listenShare), [0.25, 1, 0])
        // A snapshot from before listening was kept still loads, as reading.
        let old = FragmentDay(key: "", start: now, end: now, seconds: [60])
        XCTAssertEqual(try JSONDecoder().decode(FragmentDay.self, from: JSONEncoder().encode(old)).listenShare(0), 0)
    }
}

final class DayPartTests: XCTestCase {
    func testPartsByClock() {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = TimeZone(identifier: "UTC")!
        func at(_ h: Int) -> Date { cal.date(from: DateComponents(year: 2026, month: 12, day: 27, hour: h, minute: 30))! }
        XCTAssertEqual(DayPart.of(at(6), calendar: cal), .morning)
        XCTAssertEqual(DayPart.of(at(12), calendar: cal), .afternoon)
        XCTAssertEqual(DayPart.of(at(18), calendar: cal), .evening)
        XCTAssertEqual(DayPart.of(at(22), calendar: cal), .night)
        XCTAssertEqual(DayPart.of(at(2), calendar: cal), .night)
        XCTAssertEqual(DayPart.of(at(3), calendar: cal), .morning)
    }
}
