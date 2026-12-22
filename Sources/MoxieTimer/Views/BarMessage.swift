import SwiftUI

/// What the bar has to say right now. It replaces the old orange "!", which hid its message in a tooltip.
enum BarNotice: Equatable {
    /// Something the pet says by itself.
    case line(String)
    case longTimer(WorkClock)
    case longCall(since: Date)
    case drift(String)
    case untracked(since: Date)
    /// The coach's tip of the day, when that's switched on.
    case tip(CoachTip)
    /// Nothing is running: start something, ideally this job.
    case invite(NextJob?)

    /// Snoozing hides one message, not the others.
    var key: String {
        switch self {
        case .line: return "line"
        case let .longTimer(item): return "long:" + item.id.uuidString
        case .longCall: return "call"
        case .drift: return "drift"
        case .untracked: return "untracked"
        case .tip: return "tip"
        case .invite: return "invite"
        }
    }
}

/// The speech bubble under the bar: it comes out of the pet, and its buttons do what the message asks.
struct BarBubble: View {
    let width: CGFloat
    @Environment(PetStore.self) private var pet
    @Environment(TimerStore.self) private var timer
    @Environment(ActivityWatcher.self) private var activity
    @Environment(CallDetector.self) private var calls
    @Environment(AppSettings.self) private var settings
    @Environment(TaskInbox.self) private var inbox
    @Environment(FocusStore.self) private var focus
    @Environment(WidgetUI.self) private var ui
    @Environment(Clock.self) private var clock
    @Environment(MoxieLiveTimer.self) private var live
    @Environment(Coach.self) private var coach
    @Environment(HistoryStore.self) private var history
    @Environment(ReportStore.self) private var reports
    @Environment(StatsStore.self) private var stats

    private var jobs: [NextJob] { NextJob.list(timer: timer, inbox: inbox, now: clock.minute) }

    private var notice: BarNotice? {
        let now = clock.minute
        func open(_ notice: BarNotice) -> BarNotice? { ui.isSnoozed(notice.key, at: max(now, .now)) ? nil : notice }
        if settings.petEnabled, settings.prompts.enabled, !calls.inCall, let line = pet.line { return .line(line) }
        if let item = timer.running.first(where: { $0.isLongRunning(at: now) }), let found = open(.longTimer(item)) { return found }
        if calls.isLongManualCall(at: now), let since = calls.callStartedAt, let found = open(.longCall(since: since)) { return found }
        guard settings.prompts.enabled, !calls.inCall else { return nil }
        if activity.drift != .none { return .drift(activity.driftLabel ?? "another app") }
        if activity.nudge != .none, let since = activity.untrackedSince { return .untracked(since: since) }
        if coach.owesBarTip(now), !onBreak,
           let tip = coach.tip(CoachFacts.gather(history: history, timer: timer, inbox: inbox, reports: reports, stats: stats, settings: settings, live: live.isActive, now: now)) {
            return .tip(tip)
        }
        guard settings.suggestNextJob, timer.running.isEmpty, !timer.isSaving, settings.isWorkTime(now), !onBreak else { return nil }
        let jobs = jobs
        return open(.invite(jobs.isEmpty ? nil : jobs[ui.skippedJobs % jobs.count]))
    }

    private var onBreak: Bool {
        guard let phase = focus.block?.phase else { return false }
        return phase == .onBreak || phase == .breakDue
    }

    var body: some View {
        let notice = notice
        ZStack {
            if let notice {
                ComicBubble(tail: settings.petEnabled ? .top(31) : .none, tint: tint(notice), padding: 13) { content(notice) }
                    .frame(width: min(width, 400), alignment: .leading)
                    .frame(width: width, alignment: .leading)
                    .transition(.scale(scale: 0.7, anchor: UnitPoint(x: 0.07, y: 0)).combined(with: .opacity))
                    .accessibilityElement(children: .contain)
                    .accessibilityLabel(settings.petEnabled ? settings.petName + " says" : "Message")
            }
        }
        .animation(.spring(duration: 0.32, bounce: 0.35), value: notice?.key)
        .task(id: invited) {
            // A new line for each new suggestion; and the task list has to be there to suggest from.
            guard invited != nil else { return }
            pet.invite()
        }
        .task {
            while !Task.isCancelled {
                await loadJobs()
                try? await Task.sleep(for: .seconds(300))
            }
        }
    }

