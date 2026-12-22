import SwiftUI
import XCTest
@testable import MoxieTimer

/// Sample work shared by the layout tests. Invented names only.
@MainActor enum Sample {
    static func day(_ offset: Int) -> String {
        MoxieTask.dayFormatter.string(from: Calendar.current.date(byAdding: .day, value: offset, to: .now)!)
    }

    static func task(_ id: String, _ name: String, client: String? = nil, project: String? = nil, due: Int? = nil,
                     priority: String? = nil, status: String? = nil, notes: String? = nil) -> MoxieTask {
        var task = makeTask(id: id, name: name, client: client.map { makeRef($0) }, project: project.map { makeRef($0) })
        task.dueDate = due.map(day)
        task.taskPriority = priority
        task.description = notes
        task.created = Date.now.addingTimeInterval(-Double(id.count + 5) * 86_400).formatted(.iso8601)
        return status == nil ? task : MoxieTask(id: task.id, name: task.name, projectId: task.projectId, status: status, parentTaskId: nil,
                                                clientId: task.clientId, client: task.client, project: task.project, description: notes,
                                                taskPriority: priority, dueDate: task.dueDate, created: task.created)
    }

    static func fill(_ inbox: TaskInbox) {
        inbox.show(tasks: [
            task("p1", "Rework the checkout summary", client: "North Studio", project: "Web shop", due: -2, priority: "High", status: "In progress", notes: "Totals jump when a coupon is removed. Keep the old spacing."),
            task("p2", "Monthly maintenance", client: "Harbour Cafe", project: "Care plan", due: 0, status: "To do"),
            task("p3", "Swap the hero photo for the winter menu", client: "Harbour Cafe", project: "Website", due: 2, priority: "Medium", status: "To do"),
            task("p4", "Import the member list", client: "Lakeside Club", project: "Membership", priority: "Urgent", status: "Waiting on client", notes: "The export has two sheets."),
            task("p5", "Write the release notes", client: "North Studio", project: "Web shop", due: 9, status: "To do"),
        ], standalone: [
            task("s1", "Renew the domain names", due: 0, priority: "High"),
            task("s2", "Tidy last month’s receipts", due: 1),
            task("s3", "Call the accountant about VAT", due: -1, notes: "Ask about the split payment."),
            task("s4", "Plan the January newsletter"),
        ])
    }
}

@MainActor final class NextJobTests: MoxieTestCase {
    func testStandaloneTasksCompeteWithProjectTasks() {
        let model = AppModel(skipKeychainForTesting: true)
        Sample.fill(model.inbox)
        let jobs = NextJob.list(timer: model.timer, inbox: model.inbox, now: .now)
        XCTAssertEqual(jobs.count, 9)
        XCTAssertTrue(jobs.prefix(3).contains { $0.id == "task:s3" }, "An overdue standalone task belongs near the top")
        XCTAssertEqual(jobs.first { $0.id == "task:s3" }?.reason, "Due yesterday")
        XCTAssertEqual(jobs.first { $0.id == "task:s1" }?.reason, "Due today")
        XCTAssertEqual(jobs.first { $0.id == "task:p1" }?.reason, "2 days overdue")
        XCTAssertEqual(jobs.last?.id == "task:s4" || jobs.last?.id == "task:p5", true)
    }

    func testPausedWorkComesFirstAndNothingIsSuggestedWhileWorking() throws {
        let model = AppModel(skipKeychainForTesting: true)
        Sample.fill(model.inbox)
        model.timer.begin(EntryDraft(client: makeRef("North Studio"), notes: "Fixing the menu"), choice: .parallel)
        XCTAssertTrue(NextJob.list(timer: model.timer, inbox: model.inbox, now: .now).isEmpty)
        let id = try XCTUnwrap(model.timer.running.first?.id)
        model.timer.pause()
        let first = try XCTUnwrap(NextJob.list(timer: model.timer, inbox: model.inbox, now: .now).first)
        XCTAssertEqual(first.clock, id)
        first.start(timer: model.timer)
        XCTAssertEqual(model.timer.running.map(\.id), [id], "Carrying on resumes that timer instead of adding one")
    }

    func testSnoozingOneMessageLeavesTheOthers() {
        let ui = WidgetUI()
        ui.snooze("invite", minutes: 45)
        XCTAssertTrue(ui.isSnoozed("invite", at: .now))
        XCTAssertFalse(ui.isSnoozed("call", at: .now))
        XCTAssertFalse(ui.isSnoozed("invite", at: .now.addingTimeInterval(46 * 60)))
    }

    func testBackFromNewTimerReturnsToWhereYouWere() {
        let ui = WidgetUI()
        ui.expand(route: .tasks)
        ui.compose(EntryDraft(notes: "A task"))
        XCTAssertEqual(ui.route, .capture)
        XCTAssertNotNil(ui.composeBackTitle)
        ui.leaveCompose()
        XCTAssertEqual(ui.route, .tasks)
        XCTAssertTrue(ui.expanded)
    }

    /// Suggestions only show during working hours, so tests make every hour one.
    private func everyHour(_ model: AppModel) {
        model.settings.workDays = [1, 2, 3, 4, 5, 6, 7]
        model.settings.workStartMinutes = 0
        model.settings.workEndMinutes = 24 * 60
    }

