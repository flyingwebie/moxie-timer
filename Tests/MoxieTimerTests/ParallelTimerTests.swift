import XCTest
@testable import MoxieTimer

@MainActor
final class ParallelTimerTests: MoxieTestCase {
    let epoch = Date(timeIntervalSince1970: 1_700_000_000)
    func at(_ seconds: Int) -> Date { epoch.addingTimeInterval(Double(seconds)) }

    func row(_ name: String, _ from: Int, _ to: Int, billable: Bool = true) -> LoggedEntry {
        LoggedEntry(id: name, start: at(from), end: at(to), draft: EntryDraft(client: makeRef(name), notes: name, billable: billable), pending: true)
    }

    func testIntervalsSurviveEditingAndRelaunch() throws {
        let settings = makeSettings()
        let history = HistoryStore()
        let timer = TimerStore(settings: settings, history: history)
        timer.begin(EntryDraft(notes: "A", nextStep: "Check tax"), choice: .parallel, since: at(0), now: at(0))
        let a = try XCTUnwrap(timer.selectedID)
        timer.setRunning(false, id: a, at: at(120))
        timer.setRunning(true, id: a, at: at(300))
        timer.setRunning(false, id: a, at: at(375))
        timer.begin(EntryDraft(notes: "B"), choice: .parallel, since: at(120), now: at(375))
        timer.select(a)
        let restored = TimerStore(settings: settings, history: history)
        XCTAssertEqual(restored.clocks.count, 2)
        XCTAssertEqual(restored.running.map(\.title), ["B"])
        XCTAssertEqual(restored.draft.nextStep, "Check tax")
        XCTAssertEqual(restored.selectedID, a)
        XCTAssertEqual(restored.session?.elapsed(at: at(500)), 195)
        XCTAssertEqual(restored.session?.intervals(at: at(500)), [row("a",0,120).interval, row("a",300,375).interval])
        restored.adjust(by: -30)
        XCTAssertEqual(restored.session?.intervals(at: at(500)), [row("a",30,120).interval, row("a",300,375).interval])
        restored.setDuration(75)
        XCTAssertEqual(restored.session?.intervals(at: at(500)), [row("a",300,375).interval])
    }

    func testLegacyPausedSessionDoesNotAccumulateDowntime() throws {
        struct Old: Codable { var draft: EntryDraft; var session: TimerSession }
        let legacy = Old(draft: EntryDraft(notes: "Legacy"), session: TimerSession(accumulated: 65, pausedAt: at(100)))
        UserDefaults.standard.set(try JSONEncoder().encode(legacy), forKey: "timerState")
        let timer = TimerStore(settings: makeSettings(), history: HistoryStore())
        XCTAssertEqual(timer.clocks.count, 1)
        XCTAssertEqual(timer.selected?.title, "Legacy")
        let id = try XCTUnwrap(timer.selectedID)
        timer.setRunning(true, id: id, at: at(300))
        XCTAssertEqual(timer.session?.intervals(at: at(400)), [row("a",35,100).interval,row("a",300,400).interval])
    }

    func testSwitchAndUndoDoNotInventTime() throws {
        let timer = TimerStore(settings: makeSettings(), history: HistoryStore())
        timer.begin(EntryDraft(notes: "A"), choice: .replace, since: at(0), now: at(0))
        let a = try XCTUnwrap(timer.selectedID)
        timer.begin(EntryDraft(notes: "B"), choice: .replace, since: at(60), now: at(60))
        XCTAssertEqual(timer.running.map(\.title), ["B"])
        timer.undoSwitch(at: at(80))
        XCTAssertEqual(timer.selectedID, a)
        XCTAssertEqual(timer.running.map(\.title), ["A"])
        XCTAssertEqual(timer.session?.elapsed(at: at(90)), 70)
        XCTAssertEqual(timer.clocks.last?.session.elapsed(at: at(90)), 20)
        XCTAssertTrue(Billing.conflicts(timer.openEntries(at: at(90))).isEmpty)
    }

