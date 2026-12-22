import XCTest
import PDFKit
import SwiftUI
@testable import MoxieTimer

@MainActor private final class ReportFixture: ReportSource {
    var fail = false, foreign = false, repeatingCursor = false, running = false, incomplete = false
    var mailFails = false
    var noDescription = false
    var mixedProjects = false
    var rendered: [ReportPayload] = []
    var verified: [String] = []
    var requests: [[String: Any]] = []
    var sent: [Bool] = []
    var count = 0
    var pending = 0
    var notifications: [String] = []
    /// Accepted entry edits, and an id Moxie refuses (already on an invoice).
    var updates: [[String: Any]] = []
    var invoiced: String?
    var ticket: String?
    var cycle = ReportCycle(endingIn: Date(timeIntervalSince1970: 1792022400), day: 25)
    func read(_ tool: String, _ arguments: [String: Any], intent: String) async throws -> [String: Any] {
        XCTAssertFalse(intent.isEmpty)
        if fail { throw ReportProblem("Offline") }
        switch tool {
        case "account_get": return ["accountName": "Flying Web Solutions"]
        case "clients_list":
            XCTAssertEqual(arguments["archived"] as? String, "all")
            return ["clients": [["name":"Studio", "id":"C"],["name":"Studio Ltd", "id":"D"]], "next_cursor":NSNull()]
        case "time_entries_update":
            if arguments["timeEntryId"] as? String == invoiced { throw ReportProblem("This entry is on an invoice.") }
            updates.append(arguments)
            return [:]
        case "projects_list": return ["projects": [["id":"P","clientId":"C","name":"Site care"],["id":"Q","clientId":"C","name":"Studio redesign"]], "next_cursor":NSNull()]
        case "time_entries_list":
            requests.append(arguments)
            XCTAssertNil(arguments["userId"])
            XCTAssertEqual(arguments["clientId"] as? String, "C")
            let cursor = arguments["cursor"] as! Int
            var data: [String:Any] = ["id":"one","clientId":foreign ? "D":"C","projectId":"P",
                                     "timerStart":cycle.earliest,"timerEnd":cycle.start.addingTimeInterval(4100).formatted(.iso8601),
                                     "durationSeconds":3601, "pausedSeconds":499, "billable":false]
            if !noDescription { data["taskName"] = "Updates" }
            if cursor == 0 { return ["timeEntries":[patched(data)], "next_cursor":repeatingCursor ? 0 : 7] }
            var other = data
            other["id"] = "two"
            other["billable"] = true
            other["durationSeconds"] = 14
            if running { other["timerEnd"] = nil }
            if incomplete { data["durationSeconds"] = nil }
            if mixedProjects {
                other["projectId"] = "Q"
                other["projectName"] = "Studio redesign"
                other["taskName"] = "Design review"
                other["notes"] = "Private mockups"
                var unassigned = data
                unassigned["id"] = "three"
                unassigned["projectId"] = nil
                unassigned["durationSeconds"] = 120
                unassigned["taskName"] = nil
                unassigned["ticketName"] = ticket
                return ["timeEntries":[data, other, unassigned].map(patched), "next_cursor":NSNull()]
            }
            return ["timeEntries":[data,other], "next_cursor":NSNull()]
        case "projects_get":
            let id = try XCTUnwrap(arguments["projectId"] as? String)
            verified.append(id)
            if id == "Q" { return ["id":"Q","clientId":"C","name":"Studio redesign"] }
            return ["id":"P","clientId":"C","name":"Site care", "minHours":18,"maxHours":30]
        default: throw ReportProblem("Unexpected report request")
        }
    }
}

