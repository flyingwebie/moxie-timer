import SwiftUI
import XCTest
@testable import MoxieTimer

@MainActor final class CoachTests: MoxieTestCase {
    private typealias Job = CoachFacts.Job
    private func facts(_ change: (inout CoachFacts) -> Void = { _ in }) -> CoachFacts {
        var facts = CoachFacts()
        facts.now = Date(timeIntervalSince1970: 1_780_000_000)
        change(&facts)
        return facts
    }

    func testWhatIsDueTodayComesBeforeEverythingElse() {
        let tips = CoachRules.tips(facts {
            $0.jobs = [Job(id: "1", name: "Fix checkout", client: "North Studio", days: -3), Job(id: "2", name: "Send the menu", client: "Harbour Cafe", days: 0)]
            $0.unsent = 9
            $0.unsentHours = 20 * 3600
            $0.oldestUnsent = $0.now.addingTimeInterval(-3 * 86_400)
        }, CoachPreferences())
        XCTAssertEqual(tips.map(\.id), ["due-today", "overdue", "unsent"])
        XCTAssertEqual(tips[0].action, .start(task: "2"))
        XCTAssertTrue(tips[0].body.contains("“Send the menu” for Harbour Cafe"), tips[0].body)
        XCTAssertTrue(tips[1].body.contains("3 days over"), tips[1].body)
        XCTAssertEqual(tips[2].action, .openUnsent)
    }

    func testSwitchedOffTopicsStayQuiet() {
        var settings = CoachPreferences()
        settings.topics = [.balance]
        let busy = facts {
            $0.jobs = [Job(id: "1", name: "Late one", days: -1)]
            $0.longestDay = 11 * 3600
        }
        XCTAssertEqual(CoachRules.tips(busy, settings).map(\.id), ["long-day"])
        settings.topics = []
        XCTAssertTrue(CoachRules.tips(busy, settings).isEmpty)
    }

    func testThereIsAlwaysSomethingToSay() {
        XCTAssertEqual(CoachRules.tips(facts(), CoachPreferences()).count, 1)
    }

    func testTheWeeklyGoalIsSpreadOverTheDaysLeft() {
        var settings = CoachPreferences()
        settings.weeklyHours = 30
        settings.topics = [.billing]
        let tips = CoachRules.tips(facts { $0.billable = 18 * 3600; $0.tracked = 20 * 3600; $0.workdaysLeft = 3 }, settings)
        XCTAssertEqual(tips.first?.id, "goal")
        XCTAssertTrue(tips.first?.title.hasPrefix("4h") == true, tips.first?.title ?? "")
        let done = CoachRules.tips(facts { $0.billable = 31 * 3600; $0.tracked = 33 * 3600; $0.workdaysLeft = 1 }, settings)
        XCTAssertEqual(done.first?.id, "goal-done")
    }

    func testAskingStyleEndsWithAQuestion() {
        var settings = CoachPreferences()
        settings.style = .asking
        XCTAssertTrue(CoachRules.tips(facts { $0.jobs = [Job(id: "1", name: "A", days: 0)] }, settings).allSatisfy { $0.body.hasSuffix("?") })
    }

    // MARK: Names stay here

    func testTheAIReadsNoNamesUnlessTheyAreShared() {
        let data = facts {
            $0.jobs = (1...12).map { Job(id: "\($0)", name: "Secret job \($0)", client: $0 % 2 == 0 ? "Harbour Cafe" : "North Studio", days: $0) }
            $0.topClient = ("North Studio", 0.6)
            $0.quiet = [Job(id: "q", name: "Hidden quiet job", client: "Lakeside Club")]
            $0.unbilled = [("Harbour Cafe", 5 * 3600)]
            $0.maintenance = ["Care plan (Harbour Cafe)"]
        }
        var names = CoachNames(share: false)
        let prompt = CoachPrompt.facts(data, CoachPreferences(), names: &names)
        for word in ["Secret", "Hidden", "Harbour", "North", "Lakeside", "Care plan"] { XCTAssertFalse(prompt.contains(word), "\(word) must not leave this Mac") }
        XCTAssertTrue(prompt.contains("Client A"))
        XCTAssertEqual(names.reveal("Start Task 1 for Client A, then “Task 2”."), "Start “Secret job 1” for North Studio, then “Secret job 2”.")

        var shared = CoachPreferences()
        shared.shareNames = true
        var open = CoachNames(share: true)
        XCTAssertTrue(CoachPrompt.facts(data, shared, names: &open).contains("“Secret job 1”, North Studio"))
    }