    private var invited: String? {
        guard case let .invite(job)? = notice else { return nil }
        return job?.id ?? "none"
    }

    private func loadJobs() async {
        guard settings.suggestNextJob, timer.running.isEmpty, settings.isWorkTime(.now) else { return }
        if settings.isConfigured { await inbox.refreshIfStale(mcp: live.isActive ? live.mcp : nil) }
        if live.isConnected && live.hasAccountAccess { await inbox.refreshStandaloneIfStale(mcp: live.mcp) }
    }

    private func tint(_ notice: BarNotice) -> Color {
        switch notice {
        case .line, .invite, .tip: return Theme.navy
        case .longTimer, .longCall, .drift, .untracked: return Theme.onBreak
        }
    }

    @ViewBuilder private func content(_ notice: BarNotice) -> some View {
        switch notice {
        case let .line(text):
            HStack(alignment: .top, spacing: 8) {
                ComicText(text)
                Spacer(minLength: 0)
                close { pet.clearLine() }
            }
            if pet.lineIsDrift, activity.drift != .none {
                actions { primary("Back to it") { activity.backToWork(dropDrift: false); pet.clearLine() } }
            }
        case let .longTimer(item):
            message("“\(item.title)” has been running for \(DurationFormat.short(item.session.elapsed(at: clock.minute))). Still going?") {
                primary("Fix the start time") { ui.editDetails(for: item.id, timer: timer, focusTitle: false) }
                chip("Stop it") { timer.requestStop(item.id) }
                chip("Still going") { ui.snooze(notice.key, minutes: 120) }
            }
        case let .longCall(since):
            message("Call mode has been on for \(DurationFormat.short(clock.minute.timeIntervalSince(since))). Still talking?") {
                primary("End call mode") { calls.toggle() }
                chip("Still on the call") { ui.snooze(notice.key, minutes: 60) }
            }
        case let .drift(label):
            message("Psst… \(label)? Your timer is still running.") {
                primary("Back to task") { activity.backToWork(dropDrift: false) }
                chip("This is work") { activity.allowForWork() }
            }
        case let .untracked(since):
            let time = since.formatted(date: .omitted, time: .shortened)
            VStack(alignment: .leading, spacing: 10) {
                ComicText("You’ve been busy since \(time), but no timer is running.")
                VStack(spacing: 7) {
                    actions {
                        Button("Track from \(time)") {
                            let suggested = activity.suggestion?.choice
                            activity.acceptedSuggestion()
                            ui.compose(EntryDraft(client: suggested?.client, project: suggested?.project), since: since)
                        }.buttonStyle(ComicButtonStyle(filled: true, wide: true))
                        Button("Not working") { activity.notWorking() }.buttonStyle(ComicButtonStyle(wide: true))
                    }
                    if let job = jobs.first { StartJobButton(job: job) { start(job) } }
                }
            }.frame(maxWidth: .infinity, alignment: .leading)
        case let .tip(tip):
            VStack(alignment: .leading, spacing: 8) {
                HStack(alignment: .top, spacing: 8) {
                    ComicText(tip.title, size: 15)
                    Spacer(minLength: 0)
                    close { coach.barTipDone(clock.minute) }
                }
                Text(tip.body).font(.system(size: 12.5, design: .rounded)).foregroundStyle(Theme.ink.opacity(0.85)).fixedSize(horizontal: false, vertical: true)
                actions {
                    if let action = tip.action {
                        primary(action.title) { coach.barTipDone(clock.minute); action.perform(ui: ui, timer: timer, inbox: inbox, now: clock.minute) }
                    }
                    chip("Got it") { coach.barTipDone(clock.minute) }
                    chip("More") { coach.barTipDone(clock.minute); ui.home(.insights) }
                }
            }
        case let .invite(job):
            VStack(alignment: .leading, spacing: 9) {
                HStack(alignment: .top, spacing: 8) {
                    ComicText(job == nil ? "Nothing on the clock. What are we doing?" : pet.invitation ?? "What’s next? How about this one?")
                    Spacer(minLength: 0)
                    close { ui.snooze(notice.key, minutes: 45) }.help("Not now. Ask again in 45 minutes")
                }
                if let job { NextJobRow(job: job) }
                actions {
                    if let job {
                        primary(job.clock == nil ? "Start" : "Carry on", icon: "play.fill") { start(job) }
                        if jobs.count > 1 { chip("Another one") { ui.skippedJobs += 1 } }
                    } else {
                        primary("New timer", icon: "plus") { ui.compose() }
                        chip("Open tasks") { ui.expand(route: .tasks) }
                    }
                    chip("Not now") { ui.snooze(notice.key, minutes: 45) }
                }
            }
        }
    }

