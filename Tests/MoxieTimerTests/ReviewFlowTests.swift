import AppKit
import SwiftUI
import XCTest
@testable import MoxieTimer

@MainActor final class ReviewFlowTests: MoxieTestCase {
    private let today = Calendar.current.startOfDay(for: .now)

    /// A held entry `daysAgo`, from `from` to `to` in hours after midnight.
    private func held(_ name: String, client: String? = "A", daysAgo: Int = 1, _ from: Double, _ to: Double,
                      billable: Bool = true, uncertain: Bool = false) -> LoggedEntry {
        let day = Calendar.current.date(byAdding: .day, value: -daysAgo, to: today)!
        var entry = LoggedEntry(id: name, start: day.addingTimeInterval(from * 3600), end: day.addingTimeInterval(to * 3600),
                                draft: EntryDraft(client: client.map { makeRef($0) }, notes: name, billable: billable), pending: true)
        entry.needsVerification = uncertain ? true : nil
        return entry
    }

    private func saved(_ id: String, like entry: LoggedEntry, client: String? = nil, shift: TimeInterval = 0) throws -> MoxieRemoteEntry {
        let data: [String: Any] = ["id": id, "clientId": client ?? entry.draft.client?.id ?? "", "billable": entry.isBillable, "notes": entry.draft.notes,
                                   "timerStart": entry.start.addingTimeInterval(shift).formatted(.iso8601), "timerEnd": entry.end.addingTimeInterval(shift).formatted(.iso8601),
                                   "durationSeconds": entry.duration]
        return try JSONDecoder().decode(MoxieRemoteEntry.self, from: JSONSerialization.data(withJSONObject: data))
    }

    private func connected(_ remote: FakeMirror, configured: Bool = false) -> (TimerStore, HistoryStore, MoxieLiveTimer) {
        let history = HistoryStore()
        let live = MoxieLiveTimer(skipKeychainForTesting: true, service: remote)
        let timer = TimerStore(settings: makeSettings(configured: configured), history: history)
        timer.live = live
        live.timer = timer
        return (timer, history, live)
    }

    // MARK: Unsent time

    func testReadingMoxieLinksCopiesClearsMissingAndKeepsDoubtful() async throws {
        let remote = FakeMirror()
        let (timer, history, live) = connected(remote)
        let copied = held("copied", 9, 10, uncertain: true)
        let missing = held("missing", client: "B", 11, 12, uncertain: true)
        let doubtful = held("doubtful", 14, 15, uncertain: true)
        for row in [copied, missing, doubtful] { history.add(row) }
        remote.entries = [try saved("m1", like: copied), try saved("m2", like: doubtful, shift: 600)]
        let result = await timer.settleUncertain()
        withExtendedLifetime(live) {}
        XCTAssertEqual(result.linked, 1)
        XCTAssertEqual(result.cleared, 1)
        XCTAssertEqual(history.entries.first { $0.id == "copied" }?.moxieId, "m1")
        XCTAssertEqual(history.pending.map(\.id), ["missing", "doubtful"])
        XCTAssertEqual(history.pending.filter(\.maybeSent).map(\.id), ["doubtful"])
        XCTAssertTrue(remote.calls.isEmpty, "Settling must only read from Moxie")
    }

    func testFailedReadLeavesUncertainTimeAlone() async {
        let remote = FakeMirror()
        remote.failReadback = true
        let (timer, history, live) = connected(remote)
        history.add(held("row", 9, 10, uncertain: true))
        let result = await timer.settleUncertain()
        withExtendedLifetime(live) {}
        XCTAssertEqual(result.linked + result.cleared, 0)
        XCTAssertEqual(history.pending.filter(\.maybeSent).count, 1)
    }

    func testDoubtfulTimeNeedsAnExplicitYes() async throws {
        let remote = FakeMirror()
        let (timer, history, live) = connected(remote, configured: true)
        let row = held("row", 9, 10, billable: false, uncertain: true)
        var standalone = held("standalone", client: nil, 11, 12, uncertain: true)
        standalone.draft.task = makeRef("Task", id: "S")
        history.add(row)
        history.add(standalone)
        remote.entries = [try saved("other", like: row, shift: 600)]
        do { _ = try await timer.send(row); XCTFail("Sent time Moxie may already have") }
        catch LogError.possibleCopy(let detail) { XCTAssertTrue(detail.contains("Moxie already has"), detail) }
        let bulk = await timer.sendPending()
        XCTAssertEqual(bulk.sent, 0)
        XCTAssertTrue(remote.calls.isEmpty)
        let agreed = await timer.sendPending(ids: ["standalone"], confirmed: ["standalone"])
        withExtendedLifetime(live) {}
        XCTAssertEqual(agreed.sent, 1)
        XCTAssertEqual(remote.calls, ["save:S"])
        XCTAssertEqual(history.pending.map(\.id), ["row"])
    }

