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
        XCTAssertEqual(Moment.allCases.flatMap(\.templates).count,48)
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
final class FakeMirror: TimerMirrorService {
    var current: MoxieTimeEntry?
    var calls: [String] = []
    var offline = false
    var ineffective = false
    var failCorrection = false
    var unexpectedStop: MoxieTimeEntry?
    var missingResponse = false
    var failReadback = false
    var onRead: (() -> Void)?
    var delay: Duration?
    var onDiscard: (() -> Void)?
    func timerStop() async throws -> MoxieTimeEntry? {
        calls.append("stop")
        current = nil
        return unexpectedStop ?? remote("saved")
    }
    func updateEntry(id: String, start: Date, end: Date, draft: EntryDraft) async throws -> MoxieTimeEntry? {
        calls.append("update")
        if failCorrection { throw URLError(.timedOut) }
        let data: [String: Any] = ["id": id, "clientId": "A", "billable": true,
                                   "timerStart": start.formatted(.iso8601), "timerEnd": end.formatted(.iso8601)]
        entries = [try JSONDecoder().decode(MoxieRemoteEntry.self, from: JSONSerialization.data(withJSONObject: data))]
        return nil
    }
    var entries: [MoxieRemoteEntry] = []

    func remote(_ id: String, paused: Bool = false) -> MoxieTimeEntry {
        let start = Date.now.formatted(.iso8601)
        return MoxieTimeEntry(id: id, timerStart: start, timerEnd: nil, pausedAt: paused ? start : nil,
                              durationSeconds: nil, pausedSeconds: nil, notes: nil, billable: true, clientId: "A",
                              projectId: nil, taskId: nil, ticketId: nil, clientName: "A", projectName: nil, taskName: nil, ticketName: nil)
    }

    func createStandaloneTime(_ entry: LoggedEntry) async throws -> TimerEvent {
        calls.append("save:" + (entry.draft.standaloneID ?? "missing"))
        if missingResponse { return TimerEvent(id: nil, billable: nil) }
        return TimerEvent(id: "saved", billable: entry.isBillable)
    }

    func timerGet() async throws -> MoxieTimeEntry? {
        if offline { throw URLError(.notConnectedToInternet) }
        let snapshot = current
        let read = onRead
        onRead = nil
        read?()
        return snapshot
    }

    func timerStart(_ draft: EntryDraft) async throws -> MoxieTimeEntry? {
        calls.append("start")
        if let delay { try await Task.sleep(for: delay) }
        current = remote("mine")
        return current
    }

    func timerPause() async throws { calls.append("pause") }
    func timerResume() async throws { calls.append("resume") }
    func timerDiscard() async throws { calls.append("discard"); if !ineffective { current = nil }; onDiscard?() }
    func listEntries(earliest: Date, latest: Date) async throws -> [MoxieRemoteEntry] {
        if failReadback { throw URLError(.timedOut) }
        return entries
    }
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

    func testLocalTimerNeverTouchesMoxieUnlessTurnedOn() async throws {
        UserDefaults.standard.removeObject(forKey: "mcpLiveTimer")  // a fresh install
        let remote = FakeMirror()
        remote.current = remote.remote("elsewhere")
        let (timer, live, history) = linked(remote)
        XCTAssertFalse(live.enabled)
        XCTAssertTrue(live.isActive, "Tickets and sent entries still work")
        live.poll()
        await live.waitForQueue()
        XCTAssertNil(timer.mirrorID)
        XCTAssertNil(live.pendingRemote)
        XCTAssertNil(live.lastSync, "Nothing was asked of Moxie")
        let result = await timer.stopAndSave()
        XCTAssertEqual(result, .held)
        XCTAssertTrue(remote.calls.isEmpty)
        XCTAssertTrue(timer.recovery.isEmpty)
        XCTAssertNil(history.pending.first?.needsVerification)
    }