extension ReportFixture {
    /// The entry after every accepted edit, the way Moxie would send it back.
    fileprivate func patched(_ row: [String: Any]) -> [String: Any] {
        var row = row
        for update in updates where update["timeEntryId"] as? String == row["id"] as? String {
            let names = ["projectId": "projectName", "ticketId": "ticketName", "taskId": "taskName"]
            for field in update["clearFields"] as? [String] ?? [] { row[field] = nil; names[field].map { row[$0] = nil } }
            for key in ["projectId", "billable", "notes"] { if let value = update[key] { row[key] = value } }
        }
        return row
    }
}

@MainActor final class ReportTests: MoxieTestCase {
    private let fixture = ReportFixture()
    private var plan: ReportPlan {
        ReportPlan(client: Ref(id:"C", name:"Studio"), paymentDay:25,
                   projects:[ReportProject(id:"P",name:"Site care",kind:.sla,allowance:1)],
                   delivery:.automatic, recipient:"billing@example.org")
    }

    private func store() -> ReportStore {
        let f = fixture
        let store = ReportStore(source:f, connected:{true}, localPending:{_,_ in f.pending},
                                renderer:{_,_,payload in
                                    f.rendered.append(payload)
                                    f.count += 1
                                    return URL(fileURLWithPath:"/tmp/fixture.pdf")
                                },
                                mailer:{_,_,_,send in f.sent.append(send); if f.mailFails { throw ReportProblem("Uncertain") } })
        store.notify = { f.notifications.append($0) }
        return store
    }

    func testDublinCycleClampingDSTAndExclusiveEnd() async throws {
        let c = fixture.cycle
        XCTAssertEqual(c.month,"2026-10")
        XCTAssertEqual(c.earliest,"2026-09-24T23:00:00Z")
        XCTAssertEqual(c.latest,"2026-10-24T22:59:59.999999Z")
        XCTAssertFalse(c.contains(c.end))
        XCTAssertEqual(ReportCycle.containing(c.end, day:25),c.shift(1))
        let march = ReportCycle(endingIn:c.shift(-7).end,day:31)
        XCTAssertEqual(march.earliest,"2026-02-28T00:00:00Z")
        XCTAssertEqual(march.end.formatted(.iso8601),"2026-03-30T23:00:00Z")
        let january = ReportCycle(endingIn:c.shift(3).end,day:1)
        XCTAssertEqual(january.key,"2026-12-01_2027-01-01")
        let custom = try ReportCycle(firstDay:c.end,through:c.end)
        XCTAssertEqual(custom.end.timeIntervalSince(custom.start),25*3600)
        XCTAssertThrowsError(try ReportCycle(firstDay:c.end,through:c.start))
    }

    func testExactClientAllUsersAndCursorIncludingDuplicateAndNonbillable() async throws {
        let data = try await fixture.snapshot(plan:plan, cycle:fixture.cycle)
        XCTAssertEqual(fixture.requests.compactMap { $0["cursor"] as? Int }, [0,7])
        XCTAssertEqual(data.payload.timeEntries.count,2)
        XCTAssertEqual(data.payload.seconds,3615)
        XCTAssertEqual(data.payload.seconds(for:"P"),3615)
        XCTAssertEqual(data.payload.projects.first?.allowance_hours,1)
        XCTAssertNil(data.payload.projects.first?.max_hours)
        fixture.running = true
        let running = try await fixture.snapshot(plan:plan,cycle:fixture.cycle)
        XCTAssertEqual(running.running.count,1)
        XCTAssertEqual(running.payload.seconds,3601)
    }

    func testNoPartialReportOnInvalidPageOrClient() async {
        for key in [\ReportFixture.foreign,\.repeatingCursor,\.incomplete] {
            fixture[keyPath:key] = true
            do { _ = try await fixture.snapshot(plan:plan,cycle:fixture.cycle); XCTFail("Accepted bad data") }
            catch {}
            fixture[keyPath:key] = false
        }
        var p = plan
        p.projects[0].allowance = nil
        XCTAssertNotNil(p.problem)
        p.projects[0].kind = .fixed
        XCTAssertNil(p.problem)
        XCTAssertNil(p.projects[0].metadata.allowance_hours)
        p.recipient = "one@example.org\nBcc: other@example.org"
        XCTAssertNotNil(p.problem)
    }