    func testTheReplyIsReadLineByLineAndANonsenseReplyIsRefused() {
        let data = facts { $0.jobs = [Job(id: "abc", name: "Fix checkout", client: "North Studio", days: 0)] }
        var names = CoachNames(share: false)
        _ = CoachPrompt.facts(data, CoachPreferences(), names: &names)
        let tip = CoachPrompt.parse("Sure!\n**TITLE:** Finish Task 1 first\nTIP: Client A is waiting. Give it the next hour.\nDO: 1", facts: data, names: names, now: data.now)
        XCTAssertEqual(tip?.title, "Finish “Fix checkout” first")
        XCTAssertEqual(tip?.body, "North Studio is waiting. Give it the next hour.")
        XCTAssertEqual(tip?.action, .start(task: "abc"))
        XCTAssertEqual(tip?.fromAI, true)
        XCTAssertNil(CoachPrompt.parse("I can't help with that.", facts: data, names: names, now: data.now))
        XCTAssertNil(CoachPrompt.parse("TITLE: A\nTIP: B\nDO: 7", facts: data, names: names, now: data.now)?.action, "There is no task 7")
    }

    func testOneQuestionADayAndTheRulesWhenItFails() async {
        let settings = makeSettings()
        var asked = 0, reply = "TITLE: Take a walk\nTIP: You earned it. Come back at three.\nDO: none"
        let coach = Coach(settings: settings) { _, _ in asked += 1; return reply }
        let data = facts { $0.jobs = [Job(id: "1", name: "A", days: 0)] }
        XCTAssertEqual(coach.tip(data)?.id, "due-today")
        await coach.ask(data)
        await coach.ask(data)
        XCTAssertEqual(asked, 1, "Opening Insights again doesn't ask again")
        XCTAssertEqual(coach.tip(data)?.title, "Take a walk")
        coach.another()
        XCTAssertEqual(coach.tip(data)?.id, "due-today")
        reply = "nope"
        await coach.ask(data, again: true)
        XCTAssertEqual(asked, 2)
        XCTAssertNotNil(coach.lastError)
        XCTAssertEqual(Coach(settings: settings) { _, _ in "" }.tip(data)?.title, "Take a walk", "Today's tip survives a restart")
        settings.coach.style = .direct
        XCTAssertEqual(coach.tips(data).first?.id, "due-today", "A tip written for other settings isn't shown")
    }

    func testAITipIsDroppedWhenItsTaskIsFinished() async {
        let coach = Coach(settings: makeSettings()) { _, _ in "TITLE: Do Task 1\nTIP: Now.\nDO: 1" }
        await coach.ask(facts { $0.jobs = [Job(id: "1", name: "A", days: 0)] })
        XCTAssertEqual(coach.tips(facts { $0.jobs = [Job(id: "2", name: "B", days: 0)] }).first?.fromAI, false)
    }

    func testPreferencesAreKept() {
        let settings = makeSettings()
        settings.coach.goal = "Finish two websites"
        settings.coach.weeklyHours = 25
        settings.coach.topics = [.focus]
        settings.coach.dailyTip = true
        let again = AppSettings(skipKeychainForTesting: true)
        XCTAssertEqual(again.coach, settings.coach)
        XCTAssertFalse(again.coach.shareNames)
    }

    func testFactsComeFromWhatIsOnThisMac() {
        let model = AppModel(skipKeychainForTesting: true)
        SampleWeeks.fill(model.history)
        Sample.fill(model.inbox)
        let data = CoachFacts.gather(history: model.history, timer: model.timer, inbox: model.inbox, reports: model.reports, stats: model.stats, settings: model.settings, live: false, now: .now)
        XCTAssertEqual(data.jobs.count, 9)
        XCTAssertEqual(data.overdue.count, 2)
        XCTAssertEqual(data.dueToday.count, 2)
        XCTAssertGreaterThan(data.recent, 0)
        XCTAssertNotNil(data.bestHour)
        XCTAssertEqual(data.unsent, model.history.pending.count)
        XCTAssertTrue(data.unbilled.isEmpty, "Without Moxie it can't know what's on an invoice")
    }

    func testInsightsSnapshots() throws {
        let model = AppModel(skipKeychainForTesting: true)
        let shots = try Snapshots(model)
        SampleWeeks.fill(model.history)
        Sample.fill(model.inbox)
        model.settings.companion = "Zig"
        model.settings.coach.useAI = false
        model.ui.home(.insights)
        model.ui.expand()
        try shots.draw(ExpandedCard(), "insights")
        model.ui.displaySize = CGSize(width: 800, height: 1000)
        try shots.draw(ExpandedCard(), "insights-narrow")
        model.ui.home(.recent)
        try shots.draw(ExpandedCard(), "history-narrow")
        model.ui.home(.pet)
        try shots.draw(ExpandedCard(), "pets-narrow")
        model.ui.home(.insights)
        model.ui.displaySize = CGSize(width: 1280, height: 800)
        model.ui.collapse()
        model.settings.workDays = Set(1...7)
        model.settings.workStartMinutes = 0
        model.settings.workEndMinutes = 24 * 60
        model.settings.coach.dailyTip = true
        try shots.draw(WidgetRoot { _ in }.frame(width: 520, height: 330, alignment: .topLeading), "bar-tip", settle: 0.8)
        XCTAssertTrue(model.coach.owesBarTip(.now))
        model.coach.barTipDone(.now)
        XCTAssertFalse(model.coach.owesBarTip(.now), "One a day")
    }
}