    func testUnsentListCoversEveryDayAndOneProblemDoesNotBlockTheRest() {
        let settings = makeSettings()
        let history = HistoryStore()
        let timer = TimerStore(settings: settings, history: history)
        for row in [held("old", daysAgo: 12, 9, 10), held("nobody", client: nil, daysAgo: 5, 9, 10), held("maybe", daysAgo: 3, 9, 10, uncertain: true),
                    held("left", daysAgo: 2, 9, 11), held("right", client: "B", daysAgo: 2, 10, 12), held("fine", daysAgo: 1, 9, 10)] { history.add(row) }
        let data = ReviewDay(date: .now, unsent: true, history: history, timer: timer, settings: settings, now: .now)
        XCTAssertEqual(data.held.map(\.id), ["old", "nobody", "maybe", "left", "right", "fine"])
        XCTAssertEqual(data.ready.map(\.id), ["old", "fine"])
        XCTAssertEqual(data.held.map { data.blocker($0) }, [nil, .client, nil, .overlap, .overlap, nil])
        XCTAssertTrue(ReviewDay(date: .now, history: history, timer: timer, settings: settings, now: .now).held.isEmpty)
    }

    func testHeldTimeCanBeMarkedSentAndBroughtBack() throws {
        let history = HistoryStore()
        let row = held("row", 9, 10, uncertain: true)
        history.add(row)
        XCTAssertTrue(row.editable)
        history.markSent(row)
        XCTAssertTrue(history.pending.isEmpty)
        history.holdAgain(try XCTUnwrap(history.entries.first))
        XCTAssertEqual(history.pending.map(\.id), ["row"])
        XCTAssertTrue(history.pending[0].maybeSent, "Coming back must still warn about a possible copy")
    }

    func testDashboardOpensTheUnsentListAndPickingADayLeavesIt() {
        let ui = WidgetUI()
        ui.openUnsent()
        XCTAssertEqual(ui.route, .review)
        XCTAssertTrue(ui.reviewUnsent && ui.expanded)
        ui.reviewDate = today
        XCTAssertFalse(ui.reviewUnsent)
    }

    // MARK: Chart

    func testChartZoomsToRecordedHoursAndShowsRealGaps() {
        let day = DateInterval(start: today, duration: 86400)
        let rows = [held("a", daysAgo: 0, 9.25, 11), held("b", daysAgo: 0, 13, 14.5)]
        let range = DayTimeline.range(rows, day: day, working: nil)
        XCTAssertEqual(range.start.timeIntervalSince(today) / 3600, 9)
        XCTAssertEqual(range.end.timeIntervalSince(today) / 3600, 15)
        let gaps = DayTimeline.empty(rows, in: range, until: range.end)
        XCTAssertEqual(gaps.map { $0.duration / 60 }, [15, 120, 30])
        XCTAssertEqual(DayTimeline.empty(rows, in: range, until: rows[0].end).count, 1, "Hours still to come aren’t gaps")
        XCTAssertGreaterThanOrEqual(DayTimeline.range([held("c", daysAgo: 0, 23.5, 23.9)], day: day, working: nil).duration, 4 * 3600)
        XCTAssertEqual(DayTimeline.range([held("c", daysAgo: 0, -5, 30)], day: day, working: nil), day)
    }

    // MARK: Reports

    func testReportOverviewTotals() throws {
        let cycle = ReportCycle(endingIn: Date(timeIntervalSince1970: 1_796_083_200), day: 1)
        func entry(_ id: String, _ offset: Double, _ hours: Double, billable: Bool?) -> ReportEntry {
            ReportEntry(id: id, clientId: "C", timerStart: cycle.start.addingTimeInterval(offset * 3600).formatted(.iso8601),
                        durationSeconds: hours * 3600, billable: billable)
        }
        let summary = ReportSummary([entry("1", 9, 2, billable: true), entry("2", 12, 1, billable: false), entry("3", 57, 50, billable: nil)], cycle: cycle)
        XCTAssertEqual(summary.billable / 3600, 52)
        XCTAssertEqual(summary.nonBillable / 3600, 1)
        XCTAssertEqual(summary.daysWorked, 2)
        XCTAssertEqual(summary.long.map(\.id), ["3"])
        XCTAssertEqual(summary.days.count, ReportCycle.calendar.dateComponents([.day], from: cycle.start, to: cycle.end).day)
    }