    func testSelectedProjectsOnlyReachPDFAndMissingNoteChecks() async throws {
        fixture.mixedProjects = true
        let selected = ReportSelection(projects: [Ref(id: "P", name: "Site care")])
        let report = try await fixture.snapshot(plan: plan.selecting(selected), cycle: fixture.cycle)
        XCTAssertEqual(report.payload.timeEntries.map(\.id), ["one"])
        XCTAssertEqual(report.payload.seconds, 3601)
        XCTAssertEqual(report.payload.includedProjects, ["Site care"])
        XCTAssertEqual(report.payload.projects.map(\.id), ["P"])
        XCTAssertEqual(report.undescribed, 0)
        XCTAssertEqual(fixture.verified, ["P"])
        let input = String(decoding: try JSONEncoder().encode(report.payload), as: UTF8.self)
        XCTAssertFalse(input.contains("Private mockups"))
        XCTAssertFalse(input.contains("Studio redesign"))
        if ProcessInfo.processInfo.environment["MOXIE_TEST_PDF"] == "1" {
            let url = try await ReportRenderer.render(client: plan.client, cycle: fixture.cycle, payload: report.payload)
            let text = try XCTUnwrap(PDFDocument(url: url)?.string)
            XCTAssertTrue(text.contains("Included work"))
            XCTAssertTrue(text.contains("Site care"))
            XCTAssertTrue(text.contains("Updates"))
            XCTAssertFalse(text.contains("Studio redesign"))
            XCTAssertFalse(text.contains("Private mockups"))
            XCTAssertFalse(text.contains("No project"))
        }
    }

    func testLegacyAllProjectsExplicitSubsetAndUnassignedOnly() async throws {
        fixture.mixedProjects = true
        let original = try JSONEncoder().encode(plan)
        XCTAssertFalse(String(decoding: original, as: UTF8.self).contains("selection"))
        let legacy = try JSONDecoder().decode(ReportPlan.self, from: original)
        let all = try await fixture.snapshot(plan: legacy, cycle: fixture.cycle)
        XCTAssertEqual(all.payload.seconds, 3735)
        XCTAssertNil(all.payload.includedProjects)
        let both = ReportSelection(projects: [Ref(id:"Q", name:"Site care"), Ref(id:"P", name:"Site care")])
        let scoped = try await fixture.snapshot(plan: plan.selecting(both), cycle: fixture.cycle)
        XCTAssertEqual(scoped.payload.seconds, 3615)
        XCTAssertEqual(scoped.payload.includedProjects, ["Site care", "Studio redesign"])
        XCTAssertFalse(plan.selecting(both).includes("future-project"))
        let noProject = ReportSelection(includeUnassigned: true)
        let only = try await fixture.snapshot(plan: plan.selecting(noProject), cycle: fixture.cycle)
        XCTAssertEqual(only.payload.timeEntries.map(\.id), ["three"])
        XCTAssertEqual(only.payload.includedProjects, ["No project"])
        XCTAssertTrue(only.payload.projects.isEmpty)
        XCTAssertEqual(only.undescribed, 1)
        XCTAssertFalse(store().save(plan.selecting(ReportSelection()), approved: true))
        do {
            _ = try await fixture.snapshot(plan: plan.selecting(ReportSelection()), cycle: fixture.cycle)
            XCTFail("An empty selection must never silently include every project")
        } catch { XCTAssertTrue(error is ReportProblem) }
    }

