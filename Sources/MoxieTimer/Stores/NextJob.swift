import Foundation

/// Something worth starting now, for the pet to suggest.
struct NextJob: Identifiable, Equatable {
    let id: String
    var title: String
    var detail: String
    /// Why this one: "Due today", "Paused at 11:20"…
    var reason: String
    var draft: EntryDraft
    /// Set when it's a timer that only needs resuming.
    var clock: UUID?

    /// Paused timers first (you were in the middle of it), then what you saved for later, then tasks by urgency.
    /// Standalone tasks compete with project tasks on equal terms.
    @MainActor static func list(timer: TimerStore, inbox: TaskInbox, now: Date) -> [NextJob] {
        guard timer.running.isEmpty else { return [] }
        var jobs = timer.clocks.map { item in
            NextJob(id: "clock:" + item.id.uuidString, title: item.title, detail: item.draft.contextLabel,
                    reason: "Paused, \(DurationFormat.short(item.session.elapsed(at: now))) so far", draft: item.draft, clock: item.id)
        }
        jobs += timer.saved.map {
            NextJob(id: "saved:\($0.title)|\($0.contextLabel)", title: $0.title, detail: $0.contextLabel, reason: "You saved it for later", draft: $0)
        }
        jobs += tasks(inbox: inbox, now: now).map { task in
            NextJob(id: "task:" + task.id, title: task.name, detail: task.timerDraft.contextLabel,
                    reason: reason(for: task, flagged: inbox.moxieReason(for: task), now: now), draft: task.timerDraft)
        }
        return jobs
    }

    /// Open project tasks, tickets and standalone tasks together, most urgent first.
    @MainActor static func tasks(inbox: TaskInbox, now: Date) -> [MoxieTask] {
        let own = inbox.standaloneTasks.filter { ($0.completed ?? "").isEmpty }
        let known = Set(own.map(\.id))
        return TaskInbox.ranked(inbox.visibleTasks.filter { !known.contains($0.id) } + own, now: now) { inbox.isFlagged($0) }
    }

    static func reason(for task: MoxieTask, flagged: String?, now: Date) -> String {
        if let due = task.due {
            let days = Calendar.current.dateComponents([.day], from: Calendar.current.startOfDay(for: now), to: due).day ?? 0
            switch days {
            case ..<0: return days == -1 ? "Due yesterday" : "\(-days) days overdue"
            case 0: return "Due today"
            case 1: return "Due tomorrow"
            case 2...7: return "Due " + due.formatted(.dateTime.weekday(.wide))
            default: break
            }
        }
        if let flagged { return flagged }
        return task.isStandalone ? "Standalone task" : task.isTicket ? "Open ticket" : "Next on your list"
    }
}

extension NextJob {
    /// One click: carries on with the paused timer, or starts a new one.
    @MainActor func start(timer: TimerStore) {
        timer.begin(draft, choice: timer.running.isEmpty ? .parallel : timer.startChoice == .ask ? .replace : timer.startChoice, resume: clock)
    }
}
