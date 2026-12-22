import XCTest
@testable import MoxieTimer

@MainActor final class PetSkillLinesTests: MoxieTestCase {
    private var folder: URL { FileManager.default.temporaryDirectory.appending(path: "skills-\(UUID().uuidString)", directoryHint: .isDirectory) }

    func testEveryBuiltInSkillHasLinesForEveryMoment() {
        for skill in PetSkillTemplates.all {
            for group in PetMomentGroup.allCases {
                let lines = skill.examples[group] ?? []
                XCTAssertGreaterThanOrEqual(lines.count, 2, "\(skill.id) \(group)")
                XCTAssertEqual(Set(lines).count, lines.count, "\(skill.id) \(group) repeats itself")
                for line in lines {
                    let words = PetSpeech.display(line).split(separator: " ")
                    XCTAssertLessThanOrEqual(words.count, 22, line)
                    XCTAssertFalse(PetSpeech.display(line).contains("["), "Unknown tag in: \(line)")
                    if line.contains("{app}") { XCTAssertEqual(group, .drift, line) }
                    // The bubbles for these moments ask something, so the line has to be a question.
                    if skill.kind == .persona, [.missed, .change, .check, .review].contains(group) { XCTAssertTrue(line.contains("?"), line) }
                }
            }
            XCTAssertEqual(PetSkill(id: skill.id, markdown: skill.markdown)?.examples, skill.examples, skill.id)
        }
    }

    func testOldSkillFilesAreFilledOnceAndKeepWhatYouWrote() throws {
        let settings = makeSettings(), folder = folder
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        var hype = try XCTUnwrap(PetSkillTemplates.template("hype-friend"))
        hype.examples = [.praise: ["My own praise"]]
        var mine = PetSkill(id: "my-rule", kind: .situation, name: "My rule", condition: .lateNight, moments: [.hello])
        mine.examples = [.hello: ["Bed soon?"]]
        for skill in [hype, mine] { try skill.markdown.write(to: folder.appending(path: skill.id + ".md"), atomically: true, encoding: .utf8) }

        let store = PetSkillStore(settings: settings, folder: folder)
        XCTAssertEqual(store.skill("hype-friend")?.examples[.praise], ["My own praise"])
        XCTAssertEqual(store.skill("my-rule")?.examples[.hello], ["Bed soon?"])
        XCTAssertEqual(store.skill("my-rule")?.moments, [.hello], "Which moments a rule covers is yours to choose")
        for skill in store.skills { XCTAssertEqual(store.emptyGroups(skill), [], skill.id) }

        var emptied = try XCTUnwrap(store.skill("hype-friend"))
        emptied.examples[.win] = []
        store.save(emptied)
        let again = PetSkillStore(settings: settings, folder: folder)
        XCTAssertEqual(again.emptyGroups(try XCTUnwrap(again.skill("hype-friend"))), [.win], "An area you empty stays empty")
        XCTAssertEqual(again.filled(try XCTUnwrap(again.skill("hype-friend"))).examples[.win], hypeTemplate(.win))
    }

    private func hypeTemplate(_ group: PetMomentGroup) -> [String]? { PetSkillTemplates.template("hype-friend")?.examples[group] }
}
