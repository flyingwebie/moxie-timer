import SwiftUI
import XCTest
@testable import MoxieTimer

@MainActor
final class RecoveryPlanTests: MoxieTestCase {
    func testEveryPersonaHasDistinctOfflineQuestionsWithNoPersonalData() throws {
        for moment in Moment.allCases where moment != .reaction {
            var responses = Set<String>()
            for persona in PetSkillTemplates.personas {
                var prefs = PromptPreferences()
                prefs.preset(.text)
                let pool = prefs.companionPool(moment, persona: persona, rules: [], owl: true)
                let first = try XCTUnwrap(prefs.next(moment, facts: PhraseFacts(), choices: pool, persona: persona.id))
                let second = try XCTUnwrap(prefs.next(moment, facts: PhraseFacts(), choices: pool, persona: persona.id))
                XCTAssertNotEqual(first, second)
                XCTAssertFalse(first.contains("{"))
                if moment.isQuestion { XCTAssertTrue(first.contains("?")) }
                responses.insert(first)
            }
            XCTAssertEqual(responses.count, PetSkillTemplates.personas.count)
        }
    }

    func testCustomCheckInSurvivesMarkdownRoundTripAndRetirement() throws {
        var persona = try XCTUnwrap(PetSkillTemplates.personas.first)
        persona.examples[.check] = ["A cup of tea or keep going?"]
        let restored = try XCTUnwrap(PetSkill(id: persona.id, markdown: persona.markdown))
        var prefs = PromptPreferences()
        let pool = prefs.companionPool(.check, persona: restored, rules: [], owl: false)
        XCTAssertEqual(prefs.next(.check, facts: .sample, choices: pool), "A cup of tea or keep going?")
        prefs.retired.insert("A cup of tea or keep going?")
        prefs.used = [:]
        XCTAssertNotEqual(prefs.next(.check, facts: .sample, choices: pool), "A cup of tea or keep going?")
    }

    func testChattyUpgradeAndIndependentReactionPermission() throws {
        var old = PromptPreferences()
        old.preset(.chatty)
        old.events.remove(.reaction)
        old.quietHours = false
        UserDefaults.standard.set(try JSONEncoder().encode(old), forKey: "promptPreferences")
        var saved = makeSettings().prompts
        XCTAssertFalse(saved.sayNames)
        saved.events.remove(.win)
        XCTAssertTrue(saved.canSpeak(.reaction, at: .now))
        XCTAssertFalse(saved.canSpeak(.win, at: .now))
        saved.preset(.text)
        XCTAssertFalse(saved.canSpeak(.reaction, at: .now))
    }

    func testLivePromptUsesSkillsAndProtectsNamesEvenWithTextOnly() throws {
        let model = AppModel(skipKeychainForTesting: true)
        model.settings.petPersona = "dry-sarcastic"
        model.settings.petUserName = "Secret name"
        model.settings.petUseAI = false
        model.settings.prompts.preset(.text)
        model.settings.prompts.custom[Moment.check.rawValue] = ["{name}, how is {task}?"]
        model.pet.prompt(.check, facts: .sample)
        XCTAssertEqual(model.pet.line, PetSpeech.display(try XCTUnwrap(model.pet.choices(.check).first { !$0.contains("{") })))
        XCTAssertEqual(model.pet.recentLines.count, 1)
        XCTAssertFalse(model.voice.isSpeaking)
        model.pet.clearLine()
        model.pet.isInCall = { true }
        model.pet.prompt(.back, facts: .sample)
        XCTAssertNil(model.pet.line)
    }

    func testSplitRespectsRealIntervalsAndPreservesDetailsAfterRestart() throws {
        let start = Date(timeIntervalSince1970: 1_800_000_000)
        let timer = TimerStore(settings: makeSettings(), history: HistoryStore())
        let old = EntryDraft(client: makeRef("A"), notes: "Keep me", billable: false, nextStep: "Follow up", background: true)
        timer.begin(old, choice: .parallel, since: start, now: start)
        let id = try XCTUnwrap(timer.selectedID)
        timer.setRunning(false, id: id, at: start.addingTimeInterval(30))
        timer.setRunning(true, id: id, at: start.addingTimeInterval(50))
        var new = old
        new.assignLinks(from: EntryDraft(client: makeRef("B"), task: makeRef("Deployment")))
        XCTAssertTrue(timer.reassign(id, from: old, to: new, splitAt: start.addingTimeInterval(80)))
        let restored = TimerStore(settings: makeSettings(), history: HistoryStore())
        let rows = restored.openEntries(at: start.addingTimeInterval(100))
        XCTAssertEqual(rows.map(\.duration), [30, 30, 20])
        XCTAssertEqual(rows.map { $0.draft.client?.id }, ["A", "A", "B"])
        XCTAssertTrue(rows.allSatisfy { !$0.isBillable && $0.draft.notes == "Keep me" && $0.draft.nextStep == "Follow up" && $0.draft.background == true })
        timer.undoAssignment()
        XCTAssertEqual(timer.draft, old)
        XCTAssertEqual(timer.openEntries(at: start.addingTimeInterval(100)).count, 2)
    }

