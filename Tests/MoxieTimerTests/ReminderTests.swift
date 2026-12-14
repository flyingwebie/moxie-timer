import Foundation
import XCTest
@testable import MoxieTimer

@MainActor
final class ReminderTests: MoxieTestCase {
    private func makeStores() -> (AppSettings, TimerStore, FocusStore, ActivityWatcher, IdleMonitor) {
        let settings = makeSettings()
        settings.checkInMinutes = 10
        settings.watchDistractions = false
        let history = HistoryStore()
        let stats = StatsStore()
        let timer = TimerStore(settings: settings, history: history)
        let inbox = TaskInbox(settings: settings, catalog: Catalog(settings: settings))
        let focus = FocusStore(timer: timer, inbox: inbox, stats: stats)
        let activity = ActivityWatcher(settings: settings, timer: timer, focus: focus, history: history, stats: stats)
        let idle = IdleMonitor(timer: timer, focus: focus)
        activity.isAway = { idle.isAway || idle.pending != nil }
        return (settings, timer, focus, activity, idle)
    }

    func testFocusCheckInSurvivesBriefInactivityAndExpiresOnce() {
        let (settings, timer, focus, activity, _) = makeStores()
        XCTAssertTrue(settings.checkInDuringFocus)
        timer.start()
        focus.startFromTimer()
        let start = Date.now
        var moments: [Moment] = []
        activity.onMoment = { moment, _ in moments.append(moment) }
        activity.poll(now: start, idle: 0)
        activity.poll(now: start + 600, idle: 150)
        XCTAssertFalse(activity.checkInDue)
        activity.poll(now: start + 605, idle: 0)
        XCTAssertTrue(activity.checkInDue)
        activity.poll(now: start + 610, idle: 0)
        activity.poll(now: start + 665, idle: 0)
        XCTAssertFalse(activity.checkInDue)
        XCTAssertEqual(moments, [.check])
        settings.checkInDuringFocus = false
        XCTAssertFalse(makeSettings().checkInDuringFocus)
        activity.poll(now: start + 1300, idle: 0)
        XCTAssertFalse(activity.checkInDue)
        focus.stopBlock(leaveRunning: true)
        activity.poll(now: start + 1310, idle: 0)
        activity.poll(now: start + 1910, idle: 0)
        XCTAssertTrue(activity.checkInDue)
    }

    func testCallsPausedFocusAndBreaksSuppressCheckIns() {
        let (settings, timer, focus, activity, _) = makeStores()
        timer.start()
        focus.startFromTimer()
        timer.begin(EntryDraft(notes: "Second"), choice: .parallel)
        let start = Date.now
        activity.poll(now: start, idle: 0)
        activity.isInCall = { true }
        activity.poll(now: start + 600, idle: 0)
        activity.isInCall = { false }
        activity.poll(now: start + 610, idle: 0)
        XCTAssertFalse(activity.checkInDue)
        focus.pauseBlock()
        activity.poll(now: start + 1210, idle: 0)
        XCTAssertFalse(activity.checkInDue)
        focus.resumeBlock()
        activity.poll(now: start + 1220, idle: 0)
        activity.poll(now: start + 1820, idle: 0)
        XCTAssertTrue(activity.checkInDue)
        activity.answerCheckIn(.takeBreak)
        XCTAssertEqual(focus.block?.phase, .onBreak)
        activity.poll(now: start + 2430, idle: 0)
        XCTAssertFalse(activity.checkInDue)
        settings.checkInMinutes = 0
        focus.doneForNow()
        XCTAssertFalse(activity.checkInsEnabled)
    }

    func testDelayedReturnKeepsExactIntervalAndDoesNotInterruptWithCheckIn() throws {
        let (_, timer, _, activity, idle) = makeStores()
        let start = Date.now - 1000
        timer.begin(EntryDraft(), choice: .parallel, since: start)
        var returns = 0
        idle.onReturn = { returns += 1 }
        activity.poll(now: start, idle: 0)
        idle.poll(now: start + 600, secondsIdle: 299)
        XCTAssertFalse(idle.isAway)
        idle.poll(now: start + 601, secondsIdle: 300)
        XCTAssertTrue(idle.isAway)
        idle.poll(now: start + 630, secondsIdle: 8)
        let away = try XCTUnwrap(idle.pending)
        XCTAssertEqual(away.start, start + 301)
        XCTAssertEqual(away.end, start + 622)
        activity.poll(now: start + 630, idle: 8)
        XCTAssertFalse(activity.checkInDue)
        idle.poll(now: start + 635, secondsIdle: 2)
        XCTAssertEqual(returns, 1)
        idle.keep()
        XCTAssertNil(idle.pending)
        XCTAssertEqual(timer.session?.elapsed(at: start + 650), 650)
    }

