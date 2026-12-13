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
    var editable: Bool { isPending && needsVerification != true }
    func piece(from start: Date, to end: Date) -> LoggedEntry {
        var part = self
        part.start = start
        part.end = end
        part.id = UUID().uuidString
        return part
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
        let spans = entries.map(\.interval)
        return union(window.map { w in spans.compactMap { $0.intersection(with: w) } } ?? spans)
            .reduce(0) { $0 + $1.duration }
    }

    struct Conflict: Identifiable {
        var span: DateInterval
        var entries: [LoggedEntry]
        var id: String { "\(span.start)-\(span.end)-" + entries.map(\.id).joined(separator: "|") }
        var locked: Bool { entries.contains { !$0.editable } }
        var seconds: Int { Int(span.duration) }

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

    /// The active set changes only at a start or end. Half-open intervals mean
    /// adjacent entries are safe and triple overlaps are resolved exactly once.
    static func conflicts(_ input: [LoggedEntry]) -> [Conflict] {
        let entries = input.filter { $0.isBillable && $0.duration > 0 }
        let starts = Dictionary(grouping: entries, by: \.start)
        let ends = Dictionary(grouping: entries, by: \.end)
        var active: [String: LoggedEntry] = [:]
        let edges = Set(starts.keys).union(ends.keys).sorted()
        var conflicts: [Conflict] = []
        for (start, end) in zip(edges, edges.dropFirst()) {
            for item in ends[start] ?? [] { active[item.id] = nil }
            for item in starts[start] ?? [] { active[item.id] = item }
            if active.count > 1, active.values.contains(where: \.isPending) {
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
