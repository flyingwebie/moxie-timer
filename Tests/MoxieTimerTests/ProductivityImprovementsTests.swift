import Foundation
import XCTest
@testable import MoxieTimer

@MainActor
final class ProductivityImprovementsTests: MoxieTestCase {
    func testEntryDraftIsUntitledAndUpdateDraft() throws {
        var draft = EntryDraft()
        XCTAssertTrue(draft.isUntitled)
        draft.notes = "   "
        XCTAssertTrue(draft.isUntitled)
        draft.notes = "Fix header"
        XCTAssertFalse(draft.isUntitled)
        draft.notes = ""
        draft.client = makeRef("Acme")
        XCTAssertFalse(draft.isUntitled)

        let timer = TimerStore(settings: makeSettings(), history: HistoryStore())
        timer.begin(EntryDraft(), choice: .parallel)
        let id = try XCTUnwrap(timer.selectedID)
        XCTAssertTrue(timer.selected?.isUntitled == true)
        timer.updateDraft(id) {
            $0.notes = "Homepage polish"
            $0.client = makeRef("Acme")
        }
        XCTAssertEqual(timer.clock(id)?.title, "Homepage polish")
        XCTAssertFalse(timer.clock(id)?.isUntitled ?? true)
    }

    func testWorkClockLongRunningDetection() {
        let now = Date.now
        let fresh = WorkClock(draft: EntryDraft(), session: TimerSession(runningSince: now.addingTimeInterval(-600)))
        XCTAssertFalse(fresh.isLongRunning(at: now))

        let fiveHours = WorkClock(draft: EntryDraft(), session: TimerSession(runningSince: now.addingTimeInterval(-5 * 3600)))
        XCTAssertTrue(fiveHours.isLongRunning(at: now))

        let pausedOld = WorkClock(draft: EntryDraft(), session: TimerSession(accumulated: 6 * 3600, runningSince: nil, pausedAt: now))
        XCTAssertFalse(pausedOld.isLongRunning(at: now))

        let yesterday = Calendar.current.date(byAdding: .day, value: -1, to: now)!
        let overnight = WorkClock(draft: EntryDraft(), session: TimerSession(runningSince: yesterday))
        XCTAssertTrue(overnight.isLongRunning(at: now))
    }

    func testCallDetectorTracksStartAndLongManualCall() throws {
        let settings = makeSettings()
        settings.detectCalls = false
        let calls = CallDetector(settings: settings)
        XCTAssertFalse(calls.inCall)
        XCTAssertNil(calls.callStartedAt)

        calls.toggle()
        XCTAssertTrue(calls.inCall)
        let started = try XCTUnwrap(calls.callStartedAt)
        XCTAssertFalse(calls.isLongManualCall(at: started.addingTimeInterval(3600)))
        XCTAssertTrue(calls.isLongManualCall(at: started.addingTimeInterval(2 * 3600 + 60)))

        calls.toggle()
        XCTAssertFalse(calls.inCall)
        XCTAssertNil(calls.callStartedAt)
    }

    func testCallFollowUpResumesNotesTimerAndSkipsLogWhenTracked() throws {
        let history = HistoryStore()
        let timer = TimerStore(settings: makeSettings(), history: history)
        let ui = WidgetUI()
        let followUp = CallFollowUp(timer: timer, ui: ui)
        let start = Date(timeIntervalSince1970: 1_700_000_000)

        // Notes-only timer paused for an outside call should still offer "Back to <notes>" AND "Log the call".
        timer.begin(EntryDraft(notes: "Design review"), choice: .parallel, since: start.addingTimeInterval(-300), now: start)
        let designID = try XCTUnwrap(timer.selectedID)
        timer.setRunning(false, id: designID, at: start)
        followUp.callStateChanged(inCall: true, now: start)
        followUp.callStateChanged(inCall: false, now: start.addingTimeInterval(180))

        let offer = try XCTUnwrap(followUp.offer)
        XCTAssertTrue(offer.canResume)
        XCTAssertTrue(offer.canLogCall)
        XCTAssertEqual(offer.taskName, "Design review")
        followUp.dismiss()

        // If a timer is started to track the call itself while the earlier task stays paused,
        // still offer resuming the paused task, but do NOT offer to double-log the call.
        followUp.callStateChanged(inCall: true, now: start.addingTimeInterval(300))
        timer.begin(EntryDraft(notes: "Client call"), choice: .parallel, since: start.addingTimeInterval(305), now: start.addingTimeInterval(305))
        followUp.callStateChanged(inCall: false, now: start.addingTimeInterval(600))
        let trackedOffer = try XCTUnwrap(followUp.offer)
        XCTAssertTrue(trackedOffer.canResume)
        XCTAssertFalse(trackedOffer.canLogCall)
        followUp.dismiss()

        // When no paused task needs resuming and a running timer covers the call, no banner is offered.
        followUp.callStateChanged(inCall: true, now: start.addingTimeInterval(700))
        followUp.callStateChanged(inCall: false, now: start.addingTimeInterval(1000))
        XCTAssertNil(followUp.offer)
    }

