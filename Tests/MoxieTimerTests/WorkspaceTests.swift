import XCTest
@testable import MoxieTimer

@MainActor
final class WorkspaceTests: MoxieTestCase {
    func testFocusSharesTasksNavigation() {
        let ui = WidgetUI()
        XCTAssertFalse(ui.showingTasks)
        ui.route = .tasks
        XCTAssertTrue(ui.showingTasks)
        ui.route = nil
        ui.tab = .focus
        XCTAssertTrue(ui.showingTasks)
        ui.route = .settings
        XCTAssertFalse(ui.showingTasks)
    }

    func testStandaloneMCPRowsAndNonBillableDraft() throws {
        let row: [String: Any] = ["id": "a", "name": "Planning", "assignedTo": [7], "projectId": NSNull()]
        let task = try XCTUnwrap(MoxieMCP.standaloneTask(row))
        XCTAssertEqual(task.assignedToList, [7])
        XCTAssertFalse(task.timerDraft.isBillable)
        XCTAssertEqual(task.timerDraft.standaloneID, "a")
        for key in ["projectId", "clientId", "parentTaskId"] {
            var linked = row
            linked[key] = "linked"
            XCTAssertNil(try MoxieMCP.standaloneTask(linked))
        }
        XCTAssertNil(EntryDraft(task: Ref(id: "local-1", name: "Pending")).standaloneID)
    }

    func testStandaloneTotalsUseIDsAndAvoidDoubleCounting() {
        let now = Date.now
        func row(_ id: String, _ offset: Double) -> LoggedEntry {
            LoggedEntry(id: UUID().uuidString, start: now.addingTimeInterval(offset),
                        end: now.addingTimeInterval(offset + 120),
                        draft: EntryDraft(task: Ref(id: id, name: "Admin"), billable: false), pending: true)
        }
        let rows = [row("a", 0), row("a", 60), row("b", 30)]
        XCTAssertEqual(StandaloneTime.totals(rows), ["a": 180, "b": 120])
        XCTAssertEqual(StandaloneTime.recordedTasks(rows).count, 2)
        XCTAssertTrue(rows[0].hasCategory)
    }

    func testExpandedSizeFollowsDisplayAcrossTabsAndEditors() {
        let ui = WidgetUI()
        ui.displaySize = CGSize(width: 1280, height: 800)
        let regular = CGSize(width: 984, height: 660)
        for tab in [WidgetUI.Tab.timer, .focus, .recent, .insights, .pet] {
            ui.tab = tab
            XCTAssertEqual(ui.expandedSize, regular)
        }
        for route in [WidgetUI.Route.tasks, .review, .reports, .settings, .capture, .addTask, .addEntry, .details, .block] {
            ui.route = route
            XCTAssertEqual(ui.expandedSize, regular)
        }
        ui.displaySize = CGSize(width: 940, height: 627)
        XCTAssertEqual(ui.expandedSize, CGSize(width: 892, height: 579))
    }

    func testCompanionSelectionPersistsWithoutLosingNicknameOrClassicSpecies() {
        let settings = makeSettings()
        settings.petEnabled = false
        settings.chooseCompanion("Luna", classic: .blob)
        XCTAssertEqual(settings.petName, "Luna")
        XCTAssertTrue(settings.petEnabled)
        settings.chooseCompanion("Classic", classic: .fox)
        XCTAssertEqual(settings.petName, "Fox")
        settings.petName = "Scout"
        settings.chooseCompanion("Byte", classic: .fox)
        let restored = makeSettings()
        XCTAssertEqual(restored.companion, "Byte")
        XCTAssertEqual(restored.petName, "Scout")
        XCTAssertEqual(restored.petSpecies, "fox")
        for name in PetPortrait.names {
            XCTAssertNotNil(PetPortrait.images[name])
        }
    }
}
