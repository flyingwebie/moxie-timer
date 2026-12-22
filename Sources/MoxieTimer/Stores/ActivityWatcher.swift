import AppKit
import CoreGraphics
import Observation
import UserNotifications

/// Watches what you're doing (frontmost app, idle time) to:
/// - learn and suggest client/projects from apps and window titles,
/// - nudge when you work without a timer: visual reminder at one minute, one question after five minutes,
/// - prompt the end-of-day review.
@MainActor @Observable
final class ActivityWatcher {
    enum Nudge: Int, Comparable {
        case none, visual, notified, prompted
        static func < (a: Nudge, b: Nudge) -> Bool { a.rawValue < b.rawValue }
    }

    enum PromptKind { case notTracking, drift }
    enum CheckInAnswer { case yes, switchTask, takeBreak }

    private(set) var nudge: Nudge = .none
    /// Which situation the centred prompt is about.
    private(set) var promptKind: PromptKind = .notTracking
    /// Drift: a distracting app/site is in front while the timer runs.
    private(set) var drift: Nudge = .none
    private(set) var driftLabel: String?
    private(set) var driftSince: Date?
    /// "Still on it?" bubble under the pill.
    private(set) var checkInDue = false
    private(set) var suggestion: ContextLearner.Suggestion?
    private(set) var context: AppContext?
    /// When the current stretch of untracked work began.
    private(set) var untrackedSince: Date?

    @ObservationIgnored var onMoment: ((Moment, PhraseFacts) -> Void)?
    @ObservationIgnored var onNotify: (() -> Void)?
    @ObservationIgnored var onPrompt: (() -> Void)?
    @ObservationIgnored var onDismissPrompt: (() -> Void)?
    @ObservationIgnored var onReviewDue: (() -> Void)?
    @ObservationIgnored var onDriftNotify: (() -> Void)?

    @ObservationIgnored let learner = ContextLearner()
    /// Set by the app: during calls drift nudges and check-ins pause, and the not-tracking reminder never takes over the screen.
    @ObservationIgnored var isInCall: () -> Bool = { false }
    @ObservationIgnored var isAway: () -> Bool = { false }
    @ObservationIgnored private let settings: AppSettings
    @ObservationIgnored private let timer: TimerStore
    @ObservationIgnored private let focus: FocusStore
    @ObservationIgnored private let history: HistoryStore
    @ObservationIgnored private var poller: Timer?
    @ObservationIgnored private var snoozedUntil: Date?
    @ObservationIgnored private var lastWorkApp: NSRunningApplication?
    @ObservationIgnored private var allowedLabel: String?
    @ObservationIgnored private var lastCheckIn: Date?
    @ObservationIgnored private var checkInShownAt: Date?

    @ObservationIgnored private let stats: StatsStore

