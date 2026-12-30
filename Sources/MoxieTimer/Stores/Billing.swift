import Foundation

struct HourlyRate: Codable, Hashable {
    var amount: Decimal
    var currency: String
    func cost(_ seconds: TimeInterval) -> Decimal { amount * Decimal(seconds) / 3600 }
}

struct RateBook: Codable, Equatable {
    var prices: [String: HourlyRate] = [:]
    func rate(for draft: EntryDraft) -> HourlyRate? {
        guard let client = draft.client else { return nil }
        return draft.project.flatMap { prices["project:\(client.id):\($0.id)"] } ?? prices["client:\(client.id)"]
    }

    func estimate(_ entries: [LoggedEntry]) -> String {
        var totals: [String: Decimal] = [:]
        var missing = false
        for entry in entries where entry.isBillable {
            guard let price = rate(for: entry.draft) else { missing = true; continue }
            totals[price.currency, default: 0] += price.cost(entry.duration)
        }
        var values = totals.keys.sorted().map { totals[$0]!.formatted(.currency(code: $0)) }
        if missing { values.append("Rate missing") }
        return values.isEmpty ? "No billable time" : values.joined(separator: " + ")
    }
}

struct AllocationSource: Codable, Hashable {
    let group: UUID
    // Keep an immutable copy to undo a split before sending. Never upload this metadata.
    let originals: [LoggedEntry]
}

extension LoggedEntry {
    var interval: DateInterval { DateInterval(start: start, end: max(start, end)) }
    /// Held time stays yours to change until it is sent. Only a stop Moxie hasn't confirmed is locked (see Compare timers).
    var editable: Bool { isPending && !stopUnconfirmed }
    /// "13h 34m paused", so a long entry with fewer hours makes sense. Nil under a minute.
    var pauseNote: String? { (paused ?? 0) >= 60 ? DurationFormat.short(paused ?? 0) + " paused" : nil }
    var stopUnconfirmed: Bool { isPending && mirrorStop != nil }
    /// An earlier send never got a clear answer, so Moxie may hold a copy. Sending needs a check or an explicit OK.
    var maybeSent: Bool { isPending && needsVerification == true && mirrorStop == nil }
    func piece(from start: Date, to end: Date) -> LoggedEntry {
        var part = self
        part.start = start
        part.end = end
        part.id = UUID().uuidString
        return part
    }

    /// The part inside `window`, with its share of the pauses. Nil when there is none.
    func clipped(to window: DateInterval) -> LoggedEntry? {
        guard let span = interval.intersection(with: window), span.duration > 0 else { return nil }
        var part = self
        part.start = span.start
        part.end = span.end
        part.paused = paused.map { $0 * span.duration / interval.duration }
        return part
    }

    /// Take the ID, billable setting and pauses from Moxie's saved copy of this entry.
    mutating func link(to saved: MoxieRemoteEntry) {
        moxieId = saved.id
        moxieBillable = saved.billable
        paused = saved.paused
        pending = nil
    }
}

extension Date {
    var wholeSecond: Date { Date(timeIntervalSince1970: timeIntervalSince1970.rounded(.down)) }
}

enum Billing {
    static func union(_ spans: [DateInterval]) -> [DateInterval] {
        var result: [DateInterval] = []
        for span in spans.sorted(by: { $0.start < $1.start }) where span.duration > 0 {
            if let last = result.last, last.end >= span.start {
                result[result.count - 1] = DateInterval(start: last.start, end: max(last.end, span.end))
            } else { result.append(span) }
        }
        return result
    }

    static func subtract(_ cut: DateInterval, from span: DateInterval) -> [DateInterval] {
        guard cut.start < span.end && span.start < cut.end else { return [span] }
        var result: [DateInterval] = []
        if cut.start > span.start { result.append(DateInterval(start: span.start, end: cut.start)) }
        if cut.end < span.end { result.append(DateInterval(start: cut.end, end: span.end)) }
        return result
    }

    static func tracked(_ entries: [LoggedEntry], in window: DateInterval? = nil) -> TimeInterval {
        worked(entries, in: window).reduce(0) { $0 + $1.seconds }
    }

    /// `seconds` of work somewhere inside `span`.
    struct Worked {
        let span: DateInterval
        let seconds: TimeInterval
    }