    func testOneTimerCanBeMirroredByHandWithTheSettingOff() async throws {
        UserDefaults.standard.removeObject(forKey: "mcpLiveTimer")
        let remote = FakeMirror()
        let (timer, live, _) = linked(remote)
        timer.mirror(try XCTUnwrap(timer.selectedID))
        await live.waitForQueue()
        XCTAssertEqual(remote.calls, ["start"])
        let result = await timer.stopAndSave()
        XCTAssertEqual(result, .held)
        XCTAssertEqual(remote.calls, ["start", "discard"])
    }

    func testTurningTheSettingOffStillReleasesTheLinkedTimer() async throws {
        let remote = FakeMirror()
        let (timer, live, _) = linked(remote)
        await live.waitForQueue()
        live.enabled = false
        let result = await timer.stopAndSave()
        XCTAssertEqual(result, .held)
        XCTAssertNil(remote.current)
        XCTAssertTrue(timer.recovery.isEmpty)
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

    func testBillingBothInFullKeepsTimesAndSurvivesRelaunch() throws {
        let rows = [row("A",0,120), row("B",60,180), row("C",90,150)]
        HistoryStore().replace([], with: rows)
        var history = HistoryStore()
        while let problem = Billing.conflicts(history.entries).first { XCTAssertTrue(history.billInFull(problem)) }
        history = HistoryStore()
        XCTAssertTrue(Billing.conflicts(history.entries).isEmpty)
        XCTAssertEqual(history.entries.map(\.interval), rows.reversed().sorted { $0.start > $1.start }.map(\.interval))
        let window = DateInterval(start: at(0), end: at(180))
        XCTAssertEqual(Billing.tracked(history.entries, in: window), 180)
        XCTAssertEqual(Billing.billable(history.entries, in: window), 300)
        history.undoBillInFull(try XCTUnwrap(history.entries.first { $0.id == "C" }))
        XCTAssertEqual(Billing.conflicts(history.entries).map(\.seconds), [30,30], "A and B stay settled where C isn't involved")
    }

    func testMakingAnEntryLongerAsksAgain() throws {
        let history = HistoryStore()
        let timer = TimerStore(settings: makeSettings(), history: history)
        history.replace([], with: [row("A",0,120), row("B",60,180)])
        XCTAssertTrue(history.billInFull(try XCTUnwrap(Billing.conflicts(history.entries).first)))
        var longer = try XCTUnwrap(history.entries.first { $0.id == "A" })
        XCTAssertFalse(timer.overlaps(longer))
        longer.end = at(150)
        history.update(longer)
        XCTAssertTrue(timer.overlaps(longer))
        XCTAssertFalse(Billing.conflicts(history.entries).isEmpty)
    }

    func testBothInFullCanBeSentOneAfterTheOther() async throws {
        let remote = FakeMirror()
        let history = HistoryStore()
        let timer = TimerStore(settings: makeSettings(configured: true), history: history)
        let live = MoxieLiveTimer(skipKeychainForTesting: true, service: remote)
        timer.live = live
        live.timer = timer
        func moxie(_ id: String, _ client: String, _ from: Int, _ to: Int) throws -> MoxieRemoteEntry {
            let json = #"{"id":"\#(id)","clientId":"\#(client)","billable":true,"timerStart":"\#(at(from).formatted(.iso8601))","timerEnd":"\#(at(to).formatted(.iso8601))"}"#
            return try JSONDecoder().decode(MoxieRemoteEntry.self, from: Data(json.utf8))
        }
        var second = row("B",60,180)
        second.draft = makeTask(id: "personal", name: "B").timerDraft
        second.draft.isBillable = true
        history.replace([], with: [row("A",0,120), second])
        XCTAssertTrue(history.billInFull(try XCTUnwrap(Billing.conflicts(history.entries).first)))
        var first = try XCTUnwrap(history.entries.first { $0.id == "A" })
        first.pending = nil
        first.moxieId = "sent"
        history.update(first)
        let held = try XCTUnwrap(history.pending.first)
        remote.entries = [try moxie("sent", "A", 0, 120), try moxie("other", "C", 100, 110)]
        do { _ = try await timer.send(held); XCTFail("An overlap you haven't seen must still stop the send") }
        catch LogError.conflict { }
        remote.entries = [try moxie("sent", "A", 0, 150)]
        do { _ = try await timer.send(held); XCTFail("Moxie's copy got longer") }
        catch LogError.conflict { }
        remote.entries = [try moxie("sent", "A", 0, 120)]
        _ = try await timer.send(held)
        XCTAssertTrue(history.pending.isEmpty)
    }

    func testHeldTimeCanBeBilledInFullNextToTimeAlreadyInMoxie() throws {
        let history = HistoryStore()
        var sent = row("A",0,120)
        sent.pending = nil
        sent.moxieId = "sent"
        history.replace([], with: [sent, row("B",60,180)])
        let problem = try XCTUnwrap(Billing.conflicts(history.entries).first)
        XCTAssertTrue(problem.locked)
        XCTAssertTrue(history.billInFull(problem))
        XCTAssertTrue(Billing.conflicts(history.entries).isEmpty)
        XCTAssertTrue(history.entries.contains(sent), "Time in Moxie is never changed")
    }
}

extension ParallelTimerTests {
    func testReleaseRequiresReadbackAndSurvivesRelaunch() async throws {
        let remote = FakeMirror()
        remote.ineffective = true
        let (timer, live, history) = linked(remote)
        await live.waitForQueue()
        await timer.stopAndSave()
        XCTAssertTrue(history.pending.first?.needsVerification == true)
        XCTAssertEqual(live.syncIssue, "Still running in Moxie")
        let restored = TimerStore(settings: makeSettings(), history: HistoryStore())
        let second = MoxieLiveTimer(skipKeychainForTesting: true, service: remote)
        restored.live = second
        second.timer = restored
        second.poll()
        await second.waitForQueue()
        XCTAssertNil(second.pendingRemote)
        XCTAssertTrue(restored.clocks.isEmpty)
        let request = try XCTUnwrap(restored.recovery.first?.mirrorStop)
        XCTAssertTrue(second.canRetry(request))
        XCTAssertEqual(remote.calls, ["start", "discard"])
        remote.ineffective = false
        await second.finishMirror(request.owner, retry: true)
        XCTAssertTrue(restored.recovery.isEmpty)
        XCTAssertTrue(restored.history.pending.first?.editable == true)
    }