    func testFocusAndIdleAreBoundToIndividualClocks() throws {
        let settings = makeSettings()
        let timer = TimerStore(settings: settings, history: HistoryStore())
        let inbox = TaskInbox(settings: settings, catalog: Catalog(settings: settings))
        let focus = FocusStore(timer: timer, inbox: inbox, stats: StatsStore())
        timer.begin(EntryDraft(notes: "A"), choice: .parallel, since: at(0))
        focus.startFromTimer()
        let a = try XCTUnwrap(timer.selectedID)
        timer.begin(EntryDraft(notes: "B", background: true), choice: .parallel, since: at(0))
        XCTAssertEqual(focus.block?.ownerID, a)
        XCTAssertEqual(focus.target?.name, "A")
        XCTAssertEqual(timer.working?.id, a)
        timer.correctIdle(row("cut", 10, 40).interval, ids: [a])
        let now = Date.now
        XCTAssertEqual(timer.session!.elapsed(at: now) - timer.clock(a)!.session.elapsed(at: now), 30, accuracy: 0.1)
        timer.undoSwitch()
        focus.pauseBlock()
        XCTAssertTrue(timer.session!.isRunning)
        XCTAssertFalse(timer.clock(a)!.session.isRunning)
        focus.resumeBlock()
        focus.stopBlock(leaveRunning: true)
        XCTAssertEqual(timer.running.count, 2)
        timer.pauseAll()
        XCTAssertTrue(timer.running.isEmpty)
    }

    func testStoppingOneDoesNotTouchTheOtherOrAllowOverlappingSend() async throws {
        let history = HistoryStore()
        let timer = TimerStore(settings: makeSettings(), history: history)
        timer.begin(EntryDraft(client: makeRef("A")), choice: .parallel, since: at(0))
        let id = try XCTUnwrap(timer.selectedID)
        timer.begin(EntryDraft(client: makeRef("B")), choice: .parallel, since: at(10))
        let selected = timer.selectedID
        await timer.stopAndSave(id)
        XCTAssertEqual(timer.selectedID, selected)
        XCTAssertEqual(timer.running.count, 1)
        let entry = try XCTUnwrap(history.pending.first)
        do { _ = try await timer.send(entry); XCTFail("allowed overlapping send") }
        catch LogError.conflict { }
        await timer.stopAndSave()
        XCTAssertEqual(history.pending.count, 2)
        XCTAssertEqual(Billing.conflicts(history.pending).count, 1)
    }

    func testThreeWayOverlapAndPartialAllocation() throws {
        let rows = [row("A",0,150),row("B",30,120),row("C",60,150),row("D",120,180,billable:false)]
        XCTAssertEqual(Billing.tracked(rows), 180)
        let problems = Billing.conflicts(rows)
        XCTAssertEqual(problems.map(\.seconds), [30,60,30])
        let middle = problems[1]
        XCTAssertNil(middle.resolve(["A": 30, "B": 16, "C": 15]))
        let pieces = try XCTUnwrap(middle.resolve(["A": 12, "B": 20, "C": 15]))
        XCTAssertEqual(pieces.first(where: { $0.localOnly == true })?.duration, 13)
        XCTAssertEqual(Billing.tracked(pieces), 150)
        XCTAssertEqual(Billing.conflicts(pieces).map(\.seconds), [30,30])
        XCTAssertTrue(Billing.conflicts([row("1",0,60),row("2",60,80)]).isEmpty)
    }

