import Foundation
import Observation

/// Entries this widget has logged. The Moxie Public API cannot list time entries,
/// so "Recent" is a local record of what was pushed from here.
@MainActor @Observable
final class HistoryStore {
    struct DayGroup: Identifiable {
        let day: Date
        let entries: [LoggedEntry]
        var id: Date { day }
        var total: TimeInterval { Billing.tracked(entries) }
    }

    private(set) var entries: [LoggedEntry] = []

    @ObservationIgnored private let fileURL: URL = {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appending(path: "MoxieTimer", directoryHint: .isDirectory)
        try? FileManager.default.createDirectory(at: base, withIntermediateDirectories: true)
        return base.appending(path: "history.json")
    }()

    init() {
        guard FileManager.default.fileExists(atPath: fileURL.path) else { return }
        do { entries = try JSONDecoder().decode([LoggedEntry].self, from: Data(contentsOf: fileURL)) }
        catch { loadFailed = true; storageError = "History could not be read. The original file is untouched. " + error.localizedDescription }
    }

    private var loadFailed = false
    var storageError: String?
    func add(_ entry: LoggedEntry) { _ = replace([], with: [entry]) }

    /// Commit all parts of a split together. Never evict unsent time.
    @discardableResult
    func replace(_ old: [LoggedEntry], with new: [LoggedEntry]) -> Bool {
        guard !loadFailed, old.allSatisfy({ entries.contains($0) }) else { return false }
        let removing = Set(old.map(\.id))
        let existing = Set(entries.map(\.id)).subtracting(removing)
        guard existing.isDisjoint(with: new.map(\.id)), Set(new.map(\.id)).count == new.count else { return false }
        let previous = entries
        entries = (entries.filter { !removing.contains($0.id) } + new).sorted { $0.start > $1.start }
        if !persist() { entries = previous; return false }
        return true
    }

    func applyAllocation(old: [LoggedEntry], parts: [LoggedEntry]) -> Bool {
        guard old.allSatisfy(\.editable), !old.isEmpty else { return false }
        let groups = Set(old.compactMap { $0.allocation?.group })
        let siblings = entries.filter { item in
            guard let group = item.allocation?.group else { return false }
            return groups.contains(group) && !old.contains(item)
        }
        let source = AllocationSource(group: UUID(), originals: Billing.originals(old + siblings))
        var result = parts + siblings
        if result.isEmpty, let item = old.first {
            var excluded = item
            excluded.pending = nil
            excluded.localOnly = true
            excluded.draft.isBillable = false
            result = [excluded]
        }
        for index in result.indices { result[index].allocation = source }
        return replace(old + siblings, with: result)
    }

    /// Keep every entry at full length and remember that this shared time is billed on each of them.
    func billInFull(_ conflict: Billing.Conflict) -> Bool {
        let old = conflict.entries.filter(\.editable)
        guard !old.isEmpty else { return false }
        return replace(old, with: old.map { row in
            var agreed = row.billedWith ?? [:]
            for other in conflict.entries where other.id != row.id {
                agreed[other.id] = Billing.union(agreed[other.id, default: []] + [conflict.span])
            }
            var copy = row
            copy.billedWith = agreed
            copy.sendError = nil
            return copy
        })
    }

    /// Ask about this entry's shared time again.
    func undoBillInFull(_ entry: LoggedEntry) {
        let old = entries.filter { $0.id == entry.id ? $0.billedWith != nil : $0.billedWith?[entry.id] != nil }
        replace(old, with: old.map { row in
            var copy = row
            copy.billedWith?[entry.id] = nil
            if row.id == entry.id || copy.billedWith?.isEmpty == true { copy.billedWith = nil }
            return copy
        })
    }

    func canUndoAllocation(_ group: UUID) -> Bool {
        let rows = entries.filter { $0.allocation?.group == group }
        return !rows.isEmpty && rows.allSatisfy { $0.editable || $0.localOnly == true }
    }

    func undoAllocation(_ group: UUID) {
        let rows = entries.filter { $0.allocation?.group == group }
        guard canUndoAllocation(group), let originals = rows.first?.allocation?.originals else { return }
        replace(rows, with: originals)
    }

    /// Restore the exact removed spans as additional held time. Recalculate
    /// overlaps in Review rather than changing the duration of a neighbouring job.
    func restoreIdle(_ entry: LoggedEntry) {
        guard entry.editable, entry.allocation == nil, let removed = entry.excludedIdle else { return }
        var original = entry
        original.excludedIdle = nil
        let restored = removed.compactMap { span -> LoggedEntry? in
            guard span.start.wholeSecond < span.end.wholeSecond else { return nil }
            return original.piece(from: span.start.wholeSecond, to: span.end.wholeSecond)
        }
        replace([entry], with: [original] + restored)
    }

    func verify(_ item: LoggedEntry, sent: Bool) {
        guard item.needsVerification == true, sent || item.mirrorStop?.savedID == nil, entries.contains(item) else { return }
        var copy = item
        copy.needsVerification = nil
        copy.mirrorStop = nil
        copy.sendError = nil
        if sent { copy.pending = nil }
        update(copy)
    }