    func testManualSelectionKeepsApprovedScheduleAndSLAUsageSeparate() async throws {
        fixture.mixedProjects = true
        let c = fixture.cycle, store = store()
        let approved = ReportSelection(projects: [Ref(id:"P",name:"Site care")])
        XCTAssertTrue(store.save(plan.selecting(approved), approved: true, now: c.start.addingTimeInterval(86400)))
        let saved = try XCTUnwrap(store.plans.first)
        let once = saved.selecting(ReportSelection(projects: [Ref(id:"Q",name:"Studio redesign")]))
        await store.run(once, c)
        XCTAssertEqual(fixture.rendered.first?.seconds, 14)
        XCTAssertEqual(store.snapshot(once, c)?.payload.seconds, 14)
        XCTAssertNotNil(store.lastPDF(once, c))
        XCTAssertNil(store.lastPDF(saved, c))
        XCTAssertNil(store.snapshot(saved, c))
        XCTAssertEqual(store.usage(saved.projects[0], in: saved, cycle: c), 3601)
        XCTAssertEqual(store.reminders(at: c.start).count, 1)
        let due = c.due(after: 0, hour: 10)
        await store.run(once, c, scheduled: true, now: due)
        XCTAssertTrue(fixture.sent.isEmpty)
        fixture.running = true
        let reopened = self.store()
        XCTAssertEqual(reopened.plans.first?.selection, approved)
        await reopened.tick(now: due)
        XCTAssertEqual(fixture.rendered.map(\.seconds), [14, 3601])
        XCTAssertEqual(fixture.sent, [true])
        XCTAssertEqual(reopened.records.first?.selection, approved)
        XCTAssertEqual(reopened.snapshot(saved, c)?.running.count, 0)
    }

    func testSelectedProjectsFailClosedOnUnverifiedIDAndEmailWithNoTime() async throws {
        let unknown = ReportSelection(projects: [Ref(id:"other",name:"Site care")])
        do {
            _ = try await fixture.snapshot(plan: plan.selecting(unknown), cycle: fixture.cycle)
            XCTFail("Mismatched project ID was accepted")
        } catch { XCTAssertTrue(error is ReportProblem) }
        let c = fixture.cycle, store = store()
        let noTime = ReportSelection(projects: [Ref(id:"Q",name:"Studio redesign")])
        XCTAssertTrue(store.save(plan.selecting(noTime), approved: true, now: c.start.addingTimeInterval(86400)))
        await store.tick(now: c.due(after: 0, hour: 10))
        XCTAssertTrue(fixture.sent.isEmpty)
        XCTAssertEqual(store.records.first?.status, .blocked)
        XCTAssertEqual(store.reminders(at: c.start).first?.project.id, "P")
    }

    func testMonthlyMaintenanceTracksWorkSeparatelyFromTime() async throws {
        let store = store(), c = fixture.cycle
        var p = plan
        p.delivery = .manual
        XCTAssertTrue(store.save(p,approved:false,now:c.start))
        let now = c.due(after:-3,hour:11)
        await store.tick(now:c.start)
        XCTAssertTrue(fixture.notifications.isEmpty)
        await store.tick(now:now)
        await store.tick(now:now)
        XCTAssertEqual(fixture.notifications.count,1)
        let item = try XCTUnwrap(store.reminders(at:now,onlyDue:true).first)
        XCTAssertEqual(item.draft(.updates).project?.id,"P")
        store.toggle(.updates,in:item)
        XCTAssertEqual(store.reminders(at:now,onlyDue:true).first?.remaining,[.review])
        store.toggle(.review,in:item)
        XCTAssertTrue(store.reminders(at:now,onlyDue:true).isEmpty)
        XCTAssertEqual(self.store().reminders(at:c.end).first?.remaining, [.updates,.review])
        XCTAssertTrue(fixture.sent.isEmpty)
    }

