import Foundation

extension CoachFacts {
    @MainActor static func gather(history: HistoryStore, timer: TimerStore, inbox: TaskInbox, reports: ReportStore, stats: StatsStore,
                                  settings: AppSettings, live: Bool, now: Date) -> CoachFacts {
        let calendar = Calendar.current, cache = MoxieEntriesCache.shared
        var facts = CoachFacts()
        facts.now = now
        let today = calendar.startOfDay(for: now)
        let week = calendar.dateInterval(of: .weekOfYear, for: now) ?? DateInterval(start: today, duration: 7 * 86_400)
        let weekBefore = calendar.date(byAdding: .day, value: -7, to: week.start) ?? week.start.addingTimeInterval(-7 * 86_400)
        let sameMoment = calendar.date(byAdding: .day, value: -7, to: now) ?? now.addingTimeInterval(-7 * 86_400)
        func entries(_ start: Date, _ end: Date) -> [LoggedEntry] {
            let window = DateInterval(start: start, end: max(start, end))
            return ReconciledTime.entries(in: window, history: history, timer: timer, now: now, liveActive: live).compactMap { $0.entry.clipped(to: window) }
        }

        let thisWeek = entries(week.start, now)
        facts.tracked = Billing.tracked(thisWeek)
        facts.billable = Billing.tracked(thisWeek.filter(\.isBillable))
        facts.trackedBefore = Billing.tracked(entries(weekBefore, sameMoment))
        facts.overlap = Billing.conflicts(thisWeek).first?.span.start

        // The last two weeks show habits better than one week does.
        let from = Self.fortnight(now).start
        let recent = entries(from, now)
        facts.recent = Billing.tracked(recent)
        let stretches = recent.filter { $0.duration >= 60 }
        facts.stretches = stretches.count
        facts.averageStretch = stretches.isEmpty ? 0 : stretches.reduce(0) { $0 + $1.duration } / Double(stretches.count)
        for (day, seconds) in Billing.worked(recent, by: .day) {
            facts.longestDay = max(facts.longestDay, seconds)
            if !settings.workDays.contains(calendar.component(.weekday, from: day)) { facts.weekend += seconds }
        }
        var byHour = [TimeInterval](repeating: 0, count: 24)
        for (moment, seconds) in Billing.worked(recent, by: .hour) { byHour[calendar.component(.hour, from: moment)] += seconds }
        facts.evening = byHour[20...].reduce(0, +) + byHour[..<5].reduce(0, +)
        // Typed steps: Xcode 26, which builds the releases, can't type-check this as one expression.
        let pairs: [TimeInterval] = (0..<23).map { (hour: Int) -> TimeInterval in byHour[hour] + byHour[hour + 1] }
        if let best = pairs.indices.max(by: { pairs[$0] < pairs[$1] }), byHour[best] > 0 { facts.bestHour = best }
        var day = from
        while day <= now {
            facts.focus += stats.day(day).focusSeconds
            guard let next = calendar.date(byAdding: .day, value: 1, to: day) else { break }
            day = next
        }

        day = today
        while day < week.end {
            if let hours = settings.workWindow(on: day), hours.end > now { facts.workdaysLeft += 1 }
            guard let next = calendar.date(byAdding: .day, value: 1, to: day) else { break }
            day = next
        }

        var byClient: [String: TimeInterval] = [:]
        for entry in recent { if let name = entry.draft.client?.name { byClient[name, default: 0] += entry.duration } }
        let total = byClient.values.reduce(0, +)
        if let top = byClient.max(by: { ($0.value, $1.key) < ($1.value, $0.key) }), total > 0 { facts.topClient = (top.key, top.value / total) }

        let tasks = NextJob.tasks(inbox: inbox, now: now)
        func job(_ task: MoxieTask) -> Job {
            Job(id: task.id, name: task.name, client: task.clientRef?.name,
                days: task.due.map { calendar.dateComponents([.day], from: today, to: calendar.startOfDay(for: $0)).day ?? 0 }, urgent: task.priorityRank >= 3)
        }
        facts.jobs = tasks.map(job)
        // "Quiet" needs the whole picture: skip it until Moxie's own entries for these weeks are here.
        if facts.recent > 0, !live || cache.hasFetched(Self.fortnight(now)) {
            var seen = Set(byClient.keys)
            for task in tasks {
                guard let client = task.clientRef?.name, !seen.contains(client),
                      let created = task.created.flatMap(MoxieMCP.parseDate), created < from else { continue }
                seen.insert(client)
                facts.quiet.append(job(task))
            }
        }

        let waiting = history.pending.filter { !$0.stopUnconfirmed }
        facts.unsent = waiting.count
        facts.unsentHours = waiting.reduce(0) { $0 + $1.duration }
        facts.oldestUnsent = waiting.map(\.end).min()
        facts.maintenance = reports.reminders(at: now, onlyDue: true).map { $0.plan.client.name == $0.project.name ? $0.project.name : "\($0.project.name) (\($0.plan.client.name))" }

        if let month = calendar.dateInterval(of: .month, for: now), live, cache.hasFetched(month) {
            var open: [String: TimeInterval] = [:]
            for entry in cache.entries(for: month) where entry.end != nil && entry.isBillable && !entry.isInvoiced && (entry.start ?? .distantPast) >= month.start {
                if let name = entry.clientName { open[name, default: 0] += entry.duration }
            }
            facts.unbilled = open.map { ($0.key, $0.value) }.sorted { ($0.1, $1.0) > ($1.1, $0.0) }
        }
        return facts
    }

    /// Whole days, so the range (and what's cached for it) stays the same all day.
    static func fortnight(_ now: Date) -> DateInterval {
        let calendar = Calendar.current, today = calendar.startOfDay(for: now)
        let start = calendar.date(byAdding: .day, value: -13, to: today) ?? today.addingTimeInterval(-13 * 86_400)
        return DateInterval(start: start, end: calendar.date(byAdding: .day, value: 1, to: today) ?? today.addingTimeInterval(86_400))
    }

    /// Asks Moxie for the entries the facts need, when it's connected.
    @MainActor static func refresh(now: Date) async {
        await MoxieEntriesCache.shared.refresh(fortnight(now))
        if let month = Calendar.current.dateInterval(of: .month, for: now) { await MoxieEntriesCache.shared.refresh(month) }
    }
}
