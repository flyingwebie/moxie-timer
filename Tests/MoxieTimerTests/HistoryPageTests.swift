import SwiftUI
import XCTest
@testable import MoxieTimer

/// Two invented weeks of work, relative to today, for History and Insights.
@MainActor enum SampleWeeks {
    static func fill(_ history: HistoryStore, now: Date = .now) {
        let calendar = Calendar.current
        let monday = calendar.dateInterval(of: .weekOfYear, for: now)!.start
        let jobs: [(client: String, project: String, notes: String, billable: Bool)] = [
            ("North Studio", "Web shop", "Checkout summary", true), ("Harbour Cafe", "Care plan", "Monthly maintenance", true),
            ("Lakeside Club", "Membership", "Import the member list", true), ("North Studio", "Web shop", "Planning call", false),
        ]
        for week in 0..<3 {
            for day in 0..<5 {
                let start = calendar.date(byAdding: .day, value: day - week * 7, to: monday)!
                guard start < now else { continue }
                var hour = 8.5 + Double(day % 3) * 0.5
                for index in 0..<(3 + (day + week) % 2) {
                    let job = jobs[(index + day + week) % jobs.count]
                    let length = 0.75 + Double((index * 3 + day + week) % 4) * 0.45
                    let begin = start.addingTimeInterval(hour * 3600)
                    hour += length + 0.25
                    var draft = EntryDraft(client: makeRef(job.client), project: makeRef(job.project), notes: job.notes)
                    draft.isBillable = job.billable
                    history.add(LoggedEntry(id: "w\(week)d\(day)i\(index)", start: begin, end: begin.addingTimeInterval(length * 3600), draft: draft, pending: week == 0))
                }
            }
        }
    }
}

@MainActor final class HistoryPageTests: MoxieTestCase {
    private let calendar = Calendar.current

    private func entry(_ id: String, day: Int, from: Double, hours: Double, client: String, billable: Bool = true, week: DateInterval) -> LoggedEntry {
        let start = calendar.date(byAdding: .day, value: day, to: week.start)!.addingTimeInterval(from * 3600)
        var draft = EntryDraft(client: makeRef(client), notes: "")
        draft.isBillable = billable
        return LoggedEntry(id: id, start: start, end: start.addingTimeInterval(hours * 3600), draft: draft)
    }

    func testAWeekIsComparedWithTheSamePartOfTheWeekBefore() {
        let week = calendar.dateInterval(of: .weekOfYear, for: Date(timeIntervalSince1970: 1_780_000_000))!
        let now = calendar.date(byAdding: .day, value: 1, to: week.start)!.addingTimeInterval(12 * 3600)
        let entries = [entry("a", day: 0, from: 9, hours: 2, client: "North", week: week), entry("b", day: 0, from: 10, hours: 2, client: "Lake", billable: false, week: week)]
        let before = [entry("c", day: -7, from: 9, hours: 1, client: "North", week: week), entry("d", day: -3, from: 9, hours: 5, client: "North", week: week)]
        let data = HistoryWeek(week: week, entries: entries, before: before, now: now)
        XCTAssertEqual(data.days.count, 7)
        XCTAssertEqual(data.days[0].total, 3 * 3600, "Overlapping time counts once")
        XCTAssertEqual(data.days[0].billable, 2 * 3600)
        XCTAssertEqual(data.days[0].nonBillable, 3600)
        XCTAssertEqual(data.days[0].before, 3600)
        XCTAssertEqual(data.days[4].before, 5 * 3600)
        XCTAssertEqual(data.beforeSoFar, 3600, "Friday's hours don't count on a Tuesday")
        XCTAssertEqual(data.hours[0][9], 3600)
        XCTAssertEqual(data.clients.map(\.name).sorted(), ["Lake", "North"])
        XCTAssertEqual(data.clients.first { $0.name == "North" }?.before, 3600, "Clients are compared up to the same moment too")
        let finished = HistoryWeek(week: week, entries: entries, before: before, now: week.end.addingTimeInterval(3600))
        XCTAssertEqual(finished.beforeSoFar, 6 * 3600)
        XCTAssertEqual(finished.clients.first { $0.name == "North" }?.before, 6 * 3600)
    }

    func testHistorySnapshots() throws {
        let model = AppModel(skipKeychainForTesting: true)
        let shots = try Snapshots(model)
        SampleWeeks.fill(model.history)
        model.ui.home(.recent)
        model.ui.expand()
        try shots.draw(ExpandedCard(), "history")
        model.ui.historyWeek = -1
        model.ui.historyDay = calendar.startOfDay(for: calendar.date(byAdding: .day, value: 2, to: calendar.dateInterval(of: .weekOfYear, for: .now)!.start.addingTimeInterval(-7 * 86_400))!)
        try shots.draw(ExpandedCard(), "history-day")
    }
}