    func testApprovedExampleAndUndoAfterRelaunch() throws {
        let rows = [row("Audit",0,7200), row("Proposal",7200,8640,billable:false),
                    row("Fixes",8640,11160),row("Export",10440,11160)]
        let history = HistoryStore()
        history.replace([], with: rows)
        let problem = try XCTUnwrap(Billing.conflicts(rows).first)
        let pieces = try XCTUnwrap(problem.resolve(["Fixes":360, "Export":360]))
        XCTAssertTrue(history.applyAllocation(old: problem.entries, parts: pieces))
        let restored = HistoryStore()
        XCTAssertEqual(Billing.tracked(restored.entries), 186*60)
        XCTAssertEqual(Billing.originals(restored.entries).reduce(0) { $0 + $1.duration }, 198*60)
        XCTAssertEqual(restored.pending.filter(\.isBillable).reduce(0) { $0 + $1.duration }, 162*60)
        var rates = RateBook()
        for name in ["Audit","Fixes","Export"] {
            rates.prices["client:\(name)"] = HourlyRate(amount: name == "Fixes" ? 80 : 60, currency: "EUR")
        }
        let estimate = restored.pending.filter(\.isBillable).reduce(Decimal(0)) { $0 + rates.rate(for: $1.draft)!.cost($1.duration) }
        XCTAssertEqual(estimate, 174)
        XCTAssertTrue(Billing.conflicts(restored.entries).isEmpty)
        restored.undoAllocation(try XCTUnwrap(piecesGroup(restored.entries)))
        XCTAssertEqual(Set(restored.pending), Set(rows))
    }

    private func piecesGroup(_ rows: [LoggedEntry]) -> UUID? { rows.compactMap { $0.allocation?.group }.first }

    func testSentTimeIsLockedAndUncertainSavesRequireVerification() async throws {
        var sent = row("A", 0, 60)
        sent.pending = nil
        let pending = row("B", 30, 90)
        let problem = try XCTUnwrap(Billing.conflicts([sent,pending]).first)
        XCTAssertNil(problem.resolve(["B": 30]))
        let trimmed = try XCTUnwrap(problem.resolve([:]))
        XCTAssertEqual(trimmed.map(\.duration), [30])
        let history = HistoryStore()
        var unknown = row("C", 100, 120)
        unknown.needsVerification = true
        history.add(unknown)
        let timer = TimerStore(settings: makeSettings(), history: history)
        do { _ = try await timer.send(unknown); XCTFail("resent uncertain entry") }
        catch LogError.verification { }
        history.verify(unknown, sent: true)
        XCTAssertTrue(history.pending.isEmpty)
        do { _ = try await timer.send(unknown); XCTFail("resent stale entry") }
        catch LogError.changed { }
    }

    func testRatesUseProjectOverrideAndKeepCurrenciesSeparate() {
        var rates = RateBook()
        let client = HourlyRate(amount: 50, currency: "USD")
        let project = HourlyRate(amount: 90, currency: "EUR")
        rates.prices = ["client:A": client, "project:A:Design": project]
        let one = row("A",0,3600)
        var two = row("A",3600,7200)
        two.draft.project = makeRef("Design")
        XCTAssertEqual(rates.rate(for: one.draft), client)
        XCTAssertEqual(rates.rate(for: two.draft), project)
        let estimate = rates.estimate([one,two,row("B",7200,7300)])
        XCTAssertTrue(estimate.contains("90") && estimate.contains("50") && estimate.contains("Rate missing"))
    }

    func testRollingVoiceWindowAcrossEventsAndRelaunch() throws {
        var prefs = PromptPreferences()
        prefs.quietHours = false
        XCTAssertTrue(prefs.recordPlayback(.missed, at: at(0)))
        XCTAssertFalse(prefs.recordPlayback(.change, at: at(719)))
        XCTAssertTrue(prefs.recordPlayback(.change, at: at(720)))
        XCTAssertTrue(prefs.recordPlayback(.focus, at: at(1440)))
        var restored = try JSONDecoder().decode(PromptPreferences.self, from: JSONEncoder().encode(prefs))
        XCTAssertFalse(restored.recordPlayback(.review, at: at(3000)))
        XCTAssertTrue(restored.recordPlayback(.review, at: at(3600)))
        restored.mutedUntil = at(6000)
        XCTAssertFalse(restored.recordPlayback(.review, at: at(5100)))
        restored.preset(.text)
        XCTAssertFalse(restored.recordPlayback(.review, at: at(7200)))
    }