    init(settings: AppSettings, timer: TimerStore, focus: FocusStore, history: HistoryStore, stats: StatsStore) {
        self.stats = stats
        self.settings = settings
        self.timer = timer
        self.focus = focus
        self.history = history
        let poller = Timer(timeInterval: 5, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.poll() }
        }
        RunLoop.main.add(poller, forMode: .common)
        self.poller = poller
    }

    private var secondsIdle: TimeInterval {
        CGEventSource.secondsSinceLastEventType(.combinedSessionState, eventType: CGEventType(rawValue: ~0)!)
    }

    private var deferReviewSilently = false

    func silence() {
        reset()
        resetDrift()
        lastCheckIn = nil
        checkInDue = false
    }

    func poll() {
        poll(now: .now, idle: secondsIdle)
    }

    func poll(now: Date, idle: TimeInterval) {
        let work = timer.running.first { $0.id == focus.block?.ownerID } ?? timer.working
        let tracking = work != nil
        if isInCall(), Calendar.current.component(.hour, from: now) * 60 + Calendar.current.component(.minute, from: now) >= settings.reviewMinutes {
            deferReviewSilently = true
        }
        if isInCall() || isAway() || !settings.prompts.enabled || focus.block?.phase == .onBreak {
            silence()
            return
        }
        // Reading or thinking for a couple of minutes shouldn't restart the interval.
        if idle >= 120 {
            reset()
            resetDrift()
            if checkInDue { lastCheckIn = now }
            checkInDue = false
            if !tracking || idle >= 300 { lastCheckIn = nil }
            return
        }

        if let current = AppContext.current(includeTitle: settings.useWindowTitles) {
            context = current
        }
        suggestion = context.flatMap { learner.suggest(for: $0) }
        var distraction = context.flatMap(distractionLabel)
        // Only treat another project as drift when a specific window-title keyword matched,
        // never from generic app-only heuristics (e.g. Chrome/VS Code used across multiple clients).
        if let suggestion, suggestion.isWindowSpecific, let project = work?.draft.project,
           suggestion.choice.project.id != project.id {
            distraction = suggestion.choice.project.name
        }
        if driftLabel != distraction { resetDrift() }
        if allowedLabel != distraction { allowedLabel = nil }
        if tracking, idle < 60, distraction == nil, let context,
           let client = work?.draft.client, let project = work?.draft.project {
            learner.learn(context, ProjectChoice(client: client, project: project))
        }

        checkTracking(now: now, idle: idle, tracking: tracking)
        checkDrift(now: now, tracking: tracking, distraction: distraction)
        checkReview(now: now)
        checkIn(now: now, tracking: tracking)
    }

    /// What the user should be doing, for prompts and the pill.
    var currentTaskName: String {
        if let block = focus.block, block.pausedAt == nil, let name = focus.target?.name { return name }
        if let work = timer.working { return work.title }
        if let task = timer.draft.task?.name { return task }
        let notes = timer.draft.notes.trimmingCharacters(in: .whitespacesAndNewlines)
        if !notes.isEmpty { return notes }
        return timer.draft.project?.name ?? "your task"
    }

    // MARK: Drift

    /// "YouTube in Safari" / "Messages" when the context is on the distraction list.
    private func distractionLabel(_ context: AppContext) -> String? {
        if let name = settings.distractionApps[context.bundleId] { return name }
        guard let title = context.title?.lowercased() else { return nil }
        for keyword in settings.distractionKeywords where !keyword.isEmpty && title.contains(keyword.lowercased()) {
            return "\(keyword.prefix(1).uppercased() + keyword.dropFirst()) in \(context.appName)"
        }
        return nil
    }

    private func checkDrift(now: Date, tracking: Bool, distraction: String?) {
        if isInCall() {
            resetDrift()
            return
        }
        guard settings.watchDistractions, tracking, let label = distraction,
              allowedLabel != label else {
            resetDrift()
            if tracking, let app = NSWorkspace.shared.frontmostApplication,
               app.bundleIdentifier != Bundle.main.bundleIdentifier, distraction == nil {
                lastWorkApp = app
            }
            return
        }
        driftLabel = label
        let since = driftSince ?? now
        driftSince = since
        let elapsed = now.timeIntervalSince(since)
        if elapsed >= 180, drift < .prompted {
            drift = .prompted
            promptKind = .drift
            checkInDue = false
            lastCheckIn = .now
            onMoment?(.change, PhraseFacts(minutes: Int(elapsed / 60)))
            onPrompt?()
        } else if drift < .visual {
            drift = .visual
            stats.record { $0.drifts += 1 }
        }
    }

    private func resetDrift() {
        guard drift != .none || driftSince != nil else { return }
        if drift == .prompted, promptKind == .drift { onDismissPrompt?() }
        if drift >= .notified { Notifier.shared.clearDrift() }
        drift = .none
        driftSince = nil
        driftLabel = nil
    }

    /// Return to the app you were working in; optionally remove the drifted minutes from the timer.
    func backToWork(dropDrift: Bool) {
        if dropDrift, let since = driftSince {
            let drifted = Date.now.timeIntervalSince(since)
            if let id = focus.block?.ownerID ?? timer.working?.id { timer.exclude(DateInterval(start: since, end: .now), from: id) }
            focus.discardIdle(drifted)
        }
        allowedLabel = driftLabel
        lastWorkApp?.activate()
        lastCheckIn = .now
        stats.record { $0.cameBack += 1 }
        resetDrift()
    }

    /// The current distraction is legitimately work: don't nudge about it until the context changes.
    func allowForWork() {
        allowedLabel = driftLabel
        lastCheckIn = .now
        resetDrift()
    }

    func takeBreak() {
        if focus.block?.isWorking == true { focus.startBreak() } else if let id = timer.working?.id { timer.setRunning(false, id: id) }
        resetDrift()
        checkInDue = false
    }

    // MARK: Check-ins

    var checkInsEnabled: Bool {
        guard settings.checkInMinutes > 0 else { return false }
        guard let block = focus.block else { return true }
        return settings.checkInDuringFocus && block.isWorking && block.pausedAt == nil
    }

    private func checkIn(now: Date, tracking: Bool) {
        guard tracking, checkInsEnabled else {
            lastCheckIn = nil
            if checkInDue { checkInDue = false }
            return
        }
        let last = lastCheckIn ?? now
        lastCheckIn = last
        if checkInDue {
            // Unanswered bubbles quietly go away after a minute.
            if let shown = checkInShownAt, now.timeIntervalSince(shown) >= 60 {
                checkInDue = false
                lastCheckIn = now
            }
            return
        }
        guard drift == .none, now.timeIntervalSince(last) >= TimeInterval(settings.checkInMinutes * 60) else { return }
        checkInDue = true
        checkInShownAt = now
        onMoment?(.check, PhraseFacts())
    }

    func answerCheckIn(_ answer: CheckInAnswer) {
        checkInDue = false
        lastCheckIn = .now
        if answer == .takeBreak { takeBreak() }
        if answer == .yes { stats.record { $0.checkInsOnTask += 1 } }
    }

    // MARK: Not-tracking reminder

    func checkTracking(now: Date, idle: TimeInterval, tracking: Bool) {
        let onBreak: Bool = {
            guard let phase = focus.block?.phase else { return false }
            return phase == .breakDue || phase == .onBreak || phase == .breakOver
        }()
        let eligible = settings.trackingReminders && settings.isWorkTime(now)
            && !tracking && !onBreak && (snoozedUntil ?? .distantPast) < now
        guard eligible, idle < 120 else {
            reset()
            return
        }
        if idle < 60, untrackedSince == nil {
            untrackedSince = now.addingTimeInterval(-min(idle, 10))
        }
        guard let since = untrackedSince else { return }
        let elapsed = now.timeIntervalSince(since)
        if elapsed >= 300, nudge < .prompted, !isInCall() {
            nudge = .prompted
            promptKind = .notTracking
            onMoment?(.missed, PhraseFacts(minutes: Int(elapsed / 60), time: since))
            onPrompt?()
        } else if elapsed >= 60, nudge < .visual {
            nudge = .visual
        }
    }

    private func reset() {
        if nudge == .prompted, promptKind == .notTracking { onDismissPrompt?() }
        if nudge >= .notified { Notifier.shared.clearNotTracking() }
        nudge = .none
        untrackedSince = nil
    }

    /// Starts the timer, back-dated to when the untracked work began, optionally with the suggested project.
    func startTracking(useSuggestion: Bool) {
        var draft = EntryDraft()
        if useSuggestion, let suggestion {
            draft.setClient(suggestion.choice.client)
            draft.setProject(suggestion.choice.project)
        }
        timer.begin(draft, choice: .parallel, since: untrackedSince ?? .now)
        acceptedSuggestion()
    }

    func acceptedSuggestion() {
        lastCheckIn = .now
        reset()
    }

    func notWorking() {
        if let since = untrackedSince { ReviewDay.skip(DateInterval(start: since, end: .now)) }
        snoozedUntil = Date.now.addingTimeInterval(30 * 60)
        reset()
    }

    func remindLater() {
        snoozedUntil = Date.now.addingTimeInterval(10 * 60)
        reset()
    }

    func applySuggestion() {
        guard let suggestion else { return }
        var updated = timer.draft
        guard updated.standaloneID == nil else { return }
        updated.setClient(suggestion.choice.client)
        updated.setProject(suggestion.choice.project)
        if let item = timer.selected {
            timer.reassign(item.id, from: item.draft, to: updated)
        } else {
            timer.draft = updated
        }
    }

    // MARK: End-of-day review

    private func checkReview(now: Date) {
        guard drift == .none, nudge == .none, !history.pending.isEmpty, settings.workDays.contains(Calendar.current.component(.weekday, from: now)) else { return }
        let calendar = Calendar.current
        let reviewAt = calendar.startOfDay(for: now).addingTimeInterval(TimeInterval(settings.reviewMinutes * 60))
        guard now >= reviewAt else { deferReviewSilently = false; return }
        let today = calendar.startOfDay(for: now).timeIntervalSince1970
        guard UserDefaults.standard.double(forKey: "lastReviewPrompt") < today else { return }
        UserDefaults.standard.set(today, forKey: "lastReviewPrompt")
        lastCheckIn = now
        checkInDue = false
        if deferReviewSilently { deferReviewSilently = false; onReviewDue?(); return }
        let date = history.pending.last?.start ?? now
        let day = ReviewDay(date: date, history: history, timer: timer, settings: settings, now: now)
        let first = day.conflicts.first
        let minutes = first.flatMap { $0.seconds >= 60 && $0.seconds % 60 == 0 ? $0.seconds / 60 : nil }
        onMoment?(.review, PhraseFacts(minutes: minutes, time: day.gaps.first?.start, count: first?.entries.count,
                                     overlapCount: day.conflicts.count, missingClients: day.held.filter { !$0.hasCategory }.count,
                                     gap: !day.gaps.isEmpty))
        onReviewDue?()
    }
}

