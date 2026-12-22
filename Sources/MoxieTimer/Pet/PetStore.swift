import AppKit
import Observation

/// Which creature the pet is. All share moods, levels and accessories.
enum PetSpecies: String, CaseIterable, Identifiable {
    case blob, cat, dog, plant, ghost, robot, fox, owl, dragon
    var id: String { rawValue }

    var title: String {
        switch self {
        case .blob: return "Blob spirit"
        case .cat: return "Cat"
        case .dog: return "Dog"
        case .plant: return "Plant"
        case .ghost: return "Ghost"
        case .robot: return "Robot"
        case .fox: return "Fox"
        case .owl: return "Owl"
        case .dragon: return "Dragon"
        }
    }

    enum Requirement: Equatable {
        case free, level(Int), streak(Int)

        var label: String {
            switch self {
            case .free: return "Free"
            case let .level(n): return "Level \(n)"
            case let .streak(n): return "🔥 \(n)-day streak"
            }
        }
    }

    /// How each pet is earned. Streaks count your best streak ever, so missing a day never takes a pet away.
    var requirement: Requirement {
        switch self {
        case .blob: return .free
        case .cat: return .level(2)
        case .dog: return .streak(2)
        case .plant: return .level(3)
        case .ghost: return .streak(3)
        case .robot: return .level(5)
        case .fox: return .level(7)
        case .owl: return .streak(5)
        case .dragon: return .level(10)
        }
    }
}

/// Things the pet can wear; unlocked by level.
/// In the order they unlock: "Automatic" wears the last one earned.
enum PetAccessory: String, CaseIterable, Identifiable {
    case none, sparkle, bow, sprout, glasses, beanie, flower, scarf, bowtie, crown, party, shades, medal, wizard, halo
    var id: String { rawValue }

    /// Where it sits on the pet.
    enum Slot: String, CaseIterable { case head = "Hats & hair", face = "Glasses", neck = "Neck", magic = "Magic" }

    var slot: Slot {
        switch self {
        case .bow, .sprout, .beanie, .flower, .crown, .party, .wizard: return .head
        case .glasses, .shades: return .face
        case .scarf, .bowtie, .medal: return .neck
        case .none, .sparkle, .halo: return .magic
        }
    }

    var unlockLevel: Int {
        switch self {
        case .none: return 1
        case .sparkle: return 2
        case .bow: return 3
        case .sprout: return 4
        case .glasses: return 5
        case .beanie: return 6
        case .flower: return 7
        case .scarf: return 8
        case .bowtie: return 9
        case .crown: return 10
        case .party: return 11
        case .shades: return 12
        case .medal: return 13
        case .wizard: return 14
        case .halo: return 15
        }
    }

    var title: String {
        switch self {
        case .none: return "Nothing"
        case .flower: return "Flower crown"
        case .bowtie: return "Bow tie"
        case .party: return "Party hat"
        case .shades: return "Sunglasses"
        case .wizard: return "Wizard hat"
        default: return rawValue.capitalized
        }
    }
}

/// The blob spirit next to the pill: reacts to focus and drift, keeps a daily mood and levels up with XP.
/// It observes the other stores (stats, drift, focus phases) instead of being called by them.
@MainActor @Observable
final class PetStore {
    enum Expression { case idle, focused, happy, celebrating, worried, upset, sleeping }

    private struct Persisted: Codable {
        var xp: Double = 0
        var mood: Double = 60
        var day: String = ""
        var saidHello = false
        var rewardDay: String?
        /// Optional so state saved by older versions still decodes. Set once past stats are counted as XP.
        var seeded: Bool?
        /// Pets earned so far (raw values). Nil in state from older versions.
        var unlocked: [String]?
        var bestStreak: Int?
        /// Quests finished per day (raw values), for the last weeks.
        var quests: [String: [String]]?
        /// Days the main quest was finished, and weeks whose chest was opened.
        var mainDays: [String]?
        var chests: [String]?
    }

    private struct Snapshot {
        var day = StatsStore.Day()
        var drift: ActivityWatcher.Nudge = .none
        var nudge: ActivityWatcher.Nudge = .none
        var phase: FocusBlock.Phase?
        var idlePending = false
        var level = 1
    }

    private(set) var mood: Double = 60
    private(set) var xp: Double = 0
    private(set) var expression: Expression = .idle
    private(set) var line: String?
    private(set) var lineIsDrift = false
    /// While it's saying something: the pet bobs along with its words.
    private(set) var talking = false
    @ObservationIgnored private var talkUntil: Date = .distantPast

    /// How the animated pet should move right now.
    var motion: PetMotion.Mode {
        if rewardVisible || expression == .celebrating { return .cheer }
        if talking || expression == .happy { return .talk }
        switch expression {
        case .worried, .upset: return .worried
        case .sleeping: return .sleep
        case .focused: return .work
        default: return .idle
        }
    }

    private func startTalking(_ text: String) {
        talking = true
        talkUntil = Date.now.addingTimeInterval(max(2.5, Double(text.split(separator: " ").count) * 0.35))
    }

    var moodWord: String {
        switch mood {
        case 85...: return "Thrilled"
        case 70..<85: return "Happy"
        case 50..<70: return "Content"
        case 30..<50: return "A bit low"
        default: return "Sad"
        }
    }