    func testLinksAreExclusiveAndUnknownIdentitySurvives() throws {
        var draft = EntryDraft(client: makeRef("A"), project: makeRef("Web"), task: makeRef("Test"))
        draft.setTicket(makeRef("Ticket"))
        XCTAssertNil(draft.project)
        XCTAssertNil(draft.task)
        draft.setProject(makeRef("Support"))
        XCTAssertNil(draft.ticket)
        let remote = try XCTUnwrap(MoxieMCP.readTimer(["timerStart": Date.now.formatted(.iso8601), "clientId":"A","taskId":"T"]))
        let adopted = remote.resolvedDraft(using: nil)
        XCTAssertEqual(adopted.client?.id, "A")
        XCTAssertEqual(adopted.task?.id, "T")
        XCTAssertTrue(adopted.needsAssignmentReview)
        XCTAssertNil(adopted.standaloneID)
    }

    func testPanelClampsToSecondaryDisplayAndShrinksToFit() {
        let bounds = NSRect(x: -900, y: 30, width: 900, height: 630)
        for size in [CGSize(width: 520, height: 85), CGSize(width: 1012, height: 690)] {
            let frame = PanelController.clampedFrame(anchor: .init(x: 200, y: 10), size: size, visible: bounds)
            XCTAssertTrue(bounds.contains(frame))
        }
    }

    func testReturnFromDetailsRestoresTargetAndSelection() throws {
        let ui = WidgetUI()
        let timer = TimerStore(settings: makeSettings(), history: HistoryStore())
        timer.begin(EntryDraft(notes: "A"), choice: .parallel)
        let id = try XCTUnwrap(timer.selectedID)
        timer.begin(EntryDraft(notes: "B"), choice: .parallel)
        ui.route = .tasks
        ui.taskSearch = "needle"
        ui.editDetails(for: id, timer: timer)
        ui.leaveDetails(timer: timer)
        XCTAssertEqual(ui.route, .tasks)
        XCTAssertEqual(timer.draft.notes, "B")
        XCTAssertEqual(ui.taskSearch, "needle")
    }
}

