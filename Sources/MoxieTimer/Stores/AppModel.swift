import AppKit
import Observation

/// Ticks once a second so every timer readout (widget + menu bar) stays live.
@MainActor @Observable
final class Clock {
    private(set) var now = Date()
    @ObservationIgnored private var timer: Timer?

    init() {
        let timer = Timer(timeInterval: 1, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.now = Date() }
        }
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
    }
}

/// Which screen the expanded widget is showing.
@MainActor @Observable
final class WidgetUI {
    enum Tab { case focus, timer, recent, insights, pet }
    enum Route { case reports, settings, addEntry, tasks, capture, review, details, addTask, block }

    /// How the entry editor should open: blank, prefilled with a time range (filling a gap), or editing a held entry.
    struct EditorSeed {
        var start: Date?
        var end: Date?
        var editId: String?
        var returnTo: Route?
    }

    private(set) var expanded = false
    // The panel's display can differ from the frontmost app's main screen.
    var displaySize = NSScreen.main?.visibleFrame.size ?? CGSize(width: 1280, height: 800)
    var expandedSize: CGSize {
        CGSize(width: min(984, max(1, displaySize.width - 48)),
               height: min(660, max(1, displaySize.height - 48)))
    }

    var showingTasks: Bool { route == .tasks || (route == nil && tab == .focus) }

    var tab: Tab = .timer
    var newDraft = EntryDraft()
    var startAt: Date?
    var resumeID: UUID?
    var settingsPage = "General"
    var reviewDate = Date.now

    func compose(_ draft: EntryDraft = EntryDraft(), since: Date? = nil, resume: UUID? = nil) {
        newDraft = draft
        startAt = since
        resumeID = resume
        expand(route: .capture)
    }

    func home(_ tab: Tab = .timer) {
        self.tab = tab
        expand()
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
        NSApp.activate()
        NSApp.windows.first { $0 is FloatingPanel }?.makeKey()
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
    let live = MoxieLiveTimer()
    let reports: ReportStore
    let callFollowUp: CallFollowUp

    private init() {
        settings = AppSettings()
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
        timer.live = live
        live.timer = timer
        let live = live, history = history, timer = timer
        reports = ReportStore(source: live.mcp, connected: { live.isConnected && live.hasAccountAccess }, localPending: { plan, cycle in
            (history.pending + timer.openEntries(at: .now)).filter {
                $0.draft.client?.id == plan.id && plan.includes($0.draft.project?.id) &&
                    $0.start < cycle.end && cycle.start < $0.end
            }.count
        })
        let calls = calls
        focus.isInCall = { calls.inCall }
        activity.isInCall = { calls.inCall }
        let idle = idle
        idle.isInCall = { calls.inCall }
        activity.isAway = { idle.isAway || idle.pending != nil }
        pet.isInCall = { calls.inCall }
        let settings = settings
        focus.canPlayCue = { !calls.inCall && settings.petVoiceEngine == "off" && !settings.prompts.silent(at: .now) }
        voice.inCall = { calls.inCall }
        let focus = focus
        voice.onBreak = { focus.block?.phase == .onBreak }
        let pet = pet
        activity.onMoment = { moment, facts in pet.prompt(moment, facts: facts) }
        let inbox = inbox
        pet.taskDue = { id in inbox.tasks.first { $0.id == id }?.due }
    }
}
