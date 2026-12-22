import SwiftUI
import XCTest
@testable import MoxieTimer

@MainActor final class ViewLayoutTests: MoxieTestCase {
    private func sample() -> AppModel {
        let model = AppModel(skipKeychainForTesting: true)
        Sample.fill(model.inbox)
        model.settings.petEnabled = true
        return model
    }

    func testChosenViewsSurviveARestart() {
        let model = sample()
        XCTAssertEqual(model.settings.mainLayout, .balanced)
        XCTAssertEqual(model.settings.taskCard, TaskCardField.usual)
        model.settings.mainLayout = .columns
        model.settings.taskCard = [.client, .notes]
        model.settings.compactTaskCards = true
        let again = AppSettings()
        XCTAssertEqual(again.mainLayout, .columns)
        XCTAssertEqual(again.taskCard, [.client, .notes])
        XCTAssertTrue(again.compactTaskCards)
    }

    func testTimeOnATaskIsCountedOnceOnItsCard() {
        let start = Date(timeIntervalSince1970: 1_700_000_000)
        var draft = EntryDraft(client: makeRef("North Studio"), notes: "")
        draft.task = makeRef("Fix the menu")
        let rows = [LoggedEntry(id: "a", start: start, end: start.addingTimeInterval(1800), draft: draft),
                    LoggedEntry(id: "b", start: start.addingTimeInterval(3600), end: start.addingTimeInterval(5400), draft: draft)]
        XCTAssertEqual(TrackedTime.totals(rows)[draft.task!.id], 3600)
    }

    func testTaskSnapshots() throws {
        let model = sample()
        let shots = try Snapshots(model)
        model.ui.expand(route: .tasks)
        try shots.draw(ExpandedCard(), "tasks")
        model.ui.compose(model.inbox.tasks[0].timerDraft)
        try shots.draw(ExpandedCard(), "new-timer")
        try shots.draw(TaskCardOptions().padding(16).frame(width: 420), "card-options")
    }

    func testMainScreenSnapshots() throws {
        let model = sample()
        let shots = try Snapshots(model)
        model.timer.begin(EntryDraft(client: makeRef("North Studio"), project: makeRef("Web shop"), notes: "Fixing the menu"), choice: .parallel, since: .now.addingTimeInterval(-2530))
        for layout in MainLayout.allCases {
            model.settings.mainLayout = layout
            model.ui.home()
            model.ui.expand()
            try shots.draw(ExpandedCard(), "main-" + layout.rawValue)
        }
        model.settings.mainLayout = .balanced
        model.ui.settingsPage = "Views"
        model.ui.expand(route: .settings)
        try shots.draw(ExpandedCard(), "settings-views")
    }
}