    func testPhraseRotationPrivacyAndQuietHours() throws {
        var prefs = PromptPreferences()
        XCTAssertEqual(Moment.allCases.flatMap(\.templates).count,44)
        prefs.retired.insert(Moment.change.templates[0])
        prefs.favorites.insert(Moment.change.templates[2])
        let lines = (1...5).compactMap { _ in prefs.next(.change, facts: .sample) }
        XCTAssertEqual(Set(lines).count,5)
        XCTAssertEqual(lines.first, Moment.change.templates[2])
        XCTAssertFalse(lines.contains(Moment.change.templates[0]))
        XCTAssertNil(PhraseFacts().render("Start {task}", for: .missed))
        XCTAssertNil(PhraseFacts(count: 1).render("Are both timers still doing useful work?", for: .change))
        XCTAssertEqual(PhraseFacts(minutes: 1, count: 2).render(Moment.review.templates[0], for: .review),
                       "Two clocks shared one minute. Who gets it?")
        XCTAssertTrue(prefs.silent(at: Calendar.current.date(bySettingHour: 22, minute: 0, second: 0, of: epoch)!))
        XCTAssertFalse(prefs.silent(at: Calendar.current.date(bySettingHour: 10, minute: 0, second: 0, of: epoch)!))
    }
}

@MainActor
private final class FakeMirror: TimerMirrorService {
    var current: MoxieTimeEntry?
    var calls: [String] = []
    var offline = false
    var entries: [MoxieRemoteEntry] = []

    func remote(_ id: String, paused: Bool = false) -> MoxieTimeEntry {
        let start = Date.now.formatted(.iso8601)
        return MoxieTimeEntry(id: id, timerStart: start, timerEnd: nil, pausedAt: paused ? start : nil,
                              durationSeconds: nil, pausedSeconds: nil, notes: nil, billable: true, clientId: "A",
                              projectId: nil, taskId: nil, ticketId: nil, clientName: "A", projectName: nil, taskName: nil, ticketName: nil)
    }

    func createStandaloneTime(_ entry: LoggedEntry) async throws -> TimerEvent {
        calls.append("save:" + (entry.draft.standaloneID ?? "missing"))
        return TimerEvent(id: "saved", billable: entry.isBillable)
    }

    func timerGet() async throws -> MoxieTimeEntry? {
        if offline { throw URLError(.notConnectedToInternet) }
        return current
    }

    func timerStart(_ draft: EntryDraft) async throws -> MoxieTimeEntry? {
        calls.append("start")
        current = remote("mine")
        return current
    }

    func timerPause() async throws { calls.append("pause") }
    func timerResume() async throws { calls.append("resume") }
    func timerDiscard() async throws { calls.append("discard"); current = nil }
    func listEntries(earliest: Date, latest: Date) async throws -> [MoxieRemoteEntry] { entries }
}

extension ParallelTimerTests {
    private func linked(_ remote: FakeMirror) -> (TimerStore, MoxieLiveTimer, HistoryStore) {
        let history = HistoryStore()
        let live = MoxieLiveTimer(skipKeychainForTesting: true, service: remote)
        let timer = TimerStore(settings: makeSettings(), history: history)
        timer.live = live
        live.timer = timer
        timer.begin(EntryDraft(client: makeRef("A")), choice: .parallel, since: Date.now.addingTimeInterval(-90))
        return (timer, live, history)
    }

    func testOfflineStandaloneTimeWaitsForMCPAndMatchesAnExistingSave() async throws {
        let history = HistoryStore()
        let settings = makeSettings(holdForReview: false, configured: false)
        let timer = TimerStore(settings: settings, history: history)
        let draft = makeTask(id: "offline", name: "Study").timerDraft
        timer.begin(draft, choice: .parallel, since: Date.now.addingTimeInterval(-90))
        await timer.stopAndSave()
        let held = try XCTUnwrap(history.pending.first)
        let review = ReviewDay(date: held.start, history: history, timer: timer, settings: settings, now: .now)
        XCTAssertTrue(review.ready.isEmpty)
        let remote = FakeMirror()
        let live = MoxieLiveTimer(skipKeychainForTesting: true, service: remote)
        timer.live = live
        let record: [String: Any] = ["id": "existing", "taskId": "offline", "billable": false,
                                     "timerStart": held.start.formatted(.iso8601), "timerEnd": held.end.formatted(.iso8601)]
        remote.entries = [try JSONDecoder().decode(MoxieRemoteEntry.self, from: JSONSerialization.data(withJSONObject: record))]
        let sent = try await timer.send(held)
        XCTAssertEqual(sent.moxieId, "existing")
        XCTAssertTrue(remote.calls.isEmpty)
        XCTAssertTrue(history.pending.isEmpty)
    }