    var level: Int { Self.level(forXP: xp) }
    var progressToNext: Double {
        let low = Self.xp(forLevel: level), high = Self.xp(forLevel: level + 1)
        return min(max((xp - low) / (high - low), 0), 1)
    }
    var nextUnlock: PetAccessory? { PetAccessory.allCases.first { $0.unlockLevel > level } }
    var unlocked: [PetAccessory] { PetAccessory.allCases.filter { $0.unlockLevel <= level } }

    var species: PetSpecies {
        let chosen = PetSpecies(rawValue: settings.petSpecies) ?? .blob
        return unlockedSpecies.contains(chosen) ? chosen : .blob
    }

    private(set) var unlockedSpecies: Set<PetSpecies> = [.blob]
    private(set) var bestStreak = 0
    /// Last pet unlocked, for the celebration line.
    @ObservationIgnored private var newlyUnlocked: PetSpecies?

    func isUnlocked(_ species: PetSpecies) -> Bool { unlockedSpecies.contains(species) }

    /// 0…1 toward a locked pet's requirement.
    func progress(toward species: PetSpecies) -> Double {
        switch species.requirement {
        case .free: return 1
        case let .level(n):
            return min(1, xp / max(1, Self.xp(forLevel: n)))
        case let .streak(n):
            return min(1, Double(max(bestStreak, stats.streak())) / Double(n))
        }
    }

    private func meets(_ requirement: PetSpecies.Requirement) -> Bool {
        switch requirement {
        case .free: return true
        case let .level(n): return level >= n
        case let .streak(n): return max(bestStreak, stats.streak()) >= n
        }
    }

    /// Unlocks every pet whose requirement is met. Returns the ones that are new.
    @discardableResult
    private func checkUnlocks() -> [PetSpecies] {
        bestStreak = max(bestStreak, stats.streak())
        let fresh = PetSpecies.allCases.filter { !unlockedSpecies.contains($0) && meets($0.requirement) }
        guard !fresh.isEmpty else { return [] }
        unlockedSpecies.formUnion(fresh)
        save()
        return fresh
    }

    /// The next pet still to earn, for the card.
    var nextPet: PetSpecies? { PetSpecies.allCases.first { !unlockedSpecies.contains($0) } }

    /// What it's wearing: the chosen accessory, or the best unlocked one on "auto".
    var accessory: PetAccessory {
        if let chosen = PetAccessory(rawValue: settings.petAccessory), chosen.unlockLevel <= level { return chosen }
        return unlocked.last ?? .none
    }

    @ObservationIgnored private let settings: AppSettings
    @ObservationIgnored private let stats: StatsStore
    @ObservationIgnored private let activity: ActivityWatcher
    @ObservationIgnored private let focus: FocusStore
    @ObservationIgnored private let timer: TimerStore
    @ObservationIgnored private let idle: IdleMonitor
    @ObservationIgnored private let ai: AIService
    @ObservationIgnored private let voice: PetVoice
    @ObservationIgnored private let library: PetLineLibrary
    @ObservationIgnored private let skills: PetSkillStore
    /// Lines said recently, so the pet doesn't repeat itself.
    @ObservationIgnored private var memory = PetLineMemory()
    @ObservationIgnored private var driftTimes: [Date] = []
    /// Start of the current stretch of work without a break.
    @ObservationIgnored private var workSince: Date?
    @ObservationIgnored private var lastTrackingAt: Date = .distantPast
    @ObservationIgnored private var lastAway: (minutes: Int, at: Date)?
    @ObservationIgnored private var lastSkillCheck: Date = .distantPast
    @ObservationIgnored private var state = Persisted()
    @ObservationIgnored private var last = Snapshot()
    @ObservationIgnored private var primed = false
    @ObservationIgnored private var ticker: Timer?
    @ObservationIgnored private var transient: (expression: Expression, until: Date)?
    @ObservationIgnored private var lineUntil: Date = .distantPast
    @ObservationIgnored private var lastLineAt: Date = .distantPast
    /// The next line for each moment, written (and voiced) ahead of time.
    @ObservationIgnored private var upNext: [PetEvent: Prepared] = [:]
    @ObservationIgnored private var prepareTask: Task<Void, Never>?
    @ObservationIgnored private var lastPrepareAt: Date = .distantPast
    @ObservationIgnored private var preparedSignature = ""
    @ObservationIgnored private var prepareRun = 0
    @ObservationIgnored private var cleanFocusSince: Date?
    @ObservationIgnored private var lastSave: Date = .distantPast
    @ObservationIgnored private let storageKey = "petState"
    @ObservationIgnored private let memoryKey = "petLineMemory"

    /// A line written ahead of time, and the situation it was written for.
    private struct Prepared {
        var template: String
        var situation: String
    }