    func testNoBackfillBeforeOptInAndSingleMailHandoffAcrossRelaunch() async {
        let store = store(), c = fixture.cycle
        XCTAssertFalse(store.save(plan,approved:false,now:c.start))
        XCTAssertTrue(store.save(plan,approved:true,now:c.start.addingTimeInterval(86400)))
        await store.tick(now:c.end)
        XCTAssertEqual(fixture.count,0)
        let due = c.due(after:0,hour:9)
        await store.tick(now:due)
        await self.store().tick(now:due.addingTimeInterval(3600))
        XCTAssertEqual(fixture.sent,[true])
        XCTAssertEqual(fixture.count,1)
        XCTAssertEqual(store.records.first?.status,.submitted)
    }

    func testManualDraftPreventsAutomaticDuplicate() async throws {
        let store = store(), c = fixture.cycle
        XCTAssertTrue(store.save(plan,approved:true,now:c.start.addingTimeInterval(86400)))
        let approved = try XCTUnwrap(store.plans.first)
        await store.run(approved,c,draft:true)
        await store.tick(now:c.due(after:0,hour:9))
        XCTAssertEqual(fixture.sent,[false])
        XCTAssertEqual(store.records.first?.status,.drafted)
    }

    func testUncertainMailNotRetriedAndPendingTimeBlocks() async throws {
        let store = store(), c = fixture.cycle
        XCTAssertTrue(store.save(plan,approved:true,now:c.start.addingTimeInterval(86400)))
        let due = c.due(after:0,hour:10)
        fixture.pending = 1
        await store.tick(now:due)
        XCTAssertTrue(fixture.sent.isEmpty)
        XCTAssertEqual(store.records.first?.status,.blocked)
        fixture.pending = 0
        fixture.mailFails = true
        await store.retry(try XCTUnwrap(store.records.first),now:due)
        await self.store().tick(now:due)
        XCTAssertEqual(fixture.sent,[true])
        XCTAssertEqual(store.records.first?.status,.verify)
    }
}

extension ReportTests {
    func testInsightsClipsSpanningClocksAndCountsSharedTimeOnce() async {
        let c = fixture.cycle, history = HistoryStore()
        let interval = DateInterval(start:c.start,duration:3600)
        let draft = EntryDraft(client: plan.client, billable:true)
        history.add(LoggedEntry(id:"saved",start:c.start.addingTimeInterval(-3600),
                                end:c.start.addingTimeInterval(2700),draft:draft,pending:true))
        let open = LoggedEntry(id:"active",start:c.start.addingTimeInterval(1800),
                               end:c.start.addingTimeInterval(4500),draft:draft,pending:true)
        let stats = InsightsData(interval:interval,period:.month,history:history,stats:StatsStore(),now:c.end,open:[open])
        XCTAssertEqual(stats.timerTotal,4500)
        XCTAssertEqual(stats.tracked,3600)
        XCTAssertEqual(stats.billable,3600)
        XCTAssertEqual(stats.overlap,900)
        XCTAssertEqual(stats.byHour.reduce(0,+),3600)
    }

    func testAutomaticPDFDoesNotOpenMailAndRespectsDelay() async {
        let store = store(), c = fixture.cycle
        var p = plan
        p.delivery = .pdf
        p.delayDays = 3
        p.hour = 11
        XCTAssertTrue(store.save(p,approved:false,now:c.start.addingTimeInterval(5*86400)))
        await store.tick(now:c.due(after:3,hour:10))
        XCTAssertEqual(fixture.count,0)
        await store.tick(now:c.due(after:3,hour:11))
        await store.tick(now:c.due(after:3,hour:12))
        XCTAssertEqual(fixture.count,1)
        XCTAssertTrue(fixture.sent.isEmpty)
        XCTAssertEqual(store.records.first?.status,.saved)
    }

    func testDisconnectedAndRunningReportsAreHeld() async throws {
        let store = store(), c = fixture.cycle
        XCTAssertTrue(store.save(plan,approved:true,now:c.start.addingTimeInterval(86400)))
        fixture.running = true
        await store.tick(now:c.due(after:0,hour:10))
        XCTAssertEqual(store.attention,1)
        fixture.running = false
        fixture.fail = true
        await store.retry(try XCTUnwrap(store.records.first),now:c.due(after:0,hour:11))
        XCTAssertEqual(store.attention,1)
        XCTAssertEqual(fixture.count,0)
        XCTAssertTrue(fixture.sent.isEmpty)
    }