    // MARK: Window

    private func host<V: View>(_ view: V, _ model: AppModel) -> (FloatingPanel, NSHostingView<AnyView>) {
        _ = NSApplication.shared
        let host = NSHostingView(rootView: AnyView(view.widgetEnvironment(model)))
        let panel = FloatingPanel()
        panel.setContentSize(host.fittingSize)
        panel.contentView = host
        settle(host)
        return (panel, host)
    }

    private func settle(_ view: NSView) {
        for _ in 0..<4 {
            view.layoutSubtreeIfNeeded()
            RunLoop.main.run(until: .now.addingTimeInterval(0.02))
        }
    }

    /// What a click lands on, walking left to right at one height (measured from the top).
    private func hits(_ host: NSView, fromTop y: CGFloat) -> [NSView?] {
        stride(from: 4, to: host.bounds.width - 4, by: 4).map { x in
            // `hitTest` takes a point in the superview's coordinates, which aren't flipped here.
            host.hitTest(host.convert(NSPoint(x: x, y: host.isFlipped ? y : host.bounds.height - y), to: host.superview))
        }
    }

    func testBarMovesTheWindowAndAClickOpensTimers() throws {
        let model = AppModel(skipKeychainForTesting: true)
        for running in [false, true] {
            if running { model.timer.begin(EntryDraft(notes: "Website redesign"), choice: .parallel) }
            model.ui.collapse()
            let (panel, host) = host(PillBar(), model)
            let row = hits(host, fromTop: 29)
            let drags = row.compactMap { $0 as? WindowDragArea.DragView }
            XCTAssertGreaterThan(Double(drags.count) / Double(row.count), 0.4, "running: \(running)")
            let title = try XCTUnwrap(drags.max { $0.frame.width < $1.frame.width })
            title.onClick()
            XCTAssertTrue(model.ui.expanded)
            XCTAssertNil(model.ui.route, "A click opens the timers, never the New timer form")
            panel.contentView = nil
        }
    }

    /// Plays a real press, drag and release through the panel, with a pretend cursor.
    func testDraggingTheTitleMovesTheWindowAndDoesNotOpenIt() throws {
        let model = AppModel(skipKeychainForTesting: true)
        model.timer.begin(EntryDraft(notes: "Website redesign"), choice: .parallel)
        model.ui.collapse()
        let (panel, host) = host(PillBar(), model)
        panel.setFrameOrigin(NSPoint(x: 300, y: 300))
        panel.orderFrontRegardless()
        defer { panel.orderOut(nil) }
        let title = try XCTUnwrap(hits(host, fromTop: 29).compactMap { $0 as? WindowDragArea.DragView }.max { $0.frame.width < $1.frame.width })
        var moved = 0
        panel.onUserMoved = { moved += 1 }
        func event(_ type: NSEvent.EventType) throws -> NSEvent {
            try XCTUnwrap(NSEvent.mouseEvent(with: type, location: NSPoint(x: 150, y: 29), modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                                             windowNumber: panel.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1))
        }
        let origin = panel.frame.origin
        var path = [NSPoint(x: 400, y: 400), NSPoint(x: 360, y: 380), NSPoint(x: 340, y: 350)]
        title.cursor = { path.count > 1 ? path.removeFirst() : path[0] }
        for type in [NSEvent.EventType.leftMouseDragged, .leftMouseDragged, .leftMouseUp] { NSApp.postEvent(try event(type), atStart: false) }
        title.mouseDown(with: try event(.leftMouseDown))
        XCTAssertEqual(panel.frame.origin.x - origin.x, -60)
        XCTAssertEqual(panel.frame.origin.y - origin.y, -50)
        XCTAssertEqual(moved, 1, "The new spot must be remembered")
        XCTAssertFalse(model.ui.expanded, "Dragging isn’t a click")
        title.cursor = { NSPoint(x: 400, y: 400) }
        NSApp.postEvent(try event(.leftMouseUp), atStart: false)
        title.mouseDown(with: try event(.leftMouseDown))
        XCTAssertTrue(model.ui.expanded)
        XCTAssertNil(model.ui.route)
        panel.contentView = nil
    }

    func testExpandedHeaderMovesTheWindowAndStillSwitchesPages() throws {
        let model = AppModel(skipKeychainForTesting: true)
        model.ui.displaySize = CGSize(width: 1280, height: 800)
        model.ui.home()
        let (panel, host) = host(ExpandedCard(), model)
        let row = hits(host, fromTop: 26)
        let drags = row.compactMap { $0 as? WindowDragArea.DragView }
        XCTAssertGreaterThan(Double(drags.count) / Double(row.count), 0.7)
        var routes = Set<WidgetUI.Route>()
        for view in Set(drags) { view.onClick(); if let route = model.ui.route { routes.insert(route) } }
        XCTAssertTrue(routes.isSuperset(of: [.tasks, .review, .reports]), "\(routes)")
        panel.contentView = nil
    }