extension RecoveryPlanTests {
    /// Opt in with MOXIE_SNAPSHOTS=/absolute/output/path. No app, real account or foreground window required.
    func testWidgetSnapshots() async throws {
        guard let destination = ProcessInfo.processInfo.environment["MOXIE_SNAPSHOTS"] else {
            throw XCTSkip("Set MOXIE_SNAPSHOTS to capture local widget layouts")
        }
        let directory = URL(fileURLWithPath: destination, isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        _ = NSApplication.shared
        let model = AppModel(skipKeychainForTesting: true)
        model.settings.companion = "Luna"
        model.settings.petName = "Luna"
        model.settings.petPersona = "dry-sarcastic"
        model.settings.petUseAI = false
        model.settings.prompts.preset(.text)
        func draw<V: View>(_ screen: V, _ name: String) throws {
            let view = NSHostingView(rootView: screen.widgetEnvironment(model).environment(\.colorScheme, .light))
            let size = view.fittingSize
            XCTAssertGreaterThan(size.width, 200)
            XCTAssertLessThanOrEqual(size.width, model.ui.displaySize.width)
            let window = NSWindow(contentRect: NSRect(origin: .zero, size: size), styleMask: .borderless, backing: .buffered, defer: false)
            window.contentView = view
            view.layoutSubtreeIfNeeded()
            let image = try XCTUnwrap(view.bitmapImageRepForCachingDisplay(in: view.bounds))
            view.cacheDisplay(in: view.bounds, to: image)
            try XCTUnwrap(image.representation(using: .png, properties: [:])).write(to: directory.appendingPathComponent(name + ".png"))
            window.contentView = nil
        }
        try draw(PillBar(), "idle")
        model.timer.begin(EntryDraft(notes: "Website redesign"), choice: .parallel, since: .now.addingTimeInterval(-5968))
        try draw(PillBar(), "running")
        let mainID = try XCTUnwrap(model.timer.selectedID)
        try draw(QuickEditClockPopover(clockID: mainID, onClose: {}), "quick-edit")
        model.timer.pause()
        try draw(PillBar(), "paused")
        model.timer.begin(EntryDraft(notes: "A very long task title that must never push Stop out of the window"),
                          choice: .parallel, since: .now.addingTimeInterval(-360001))
        try draw(PillBar(), "multiple")
        model.ui.displaySize = .init(width: 1280, height: 800)
        model.pet.prompt(.back, facts: PhraseFacts())
        try draw(ExpandedCard(), "dashboard")
        model.ui.route = .review
        try draw(ExpandedCard(), "today")
        model.ui.route = nil
        model.ui.displaySize = .init(width: 768, height: 680)
        try draw(ExpandedCard(), "compact")
        for item in model.timer.clocks { await model.timer.stopAndSave(item.id) }
        try draw(PillBar(), "stopped")
        let remote = FakeMirror()
        let live = MoxieLiveTimer(skipKeychainForTesting: true, service: remote)
        live.timer = model.timer
        model.timer.live = live
        model.timer.begin(EntryDraft(client: makeRef("North Studio", id: "A"), notes: "Website redesign"),
                          choice: .parallel, since: model.clock.now.addingTimeInterval(-5968))
        await live.waitForQueue()
        let data = try JSONSerialization.data(withJSONObject: ["id":"mine", "clientId":"A", "clientName":"North Studio",
                                                                "notes":"Website redesign",
                                                                "timerStart": model.clock.now.addingTimeInterval(-16302).formatted(.iso8601)])
        remote.current = try JSONDecoder().decode(MoxieTimeEntry.self, from: data)
        live.poll()
        await live.waitForQueue()
        try draw(PillBar().environment(live), "disputed")
        model.ui.displaySize = .init(width: 1280, height: 800)
        model.ui.route = .sync
        try draw(ExpandedCard().environment(live), "compare")
        model.ui.route = nil
        model.ui.tab = .pet
        model.ui.petSection = "Personality"
        try draw(ExpandedCard(), "pets")
        remote.offline = true
        await model.timer.stopAndSave()
        try draw(PillBar().environment(live), "offline")
        remote.offline = false
        live.poll()
        await live.waitForQueue()
        model.ui.route = .sync
        try draw(ExpandedCard().environment(live), "retry")
    }
}

extension RecoveryPlanTests {
    func testLiteralNamesAndPreparedReactionsObservePrivacyAndRetirement() throws {
        let model = AppModel(skipKeychainForTesting: true)
        model.settings.petUseAI = false
        model.settings.petUserName = "Sampleperson"
        model.settings.petPersona = "dry-sarcastic"
        model.settings.prompts.preset(.text)
        model.settings.prompts.sayNames = false
        let question = "Sampleperson, still here?"
        model.settings.prompts.custom[Moment.check.rawValue] = [question]
        model.pet.prompt(.check, facts: .sample)
        XCTAssertEqual(model.pet.line, "friend, still here?")
        let template = try XCTUnwrap(model.pet.recentLines.first?.template)
        XCTAssertEqual(template, question)
        model.settings.prompts.retired.insert(template)
        model.pet.clearLine()
        model.pet.prompt(.check, facts: .sample)
        XCTAssertNotEqual(model.pet.line, "friend, still here?")
        XCTAssertFalse(model.voice.isSpeaking)
    }

    func testPendingVoiceExpiresAndPlayingVoiceStopsWhenContextChanges() {
        var prefs = PromptPreferences()
        prefs.preset(.chatty)
        prefs.quietHours = false
        let now = Date.now
        var valid = true
        var request = PetVoice.AutomaticLine(moment: .check, requested: now, isCurrent: { valid })
        XCTAssertTrue(request.allowed(by: prefs, at: now))
        XCTAssertFalse(request.allowed(by: prefs, at: now.addingTimeInterval(60)))
        request.started = true
        XCTAssertTrue(request.allowed(by: prefs, at: now.addingTimeInterval(60)))
        prefs.mutedUntil = now.addingTimeInterval(3600)
        XCTAssertFalse(request.allowed(by: prefs, at: now))
        prefs.mutedUntil = .distantPast
        valid = false
        XCTAssertFalse(request.allowed(by: prefs, at: now))
    }

    func testResolvingNamesDoesNotLoseTaskLinks() {
        var draft = EntryDraft(client: Ref(id: "c", name: Ref.unresolvedName),
                               project: Ref(id: "p", name: Ref.unresolvedName), task: makeRef("task"))
        draft.setClient(Ref(id: "c", name: "Client"))
        draft.setProject(Ref(id: "p", name: "Project"))
        XCTAssertEqual(draft.task?.id, "task")
        XCTAssertFalse(draft.needsAssignmentReview)
    }
}