    init(settings: AppSettings, stats: StatsStore, activity: ActivityWatcher, focus: FocusStore,
         timer: TimerStore, idle: IdleMonitor, ai: AIService, voice: PetVoice, library: PetLineLibrary, skills: PetSkillStore) {
        self.settings = settings
        self.stats = stats
        self.activity = activity
        self.focus = focus
        self.timer = timer
        self.idle = idle
        self.ai = ai
        self.voice = voice
        self.library = library
        self.skills = skills
        if let data = UserDefaults.standard.data(forKey: memoryKey),
           let saved = try? JSONDecoder().decode(PetLineMemory.self, from: data) {
            memory = saved
        }
        if let data = UserDefaults.standard.data(forKey: storageKey),
           let saved = try? JSONDecoder().decode(Persisted.self, from: data) {
            state = saved
        }
        mood = state.mood
        xp = state.xp
        if state.seeded != true {
            // XP used to count only what happened after the pet arrived; include earlier focus once.
            xp = max(xp, Self.xp(fromHistory: stats))
            state.seeded = true
        }
        bestStreak = state.bestStreak ?? 0
        rewardDay = state.rewardDay ?? ""
        questLog = state.quests ?? [:]
        // Before the quest board, only the last day with a reward was kept.
        mainDays = state.mainDays ?? (rewardDay.isEmpty ? [] : [rewardDay])
        chests = state.chests ?? []
        if questLog.isEmpty, !rewardDay.isEmpty { questLog[rewardDay] = [settings.quest.rawValue] }
        if let saved = state.unlocked {
            unlockedSpecies = Set(saved.compactMap(PetSpecies.init(rawValue:))).union([.blob])
        } else {
            // First run with unlocks: keep whichever pet is already chosen, so nobody loses theirs.
            unlockedSpecies = [.blob, PetSpecies(rawValue: settings.petSpecies) ?? .blob]
        }
        checkUnlocks()
        save()

        let ticker = Timer(timeInterval: 1, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.tick() }
        }
        RunLoop.main.add(ticker, forMode: .common)
        self.ticker = ticker
    }

    // MARK: Levels

    /// XP needed to reach a level: 0, 60, 180, 360, 600… (1 XP ≈ 1 focused minute).
    static func xp(forLevel level: Int) -> Double { 30 * Double(level) * Double(level - 1) }

    static func level(forXP xp: Double) -> Int {
        var level = 1
        while Self.xp(forLevel: level + 1) <= xp { level += 1 }
        return level
    }

    /// XP implied by all recorded stats: 1 per focused minute plus the same bonuses as live events.
    static func xp(fromHistory stats: StatsStore) -> Double {
        stats.days.values.reduce(0) { total, day in
            total + day.focusSeconds / 60 + Double(day.blocksCompleted * 10 + day.tasksDone * 20 + day.cameBack * 5 + day.checkInsOnTask * 2)
        }
    }

    var xpForNextLevel: Double { Self.xp(forLevel: level + 1) }

    // MARK: Tick

    private(set) var rewardDay = ""
    var rewardVisible = false
    private var promptMoment: Moment?

    /// What was just earned, for the celebration.
    private(set) var reward: QuestReward?
    /// Set by the app: everything tracked today or yesterday has been sent.
    @ObservationIgnored var timeSent: () -> Bool = { false }

    func questsDone(on day: Date) -> Set<DailyQuest> {
        Set((questLog[StatsStore.key(day)] ?? []).compactMap(DailyQuest.init(rawValue:)))
    }

    func mainQuestDone(on day: Date) -> Bool { mainDays.contains(StatsStore.key(day)) }

    /// Every quest counts once a day: the main one for more, the others as a bonus.
    func completeQuest(_ goal: DailyQuest, facts: PhraseFacts = PhraseFacts(), now: Date = .now) {
        let day = StatsStore.key(now)
        guard settings.petEnabled, settings.showQuest, !questsDone(on: now).contains(goal) else { return }
        // One main reward a day, even when the main quest is changed afterwards.
        let main = settings.quest == goal && rewardDay != day
        questLog[day, default: []].append(goal.rawValue)
        var earned = main ? DailyQuest.mainXP : DailyQuest.sideXP, chest = false
        if main {
            rewardDay = day
            mainDays.append(day)
            let week = QuestWeek(now: now, mainDays: Set(mainDays), workDays: settings.workDays)
            if week.done >= week.goal, !chests.contains(week.key) {
                chests.append(week.key)
                chest = true
                earned += DailyQuest.chestXP
            }
        }
        gain(xp: Double(earned), mood: main ? 8 : 4)
        reward = QuestReward(quest: goal, xp: earned, main: main, chest: chest)
        save()
        transient = (.celebrating, now.addingTimeInterval(6))
        guard main else { return }
        rewardVisible = true
        if goal == .invoice { prompt(.win, facts: facts) }
        Task { [weak self] in
            try? await Task.sleep(for: .seconds(8))
            self?.rewardVisible = false
        }
    }

    private(set) var questLog: [String: [String]] = [:]
    private(set) var mainDays: [String] = []
    private(set) var chests: [String] = []

    private var relevantClock: WorkClock? {
        if let owner = timer.clock(focus.block?.ownerID), owner.session.isRunning { return owner }
        return timer.working
    }

    struct Message: Identifiable {
        let id = UUID()
        let text: String
        let template: String
    }
    private(set) var recentLines: [Message] = []
    private var selectedTemplate = ""
    private var utteranceID = UUID()

    private func remember(_ text: String) {
        utteranceID = UUID()
        recentLines.insert(Message(text: PetSpeech.display(text), template: selectedTemplate), at: 0)
        if recentLines.count > 8 { recentLines.removeLast() }
    }

    func activeRules(_ moment: Moment) -> [PetSkill] {
        skills.rules(for: moment.skillEvent, context: context())
    }

    func choices(_ moment: Moment) -> [String] {
        guard let persona = skills.persona() else { return [] }
        let rules = activeRules(moment)
        var choices = settings.prompts.companionPool(moment, persona: persona, rules: rules, owl: settings.companion == "Luna")
        if moment == .back || moment == .focus, settings.petUseAI, !rules.contains(where: { $0.condition == .roughPatch }) {
            let ruleLines = rules.flatMap { library.lines(for: moment.skillEvent, rule: $0, persona: persona) ?? [] }
            let cached = ruleLines + (library.lines(for: moment.skillEvent, persona: persona) ?? [])
            let eligible = cached.filter { !$0.contains("{app}") && !$0.contains("{level}") && !$0.contains("{streak}") }
            choices.insert(contentsOf: eligible, at: min(1, choices.count))
        }
        return choices
    }

    private func choose(_ moment: Moment, facts: PhraseFacts, preview: Bool = false) -> String? {
        var prefs = settings.prompts
        let id = skills.persona()?.id ?? ""
        let lines = choices(moment)
        guard let template = prefs.nextTemplate(moment, facts: facts, choices: lines, persona: id)
                ?? prefs.nextTemplate(moment, facts: facts, choices: nil, persona: id),
              let text = facts.render(template, for: moment) else { return nil }
        if !preview {
            selectedTemplate = template
            settings.prompts = prefs
        }
        return settings.privatePetText(text)
    }

    private func promptFacts(_ moment: Moment, _ supplied: PhraseFacts) -> PhraseFacts {
        var facts = supplied
        if facts.count == nil && moment != .review { facts.count = timer.running.count }
        let owner = timer.clock(focus.block?.ownerID)
        let task = owner?.session.isRunning == true ? owner : timer.working
        facts.hasStep = !(task?.draft.nextStep ?? "").isEmpty
        if settings.prompts.sayNames {
            facts.name = settings.petUserName
            facts.task = relevantClock?.title
        } else {
            facts.name = nil
            facts.task = nil
        }
        return facts
    }

    private func speaks(_ moment: Moment) -> Bool {
        settings.prompts.events.contains(moment) &&
            (!settings.petVoiceImportantOnly || [.missed, .change, .focus, .review].contains(moment))
    }

    private func stillAsking(_ moment: Moment) -> Bool {
        switch moment {
        case .check: return activity.checkInDue && activity.checkInsEnabled
        case .missed: return activity.nudge == .prompted && timer.working == nil
        case .change: return activity.drift == .prompted
        default: return false
        }
    }

    func prompt(_ moment: Moment, facts supplied: PhraseFacts) {
        guard settings.petEnabled, settings.prompts.enabled, !isInCall() else { return }
        if moment == .win, activity.checkInDue || activity.nudge == .prompted || activity.drift == .prompted { return }
        let facts = promptFacts(moment, supplied)
        if let current = promptMoment, current.isQuestion, stillAsking(current), !moment.isQuestion { return }
        guard !skills.isQuiet, let text = choose(moment, facts: facts) else { return }
        remember(text)
        promptMoment = moment
        lastLineAt = .now
        lineIsDrift = false
        lineUntil = Date.now.addingTimeInterval(9)
        line = PetSpeech.display(text)
        startTalking(line ?? "")
        if moment == .back && Date.now.timeIntervalSince(voice.lastQuestionSpoken) < 300 { return }
        guard speaks(moment) else { return }
        let personal = settings.prompts.sayNames
        let owner = relevantClock?.id
        let draft = relevantClock?.draft
        let token = utteranceID
        voice.speak(text, moment: moment) { [weak self] in
            guard let self, token == self.utteranceID, self.relevantClock?.id == owner, self.relevantClock?.draft == draft, self.speaks(moment), !personal || self.settings.prompts.sayNames else { return false }
            guard moment.isQuestion else { return true }
            return self.stillAsking(moment)
        }
    }

    /// What it says next to a suggested job. Stays until a new one is asked for.
    private(set) var invitation: String?

    /// Picks a fresh invitation to start something, and says it out loud when the voice may.
    func invite() {
        guard settings.petEnabled, !isInCall() else { return }
        guard !skills.isQuiet, let text = choose(.next, facts: promptFacts(.next, PhraseFacts())) else { invitation = nil; return }
        invitation = PetSpeech.display(text)
        guard line == nil else { return }
        startTalking(text)
        guard speaks(.next) else { return }
        voice.speak(text, moment: .next) { [weak self] in
            guard let self else { return false }
            return self.timer.running.isEmpty && self.speaks(.next)
        }
    }

    func question(_ moment: Moment) -> String? { promptMoment == moment ? line : nil }

    private func tick() {
        voice.cancelIfSuppressed()
        if talking, Date.now >= talkUntil { talking = false }
        guard settings.petEnabled else { return }
        let now = Date.now
        rollOverDayIfNeeded(now)

        let today = stats.day(now)
        let current = Snapshot(
            day: today, drift: activity.drift, nudge: activity.nudge, phase: focus.block?.phase,
            idlePending: idle.pending != nil, level: level
        )
        // The first tick only records the baseline, so restarting the app doesn't replay old events.
        guard primed else {
            last = current
            primed = true
            if !state.saidHello, settings.isConfigured {
                state.saidHello = true
                say(.hello)
            }
            return
        }
        if settings.prompts.enabled { prepareLines(now: now) }
        trackContext(current: current, now: now)

        var events: [PetEvent] = []
        if today.focusSeconds > last.day.focusSeconds { gain(xp: (today.focusSeconds - last.day.focusSeconds) / 60) }
        if today.blocksCompleted > last.day.blocksCompleted { gain(xp: 10, mood: 8); prompt(.focus, facts: PhraseFacts(minutes: focus.block.map { Int($0.length / 60) })); completeQuest(.focus) }
        if today.tasksDone > last.day.tasksDone { gain(xp: 20, mood: 12); events.append(.taskDone) }
        if today.cameBack > last.day.cameBack { gain(xp: 5, mood: 6); prompt(.back, facts: PhraseFacts()) }
        if today.tasksDone >= DailyQuest.tasks.goal { completeQuest(.tasks) }
        if today.cameBack >= 1 { completeQuest(.comeBack) }
        if today.checkInsOnTask > last.day.checkInsOnTask { gain(xp: 2, mood: 2); events.append(.checkInYes) }

        if current.drift != last.drift {
            switch current.drift {
            case .visual: gain(mood: -4); driftTimes.append(now)
            case .notified: gain(mood: -3); events.append(.driftFirm)
            case .prompted: break
            case .none: break
            }
        }
        if current.nudge >= .notified, last.nudge < .notified { gain(mood: -2) }
        if current.phase != last.phase {
            switch (last.phase, current.phase) {
            case (.warmup?, .focus?): events.append(.warmupDone)
            case (_, .onBreak?): events.append(.breakStart)
            case (_, .breakOver?): events.append(.breakOver); completeQuest(.rest)
            default: break
            }
        }
        if current.idlePending, !last.idlePending {
            if let away = idle.pending { lastAway = (Int(away.duration / 60), now) }
            events.append(.welcomeBack)
        }

        // A long clean stretch of focus earns a word of praise.
        let tracking = timer.working != nil
        if tracking, activity.drift == .none {
            let since = cleanFocusSince ?? now
            cleanFocusSince = since
            if now.timeIntervalSince(since) >= 25 * 60 {
                cleanFocusSince = now
                gain(xp: 3, mood: 4)
                events.append(.focusMilestone)
            }
        } else {
            cleanFocusSince = nil
        }

        // Mood drifts with what you're doing right now.
        if activity.drift != .none {
            gain(mood: -0.05)
        } else if focus.block?.isWorking == true, focus.block?.pausedAt == nil {
            gain(mood: 0.02)
        } else if tracking {
            gain(mood: 0.01)
        } else {
            gain(mood: (55 - mood) * 0.0005)
        }

        if level > last.level { events.append(.levelUp) }
        if let pet = checkUnlocks().last {
            newlyUnlocked = pet
            events.append(.newPet)
        }
        // Show the most important reaction of this tick.
        if !rewardVisible, let event = events.max(by: { priority($0) < priority($1) }) { say(event) }

        last = current
        last.level = level
        updateExpression(now: now)
        if lineIsDrift, activity.drift == .none, activity.nudge < .notified { clearLine() }
        if let moment = promptMoment, moment.isQuestion {
            if !stillAsking(moment) { clearLine() }
        } else if !lineIsDrift, line != nil, now >= lineUntil {
            // The bubble can fade before a slow voice has finished.
            line = nil
            promptMoment = nil
        }
        if now.timeIntervalSince(lastSave) >= 30 { save() }
    }

    // MARK: Context

    /// Keeps what situation rules need: drifts in the last hour, work since the last break; picks up skill edits
    /// and lets the line library rewrite itself while nothing is going on.
    private func trackContext(current: Snapshot, now: Date) {
        driftTimes.removeAll { now.timeIntervalSince($0) > 3600 }
        if timer.working != nil {
            lastTrackingAt = now
            if workSince == nil { workSince = now }
        } else if now.timeIntervalSince(lastTrackingAt) > 600 {
            workSince = nil
        }
        if current.phase == .onBreak { workSince = nil }
        if now.timeIntervalSince(lastSkillCheck) >= 20 {
            lastSkillCheck = now
            skills.reload()
            if !questsDone(on: now).contains(.send), timeSent() { completeQuest(.send) }
            if line == nil, activity.drift == .none, !isInCall() { library.maintain(now: now) }
        }
    }

    /// What's going on right now.
    func context(now: Date = .now) -> PetContext {
        let today = stats.day(now)
        let due: Date? = {
            if let owner = relevantClock, owner.id == focus.block?.ownerID, let due = focus.target?.due, !due.isEmpty { return MoxieTask.dayFormatter.date(from: String(due.prefix(10))) }
            return relevantClock?.draft.task.flatMap { taskDue($0.id) }
        }()
        let tracking = timer.working != nil
        return PetContext(
            now: now, blocksToday: today.blocksCompleted, tasksToday: today.tasksDone,
            focusMinutesToday: Int(today.focusSeconds / 60), driftsToday: today.drifts,
            driftsLastHour: driftTimes.filter { now.timeIntervalSince($0) <= 3600 }.count, streak: stats.streak(now: now),
            minutesSinceBreak: tracking ? Int(now.timeIntervalSince(workSince ?? now) / 60) : 0, due: due,
            awayMinutes: lastAway.flatMap { now.timeIntervalSince($0.at) <= 900 ? $0.minutes : nil }
        )
    }

    /// Which rules apply to a moment, as a key (prepared lines are only used for the same situation).
    private func situationKey(_ rules: [PetSkill]) -> String {
        let config = [skills.persona()?.id ?? PetSkillStore.quietID, String(skills.revision), String(settings.petUseAI),
                      String(settings.prompts.sayNames), settings.petUserName, relevantClock?.id.uuidString ?? "", relevantClock?.title ?? ""]
        return (config + rules.map(\.id)).joined(separator: "+")
    }

    private func priority(_ event: PetEvent) -> Int {
        switch event {
        case .newPet: return 11
        case .levelUp: return 10
        case .taskDone: return 9
        case .driftPrompt: return 8
        case .driftFirm: return 7
        case .blockDone: return 6
        case .cameBack: return 5
        case .driftStart, .notTracking: return 4
        case .breakStart, .breakOver, .warmupDone: return 3
        case .welcomeBack, .focusMilestone: return 2
        case .checkInYes, .hello: return 1
        }
    }

    private func gain(xp amount: Double = 0, mood delta: Double = 0) {
        xp += max(0, amount)
        mood = min(100, max(0, mood + delta))
    }

    private func updateExpression(now: Date) {
        if let transient, transient.until > now {
            expression = transient.expression
            return
        }
        transient = nil
        if activity.drift >= .notified { expression = .upset }
        else if activity.drift == .visual || activity.nudge >= .visual { expression = .worried }
        else if let phase = focus.block?.phase, phase == .onBreak || phase == .breakDue || phase == .breakOver { expression = .sleeping }
        else if timer.working != nil { expression = .focused }
        else { expression = mood < 25 ? .worried : .idle }
    }

    private func rollOverDayIfNeeded(_ now: Date) {
        let key = StatsStore.key(now)
        guard state.day != key else { return }
        state.day = key
        state.saidHello = false
        // A fresh start each morning, a bit brighter if you're on a streak.
        mood = min(100, 55 + Double(min(stats.streak(now: now) * 3, 15)))
        last.day = stats.day(now)
        save()
    }

    // MARK: Talking

    /// Set by the app: the pet stays quiet during calls.
    @ObservationIgnored var isInCall: () -> Bool = { false }
    /// Set by the app: a task's due date by id, from the task list.
    @ObservationIgnored var taskDue: (String) -> Date? = { _ in nil }

    func say(_ event: PetEvent) {
        guard settings.petEnabled, settings.prompts.enabled, !isInCall(), Date.now.timeIntervalSince(lastLineAt) > 9,
              !activity.checkInDue, activity.nudge != .prompted, activity.drift != .prompted else { return }
        promptMoment = nil
        let now = Date.now
        let important = Self.importantEvents
        // Don't chatter: minor positive lines wait if something was said recently.
        if event.isPositive, !important.contains(event), now.timeIntervalSince(lastLineAt) < 20 { return }
        guard !skills.isQuiet else { return }

        let context = context(now: now)
        let rules = skills.rules(for: event, context: context)
        let situation = situationKey(rules)
        // Lines carry voice markup ([excited], <laugh>…); the bubble shows them without it.
        // A line prepared ahead of time (AI text and voice audio) is used first, so it plays at once,
        // as long as it was written for the same persona and situation and wasn't said recently.
        var prepared = upNext.removeValue(forKey: event)
        if let ready = prepared, ready.situation != situation || memory.isRecent(ready.template, now: now)
            || settings.prompts.retired.contains(PetSpeech.display(ready.template)) { prepared = nil }
        let template = prepared?.template ?? PetSpeech.withEmotion(pickLine(for: event, rules: rules), default: PetSpeech.defaultEmotion(for: event))
        let spoken = fill(template, for: event)
        let text = PetSpeech.display(spoken)
        guard !text.isEmpty else { return }
        selectedTemplate = PetSpeech.display(template)
        remember(spoken)
        line = text
        startTalking(text)
        lineIsDrift = event.isDrift
        lastLineAt = now
        lineUntil = now.addingTimeInterval(event.isDrift ? 3600 : (important.contains(event) ? 9 : 7))
        memory.remember(template: template, said: spoken, at: now)
        if event.isPositive {
            let celebrate = event == .taskDone || event == .levelUp || event == .newPet || event == .blockDone
            transient = (celebrate ? .celebrating : .happy, now.addingTimeInterval(celebrate ? 5 : 3))
        }
        updateExpression(now: now)


        // A message is immutable after display. AI only populates future slots.
        if speaksPersonalLine(event) { speakPersonalLine(spoken, for: event) }
        lastPrepareAt = .distantPast
    }

    private static let importantEvents: Set<PetEvent> = [.taskDone, .levelUp, .newPet, .blockDone, .driftFirm, .driftPrompt, .cameBack]

    private func speaksPersonalLine(_ event: PetEvent) -> Bool {
        settings.prompts.events.contains(.reaction) &&
            (!settings.petVoiceImportantOnly || Self.importantEvents.contains(event))
    }

    private func speakPersonalLine(_ text: String, for event: PetEvent) {
        let owner = relevantClock?.id
        let draft = relevantClock?.draft
        let personal = settings.prompts.sayNames
        let token = utteranceID
        voice.speak(text, moment: .reaction) { [weak self] in
            guard let self, self.utteranceID == token, self.relevantClock?.id == owner, self.relevantClock?.draft == draft,
                  !personal || self.settings.prompts.sayNames else { return false }
            return self.speaksPersonalLine(event)
        }
    }

    private func usesAI(for event: PetEvent) -> Bool {
        settings.petUseAI && ai.hasEnabledEngine && !skills.isQuiet
            && (Self.importantEvents.contains(event) || event == .hello || event == .notTracking || event == .welcomeBack)
    }

    /// A line for the moment, freshest first: a matching situation rule's lines most of the time, otherwise the
    /// persona's AI-written lines, its examples and (when those are few) the built-in lines.
    private func pickLine(for event: PetEvent, rules: [PetSkill]) -> String {
        guard let persona = skills.persona() else { return PetPhrases.line(for: event, tone: .quiet) }
        let prefs = settings.prompts
        func available(_ lines: [String]) -> [String] {
            lines.filter { !prefs.retired.contains(PetSpeech.display($0)) && !prefs.retired.contains($0) }
        }
        let situational = available(rules.flatMap { rule in
            let cached = settings.petUseAI ? library.lines(for: event, rule: rule, persona: persona) ?? [] : []
            return cached + rule.examples(for: event)
        })
        let cached = settings.petUseAI ? library.lines(for: event, persona: persona) ?? [] : []
        let character = available(cached + persona.examples(for: event))
        let fallback = available(PetPhrases.lines(for: event, tone: persona.base))
        let favorites = (situational + character + fallback).filter { prefs.favorites.contains(PetSpeech.display($0)) }
        if let favorite = memory.unused(favorites) { return favorite }
        if let fresh = memory.unused(situational) { return fresh }
        if let fresh = memory.unused(character) { return fresh }
        let pool = situational + character
        return memory.freshest(pool.count < 3 ? pool + fallback : pool) ?? ""
    }

    /// The name call ("David, listen up!") in front of a line, if it's on for this moment.
    private func calls(for event: PetEvent) -> Bool {
        guard settings.prompts.sayNames else { return false }
        switch settings.petCallMode {
        case "all": return true
        case "nudges": return event.isDrift
        default: return false
        }
    }

    private func userNameHint(for event: PetEvent) -> String {
        guard settings.prompts.sayNames else { return "" }
        let name = settings.petUserName.trimmingCharacters(in: .whitespaces)
        var hint = name.isEmpty ? "" : " The user's name is \(name)."
        if calls(for: event) { hint += " Don't start with their name: the app puts a call to them in front of your line." }
        return hint
    }

    private func fill(_ template: String, for event: PetEvent) -> String {
        let filled = fill(template)
        return calls(for: event) ? PetSpeech.calling(filled, name: settings.petUserName, word: settings.petCallWord) : filled
    }

    private func fill(_ template: String) -> String {
        let personal = settings.prompts.sayNames
        return settings.privatePetText(template)
            .replacingOccurrences(of: "{task}", with: personal ? relevantClock?.title ?? "this task" : "this task")
            .replacingOccurrences(of: "{name}", with: settings.petName)
            .replacingOccurrences(of: "{app}", with: personal ? activity.driftLabel ?? "that" : "that detour")
            .replacingOccurrences(of: "{level}", with: "\(level)")
            .replacingOccurrences(of: "{streak}", with: "\(stats.streak())")
            .replacingOccurrences(of: "{pet}", with: newlyUnlocked?.title ?? "a new pet")
    }

    /// One line from the AI for a moment, as a template ({task} etc. filled in later), with voice markup.
    /// `ahead`: written before the moment happens, so today's counts may be one short and are left out.
    private func aiLine(for event: PetEvent, drift: String?, rules: [PetSkill], context: PetContext, ahead: Bool) async -> String? {
        guard let persona = skills.persona() else { return nil }
        var who = "Who you are (persona “\(persona.name)”): \(persona.instructions)"
        for rule in rules {
            if let condition = rule.condition { who += "\nRight now: \(condition.situation) How to adjust: \(rule.instructions)" }
        }
        let samples = (rules.flatMap { $0.examples(for: event) } + persona.examples(for: event)).prefix(4)
        let recent = settings.prompts.sayNames ? memory.recentSaid(12) : []
        let instructions = """
        You are \(settings.petName), a tiny mascot that lives next to a focus timer and helps a person with ADHD stay \
        on task. Follow the persona closely, including its language.
        \(who)
        Reply with ONE short line, at most 16 words, no quotes, no markdown, at most one emoji. Make it specific to \
        this moment and the context; never just restate the situation (not “You finished a task. Celebrate.”), and \
        never repeat or paraphrase a recent line. Vary how you open. Write {task} where you'd say the task's name; \
        the app fills it in.\(userNameHint(for: event))\(Self.expressionRules)
        """
        var prompt = """
        Situation: \(event.situation)
        Context: \(context.summary(includeCounts: !ahead))
        Current task: {task}
        \(drift.map { "Distraction: \($0)" } ?? "")
        Your level: \(level).
        """
        if !samples.isEmpty { prompt += "\nStyle samples (match the voice, don't copy):\n" + samples.map { "- " + PetSpeech.display($0) }.joined(separator: "\n") }
        if !recent.isEmpty { prompt += "\nRecent lines (don't repeat):\n" + recent.map { "- \($0)" }.joined(separator: "\n") }
        guard let reply = try? await ai.generate(instructions: settings.privatePetText(instructions), prompt: settings.privatePetText(prompt)),
              let first = reply.split(separator: "\n").map({ $0.trimmingCharacters(in: .whitespaces) }).first(where: { !$0.isEmpty })
        else { return nil }
        let written = PetSpeech.normalize(first, defaultEmotion: PetSpeech.defaultEmotion(for: event))
        // Placeholders it may use; {app} only when the distraction is known.
        let usable = PetLineLibrary.isUsable(written, for: event) && (drift != nil || !written.contains("{app}"))
        return usable && written.count <= 200 && !memory.isRecent(written) ? written : nil
    }

    private static let expressionRules = """
     The voice acts the line out from tags the bubble hides. \(PetSpeech.tagFormatHelp) ALWAYS start with exactly \
    one emotion; where it fits, add one sound and stress one key word. Never write the emotion as a plain word, label or \
    bold text. Example: [stern] [scoff] Five minutes gone. Back to {task}, [stress: now].
    """

    // MARK: Lines prepared ahead

    /// Predict the next eligible question using the same facts and rotation as the live card.
    /// Advancing a copy leaves the user's phrase rotation untouched until the card appears.
    private func preparePrompts() async {
        var candidates: [(Moment, PhraseFacts)] = []
        if timer.working != nil {
            if activity.checkInsEnabled { candidates.append((.check, PhraseFacts())) }
            if settings.watchDistractions { candidates.append((.change, PhraseFacts(minutes: 3))) }
            if let block = focus.block, block.isWorking {
                candidates.append((.focus, PhraseFacts(minutes: Int(block.length / 60))))
            }
        } else if settings.trackingReminders, settings.isWorkTime(.now), let since = activity.untrackedSince {
            candidates.append((.missed, PhraseFacts(minutes: 5, time: since)))
        }
        for (moment, supplied) in candidates {
            guard canPrepareAudio, !Task.isCancelled else { return }
            guard speaks(moment) else { continue }
            if let text = choose(moment, facts: promptFacts(moment, supplied), preview: true) {
                await voice.prepare(text)
            }
        }
    }

    private var canPrepareAudio: Bool {
        voice.preparesAhead && settings.petEnabled && settings.petVoiceVolume > 0 && !isInCall()
            && focus.block?.phase != .onBreak && !settings.prompts.silent(at: .now)
    }

    /// The remaining personal reactions. Timer questions use the phrase bank above.
    private static let preparedEvents: [PetEvent] = [
        .taskDone, .breakOver, .warmupDone, .checkInYes, .focusMilestone, .welcomeBack, .hello,
    ]

    /// Fills `upNext` one moment at a time while nothing else is going on, and keeps the audio of each
    /// prepared line in the voice's cache (lines that mention {task} are rendered again after the task changes).
    private func prepareLines(now: Date) {
        // What the pet would say changed (persona, skills, names…): prepare again.
        let signature = [skills.persona(on: now)?.id ?? PetSkillStore.quietID, "\(skills.revision)", settings.petName,
                         "\(settings.petUseAI)", settings.petUserName, settings.petCallMode, String(settings.prompts.sayNames),
                         "\(library.lastWritten?.writtenAt.timeIntervalSince1970 ?? 0)"].joined(separator: "|")
        if signature != preparedSignature {
            resetPreparedLines()
            preparedSignature = signature
        }
        guard prepareTask == nil, now.timeIntervalSince(lastPrepareAt) >= 20, !isInCall() else { return }
        let prepareText = settings.petUseAI && ai.hasEnabledEngine && !skills.isQuiet
            && settings.prompts.events.contains(.reaction)
            && !settings.prompts.silent(at: now) && voice.engine != .off
        guard canPrepareAudio || prepareText else { return }
        lastPrepareAt = now
        prepareRun += 1
        let run = prepareRun
        prepareTask = Task {
            defer { if prepareRun == run { prepareTask = nil } }
            if canPrepareAudio { await preparePrompts() }
            guard !skills.isQuiet else { return }
            for event in Self.preparedEvents {
                guard !Task.isCancelled, !isInCall(), settings.petEnabled, !settings.prompts.silent(at: .now) else { return }
                guard speaksPersonalLine(event), canPrepareAudio || usesAI(for: event) else { continue }
                let context = context()
                let rules = skills.rules(for: event, context: context)
                let situation = situationKey(rules)
                if let ready = upNext[event], ready.situation != situation { upNext[event] = nil }
                if upNext[event] == nil {
                    var template = usesAI(for: event) ? await aiLine(for: event, drift: nil, rules: rules, context: context, ahead: true) : nil
                    if template == nil {
                        template = PetSpeech.withEmotion(pickLine(for: event, rules: rules), default: PetSpeech.defaultEmotion(for: event))
                    }
                    guard !Task.isCancelled else { return }
                    guard let template, PetSpeech.hasWords(template) else { continue }
                    upNext[event] = Prepared(template: template, situation: situation)
                }
                // {app} is only known at the moment itself, so those lines are voiced live.
                if let template = upNext[event]?.template, !template.contains("{app}"), canPrepareAudio, speaksPersonalLine(event) {
                    await voice.prepare(fill(template, for: event))
                }
            }
        }
    }

    private func resetPreparedLines() {
        prepareTask?.cancel()
        prepareTask = nil
        upNext.removeAll()
        lastPrepareAt = .distantPast
    }

    func clearLine() {
        utteranceID = UUID()
        if line != nil { voice.stop() }
        line = nil
        talking = false
        promptMoment = nil
        lineIsDrift = false
    }

    /// Clicking the pet: a random encouraging line.
    func poke() {
        transient = (.happy, Date.now.addingTimeInterval(2))
        lastLineAt = .distantPast
        say(activity.drift != .none ? .driftStart : (timer.working != nil ? .checkInYes : .hello))
    }

    private func save() {
        lastSave = .now
        state.mood = mood
        state.xp = xp
        state.unlocked = unlockedSpecies.map(\.rawValue).sorted()
        state.bestStreak = bestStreak
        // A couple of months is plenty for the week view.
        if questLog.count > 60 { for day in questLog.keys.sorted().dropLast(60) { questLog[day] = nil } }
        mainDays = Array(mainDays.suffix(60))
        chests = Array(chests.suffix(12))
        state.rewardDay = rewardDay.isEmpty ? nil : rewardDay
        state.quests = questLog
        state.mainDays = mainDays
        state.chests = chests
        if let data = try? JSONEncoder().encode(state) { UserDefaults.standard.set(data, forKey: storageKey) }
        if let data = try? JSONEncoder().encode(memory) { UserDefaults.standard.set(data, forKey: memoryKey) }
    }

    func saveNow() { save() }
}