    private func start(_ job: NextJob) {
        ui.skippedJobs = 0
        if activity.nudge != .none { activity.acceptedSuggestion() }
        job.start(timer: timer)
    }

    private func message<Buttons: View>(_ text: String, @ViewBuilder buttons: () -> Buttons) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            ComicText(text)
            actions(buttons)
        }.frame(maxWidth: .infinity, alignment: .leading)
    }

    private func actions<Buttons: View>(@ViewBuilder _ buttons: () -> Buttons) -> some View {
        HStack(spacing: 6) { buttons() }.lineLimit(1)
    }

    private func primary(_ title: String, icon: String? = nil, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 5) {
                if let icon { Image(systemName: icon).font(.system(size: 10, weight: .bold)) }
                Text(title)
            }
        }.buttonStyle(ComicButtonStyle(filled: true)).layoutPriority(1)
    }

    private func chip(_ title: String, action: @escaping () -> Void) -> some View {
        Button(title, action: action).buttonStyle(ComicButtonStyle())
    }

    private func close(_ action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: "xmark").font(.system(size: 9, weight: .bold)).foregroundStyle(Theme.muted)
                .frame(width: 18, height: 18).contentShape(Rectangle())
        }.buttonStyle(.plain).accessibilityLabel("Dismiss")
    }
}

/// The job a pet suggests, as a small ticket inside its bubble.
struct NextJobRow: View {
    let job: NextJob
    var body: some View {
        HStack(spacing: 9) {
            ClientAvatar(name: job.draft.client?.name ?? job.title, size: 30)
            VStack(alignment: .leading, spacing: 2) {
                Text(job.title).font(.system(size: 13.5, weight: .bold)).lineLimit(2).fixedSize(horizontal: false, vertical: true)
                Text([job.reason, job.detail == job.reason ? "" : job.detail].filter { !$0.isEmpty }.joined(separator: " · "))
                    .font(.system(size: 11.5, weight: .medium)).foregroundStyle(Theme.muted).lineLimit(1)
            }
            Spacer(minLength: 0)
        }
        .padding(8).background(Theme.lavender, in: .rect(cornerRadius: 11))
        .help(job.title)
    }
}

/// Starts one job, on a row of its own so its whole name can be read.
struct StartJobButton: View {
    let job: NextJob
    let action: () -> Void
    private var verb: String { job.clock == nil ? "Start" : "Carry on" }

    var body: some View {
        Button(action: action) {
            HStack(spacing: 6) {
                Image(systemName: "play.fill").font(.system(size: 10, weight: .bold))
                Text(verb).fixedSize()
                ScrollingText("“\(job.title)”").foregroundStyle(Theme.ink)
            }.foregroundStyle(Theme.navy)
        }
        .buttonStyle(ComicButtonStyle(wide: true))
        .help("\(verb) “\(job.title)”")
        .accessibilityLabel("\(verb) \(job.title)")
    }
}

/// Buttons inside a speech bubble: chunky, with the same ink outline.
struct ComicButtonStyle: ButtonStyle {
    var filled = false
    /// Takes all the width it can get.
    var wide = false
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: 12.5, weight: .bold, design: .rounded))
            .foregroundStyle(filled ? .white : Theme.ink)
            .frame(maxWidth: wide ? .infinity : nil)
            .padding(.horizontal, 12).padding(.vertical, 5).frame(minHeight: 30)
            .background(filled ? Theme.navy : .white, in: .rect(cornerRadius: 10))
            .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(filled ? Theme.ink.opacity(0.55) : Theme.ink.opacity(0.35), lineWidth: 1.4))
            .offset(y: configuration.isPressed ? 1 : 0)
            .contentShape(Rectangle())
    }
}