    func testOnlyTextThatDoesNotFitScrolls() {
        XCTAssertFalse(ScrollingText.overflows(text: 200, room: 0), "Not measured yet")
        XCTAssertFalse(ScrollingText.overflows(text: 200, room: 200))
        XCTAssertTrue(ScrollingText.overflows(text: 260, room: 200))
        XCTAssertEqual(ScrollingText.lap(text: 300), 10, accuracy: 0.01)
    }

    /// Looks at the pixels: a long name rests, moves, and is back where it began after one lap. A short one never moves.
    func testLongNamesGlideAndShortOnesStayPut() throws {
        _ = NSApplication.shared
        @MainActor func stage(_ text: String) -> (host: NSView, panel: NSPanel) {
            let host = NSHostingView(rootView: ScrollingText(text).font(.system(size: 13)).frame(width: 90).padding(4).background(.white))
            let panel = FloatingPanel()
            panel.contentView = host
            panel.setContentSize(host.fittingSize)
            host.layoutSubtreeIfNeeded()
            return (host, panel)
        }
        @MainActor func picture(_ host: NSView) throws -> Data {
            let image = try XCTUnwrap(host.bitmapImageRepForCachingDisplay(in: host.bounds))
            host.cacheDisplay(in: host.bounds, to: image)
            return try XCTUnwrap(image.representation(using: .png, properties: [:]))
        }
        // The long one is about 130 points wide, so a lap takes about 5 seconds.
        let long = stage("Fix the checkout page"), short = stage("Invoices"), start = Date.now
        defer { long.panel.contentView = nil; short.panel.contentView = nil }
        var longs: [Data] = [], shorts: [Data] = []
        for time in [0.8, 1.4, 3.4, 4.2, 8.0] {
            RunLoop.main.run(until: start.addingTimeInterval(time))
            longs.append(try picture(long.host))
            shorts.append(try picture(short.host))
        }
        XCTAssertEqual(longs[0], longs[1], "It rests first, so the start can be read")
        XCTAssertNotEqual(longs[1], longs[2])
        XCTAssertNotEqual(longs[2], longs[3])
        XCTAssertEqual(longs[0], longs[4], "After a lap it rests at the start again")
        XCTAssertEqual(Set(shorts).count, 1, "A name that fits stays put")
    }

    func testUntrackedReminderSnapshots() throws {
        let model = AppModel(skipKeychainForTesting: true)
        let shots = try Snapshots(model)
        everyHour(model)
        model.settings.petEnabled = true
        model.settings.companion = "Zig"
        let now = Date.now
        model.activity.checkTracking(now: now.addingTimeInterval(-70), idle: 0, tracking: false)
        model.activity.checkTracking(now: now, idle: 0, tracking: false)
        XCTAssertEqual(model.activity.nudge, .visual)
        try shots.draw(WidgetRoot { _ in }, "untracked-no-job", background: Theme.lavender, settle: 0.8)
        for (name, title) in [("short", "Tidy the receipts"), ("long", "2. Rework the checkout summary, then try the new coupon rules in both languages on a phone")] {
            model.inbox.show(tasks: [], standalone: [Sample.task("x", title, due: 0)])
            try shots.draw(WidgetRoot { _ in }, "untracked-" + name, background: Theme.lavender, settle: 0.8)
        }
        try shots.draw(WidgetRoot { _ in }, "untracked-gliding", background: Theme.lavender, settle: 5)
        try shots.draw(WidgetRoot { _ in }.environment(\._accessibilityReduceMotion, true), "untracked-still", background: Theme.lavender, settle: 0.8)
        model.ui.displaySize = CGSize(width: 340, height: 700)
        try shots.draw(WidgetRoot { _ in }, "untracked-narrow", background: Theme.lavender, settle: 0.8)
    }

    func testBubbleSnapshots() throws {
        let model = AppModel(skipKeychainForTesting: true)
        let shots = try Snapshots(model)
        everyHour(model)
        Sample.fill(model.inbox)
        model.settings.petEnabled = true
        model.settings.companion = "Byte"
        try shots.draw(WidgetRoot { _ in }, "bar-invite", background: Theme.lavender, settle: 0.8)
        model.pet.prompt(.check, facts: .sample)
        try shots.draw(WidgetRoot { _ in }, "bar-line", background: Theme.lavender, settle: 0.8)
        model.pet.clearLine()
        model.timer.begin(EntryDraft(client: makeRef("North Studio"), notes: "Fixing the menu"), choice: .parallel, since: .now.addingTimeInterval(-7 * 3600))
        try shots.draw(WidgetRoot { _ in }, "bar-long", background: Theme.lavender, settle: 0.8)
        try shots.draw(NudgePromptView {}, "prompt-missed", background: Theme.lavender, settle: 0.6)
        for species in ["Pip", "Bud", "Luna", "Mochi", "Zig", "Boo", "Byte", "Classic"] {
            model.settings.companion = species
            try shots.draw(NudgePromptView {}, "prompt-" + species.lowercased(), background: Theme.lavender, settle: 0.6)
        }
    }
}