    func testTwoHoursFiftyTwoMinutesOfDriftShowsImmediately() async throws {
        let remote = FakeMirror()
        let (timer, live, _) = linked(remote)
        await live.waitForQueue()
        timer.setDuration(5968)
        let start = Date.now.addingTimeInterval(-16302).formatted(.iso8601)
        let data = try JSONSerialization.data(withJSONObject: ["id":"mine","timerStart":start,"clientId":"A"])
        remote.current = try JSONDecoder().decode(MoxieTimeEntry.self, from: data)
        live.poll()
        await live.waitForQueue()
        XCTAssertTrue(live.hasDrift)
        XCTAssertEqual(try XCTUnwrap(timer.session).elapsed(at: .now), 5968, accuracy: 2)
        await timer.stopAndSave()
        XCTAssertFalse(timer.recovery.isEmpty)
        XCTAssertEqual(remote.calls, ["start"])
    }

    func testRejectedPauseStaysPausedAfterReconnect() async throws {
        let remote = FakeMirror()
        let (timer, live, _) = linked(remote)
        await live.waitForQueue()
        remote.offline = true
        timer.pause()
        await live.waitForQueue()
        remote.offline = false
        live.poll()
        await live.waitForQueue()
        XCTAssertEqual(timer.selected?.pendingRunning, false)
        XCTAssertFalse(try XCTUnwrap(timer.session).isRunning)
        XCTAssertEqual(live.syncIssue, "Pause unconfirmed")
        remote.current = remote.remote("mine", paused: true)
        live.poll()
        await live.waitForQueue()
        XCTAssertNil(timer.selected?.pendingRunning)
    }