    func testFormsHugTheirContent() {
        let model = AppModel(skipKeychainForTesting: true)
        model.ui.displaySize = CGSize(width: 1280, height: 900)
        for route in [WidgetUI.Route.capture, .addEntry, .addTask] {
            model.ui.route = route
            let (panel, host) = host(ExpandedCard(), model)
            let size = host.fittingSize
            XCTAssertEqual(size.width, 600, accuracy: 1, "\(route)")
            XCTAssertLessThan(size.height, 640, "\(route)")
            XCTAssertGreaterThan(size.height, 200, "\(route)")
            XCTAssertNotEqual(size.height, 400, "\(route) was never measured")
            panel.contentView = nil
        }
    }

    func testPickerSearchTakesTheCursor() throws {
        _ = NSApplication.shared
        let host = NSHostingView(rootView: SearchField(prompt: "Search…", text: .constant("")).frame(width: 200, height: 20))
        let panel = FloatingPanel()
        panel.setContentSize(NSSize(width: 200, height: 20))
        panel.contentView = host
        panel.orderFrontRegardless()
        defer { panel.orderOut(nil) }
        settle(host)
        func find(_ view: NSView) -> SearchField.Field? {
            view as? SearchField.Field ?? view.subviews.lazy.compactMap(find).first
        }
        XCTAssertNotNil(try XCTUnwrap(find(host)).currentEditor(), "The caret must already be in the search field")
    }