/// macOS notifications for the not-tracking reminder.
final class Notifier: NSObject, UNUserNotificationCenterDelegate {
    static let shared = Notifier()

    var onStart: (() -> Void)?
    var onNotWorking: (() -> Void)?
    var onOpen: (() -> Void)?
    var onReports: (() -> Void)?
    var onBack: (() -> Void)?
    var onAllow: (() -> Void)?
    private let driftId = "drift"

    private let notTrackingId = "not-tracking"
    private var center: UNUserNotificationCenter { .current() }
    /// UNUserNotificationCenter throws outside an .app bundle (e.g. `swift run`), so notifications are off there.
    private let isAvailable = Bundle.main.bundleURL.pathExtension == "app"

    func setUp() {
        guard isAvailable else { return }
        center.delegate = self
        let start = UNNotificationAction(identifier: "START", title: "Start timer")
        let notWorking = UNNotificationAction(identifier: "NOT_WORKING", title: "Not working")
        center.setNotificationCategories([
            UNNotificationCategory(identifier: "TRACKING", actions: [start, notWorking], intentIdentifiers: []),
            UNNotificationCategory(identifier: "DRIFT", actions: [
                UNNotificationAction(identifier: "BACK", title: "Back to it"),
                UNNotificationAction(identifier: "ALLOW", title: "It's for work"),
            ], intentIdentifiers: []),
        ])
    }