    /// What counts toward totals: shared time once, pauses not at all. Moxie says how long an entry was
    /// paused but not when, so inside a paused entry:
    /// - held time for the same client is taken to be the same work, as in the check before sending;
    /// - any other time fills the pauses first, because pausing one job to do another is the usual reason;
    /// - what remains is spread evenly over the free part. Each day is worked out alone, so days add up to weeks.
    static func worked(_ entries: [LoggedEntry], in window: DateInterval? = nil) -> [Worked] {
        let rows = window.map { window in entries.compactMap { $0.clipped(to: window) } } ?? entries
        let solid = rows.filter { !$0.hasPauses }
        let filled = union(solid.map(\.interval))
        var result = filled.map { Worked(span: $0, seconds: $0.duration) }
        var days: [Date: [LoggedEntry]] = [:]
        for row in rows where row.hasPauses {
            var cursor = row.start
            while cursor < row.end, let day = Calendar.current.dateInterval(of: .day, for: cursor) {
                if let part = row.clipped(to: day) { days[day.start, default: []].append(part) }
                cursor = day.end
            }
        }
        for parts in days.values {
            let edges = Set(parts.flatMap { [$0.start, $0.end] }).sorted()
            var free = zip(edges, edges.dropFirst()).map { DateInterval(start: $0, end: $1) }
            for cut in filled where cut.end > edges[0] && cut.start < edges[edges.count - 1] {
                free = free.flatMap { subtract(cut, from: $0) }
            }
            var used = [TimeInterval](repeating: 0, count: free.count)
            // The shortest entry has the least room, so it goes first.
            for part in parts.sorted(by: { ($0.interval.duration, $0.id) < ($1.interval.duration, $1.id) }) {
                let copies = solid.filter { $0.isPending && $0.draft.client != nil && $0.draft.client?.id == part.draft.client?.id }
                let same = union(copies.compactMap { $0.interval.intersection(with: part.interval) }).reduce(0) { $0 + $1.duration }
                let cells = free.indices.filter { free[$0].start < part.end && part.start < free[$0].end }
                let room = cells.reduce(0) { $0 + free[$1].duration - used[$1] }
                guard room > 0 else { continue }
                let share = min(1, max(0, part.duration - same) / room)
                for cell in cells { used[cell] += (free[cell].duration - used[cell]) * share }
            }
            result += free.indices.filter { used[$0] > 0 }.map { Worked(span: free[$0], seconds: used[$0]) }
        }
        return result
    }

    /// Work per calendar day or hour, keyed by its start.
    static func worked(_ entries: [LoggedEntry], by unit: Calendar.Component) -> [Date: TimeInterval] {
        var totals: [Date: TimeInterval] = [:]
        for item in worked(entries) {
            var cursor = item.span.start
            while cursor < item.span.end, let slot = Calendar.current.dateInterval(of: unit, for: cursor) {
                let end = min(slot.end, item.span.end)
                totals[slot.start, default: 0] += item.seconds * end.timeIntervalSince(cursor) / item.span.duration
                cursor = end
            }
        }
        return totals
    }

    struct Conflict: Identifiable {
        var span: DateInterval
        var entries: [LoggedEntry]
        var id: String { "\(span.start)-\(span.end)-" + entries.map(\.id).joined(separator: "|") }
        var locked: Bool { entries.contains { !$0.editable } }
        var seconds: Int { Int(span.duration) }
        private var pairs: [(LoggedEntry, LoggedEntry)] {
            entries.indices.flatMap { i in entries[(i + 1)...].map { (entries[i], $0) } }
        }
        /// Time already in Moxie twice is done. Anything held needs a decision for each entry it shares time with.
        var needsReview: Bool {
            pairs.contains { ($0.isPending || $1.isPending) && !Billing.approved($0, $1, over: span) }
        }
        /// Entries billed in full here even though they share this time.
        var billedInFull: Set<String> {
            Set(pairs.filter { Billing.approved($0, $1, over: span) }.flatMap { [$0.id, $1.id] })
        }

        /// Partition the shared interval in a deterministic order. Remaining
        /// seconds stay on the Mac as non-billable time. Never modify a sent row.
        func resolve(_ secondsByID: [String: Int]) -> [LoggedEntry]? {
            let editable = entries.filter(\.editable)
            guard !editable.isEmpty, secondsByID.values.allSatisfy({ (0...seconds).contains($0) }),
                  secondsByID.values.reduce(0,+) <= (locked ? 0 : seconds) else { return nil }
            let source = AllocationSource(group: UUID(), originals: editable)
            var cursor = span.start
            var result: [LoggedEntry] = []
            for entry in editable {
                let count = secondsByID[entry.id, default: 0]
                var spans = Billing.subtract(span, from: entry.interval)
                if count > 0 {
                    let end = cursor.addingTimeInterval(Double(count))
                    spans.append(DateInterval(start: cursor, end: end))
                    cursor = end
                }
                for range in Billing.union(spans) {
                    var item = entry.piece(from: range.start, to: range.end)
                    item.allocation = source
                    item.sendError = nil
                    result.append(item)
                }
            }
            if cursor < span.end && !locked {
                result.append(LoggedEntry(id: UUID().uuidString, start: cursor, end: span.end,
                                          draft: EntryDraft(notes: "Unbilled overlap", billable: false),
                                          allocation: source, localOnly: true))
            }
            return result
        }
    }