    func testImmediateDoubleStopWaitsForStartAndCommitsOnce() async throws {
        let remote = FakeMirror()
        remote.delay = .milliseconds(50)
        let (timer, live, history) = linked(remote)
        let id = try XCTUnwrap(timer.selectedID)
        let first = Task { await timer.stopAndSave(id) }
        await Task.yield()
        live.poll()
        await timer.stopAndSave(id)
        _ = await first.value
        XCTAssertEqual(remote.calls, ["start","discard"])
        XCTAssertEqual(history.pending.count, 1)
        XCTAssertTrue(history.pending[0].editable)
    }

    func testDirectStopLinksOnceOrLocksOnCorrectionFailure() async throws {
        let remote = FakeMirror()
        let (timer, live, history) = linked(remote)
        timer.settings.holdForReview = false
        await live.waitForQueue()
        await timer.stopAndSave()
        XCTAssertEqual(history.entries.first?.moxieId, "saved")
        XCTAssertTrue(history.pending.isEmpty)
        XCTAssertEqual(remote.calls, ["start", "stop", "update"])
        timer.begin(EntryDraft(client: makeRef("A")), choice: .parallel, since: .now.addingTimeInterval(-2))
        timer.setStart(.now.addingTimeInterval(-2))
        // Use a clean ledger for the second synthetic request.
        history.remove(try XCTUnwrap(history.entries.first))
        remote.entries = []
        remote.failCorrection = true
        await live.waitForQueue()
        await timer.stopAndSave()
        XCTAssertEqual(history.pending.first?.moxieId, "saved")
        XCTAssertEqual(history.pending.first?.needsVerification, true)
        _ = await timer.sendPending()
        XCTAssertEqual(remote.calls, ["start","stop","update","start","stop","update"])
    }

    func testChangedIdentityAndAccountNeverReleaseAnUnrelatedClock() async {
        let remote = FakeMirror()
        let (timer, live, _) = linked(remote)
        await live.waitForQueue()
        remote.current = remote.remote("another")
        await timer.stopAndSave()
        XCTAssertEqual(remote.calls, ["start"])
        XCTAssertFalse(timer.recovery.isEmpty)
        timer.settings.userEmail = "other@example.test"
        remote.current = remote.remote("mine")
        live.poll()
        await live.waitForQueue()
        XCTAssertFalse(timer.recovery.isEmpty)
        XCTAssertEqual(remote.calls, ["start"])
    }
}

extension ParallelTimerTests {
    func testStopReplyForAnotherClientIsNeverEdited() async throws {
        let remote = FakeMirror()
        let (timer, live, _) = linked(remote)
        timer.settings.holdForReview = false
        await live.waitForQueue()
        let data = try JSONSerialization.data(withJSONObject: ["id":"wrong", "timerStart": Date.now.formatted(.iso8601), "clientId":"B"])
        remote.unexpectedStop = try JSONDecoder().decode(MoxieTimeEntry.self, from: data)
        let result = await timer.stopAndSave()
        XCTAssertEqual(result, .unconfirmed)
        XCTAssertEqual(remote.calls, ["start", "stop"])
        XCTAssertNil(timer.recovery.first?.moxieId)
    }

    func testLostReadbackRecoversWithoutRepeatingStop() async throws {
        let remote = FakeMirror()
        let (timer, live, history) = linked(remote)
        timer.settings.holdForReview = false
        await live.waitForQueue()
        remote.failReadback = true
        await timer.stopAndSave()
        let pending = try XCTUnwrap(history.pending.first)
        history.verify(pending, sent: false)
        XCTAssertEqual(timer.recovery.first?.moxieId, "saved")
        remote.failReadback = false
        live.poll()
        await live.waitForQueue()
        XCTAssertTrue(history.pending.isEmpty)
        XCTAssertEqual(remote.calls, ["start", "stop", "update"])
    }

