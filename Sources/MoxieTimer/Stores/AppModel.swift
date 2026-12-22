import AppKit
import Observation

/// Ticks once a second so every timer readout (widget + menu bar) stays live.
@MainActor @Observable
final class Clock {
    private(set) var now = Date()
    private(set) var minute = Date()
    @ObservationIgnored private var timer: Timer?

    init() {
        let timer = Timer(timeInterval: 1, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self else { return }
                self.now = .now
                if !Calendar.current.isDate(self.now, equalTo: self.minute, toGranularity: .minute) {
                    self.minute = self.now
                }
            }
        }
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
    }
}

/// Which screen the expanded widget is showing.
@MainActor @Observable
final class WidgetUI {
    enum Tab { case focus, timer, recent, insights, pet }
    enum Route {
        case sync, reports, settings, addEntry, tasks, capture, review, details, addTask, block
    }
    /// The part of Pets to open next: "Personality", "Coach"…
    var petSection: String?
    func openPets(_ section: String) { petSection = section; home(.pet) }
    func openCoach() { openPets("Coach") }

    /// How the entry editor should open: blank, prefilled with a time range (filling a gap), or editing a held entry.
    struct EditorSeed {
        var start: Date?
        var end: Date?
        var editId: String?
        var returnTo: Route?
    }

    /// Messages put off for a while, by what they're about. Kept in memory: a restart asks again.
    private var snoozed: [String: Date] = [:]
    func snooze(_ key: String, minutes: Double) { snoozed[key] = .now.addingTimeInterval(minutes * 60) }
    func isSnoozed(_ key: String, at date: Date) -> Bool { snoozed[key].map { $0 > date } ?? false }
    /// What each page's dot has already shown you. A dot means "new since you last looked", so opening the page clears it.
    private var seenDots = (UserDefaults.standard.dictionary(forKey: "seenDots") as? [String: [String]] ?? [:]).mapValues(Set.init)
    func hasNew(_ page: String, _ signals: Set<String>) -> Bool { !signals.isSubset(of: seenDots[page] ?? []) }
    func markSeen(_ page: String, _ signals: Set<String>) {
        guard seenDots[page] ?? [] != signals else { return }
        seenDots[page] = signals
        UserDefaults.standard.set(seenDots.mapValues { $0.sorted() }, forKey: "seenDots")
    }
    /// How many suggested jobs were passed over with "Another".
    var skippedJobs = 0

    private(set) var expanded = false
    // The panel's display can differ from the frontmost app's main screen.
    var displaySize = NSScreen.main?.visibleFrame.size ?? CGSize(width: 1280, height: 800)
    var expandedSize: CGSize {
        CGSize(width: min(984, max(1, displaySize.width - 48)),
               height: min(660, max(1, displaySize.height - 48)))
    }
    /// Short forms hug their content instead of using the full dashboard size.
    var isForm: Bool { [.capture, .addEntry, .addTask].contains(route) }
    var formSize: CGSize {
        CGSize(width: min(600, max(1, displaySize.width - 48)), height: max(1, displaySize.height - 48))
    }

    var showingTasks: Bool { route == .tasks || (route == nil && tab == .focus) }

    var tab: Tab = .timer
    var newDraft = EntryDraft()
    var startAt: Date?
    var resumeID: UUID?
    var settingsPage = "General"
    /// Picking a day always leaves the list of everything unsent.
    var reviewDate = Date.now { didSet { reviewUnsent = false } }
    var reviewUnsent = false
    var reviewEntryID: String?
    var reviewPosition: String?
    var taskSearch = ""
    var historyOpen: String?
    var historyWeek = 0
    var historyDay: Date?
    var resetPanelPosition: (() -> Void)?
    private var detailOrigin: (Tab, Route?, UUID?)?
    /// The page a new timer was started from, so Back returns there.
    private(set) var composeOrigin: (tab: Tab, route: Route?)?

    /// Where Back goes from the New timer form, or nil when it was opened from the bar.
    var composeBackTitle: String? {
        guard let origin = composeOrigin else { return nil }
        switch origin.route {
        case .tasks: return "Tasks"
        case .review: return "Today"
        case .reports: return "Reports"
        case nil:
            switch origin.tab {
            case .timer: return "Timers"
            case .focus: return "Focus"
            case .recent: return "History"
            case .insights: return "Insights"
            case .pet: return "Pets"
            }
        default: return nil
        }
    }

    func leaveCompose() {
        guard let origin = composeOrigin else { return home() }
        composeOrigin = nil
        tab = origin.tab
        route = origin.route
    }
    func leaveDetails(timer: TimerStore) {
        guard let (priorTab, priorRoute, id) = detailOrigin else { home(); return }
        detailOrigin = nil
        if let id { timer.select(id) }
        tab = priorTab
        route = priorRoute
    }

    /// Set when opening Timer details from a pencil/rename button so the title/notes input gets focus.
    var focusDetailsTitle = false

    func compose(_ draft: EntryDraft = EntryDraft(), since: Date? = nil, resume: UUID? = nil) {
        if route != .capture { composeOrigin = expanded ? (tab, route) : nil }
        newDraft = draft
        startAt = since
        resumeID = resume
        expand(route: .capture)
    }