    func testUndescribedTimeRequiresSeparateConsentForAutomaticDelivery() async throws {
        fixture.noDescription = true
        let store = store(), c = fixture.cycle
        XCTAssertTrue(store.save(plan, approved:true, now:c.start.addingTimeInterval(86400)))
        await store.tick(now:c.due(after:0,hour:11))
        XCTAssertEqual(store.records.first?.status,.blocked)
        XCTAssertTrue(fixture.sent.isEmpty)
        var approved = plan
        approved.allowUndescribed = true
        XCTAssertTrue(store.save(approved,approved:true,now:c.due(after:0,hour:11)))
        await store.retry(try XCTUnwrap(store.records.first),now:c.due(after:0,hour:11))
        XCTAssertEqual(fixture.sent,[true])
    }

    func testRendererAssets() async throws {
        let script = try XCTUnwrap(ReportRenderer.script)
        let assets = script.deletingLastPathComponent().deletingLastPathComponent().appendingPathComponent("assets")
        for file in ["logo.png","manrope-800.ttf","inter-400.ttf","inter-600.ttf"] {
            XCTAssertTrue(FileManager.default.fileExists(atPath:assets.appendingPathComponent(file).path))
        }
        // Opt in for CI hosts with uv. Ordinary unit tests never install packages.
        if ProcessInfo.processInfo.environment["MOXIE_TEST_PDF"] == "1" {
            let url = try await ReportRenderer.example()
            XCTAssertTrue(FileManager.default.fileExists(atPath:url.path))
            let cycle = try ReportCycle(firstDay:fixture.cycle.start,through:fixture.cycle.start)
            let empty = try await ReportRenderer.render(client:plan.client,cycle:cycle,payload:ReportPayload(timeEntries:[],projects:[]))
            XCTAssertTrue(FileManager.default.fileExists(atPath:empty.path))
        }
    }

    func testGivingAnEntryAProjectKeepsTheTicketInTheNotes() async throws {
        fixture.mixedProjects = true
        fixture.ticket = "1179: Sales CRM"
        let store = store()
        var local: [String] = []
        store.edited = { entry, _ in local.append(entry.id) }
        await store.refresh(plan, fixture.cycle)
        let entry = try XCTUnwrap(store.snapshot(plan, fixture.cycle)?.payload.timeEntries.first { !$0.hasProject })
        XCTAssertNil(ReportEntryChange(entry).arguments(for: entry), "Nothing changed, nothing to send")

        var change = ReportEntryChange(entry)
        change.project = Ref(id: "Q", name: "Studio redesign")
        change.billable = true
        let saved = await store.edit([(entry: entry, change: change)], plan: plan, cycle: fixture.cycle)
        XCTAssertTrue(saved, store.problem ?? "")
        let sent = try XCTUnwrap(fixture.updates.first)
        XCTAssertEqual(sent["projectId"] as? String, "Q")
        XCTAssertEqual(sent["billable"] as? Bool, true)
        XCTAssertEqual(sent["notes"] as? String, "1179: Sales CRM")
        XCTAssertEqual(sent["clearFields"] as? [String], ["ticketId"])
        XCTAssertNil(sent["timerStart"], "The time itself is never touched")
        XCTAssertEqual(local, [entry.id])
        let after = try XCTUnwrap(store.snapshot(plan, fixture.cycle)?.payload.timeEntries.first { $0.id == entry.id })
        XCTAssertEqual(after.projectId, "Q")
        XCTAssertEqual(after.billable, true)
    }