    func requestAuthorization() {
        guard isAvailable else { return }
        center.requestAuthorization(options: [.alert, .sound]) { _, _ in }
    }

    func reportAlert(_ message: String) {
        guard isAvailable else { return }
        let content = UNMutableNotificationContent()
        content.title = "Moxie Timer · Reports"
        content.body = message
        content.categoryIdentifier = "REPORTS"
        center.add(UNNotificationRequest(identifier: "reports-" + UUID().uuidString, content: content, trigger: nil))
    }

    func postNotTracking(since: Date?, suggestion: String?) {
        guard isAvailable else { return }
        let content = UNMutableNotificationContent()
        content.title = "You're working without a timer"
        var body = since.map { "Since \($0.formatted(date: .omitted, time: .shortened))." } ?? ""
        if let suggestion { body += " Looks like \(suggestion)." }
        content.body = (body + " Start tracking so this time isn't lost.").trimmingCharacters(in: .whitespaces)
        content.sound = .default
        content.categoryIdentifier = "TRACKING"
        center.add(UNNotificationRequest(identifier: notTrackingId, content: content, trigger: nil))
    }

    func postDrift(label: String, task: String) {
        guard isAvailable else { return }
        let content = UNMutableNotificationContent()
        content.title = "Drifting? You're on \(label)"
        content.body = "Back to “\(task)”?"
        content.sound = .default
        content.categoryIdentifier = "DRIFT"
        center.add(UNNotificationRequest(identifier: driftId, content: content, trigger: nil))
    }

    func clearDrift() {
        guard isAvailable else { return }
        center.removeDeliveredNotifications(withIdentifiers: [driftId])
    }

    func clearNotTracking() {
        guard isAvailable else { return }
        center.removeDeliveredNotifications(withIdentifiers: [notTrackingId])
    }

    func userNotificationCenter(_ center: UNUserNotificationCenter, didReceive response: UNNotificationResponse,
                                withCompletionHandler completionHandler: @escaping () -> Void) {
        let action = response.actionIdentifier
        DispatchQueue.main.async {
            if response.notification.request.content.categoryIdentifier == "REPORTS" { self.onReports?(); return }
            switch action {
            case "START": self.onStart?()
            case "NOT_WORKING": self.onNotWorking?()
            case "BACK": self.onBack?()
            case "ALLOW": self.onAllow?()
            default: self.onOpen?()
            }
        }
        completionHandler()
    }

    func userNotificationCenter(_ center: UNUserNotificationCenter, willPresent notification: UNNotification,
                                withCompletionHandler completionHandler: @escaping (UNNotificationPresentationOptions) -> Void) {
        completionHandler([.banner, .sound])
    }
}