    func editDetails(for id: UUID? = nil, timer: TimerStore, focusTitle: Bool = true) {
        if route != .details { detailOrigin = (tab, route, timer.selectedID) }
        if let id { timer.select(id) }
        focusDetailsTitle = focusTitle
        expand(route: .details)
    }

    func home(_ tab: Tab = .timer) {
        self.tab = tab
        expand()
    }

    /// Everything held on this Mac, whatever day it's from.
    func openUnsent() {
        reviewUnsent = true
        reviewEntryID = nil
        expand(route: .review)
    }

    func resume(_ item: WorkClock, timer: TimerStore) {
        if !timer.running.isEmpty && timer.startChoice == .ask {
            compose(item.draft, resume: item.id)
        } else {
            timer.begin(item.draft, choice: timer.startChoice, resume: item.id)
        }
    }
    var route: Route?
    var editorSeed: EditorSeed?
    /// Set by the panel controller; shows/hides the floating widget.
    @ObservationIgnored var onVisibilityRequest: ((Bool) -> Void)?

    func expand(route: Route? = nil) {
        self.route = route
        expanded = true
        NSApp?.activate()
        NSApp?.windows.first { $0 is FloatingPanel }?.makeKey()
    }

    func collapse() {
        expanded = false
        route = nil
    }

    func toggle() {
        expanded ? collapse() : expand()
    }
}

@MainActor
final class AppModel {
    static let shared = AppModel()

    let settings: AppSettings
    let history: HistoryStore
    let stats = StatsStore()
    let catalog: Catalog
    let timer: TimerStore
    let ui = WidgetUI()
    let clock = Clock()
    let updater = Updater()
    let ai = AIService()
    let voice: PetVoice
    let petSkills: PetSkillStore
    let petLines: PetLineLibrary
    let inbox: TaskInbox
    let focus: FocusStore
    let idle: IdleMonitor
    let activity: ActivityWatcher
    let pet: PetStore
    let calls: CallDetector
    let live: MoxieLiveTimer
    let reports: ReportStore
    let callFollowUp: CallFollowUp
    let coach: Coach

    init(skipKeychainForTesting: Bool = false) {
        live = MoxieLiveTimer(skipKeychainForTesting: skipKeychainForTesting)
        settings = AppSettings(skipKeychainForTesting: skipKeychainForTesting)
        history = HistoryStore()
        catalog = Catalog(settings: settings)
        timer = TimerStore(settings: settings, history: history)
        inbox = TaskInbox(settings: settings, catalog: catalog)
        focus = FocusStore(timer: timer, inbox: inbox, stats: stats)
        idle = IdleMonitor(timer: timer, focus: focus)
        activity = ActivityWatcher(settings: settings, timer: timer, focus: focus, history: history, stats: stats)
        voice = PetVoice(settings: settings, ai: ai)
        petSkills = PetSkillStore(settings: settings)
        petLines = PetLineLibrary(settings: settings, ai: ai, skills: petSkills)
        pet = PetStore(settings: settings, stats: stats, activity: activity, focus: focus, timer: timer, idle: idle, ai: ai,
                       voice: voice, library: petLines, skills: petSkills)
        calls = CallDetector(settings: settings)
        callFollowUp = CallFollowUp(timer: timer, ui: ui)
        let ai = ai
        coach = Coach(settings: settings, canAsk: { ai.hasEnabledEngine }) { try await ai.generate(instructions: $0, prompt: $1) }
        timer.live = live
        live.timer = timer
        live.poll()
        live.catalog = catalog
        let live = live, history = history, timer = timer
        reports = ReportStore(source: live.mcp, connected: { live.isConnected && live.hasAccountAccess }, localPending: { plan, cycle in
            (history.pending + timer.openEntries(at: .now)).filter {
                $0.draft.client?.id == plan.id && plan.includes($0.draft.project?.id) &&
                    $0.start < cycle.end && cycle.start < $0.end
            }.count
        })
        reports.edited = { entry, change in
            MoxieEntriesCache.shared.invalidate()
            guard var copy = history.entries.first(where: { $0.moxieId == entry.id }) else { return }
            if copy.draft.project?.id != change.project?.id {
                copy.draft.setTicket(nil)
                copy.draft.setProject(change.project)
            }
            copy.draft.notes = change.savedNotes(for: entry)
            copy.draft.isBillable = change.billable
            copy.moxieBillable = change.billable
            history.update(copy)
        }
        let calls = calls
        focus.isInCall = { calls.inCall }
        activity.isInCall = { calls.inCall }
        let idle = idle
        idle.isInCall = { calls.inCall }
        activity.isAway = { idle.isAway || idle.pending != nil }
        pet.isInCall = { calls.inCall }
        pet.timeSent = { QuestFacts.allSent(history.entries, now: .now) }
        let settings = settings
        focus.canPlayCue = { !calls.inCall && settings.petVoiceEngine == "off" && !settings.prompts.silent(at: .now) }
        voice.inCall = { calls.inCall }
        voice.others.micInUse = { calls.micInUse }
        let focus = focus
        voice.onBreak = { focus.block?.phase == .onBreak }
        let pet = pet
        activity.onMoment = { moment, facts in pet.prompt(moment, facts: facts) }
        let inbox = inbox
        pet.taskDue = { id in inbox.tasks.first { $0.id == id }?.due }
    }
}
