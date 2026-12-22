import XCTest
@testable import MoxieTimer

/// Totals count the time Moxie recorded, not the full start-to-end span of an entry that was paused.
@MainActor final class PausedTimeTests: MoxieTestCase {
    private let day = Calendar.current.date(byAdding: .day, value: -2, to: Calendar.current.startOfDay(for: .now))!

    /// Hours after midnight on the test day; `worked` is what Moxie recorded.
    private func row(_ id: String, _ from: Double, _ to: Double, worked: Double? = nil, client: String = "A",
                     held: Bool = false, billable: Bool = true) -> LoggedEntry {
        LoggedEntry(id: id, start: day.addingTimeInterval(from * 3600), end: day.addingTimeInterval(to * 3600),
                    draft: EntryDraft(client: makeRef(client), notes: id, billable: billable), pending: held ? true : nil,
                    paused: worked.map { (to - from - $0) * 3600 })
    }

    private func hours(_ rows: [LoggedEntry], in window: DateInterval? = nil) -> Double { Billing.tracked(rows, in: window) / 3600 }
    private func dayWindow(_ offset: Int) -> DateInterval {
        Calendar.current.dateInterval(of: .day, for: Calendar.current.date(byAdding: .day, value: offset, to: day)!)!
    }

    private func remote(_ fields: [String: Any]) throws -> MoxieRemoteEntry {
        var data: [String: Any] = ["id": "m", "clientId": "A", "clientName": "A", "billable": true]
        data.merge(fields) { $1 }
        return try JSONDecoder().decode(MoxieRemoteEntry.self, from: JSONSerialization.data(withJSONObject: data))
    }

    func testMoxieEntryCountsRecordedTime() throws {
        let entry = try XCTUnwrap(remote(["timerStart": "2026-12-15T00:14:49.930Z", "timerEnd": "2026-12-15T23:45:09.889Z",
                                          "durationSeconds": 35792, "pausedSeconds": 48827]).logged)
        XCTAssertEqual(entry.duration, 35792, accuracy: 0.01)
        XCTAssertEqual(entry.interval.duration, 84620, accuracy: 0.1, "The bar still shows start to end")
        XCTAssertEqual(Billing.tracked([entry]), 35792, accuracy: 0.01)
        XCTAssertEqual(entry.pauseNote, "13h 34m paused")
        let rates = RateBook(prices: ["client:A": HourlyRate(amount: 3600, currency: "EUR")])
        XCTAssertTrue(rates.estimate([entry]).filter(\.isNumber).hasPrefix("35792"), rates.estimate([entry]))
    }

    func testRoundingAndMissingFieldsAreNotPauses() throws {
        let rounded = try remote(["timerStart": "2026-12-16T14:16:29.847Z", "timerEnd": "2026-12-16T17:24:38.681Z", "durationSeconds": 11288])
        XCTAssertEqual(rounded.logged?.hasPauses, false)
        let silent = try remote(["timerStart": "2026-12-16T14:00:00Z", "timerEnd": "2026-12-16T15:00:00Z"])
        XCTAssertNil(silent.paused)
        XCTAssertEqual(silent.logged?.duration, 3600)
        let open = try remote(["timerStart": "2026-12-16T14:00:00Z", "durationSeconds": 600])
        XCTAssertEqual(open.logged?.duration, 600)
    }

    func testOtherWorkFillsThePausesFirst() {
        let paused = row("paused", 9, 17, worked: 4)
        XCTAssertEqual(hours([paused, row("other", 12, 15, client: "B")]), 7, accuracy: 0.001, "3h fits in the 4h of pauses")
        XCTAssertEqual(hours([paused, row("other", 10, 16, client: "B")]), 8, accuracy: 0.001, "Never more than the clock")
        XCTAssertEqual(hours([paused, row("outside", 18, 19, client: "B")]), 5, accuracy: 0.001)
        XCTAssertEqual(hours([paused, row("sent", 12, 15)]), 7, accuracy: 0.001, "Moxie holds both, so both are real")
        XCTAssertEqual(hours([paused, row("second", 9.5, 17.5, worked: 4, client: "B")]), 8, accuracy: 0.001, "Two jobs taking turns")
    }

    func testUnsentTimeForTheSameClientIsTheSameWork() {
        let paused = row("paused", 0, 20, worked: 10)
        XCTAssertEqual(hours([paused, row("held", 10, 18, held: true)]), 10, accuracy: 0.001)
        XCTAssertEqual(hours([paused, row("held", 5, 17, held: true)]), 12, accuracy: 0.001, "The longer record wins")
        XCTAssertEqual(hours([paused, row("held", 10, 18, client: "B", held: true)]), 18, accuracy: 0.001)
    }