    func testWorkspaceChangeDuringReadPreventsMutation() async {
        let remote = FakeMirror()
        let (timer, live, _) = linked(remote)
        await live.waitForQueue()
        remote.onRead = { UserDefaults.standard.set("new-account", forKey: "timerConnectionID") }
        await timer.stopAndSave()
        XCTAssertEqual(remote.calls, ["start"])
        XCTAssertFalse(timer.recovery.isEmpty)
    }

    func testUnknownStandaloneResponseAndDuplicateNonBillableEntriesStayLocked() async throws {
        let remote = FakeMirror()
        let history = HistoryStore()
        let timer = TimerStore(settings: makeSettings(configured: false), history: history)
        timer.live = MoxieLiveTimer(skipKeychainForTesting: true, service: remote)
        let draft = makeTask(id: "personal", name: "Study").timerDraft
        for offset in [100, 200] {
            timer.begin(draft, choice: .parallel, since: at(offset), now: at(offset))
            await timer.stopAndSave(at: at(offset + 60))
        }
        remote.missingResponse = true
        let first = try XCTUnwrap(history.pending.first)
        let data: [String: Any] = ["id": "existing", "taskId":"personal", "billable":false,
                                    "timerStart": first.start.formatted(.iso8601), "timerEnd": first.end.formatted(.iso8601)]
        let match = try JSONDecoder().decode(MoxieRemoteEntry.self, from: JSONSerialization.data(withJSONObject: data))
        remote.entries = [match, match]
        _ = await timer.sendPending()
        _ = await timer.sendPending()
        XCTAssertEqual(remote.calls, ["save:personal"])
        XCTAssertEqual(history.pending.filter { $0.needsVerification == true }.count, 2)
    }
}

extension ParallelTimerTests {
    func testStopInTheVeryFirstSecondKeepsTheFractionOffTheInvoice() async throws {
        let remote = FakeMirror()
        let live = MoxieLiveTimer(skipKeychainForTesting: true, service: remote)
        let history = HistoryStore()
        let timer = TimerStore(settings: makeSettings(holdForReview: false), history: history)
        timer.live = live
        live.timer = timer
        let now = Date.now.wholeSecond.addingTimeInterval(-1)
        timer.begin(EntryDraft(client: makeRef("A")), choice: .parallel, since: now, now: now)
        let result = await timer.stopAndSave(at: now.addingTimeInterval(0.25))
        XCTAssertEqual(result, .held)
        XCTAssertEqual(remote.calls, ["start", "discard"])
        XCTAssertTrue(timer.clocks.isEmpty)
        let held = try XCTUnwrap(history.pending.first)
        XCTAssertEqual(held.duration, 0.25, accuracy: 0.001)
        XCTAssertTrue(held.needsDurationReview)
        let batch = await timer.sendPending()
        XCTAssertEqual(batch.sent, 0)
    }

    func testUnreadableHistoryDoesNotReleaseTheMirrorOrLoseTheClock() async throws {
        let folder = try XCTUnwrap(FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first)
            .appendingPathComponent("MoxieTimer", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let file = folder.appendingPathComponent("history.json")
        let damaged = Data("invalid history".utf8)
        try damaged.write(to: file)
        let remote = FakeMirror()
        let (timer, live, _) = linked(remote)
        await live.waitForQueue()
        let outcome = await timer.stopAndSave()
        XCTAssertEqual(outcome, .failed)
        XCTAssertNotNil(timer.mirrorID)
        XCTAssertTrue(timer.session?.isRunning == true)
        XCTAssertEqual(remote.calls, ["start"])
        XCTAssertEqual(try Data(contentsOf: file), damaged)
    }
}