    func testIdleDiscardAndPauseOnlyAffectsOriginalTimerAndCanBeRestored() throws {
        let (_, timer, _, _, idle) = makeStores()
        let start = Date.now - 1000
        timer.begin(EntryDraft(notes: "A"), choice: .parallel, since: start)
        let id = try XCTUnwrap(timer.selectedID)
        idle.poll(now: start + 400, secondsIdle: 300)
        idle.poll(now: start + 500, secondsIdle: 0)
        timer.begin(EntryDraft(notes: "B"), choice: .parallel)
        idle.discard(andPause: true)
        XCTAssertNil(idle.pending)
        XCTAssertTrue(timer.session?.isRunning == true)
        XCTAssertFalse(try XCTUnwrap(timer.clock(id)).session.isRunning)
        XCTAssertEqual(timer.clock(id)?.session.excludedIdle, [DateInterval(start: start + 100, end: start + 500)])
        timer.restoreIdle(id)
        XCTAssertNil(timer.clock(id)?.session.excludedIdle)
    }

    func testIdleThresholdCallsAndSelectiveRemoval() throws {
        let (_, timer, _, _, idle) = makeStores()
        let start = Date.now - 1000
        timer.begin(EntryDraft(notes: "A"), choice: .parallel, since: start)
        let a = try XCTUnwrap(timer.selectedID)
        timer.begin(EntryDraft(notes: "B"), choice: .parallel, since: start)
        let b = try XCTUnwrap(timer.selectedID)
        idle.thresholdMinutes = 0
        idle.poll(now: start + 300, secondsIdle: 300)
        XCTAssertFalse(idle.isAway)
        idle.thresholdMinutes = 2
        idle.isInCall = { true }
        idle.poll(now: start + 400, secondsIdle: 400)
        idle.isInCall = { false }
        idle.poll(now: start + 500, secondsIdle: 500)
        XCTAssertFalse(idle.isAway)
        idle.poll(now: start + 520, secondsIdle: 520)
        idle.poll(now: start + 550, secondsIdle: 0)
        XCTAssertEqual(idle.pending?.affected, [a, b])
        idle.resolve(excluding: [b])
        XCTAssertNil(timer.clock(a)?.session.excludedIdle)
        XCTAssertEqual(timer.clock(b)?.session.excludedIdle?.first?.duration, 150)
        XCTAssertEqual(timer.running.count, 2)
    }

    func testBalancedUpgradePreservesCustomAndPrivacySettings() throws {
        var old = PromptPreferences()
        old.events.remove(.check)
        old.retired = ["My phrase"]
        let defaults = UserDefaults.standard
        defaults.set(try JSONEncoder().encode(old), forKey: "promptPreferences")
        let upgraded = makeSettings().prompts
        XCTAssertTrue(upgraded.events.contains(.check))
        XCTAssertEqual(upgraded.retired, old.retired)
        XCTAssertTrue(upgraded.quietHours)
        XCTAssertFalse(upgraded.sayNames)
        old.frequency = .custom
        defaults.set(try JSONEncoder().encode(old), forKey: "promptPreferences")
        XCTAssertEqual(makeSettings().prompts, old)
    }

    func testSlowQuestionExpiresOrCancelsWithoutChargingForPreparation() {
        let now = Date.now
        var prefs = PromptPreferences()
        prefs.quietHours = false
        var unanswered = true
        var line = PetVoice.AutomaticLine(moment: .check, requested: now, isCurrent: { unanswered })
        XCTAssertTrue(line.allowed(by: prefs, at: now + 32))
        XCTAssertFalse(line.allowed(by: prefs, at: now + 45))
        unanswered = false
        XCTAssertFalse(line.allowed(by: prefs, at: now + 18))
        unanswered = true
        prefs.mutedUntil = now + 60
        XCTAssertFalse(line.allowed(by: prefs, at: now + 20))
        prefs.mutedUntil = .distantPast
        XCTAssertTrue(prefs.spoken.isEmpty)
        XCTAssertTrue(prefs.recordPlayback(.check, at: now + 32))
        line.started = true
        XCTAssertTrue(line.allowed(by: prefs, at: now + 46))
        XCTAssertFalse(prefs.canSpeak(.change, at: now + 46))
        XCTAssertEqual(prefs.spoken, [now + 32])
        prefs.events.remove(.check)
        XCTAssertFalse(line.allowed(by: prefs, at: now + 46))
    }

    func testFailedVoiceRequestDoesNotConsumeSpeechBudget() {
        let settings = makeSettings()
        settings.prompts.quietHours = false
        settings.petVoiceEngine = "vibevoice"
        let voice = PetVoice(settings: settings, ai: AIService())
        // The isolated test home has no local models. No sound or downloads are needed.
        XCTAssertEqual(voice.localState, .notInstalled)
        voice.speak("Is this still the right timer?", moment: .check)
        XCTAssertNotNil(voice.lastError)
        XCTAssertTrue(settings.prompts.spoken.isEmpty)
        XCTAssertEqual(voice.lastQuestionSpoken, .distantPast)
        XCTAssertTrue(settings.prompts.canSpeak(.check, at: .now))
    }
}