    func testDaysAddUpToTheWeek() {
        let rows = [row("overnight", 20, 32, worked: 6), row("later", 33, 35, client: "B"), row("whole", 36, 37)]
        XCTAssertEqual(hours(rows), 9, accuracy: 0.001)
        XCTAssertEqual(hours(rows, in: dayWindow(0)), 2, accuracy: 0.001, "A third of it fell on the first day")
        XCTAssertEqual(hours(rows, in: dayWindow(1)), 7, accuracy: 0.001)
        let byDay = Billing.worked(rows, by: .day)
        XCTAssertEqual(byDay[dayWindow(0).start]! / 3600, 2, accuracy: 0.001)
        XCTAssertEqual(byDay.values.reduce(0, +), Billing.tracked(rows), accuracy: 0.01)
        XCTAssertEqual(Billing.worked(rows, by: .hour).values.reduce(0, +), Billing.tracked(rows), accuracy: 0.01)
    }

    func testRandomDaysStayWithinTheClock() {
        var random = SystemRandomNumberGenerator()
        for _ in 0..<400 {
            let rows = (0..<Int.random(in: 1...9, using: &random)).map { index -> LoggedEntry in
                let from = Double.random(in: 0...40, using: &random), length = Double.random(in: 0.1...14, using: &random)
                return row("\(index)", from, from + length, worked: Bool.random(using: &random) ? Double.random(in: 0...length, using: &random) : nil,
                           client: ["A", "B"].randomElement(using: &random)!, held: Bool.random(using: &random))
            }
            let total = Billing.tracked(rows)
            let clock = Billing.union(rows.map(\.interval)).reduce(0) { $0 + $1.duration }
            let solid = Billing.union(rows.filter { !$0.hasPauses }.map(\.interval)).reduce(0) { $0 + $1.duration }
            XCTAssertLessThanOrEqual(total, clock + 0.01)
            XCTAssertLessThanOrEqual(total, rows.reduce(0) { $0 + $1.duration } + 0.01)
            XCTAssertGreaterThanOrEqual(total, solid - 0.01)
            XCTAssertGreaterThanOrEqual(total, (rows.filter(\.hasPauses).map(\.duration).max() ?? 0) - 0.01)
            XCTAssertEqual((0...2).reduce(0) { $0 + Billing.tracked(rows, in: dayWindow($1)) }, total, accuracy: 0.01)
            XCTAssertEqual(Billing.tracked(rows.filter { !$0.hasPauses }), solid, accuracy: 0.001)
        }
    }

    func testInsightsUsesRecordedTime() {
        let history = HistoryStore()
        history.add(row("paused", 6, 20, worked: 7))
        history.add(row("other", 8, 9, client: "B"))
        let month = DateInterval(start: dayWindow(-3).start, end: dayWindow(2).end)
        let data = InsightsData(interval: month, period: .month, history: history, stats: StatsStore(), now: .now)
        XCTAssertEqual(data.tracked, 8 * 3600, accuracy: 0.01)
        XCTAssertEqual(data.timerTotal, 8 * 3600, accuracy: 0.01)
        XCTAssertEqual(data.byHour.reduce(0, +), 8 * 3600, accuracy: 0.01)
        XCTAssertEqual(data.buckets.reduce(0) { $0 + $1.tracked }, 8 * 3600, accuracy: 0.01)
        XCTAssertEqual(data.clients.first { $0.name == "A" }?.total ?? 0, 7 * 3600, accuracy: 0.01)
        XCTAssertEqual(history.total(in: month), 8 * 3600, accuracy: 0.01)
    }

    func testOldHistoryStillLoadsAndPausesAreKept() throws {
        let old = row("old", 9, 10)
        var json = try XCTUnwrap(JSONSerialization.jsonObject(with: JSONEncoder().encode(old)) as? [String: Any])
        XCTAssertNil(json["paused"], "Nothing new is written for ordinary time")
        json["paused"] = nil
        XCTAssertEqual(try JSONDecoder().decode(LoggedEntry.self, from: JSONSerialization.data(withJSONObject: json)), old)
        HistoryStore().add(row("paused", 9, 17, worked: 4))
        XCTAssertEqual(try XCTUnwrap(HistoryStore().entries.first).duration, 4 * 3600, accuracy: 0.01)
    }

    func testLinkingToMoxieTakesItsPauses() throws {
        var entry = row("held", 9, 11, held: true)
        entry.link(to: try remote(["timerStart": entry.start.formatted(.iso8601), "timerEnd": entry.end.formatted(.iso8601), "durationSeconds": 5400]))
        XCTAssertFalse(entry.isPending)
        XCTAssertEqual(entry.moxieId, "m")
        XCTAssertEqual(entry.duration, 5400, accuracy: 0.01)
    }

    func testOverlapsStillUseTheFullSpan() {
        let conflicts = Billing.conflicts([row("paused", 9, 17, worked: 4), row("held", 12, 13, client: "B", held: true)])
        XCTAssertEqual(conflicts.map(\.span.duration), [3600], "The pause might not be then, so it needs a look")
    }
}
