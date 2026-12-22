import SwiftUI

/// Runs what a tip suggests.
extension CoachTip.Action {
    @MainActor func perform(ui: WidgetUI, timer: TimerStore, inbox: TaskInbox, now: Date) {
        switch self {
        case let .start(id):
            guard let task = NextJob.tasks(inbox: inbox, now: now).first(where: { $0.id == id }) else { return ui.expand(route: .tasks) }
            if timer.running.isEmpty { timer.begin(task.timerDraft, choice: .parallel) } else { ui.compose(task.timerDraft) }
        case .openTasks: ui.expand(route: .tasks)
        case .openUnsent: ui.openUnsent()
        case let .review(day):
            ui.reviewDate = day
            ui.expand(route: .review)
        case .openReports: ui.expand(route: .reports)
        case .focusBlock: ui.home(.focus)
        }
    }
}

/// The pet as a coach: one tip at a time, with a button that does it.
struct CoachCard: View {
    /// On its own settings page the pet already stands next to it.
    var compact = false
    @Environment(Coach.self) private var coach
    @Environment(AppSettings.self) private var settings
    @Environment(HistoryStore.self) private var history
    @Environment(TimerStore.self) private var timer
    @Environment(TaskInbox.self) private var inbox
    @Environment(ReportStore.self) private var reports
    @Environment(StatsStore.self) private var stats
    @Environment(MoxieLiveTimer.self) private var live
    @Environment(WidgetUI.self) private var ui
    @Environment(Clock.self) private var clock

    var body: some View {
        if settings.coach.enabled, !settings.coach.topics.isEmpty {
            let facts = facts(), tips = coach.tips(facts)
            if let tip = coach.tip(facts) {
                bubble {
                    VStack(alignment: .leading, spacing: 8) {
                        HStack(spacing: 6) {
                            Label(tip.topic.title, systemImage: tip.topic.icon).font(.system(size: 11, weight: .semibold)).foregroundStyle(Theme.muted)
                            if tip.fromAI {
                                Label("AI", systemImage: "sparkles").font(.system(size: 10, weight: .bold)).foregroundStyle(Theme.navy)
                                    .padding(.horizontal, 6).padding(.vertical, 2).background(Theme.lavender, in: Capsule())
                                    .help(settings.coach.shareNames ? "Written by your AI from your numbers and tasks." : "Written by your AI from your numbers. It never saw client or task names.")
                            }
                            Spacer()
                            if !compact { Button { ui.openCoach() } label: { Image(systemName: "slider.horizontal.3").font(.system(size: 12)).foregroundStyle(Theme.muted).frame(width: 22, height: 20).contentShape(Rectangle()) }
                                .buttonStyle(.plain).help("What the coach talks about").accessibilityLabel("Coach settings") }
                        }
                        ComicText(tip.title, size: 16)
                        Text(tip.body).font(.system(size: 13, design: .rounded)).foregroundStyle(Theme.ink.opacity(0.85)).fixedSize(horizontal: false, vertical: true).textSelection(.enabled)
                        HStack(spacing: 7) {
                            if let action = tip.action {
                                Button(action.title) { action.perform(ui: ui, timer: timer, inbox: inbox, now: clock.minute) }.buttonStyle(ComicButtonStyle(filled: true))
                            }
                            if tips.count > 1 { Button("Another tip") { coach.another() }.buttonStyle(ComicButtonStyle()) }
                            if settings.coach.useAI, coach.canAsk() {
                                Button { Task { await coach.ask(facts, again: true) } } label: {
                                    HStack(spacing: 5) {
                                        if coach.isThinking { ProgressView().controlSize(.mini) } else { Image(systemName: "sparkles").font(.system(size: 10, weight: .bold)) }
                                        Text(coach.isThinking ? "Thinking…" : "Ask the AI")
                                    }
                                }.buttonStyle(ComicButtonStyle()).disabled(coach.isThinking)
                            }
                            if tips.count > 1 { Text("\(coach.skipped % tips.count + 1) of \(tips.count)").font(.system(size: 11)).foregroundStyle(Theme.muted) }
                        }
                        if let problem = coach.lastError { Text(problem).font(.system(size: 11)).foregroundStyle(Theme.muted) }
                    }.frame(maxWidth: .infinity, alignment: .leading)
                }
                .padding(.top, 2).padding(.trailing, compact ? 0 : 4)
                .task(id: settings.coach) {
                    // Settle first, so typing a goal doesn't ask once per letter.
                    try? await Task.sleep(for: .seconds(1.5))
                    guard !Task.isCancelled else { return }
                    if live.isActive { await CoachFacts.refresh(now: clock.minute) }
                    guard !Task.isCancelled else { return }
                    await coach.ask(self.facts())
                }
            }
        }
    }

    @ViewBuilder private func bubble<Content: View>(@ViewBuilder _ content: () -> Content) -> some View {
        if compact { ComicBubble(tail: .leading(34), tint: Theme.coral, content: content).padding(.trailing, 4) }
        else { PetSays(size: 92, tint: Theme.coral, mode: coach.isThinking ? .work : .talk, alignment: .center, content: content) }
    }

    private func facts() -> CoachFacts {
        CoachFacts.gather(history: history, timer: timer, inbox: inbox, reports: reports, stats: stats, settings: settings, live: live.isActive, now: clock.minute)
    }
}