    func testIdleMonitorMergesOvernightSleepWithExistingPendingAway() throws {
        let settings = makeSettings()
        let history = HistoryStore()
        let timer = TimerStore(settings: settings, history: history)
        let inbox = TaskInbox(settings: settings, catalog: Catalog(settings: settings))
        let focus = FocusStore(timer: timer, inbox: inbox, stats: StatsStore())
        let idle = IdleMonitor(timer: timer, focus: focus)
        let start = Date.now - 36_000

        timer.begin(EntryDraft(notes: "Overnight"), choice: .parallel, since: start, now: start)
        // First short away creates a pending prompt.
        idle.poll(now: start + 600, secondsIdle: 360)
        idle.poll(now: start + 660, secondsIdle: 0)
        let first = try XCTUnwrap(idle.pending)
        XCTAssertEqual(first.duration, 420, accuracy: 1)

        // Mac sleeps overnight while the first prompt was still unanswered.
        idle.willSleep(at: start + 900)
        idle.didWake(at: start + 28_800)

        let merged = try XCTUnwrap(idle.pending)
        XCTAssertEqual(merged.start, first.start)
        XCTAssertEqual(merged.end, start + 28_800)
    }

    func testMidnightCrossingEntryIncludedInHistoryEntriesAndReconciledTime() {
        let history = HistoryStore()
        let calendar = Calendar.current
        let today = calendar.dateInterval(of: .day, for: .now)!
        let overnight = LoggedEntry(
            id: "midnight-1",
            start: today.start.addingTimeInterval(-1800),
            end: today.start.addingTimeInterval(3600),
            draft: EntryDraft(client: makeRef("Acme"), notes: "Late deploy"),
            pending: true
        )
        history.add(overnight)

        XCTAssertEqual(history.entries(in: today).map(\.id), ["midnight-1"])
        XCTAssertEqual(
            ReconciledTime.tracked(in: today, history: history, includeOpen: false, includeRemote: false),
            3600,
            accuracy: 0.5
        )
    }

    func testContextLearnerMarksWindowSpecificVsAppOnlySuggestions() {
        let learner = ContextLearner()
        let choice = ProjectChoice(client: makeRef("Acme"), project: makeRef("Web"))
        let appOnlyContext = AppContext(bundleId: "com.google.Chrome", appName: "Chrome", title: nil)
        for _ in 0..<4 { learner.learn(appOnlyContext, choice) }
        let appSuggestion = learner.suggest(for: appOnlyContext)
        XCTAssertNotNil(appSuggestion)
        XCTAssertEqual(appSuggestion?.isWindowSpecific, false)

        let titledContext = AppContext(bundleId: "com.google.Chrome", appName: "Chrome", title: "AcmePortal staging deploy")
        for _ in 0..<4 { learner.learn(titledContext, choice) }
        let windowSuggestion = learner.suggest(for: titledContext)
        XCTAssertNotNil(windowSuggestion)
        XCTAssertEqual(windowSuggestion?.isWindowSpecific, true)
    }

    func testIgnoredRemoteTimerIsNotRepoppedOnLocalStart() async {
        let remote = RemoteStub()
        remote.current = MoxieTimeEntry.fixture(timerStart: Date.now.addingTimeInterval(-600), pausedAt: nil, pausedSeconds: 0)
        let live = MoxieLiveTimer(skipKeychainForTesting: true, service: remote)
        let timer = TimerStore(settings: makeSettings(), history: HistoryStore())
        timer.live = live
        live.timer = timer

        live.poll()
        await live.waitForQueue()
        XCTAssertNotNil(live.pendingRemote)

        live.ignorePendingRemote()
        XCTAssertNil(live.pendingRemote)

        // Starting a local client timer should detach mirror without re-offering the ignored remote timer.
        timer.begin(EntryDraft(client: makeRef("Acme")), choice: .parallel)
        await live.waitForQueue()
        XCTAssertNil(live.pendingRemote)
        XCTAssertNil(timer.mirrorID)
    }

    func testWidgetUIEditDetailsSelectsClockAndSetsTitleFocus() throws {
        let timer = TimerStore(settings: makeSettings(), history: HistoryStore())
        timer.begin(EntryDraft(notes: "First"), choice: .parallel)
        let first = try XCTUnwrap(timer.selectedID)
        timer.begin(EntryDraft(), choice: .parallel)
        let ui = WidgetUI()

        ui.editDetails(for: first, timer: timer, focusTitle: true)
        XCTAssertEqual(timer.selectedID, first)
        XCTAssertEqual(ui.route, .details)
        XCTAssertTrue(ui.focusDetailsTitle)
    }

    func testReviewDaySkipPrunesStaleIgnoredGaps() {
        let staleStart = Date.now.addingTimeInterval(-30 * 86_400)
        UserDefaults.standard.set(
            [String(staleStart.timeIntervalSince1970): staleStart.addingTimeInterval(600).timeIntervalSince1970],
            forKey: "ignoredGaps"
        )
        let recent = DateInterval(start: Date.now.addingTimeInterval(-1200), duration: 600)
        ReviewDay.skip(recent)
        let stored = UserDefaults.standard.dictionary(forKey: "ignoredGaps") as? [String: Double] ?? [:]
        XCTAssertEqual(stored.count, 1)
        XCTAssertNotNil(stored[String(recent.start.timeIntervalSince1970)])
    }
}

@MainActor
private final class RemoteStub: TimerMirrorService {
    var current: MoxieTimeEntry?
    func createStandaloneTime(_ entry: LoggedEntry) async throws -> TimerEvent { TimerEvent(id: "1", billable: true) }
    func timerGet() async throws -> MoxieTimeEntry? { current }
    func timerStart(_ draft: EntryDraft) async throws -> MoxieTimeEntry? { current }
    func timerPause() async throws {}
    func timerResume() async throws {}
    func timerStop() async throws -> MoxieTimeEntry? { throw LogError.changed }
    func updateEntry(id: String, start: Date, end: Date, draft: EntryDraft) async throws -> MoxieTimeEntry? { throw LogError.changed }
    func timerDiscard() async throws { current = nil }
    func listEntries(earliest: Date, latest: Date) async throws -> [MoxieRemoteEntry] { [] }
}