    /// True when you chose to bill both entries in full for all of `span`.
    static func approved(_ a: LoggedEntry, _ b: LoggedEntry, over span: DateInterval) -> Bool {
        union((a.billedWith?[b.id] ?? []) + (b.billedWith?[a.id] ?? [])).contains { $0.start <= span.start && $0.end >= span.end }
    }

    /// Billable time shared with `other` that you haven't agreed to bill twice.
    static func clash(_ entry: LoggedEntry, _ other: LoggedEntry) -> Bool {
        guard entry.id != other.id, entry.isBillable, other.isBillable,
              let span = entry.interval.intersection(with: other.interval), span.duration > 0 else { return false }
        return !approved(entry, other, over: span)
    }

    /// Billable time, counting shared time once unless you chose to bill it in full on each entry.
    static func billable(_ entries: [LoggedEntry], in window: DateInterval) -> TimeInterval {
        let rows = entries.filter(\.isBillable).compactMap { $0.clipped(to: window) }
        let extra = shared(rows.filter { !$0.hasPauses }).reduce(0) { $0 + $1.span.duration * Double(max(0, $1.billedInFull.count - 1)) }
        return tracked(rows) + extra
    }

    /// Shared billable time that still needs a decision.
    static func conflicts(_ input: [LoggedEntry]) -> [Conflict] { shared(input).filter(\.needsReview) }

    /// The active set changes only at a start or end. Half-open intervals mean
    /// adjacent entries are safe and triple overlaps are resolved exactly once.
    static func shared(_ input: [LoggedEntry]) -> [Conflict] {
        let entries = input.filter { $0.isBillable && $0.duration > 0 }
        let starts = Dictionary(grouping: entries, by: \.start)
        let ends = Dictionary(grouping: entries, by: \.end)
        var active: [String: LoggedEntry] = [:]
        let edges = Set(starts.keys).union(ends.keys).sorted()
        var conflicts: [Conflict] = []
        for (start, end) in zip(edges, edges.dropFirst()) {
            for item in ends[start] ?? [] { active[item.id] = nil }
            for item in starts[start] ?? [] { active[item.id] = item }
            if active.count > 1 {
                let ordered = active.values.sorted { ($0.start, $0.id) < ($1.start, $1.id) }
                conflicts.append(Conflict(span: DateInterval(start: start, end: end), entries: ordered))
            }
        }
        return conflicts
    }
}

extension Billing {
    static func originals(_ items: [LoggedEntry]) -> [LoggedEntry] {
        var result: [String: LoggedEntry] = [:]
        for entry in items {
            if let source = entry.allocation {
                for row in source.originals { result[row.id] = row }
            } else { result[entry.id] = entry }
        }
        return Array(result.values)
    }
}

/// Single source of truth for reconciling local history, Moxie-only remote entries, and open timers
/// across any date window so Timers, Today, History, WeekChart and Insights always agree.
@MainActor
enum ReconciledTime {
    struct Entry: Identifiable {
        let entry: LoggedEntry
        let fromMoxie: Bool
        let isOpen: Bool
        var id: String { entry.id }
    }

    static func entries(
        in interval: DateInterval,
        history: HistoryStore,
        timer: TimerStore? = nil,
        now: Date = .now,
        includeOpen: Bool = true,
        includeRemote: Bool = true,
        liveActive: Bool? = nil
    ) -> [Entry] {
        let isLive = liveActive ?? (timer?.live?.isActive ?? AppModel.shared.live.isActive)
        let local = history.entries(in: interval)
        var rows = local.map { Entry(entry: $0, fromMoxie: false, isOpen: false) }
        if includeRemote && isLive {
            let known = Set(history.entries.compactMap(\.moxieId))
            let remote = MoxieEntriesCache.shared.reconciled(in: interval, knownMoxieIds: known)
            rows += remote.map { Entry(entry: $0, fromMoxie: true, isOpen: false) }
        }
        if includeOpen, let timer {
            let open = timer.openEntries(at: now).filter { $0.start < interval.end && $0.end > interval.start }
            rows += open.map { Entry(entry: $0, fromMoxie: false, isOpen: true) }
        }
        return rows.sorted { $0.entry.start > $1.entry.start }
    }

    static func tracked(
        in interval: DateInterval,
        history: HistoryStore,
        timer: TimerStore? = nil,
        now: Date = .now,
        includeOpen: Bool = true,
        includeRemote: Bool = true,
        liveActive: Bool? = nil
    ) -> TimeInterval {
        let items = entries(
            in: interval, history: history, timer: timer, now: now,
            includeOpen: includeOpen, includeRemote: includeRemote, liveActive: liveActive
        ).map(\.entry)
        return Billing.tracked(items, in: interval)
    }
}