    func update(_ entry: LoggedEntry) {
        guard let old = entries.first(where: { $0.id == entry.id }) else { return }
        replace([old], with: [entry])
    }

    /// Entries held for review, oldest first.
    var pending: [LoggedEntry] {
        entries.filter(\.isPending).sorted { $0.start < $1.start }
    }

    func remove(_ entry: LoggedEntry) {
        guard entry.mirrorStop == nil else { return }
        replace([entry], with: [])
    }

    /// Held time you know is in Moxie already. Keeps the record, never sends it.
    func markSent(_ entry: LoggedEntry) {
        guard entry.editable else { return }
        var copy = entry
        copy.pending = nil
        copy.needsVerification = nil
        copy.sendError = nil
        update(copy)
    }

    /// Undo for `markSent`. A row with a Moxie ID really was saved and can't come back.
    func holdAgain(_ entry: LoggedEntry) {
        guard !entry.isPending, entry.moxieId == nil, entry.localOnly != true else { return }
        var copy = entry
        copy.pending = true
        copy.needsVerification = true
        update(copy)
    }

    func total(today now: Date) -> TimeInterval {
        Billing.tracked(entries, in: Calendar.current.dateInterval(of: .day, for: now))
    }

    func total(week now: Date) -> TimeInterval {
        guard let week = Calendar.current.dateInterval(of: .weekOfYear, for: now) else { return 0 }
        return Billing.tracked(entries, in: week)
    }

    func entries(in interval: DateInterval) -> [LoggedEntry] {
        entries.filter { $0.start < interval.end && $0.end > interval.start }
    }

    func total(in interval: DateInterval) -> TimeInterval {
        Billing.tracked(entries, in: interval)
    }

    /// Day groups for entries that started inside `interval`, newest day first.
    func groupedByDay(in interval: DateInterval) -> [DayGroup] {
        let calendar = Calendar.current
        let grouped = Dictionary(grouping: entries(in: interval)) { calendar.startOfDay(for: $0.start) }
        return grouped.keys.sorted(by: >).map { DayGroup(day: $0, entries: grouped[$0]!.sorted { $0.start > $1.start }) }
    }

    var groupedByDay: [DayGroup] {
        let calendar = Calendar.current
        let grouped = Dictionary(grouping: entries) { calendar.startOfDay(for: $0.start) }
        return grouped.keys.sorted(by: >).map { DayGroup(day: $0, entries: grouped[$0]!.sorted { $0.start > $1.start }) }
    }

    // MARK: Backups

    /// One copy per day of history.json (taken before the first change of the day), newest first.
    struct Backup: Identifiable, Hashable {
        let url: URL
        let day: Date
        let count: Int
        var id: URL { url }
    }

    private static let keptBackups = 14

    var backupFolder: URL {
        fileURL.deletingLastPathComponent().appending(path: "Backups", directoryHint: .isDirectory)
    }

    var backups: [Backup] {
        let files = (try? FileManager.default.contentsOfDirectory(at: backupFolder, includingPropertiesForKeys: nil)) ?? []
        return files.filter { $0.lastPathComponent.hasPrefix("history-") && $0.pathExtension == "json" }
            .compactMap { url in
                let stamp = url.deletingPathExtension().lastPathComponent.replacingOccurrences(of: "history-", with: "")
                guard let day = MoxieTask.dayFormatter.date(from: stamp) else { return nil }
                let count = (try? JSONDecoder().decode([LoggedEntry].self, from: Data(contentsOf: url)))?.count ?? 0
                return Backup(url: url, day: day, count: count)
            }
            .sorted { $0.day > $1.day }
    }

    /// Merges a backup back in: entries missing now are restored, existing ones are kept as they are.
    @discardableResult
    func restore(_ backup: Backup) -> Int {
        guard let saved = try? JSONDecoder().decode([LoggedEntry].self, from: Data(contentsOf: backup.url)) else { return 0 }
        let known = Set((entries + Billing.originals(entries)).map(\.id))
        let missing = saved.filter { !known.contains($0.id) }
        guard !missing.isEmpty else { return 0 }
        return replace([], with: missing) ? missing.count : 0
    }

    private func backUpIfNeeded() {
        let fileManager = FileManager.default
        guard fileManager.fileExists(atPath: fileURL.path),
              let data = try? Data(contentsOf: fileURL), data.count > 2 else { return }
        try? fileManager.createDirectory(at: backupFolder, withIntermediateDirectories: true)
        let today = backupFolder.appending(path: "history-\(MoxieTask.dayFormatter.string(from: .now)).json")
        guard !fileManager.fileExists(atPath: today.path) else { return }
        try? data.write(to: today, options: .atomic)
        for old in backups.dropFirst(Self.keptBackups) {
            try? fileManager.removeItem(at: old.url)
        }
    }

    @discardableResult private func persist() -> Bool {
        backUpIfNeeded()
        do {
            try JSONEncoder().encode(entries).write(to: fileURL, options: .atomic)
            storageError = nil
            return true
        } catch {
            storageError = error.localizedDescription
            return false
        }
    }
}