    func testStandaloneTimerReviewAndSendOnce() async throws {
        let remote = FakeMirror()
        let history = HistoryStore()
        let timer = TimerStore(settings: makeSettings(configured: false), history: history)
        let live = MoxieLiveTimer(skipKeychainForTesting: true, service: remote)
        timer.live = live
        let draft = makeTask(id: "personal", name: "Planning").timerDraft
        timer.begin(draft, choice: .parallel, since: Date.now.addingTimeInterval(-120))
        await timer.stopAndSave()
        XCTAssertEqual(history.pending.count, 1)
        XCTAssertFalse(try XCTUnwrap(history.pending.first).isBillable)
        let result = await timer.sendPending()
        XCTAssertEqual(result.sent, 1)
        XCTAssertEqual(history.entries.first?.moxieId, "saved")
        _ = await timer.sendPending()
        XCTAssertEqual(remote.calls, ["save:personal"])
    }

    func testRemotePauseAndStopAffectOnlyMirrorOwner() async throws {
        let remote = FakeMirror()
        let (timer, live, history) = linked(remote)
        let id = try XCTUnwrap(timer.selectedID)
        timer.begin(EntryDraft(client: makeRef("B")), choice: .parallel, since: Date.now.addingTimeInterval(-30))
        timer.pause()
        timer.resume()
        await live.waitForQueue()
        XCTAssertEqual(remote.calls, ["start"])
        remote.current = remote.remote("mine", paused: true)
        live.poll()
        await live.waitForQueue()
        XCTAssertEqual(timer.mirrorID, id)
        XCTAssertFalse(timer.clock(id)!.session.isRunning)
        XCTAssertTrue(timer.session!.isRunning)
        remote.current = nil
        live.poll()
        await live.waitForQueue()
        XCTAssertEqual(timer.running.map(\.title), ["B"])
        XCTAssertNil(timer.mirrorID)
        XCTAssertEqual(history.pending.first?.needsVerification, true)
    }

    func testExistingRemoteIsOfferedAndNeverReplaced() async throws {
        let remote = FakeMirror()
        remote.current = remote.remote("elsewhere")
        let (timer, live, _) = linked(remote)
        await live.waitForQueue()
        XCTAssertEqual(live.pendingRemote?.id, "elsewhere")
        XCTAssertNil(timer.mirrorID)
        live.acceptPendingRemote()
        XCTAssertEqual(timer.running.count, 2)
        remote.current = remote.remote("different")
        timer.pause()
        timer.discard()
        await live.waitForQueue()
        XCTAssertTrue(remote.calls.isEmpty)
        XCTAssertEqual(remote.current?.id, "different")
    }

    func testOfflineMirrorReleaseHoldsTimeForVerification() async throws {
        let remote = FakeMirror()
        let (timer, live, history) = linked(remote)
        await live.waitForQueue()
        remote.offline = true
        await timer.stopAndSave()
        XCTAssertEqual(history.pending.count, 1)
        XCTAssertTrue(history.pending[0].needsVerification == true)
        XCTAssertEqual(remote.calls, ["start"])
        XCTAssertEqual(HistoryStore().pending, history.pending)
    }

    func testStoppedMirrorPersistsBeforeReleasingRemote() async {
        let remote = FakeMirror()
        let (timer, live, history) = linked(remote)
        await live.waitForQueue()
        await timer.stopAndSave()
        XCTAssertEqual(remote.calls, ["start", "discard"])
        XCTAssertTrue(history.pending.first?.editable == true)
        XCTAssertNil(timer.session)
    }

