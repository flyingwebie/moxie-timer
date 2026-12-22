import SwiftUI
import XCTest
@testable import MoxieTimer

@MainActor final class PetPagesTests: MoxieTestCase {
    private func model(xp: Double = 5014) -> AppModel {
        UserDefaults.standard.set(Data(#"{"xp":\#(xp),"mood":78,"day":"\#(StatsStore.key(.now))","saidHello":true,"seeded":true}"#.utf8), forKey: "petState")
        return AppModel(skipKeychainForTesting: true)
    }

    // MARK: Quests

    func testTheMainQuestPaysMoreAndEachQuestCountsOnce() {
        let model = model(), pet = model.pet, start = pet.xp
        model.settings.quest = .focus
        pet.completeQuest(.tasks)
        XCTAssertEqual(pet.xp, start + 10)
        XCTAssertFalse(pet.rewardVisible, "Bonus quests don't interrupt")
        pet.completeQuest(.tasks)
        XCTAssertEqual(pet.xp, start + 10)
        pet.completeQuest(.focus)
        XCTAssertEqual(pet.xp, start + 30)
        XCTAssertTrue(pet.rewardVisible)
        model.settings.quest = .rest
        pet.completeQuest(.rest)
        XCTAssertEqual(pet.xp, start + 40, "Changing the main quest doesn't pay the main reward twice")
        XCTAssertEqual(pet.questsDone(on: .now), [.tasks, .focus, .rest])
    }

    func testTheChestOpensOnceAWeek() {
        let model = model(), pet = model.pet, calendar = Calendar.current
        model.settings.workDays = [2, 3, 4]
        model.settings.quest = .focus
        let monday = calendar.dateInterval(of: .weekOfYear, for: Date(timeIntervalSince1970: 1_780_000_000))!.start.addingTimeInterval(12 * 3600)
        let start = pet.xp
        for day in 0..<4 { pet.completeQuest(.focus, now: calendar.date(byAdding: .day, value: day, to: monday)!) }
        XCTAssertEqual(pet.xp, start + 4 * 20 + 60)
        let week = QuestWeek(now: monday, mainDays: Set(pet.mainDays), workDays: model.settings.workDays)
        XCTAssertEqual(week.done, 4)
        XCTAssertEqual(week.goal, 3)
        pet.saveNow()
        XCTAssertEqual(AppModel(skipKeychainForTesting: true).pet.chests.count, 1)
    }

    func testAnOldRewardDayIsKept() {
        let today = StatsStore.key(.now)
        UserDefaults.standard.set(Data(#"{"xp":100,"mood":60,"day":"\#(today)","saidHello":true,"seeded":true,"rewardDay":"\#(today)"}"#.utf8), forKey: "petState")
        let pet = AppModel(skipKeychainForTesting: true).pet
        XCTAssertTrue(pet.questsDone(on: .now).contains(.invoice))
        XCTAssertEqual(pet.mainDays, [today])
    }

    func testAllSentNeedsRecentTimeAndNothingWaiting() {
        let now = Date.now
        func entry(_ id: String, hoursAgo: Double, sent: Bool) -> LoggedEntry {
            LoggedEntry(id: id, moxieId: sent ? "m" + id : nil, start: now.addingTimeInterval(-hoursAgo * 3600), end: now.addingTimeInterval(-hoursAgo * 3600 + 600), draft: EntryDraft(client: makeRef("North")), pending: sent ? nil : true)
        }
        XCTAssertFalse(QuestFacts.allSent([], now: now))
        XCTAssertFalse(QuestFacts.allSent([entry("a", hoursAgo: 900, sent: true)], now: now))
        XCTAssertTrue(QuestFacts.allSent([entry("a", hoursAgo: 1, sent: true)], now: now))
        XCTAssertFalse(QuestFacts.allSent([entry("a", hoursAgo: 1, sent: true), entry("b", hoursAgo: 900, sent: false)], now: now))
    }

    // MARK: Skills

    func testEveryAreaOfEverySkillHasLinesAndCanBeReached() {
        let skills = model().petSkills
        for skill in skills.skills { XCTAssertEqual(skills.emptyGroups(skill), [], skill.name) }
        for group in PetMomentGroup.allCases { XCTAssertFalse(group.events.isEmpty, group.title) }
        var rule = skills.situations[0]
        rule.moments = []
        XCTAssertFalse(rule.reaches(.missed))
        rule.moments = PetMomentGroup.missed.events
        XCTAssertTrue(rule.reaches(.missed))
    }

    func testChangingThePersonaChangesWhatIsTriedAtOnce() throws {
        let model = model()
        model.settings.petUseAI = false
        model.settings.petPersona = "italian-nonna"
        let nonna = model.pet.samples(.check, settings: model.settings).map(\.text)
        model.settings.petPersona = "drill-sergeant"
        let sergeant = model.pet.samples(.check, settings: model.settings).map(\.text)
        XCTAssertFalse(nonna.isEmpty)
        XCTAssertFalse(sergeant.isEmpty)
        XCTAssertNotEqual(nonna, sergeant)
        let stage = PetStage()
        stage.outLoud = false
        stage.say("[joyful] Ciao!", voice: model.voice)
        XCTAssertEqual(stage.line, "Ciao!")
        XCTAssertTrue(stage.isTalking)
    }

    // MARK: Pictures

    func testPetPageSnapshots() throws {
        let model = model()
        let shots = try Snapshots(model)
        SampleWeeks.fill(model.history)
        Sample.fill(model.inbox)
        model.settings.companion = "Zig"
        model.settings.petName = "Zig"
        model.settings.petPersona = "italian-nonna"
        model.settings.coach.useAI = false
        model.settings.quest = .invoice
        model.pet.completeQuest(.tasks)
        for day in 1...2 { model.pet.completeQuest(.invoice, now: Calendar.current.date(byAdding: .day, value: -day, to: .now)!) }
        model.pet.rewardVisible = false
        for section in CompanionDashboard.Section.allCases {
            model.ui.openPets(section.rawValue)
            try shots.draw(ExpandedCard(), "pets-" + section.rawValue.lowercased(), settle: 0.5)
        }
        model.settings.petAccessory = "wizard"
        model.ui.openPets("Pets")
        try shots.draw(PetSkillsView(initial: "italian-nonna").frame(width: 980, height: 720), "skills-window", settle: 0.5)
        var hollow = try XCTUnwrap(model.petSkills.skill("late-night"))
        hollow.examples[.missed] = nil
        hollow.examples[.check] = nil
        model.petSkills.save(hollow)
        try shots.draw(PetSkillsView(initial: "late-night").frame(width: 980, height: 1500), "skills-window-empty", settle: 0.5)
        model.ui.openPets("Skills")
        try shots.draw(ExpandedCard(), "pets-skills-empty", settle: 0.5)
    }
}