    /// Click the Client row for real, then type and press Return without clicking the search field.
    func testClickingClientOpensTheListReadyToType() throws {
        _ = NSApplication.shared
        struct Client: Identifiable, Hashable { let name: String; var id: String { name } }
        let clients = [Client(name: "Harbour Cafe"), Client(name: "North Studio"), Client(name: "Northern Lights")]
        var picked: String?
        let picker = SearchPicker(icon: "person.2", placeholder: "No client", selection: nil, items: clients, title: \.name) { picked = $0?.name }
        let host = NSHostingView(rootView: picker.frame(width: 560, height: 44))
        let panel = FloatingPanel()
        panel.setContentSize(NSSize(width: 560, height: 44))
        panel.contentView = host
        panel.setFrameOrigin(NSPoint(x: 300, y: 600))
        panel.orderFrontRegardless()
        defer { panel.orderOut(nil) }
        settle(host)
        for type in [NSEvent.EventType.leftMouseDown, .leftMouseUp] {
            panel.sendEvent(try XCTUnwrap(NSEvent.mouseEvent(with: type, location: NSPoint(x: 200, y: 22), modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                                                             windowNumber: panel.windowNumber, context: nil, eventNumber: 1, clickCount: 1, pressure: 1)))
        }
        func find(_ view: NSView) -> SearchField.Field? {
            view as? SearchField.Field ?? view.subviews.lazy.compactMap(find).first
        }
        var field: SearchField.Field?
        for _ in 0..<40 where field?.currentEditor() == nil {
            RunLoop.main.run(until: .now.addingTimeInterval(0.05))
            field = NSApp.windows.lazy.compactMap { $0.contentView.flatMap(find) }.first
        }
        let popover = try XCTUnwrap(field?.window)
        let editor = try XCTUnwrap(field?.currentEditor() as? NSTextView, "The caret must be in the search field")
        XCTAssertIdentical(popover.firstResponder, editor)
        XCTAssertLessThan(popover.frame.minX, panel.frame.minX + 60, "The list opens under the start of the field")
        editor.insertText("north", replacementRange: editor.selectedRange())
        RunLoop.main.run(until: .now.addingTimeInterval(0.05))
        editor.doCommand(by: #selector(NSResponder.moveDown(_:)))
        RunLoop.main.run(until: .now.addingTimeInterval(0.05))
        editor.doCommand(by: #selector(NSResponder.insertNewline(_:)))
        XCTAssertEqual(picked, "Northern Lights")
        panel.contentView = nil
    }

    /// Opt in with MOXIE_SNAPSHOTS=/absolute/output/path. Sample data only.
    func testReviewSnapshots() throws {
        guard let destination = ProcessInfo.processInfo.environment["MOXIE_SNAPSHOTS"] else {
            throw XCTSkip("Set MOXIE_SNAPSHOTS to capture local widget layouts")
        }
        let directory = URL(fileURLWithPath: destination, isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let model = AppModel(skipKeychainForTesting: true)
        model.settings.petUseAI = false
        model.settings.prompts.preset(.text)
        model.settings.rates.prices = ["client:North Studio": HourlyRate(amount: 60, currency: "EUR"), "client:Harbour Cafe": HourlyRate(amount: 45, currency: "EUR")]
        model.ui.displaySize = CGSize(width: 1280, height: 800)
        func draw<V: View>(_ view: V, _ name: String) throws {
            let (panel, host) = host(view.background(.white).environment(\.colorScheme, .light), model)
            panel.setContentSize(host.fittingSize)
            settle(host)
            let image = try XCTUnwrap(host.bitmapImageRepForCachingDisplay(in: host.bounds))
            host.cacheDisplay(in: host.bounds, to: image)
            try XCTUnwrap(image.representation(using: .png, properties: [:])).write(to: directory.appendingPathComponent(name + ".png"))
            panel.contentView = nil
        }
        let draw2 = { try draw(ExpandedCard(), $0) }
        try draw(PillBar(), "bar-idle")
        model.ui.route = .capture
        try draw2("new-timer")
        model.ui.route = .addEntry
        try draw2("add-entry")
        var recorded = held("Homepage layout", client: "North Studio", daysAgo: 1, 9, 10.5)
        recorded.pending = nil
        recorded.moxieId = "saved"
        for row in [recorded, held("Checkout bug", client: "North Studio", daysAgo: 1, 11, 12.75), held("Menu photos", client: "Harbour Cafe", daysAgo: 1, 12.25, 13),
                    held("Admin", client: "North Studio", daysAgo: 1, 14, 14.5, billable: false), held("Newsletter", client: "Harbour Cafe", daysAgo: 1, 15, 16.2),
                    held("Call notes", client: nil, daysAgo: 3, 10, 10.5), held("Hosting move", client: "North Studio", daysAgo: 3, 13, 15, uncertain: true)] {
            model.history.add(row)
        }
        model.ui.home()
        try draw2("dashboard-unsent")
        model.ui.openUnsent()
        try draw2("unsent")
        model.ui.reviewDate = Calendar.current.date(byAdding: .day, value: -1, to: today)!
        try draw2("day")
        let clash = try XCTUnwrap(Billing.conflicts(model.history.entries).first)
        try draw(AllocationPanel(problem: clash, entries: clash.entries, count: 1, apply: { _ in }, selection: "full")
            .padding(24).frame(width: 384, height: 520).background(Theme.cream), "overlap-full")
        XCTAssertTrue(model.history.billInFull(clash))
        try draw2("day-billed-in-full")
        var paused = held("Import and fixes", client: "North Studio", daysAgo: 2, 7, 19)
        paused.pending = nil
        paused.moxieId = "paused"
        paused.paused = 7 * 3600
        for row in [paused, held("Site check", client: "North Studio", daysAgo: 2, 9, 11), held("Menu copy", client: "Harbour Cafe", daysAgo: 2, 13, 14.5)] { model.history.add(row) }
        model.ui.reviewDate = Calendar.current.date(byAdding: .day, value: -2, to: today)!
        try draw2("day-paused")
        model.ui.editorSeed = .init(editId: paused.id, returnTo: .review)
        model.ui.route = .addEntry
        try draw2("edit-paused")
        model.ui.home(.recent)
        try draw2("recent-paused")
        let cycle = ReportCycle(endingIn: Date(timeIntervalSince1970: 1_796_083_200), day: 1)
        var rows: [ReportEntry] = []
        for i in 0..<24 {
            let start: Date = cycle.start.addingTimeInterval(Double(i * 28 + 9) * 3600)
            let hours: Double = i == 9 ? 50 : Double(i % 5 + 1) * 0.9
            var row = ReportEntry(id: "\(i)", clientId: "C", timerStart: start.formatted(.iso8601), timerEnd: "x", durationSeconds: hours * 3600)
            if i % 4 != 0 { row.projectId = "P"; row.projectName = "Website" }
            if i % 6 != 0 { row.taskName = "Page updates" }
            row.billable = i % 7 != 0
            rows.append(row)
        }
        let project = ReportProject(id: "P", name: "Website", kind: .sla, allowance: 20)
        let snapshot = ReportSnapshot(payload: ReportPayload(timeEntries: rows, projects: [project.metadata]), running: [], selection: nil, projectUsage: [:], discovered: [])
        try draw(ReportOverview(snapshot: snapshot, cycle: cycle).frame(width: 640).padding(), "report-overview")
    }
}