    func testRemoteExactMatchIsLinkedWithoutPosting() async throws {
        let remote = FakeMirror()
        let history = HistoryStore()
        let timer = TimerStore(settings: makeSettings(configured: true), history: history)
        timer.live = MoxieLiveTimer(skipKeychainForTesting: true, service: remote)
        let item = row("A", 10, 124)
        history.add(item)
        let json = #"{"id":"sent","clientId":"A","billable":true,"notes":"A","timerStart":"\#(item.start.formatted(.iso8601))","timerEnd":"\#(item.end.formatted(.iso8601))"}"#
        remote.entries = [try JSONDecoder().decode(MoxieRemoteEntry.self, from: Data(json.utf8))]
        let linked = try await timer.send(item)
        XCTAssertEqual(linked.moxieId, "sent")
        XCTAssertEqual(history.pending.count, 0)
    }
}

extension ParallelTimerTests {
    func testCrashAfterHistoryWriteDoesNotReopenSavedClock() throws {
        let history = HistoryStore()
        let settings = makeSettings()
        let timer = TimerStore(settings: settings, history: history)
        timer.begin(EntryDraft(notes: "A"), choice: .parallel, since: at(0), now: at(0))
        timer.begin(EntryDraft(notes: "B"), choice: .parallel, since: at(60), now: at(60))
        let staged = try XCTUnwrap(timer.selected).entries(at: at(120))
        XCTAssertTrue(history.replace([], with: staged))
        let restored = TimerStore(settings: settings, history: HistoryStore())
        XCTAssertEqual(restored.clocks.map(\.title), ["A"])
        XCTAssertEqual(restored.selected?.title, "A")
    }

    func testIdleRestoreSurvivesPauseStopAndRelaunch() async throws {
        let history = HistoryStore()
        let settings = makeSettings()
        let timer = TimerStore(settings: settings, history: history)
        timer.begin(EntryDraft(notes: "A"), choice: .parallel, since: at(0), now: at(0))
        let id = try XCTUnwrap(timer.selectedID)
        timer.setRunning(false, id: id, at: at(120))
        timer.correctIdle(row("cut", 10, 40).interval, ids: [id])
        let restored = TimerStore(settings: settings, history: history)
        XCTAssertEqual(restored.session?.elapsed(at: at(200)), 90)
        restored.restoreIdle(id)
        XCTAssertEqual(restored.session?.elapsed(at: at(200)), 120)
        restored.correctIdle(row("cut", 10, 40).interval, ids: [id])
        await restored.stopAndSave()
        let ledger = HistoryStore()
        let edited = try XCTUnwrap(ledger.pending.first { $0.excludedIdle != nil })
        XCTAssertEqual(Billing.tracked(ledger.pending), 90)
        ledger.restoreIdle(edited)
        ledger.restoreIdle(edited)
        XCTAssertEqual(Billing.tracked(ledger.pending), 120)
        XCTAssertTrue(Billing.conflicts(ledger.pending).isEmpty)
    }

    func testRemoteOverlapBlocksCreateBeforeNetwork() async throws {
        let remote = FakeMirror()
        let history = HistoryStore()
        let timer = TimerStore(settings: makeSettings(configured: true), history: history)
        timer.live = MoxieLiveTimer(skipKeychainForTesting: true, service: remote)
        let item = row("A", 10, 124)
        history.add(item)
        let json = #"{"id":"sent","clientId":"B","billable":true,"timerStart":"\#(at(80).formatted(.iso8601))","timerEnd":"\#(at(250).formatted(.iso8601))"}"#
        remote.entries = [try JSONDecoder().decode(MoxieRemoteEntry.self, from: Data(json.utf8))]
        do { _ = try await timer.send(item); XCTFail("allowed remote overlap") }
        catch LogError.conflict { }
        XCTAssertEqual(history.pending, [item])
    }
}