    func testChangingOnlyBillingSendsOnlyBilling() async throws {
        fixture.mixedProjects = true
        let store = store()
        await store.refresh(plan, fixture.cycle)
        let entry = try XCTUnwrap(store.snapshot(plan, fixture.cycle)?.payload.timeEntries.first { $0.id == "one" })
        var change = ReportEntryChange(entry)
        change.billable.toggle()
        let sent = try XCTUnwrap(change.arguments(for: entry))
        XCTAssertEqual(Set(sent.keys), ["timeEntryId", "billable"])
    }

    func testARefusedEntryIsReportedAndTheRestKept() async throws {
        fixture.mixedProjects = true
        let store = store()
        await store.refresh(plan, fixture.cycle)
        let rows = try XCTUnwrap(store.snapshot(plan, fixture.cycle)?.payload.timeEntries)
        XCTAssertEqual(rows.map(\.id), ["one", "three", "two"], "Entries keep one order between refreshes")
        fixture.invoiced = rows.last?.id
        let work = rows.map { row in
            var change = ReportEntryChange(row)
            change.billable = !(row.billable ?? true)
            return (entry: row, change: change)
        }
        let saved = await store.edit(work, plan: plan, cycle: fixture.cycle)
        XCTAssertFalse(saved)
        XCTAssertEqual(fixture.updates.count, rows.count - 1)
        XCTAssertTrue(store.problem?.contains("on an invoice") == true, store.problem ?? "")
        XCTAssertNotNil(store.snapshot(plan, fixture.cycle), "The report stays on screen. \(store.problem ?? "")")
    }

    func testMaintenanceDotsClearWhenDoneSkippedOrSeen() throws {
        let store = store()
        XCTAssertTrue(store.save(plan, approved: true))
        let now = plan.current(.now).end.addingTimeInterval(-3600)
        let item = try XCTUnwrap(store.reminders(at: now, onlyDue: true).first)
        let signals = store.signals(at: now)
        let ui = WidgetUI()
        XCTAssertTrue(ui.hasNew("reports", signals))
        ui.markSeen("reports", signals)
        XCTAssertFalse(ui.hasNew("reports", signals))
        XCTAssertFalse(WidgetUI().hasNew("reports", signals), "Still cleared after a restart")
        XCTAssertTrue(WidgetUI().hasNew("reports", signals.union(["due:another"])), "Something new brings the dot back")
        store.skip(item)
        XCTAssertTrue(store.signals(at: now).isEmpty)
        store.skip(item, false)
        XCTAssertEqual(store.signals(at: now), signals)
        store.finish(item)
        XCTAssertTrue(store.reminders(at: now, onlyDue: true).isEmpty)
    }

    func testReportEditingSnapshots() async throws {
        let model = AppModel(skipKeychainForTesting: true)
        let shots = try Snapshots(model)
        var entry = ReportEntry(id: "1", clientId: "C", timerStart: "2026-11-05T16:28:12Z", timerEnd: "2026-11-05T17:01:54Z", durationSeconds: 2022)
        entry.ticketName = "1179: Sales CRM"
        var other = entry
        other = ReportEntry(id: "2", clientId: "C", timerStart: "2026-11-06T09:10:00Z", timerEnd: "2026-11-06T10:01:54Z", durationSeconds: 3022, projectId: "P", projectName: "Site care", taskName: "Page updates", billable: false)
        var third = entry
        third = ReportEntry(id: "3", clientId: "C", timerStart: "2026-11-07T09:10:00Z", timerEnd: "2026-11-07T10:01:54Z", durationSeconds: 4022, notes: "Call about the new form")
        try shots.draw(VStack {
            ReportEntryList(rows: [entry, other, third], plan: plan, cycle: fixture.cycle, filter: .constant(.all))
            ReportEntryList(rows: [entry, third], plan: plan, cycle: fixture.cycle, filter: .constant(.unassigned))
            ReportEntryEditor(entry: entry, plan: plan, cycle: fixture.cycle) {}
        }.frame(width: 660).padding().background(Theme.cream), "report-entries")
    }
}
