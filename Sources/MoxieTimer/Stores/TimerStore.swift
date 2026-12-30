import AppKit
import Foundation
import Observation

enum LogError: LocalizedError {
    case notConfigured, missingClientOrProject, invalidRange, conflict, verification, changed
    case possibleCopy(String)
    var errorDescription: String? {
        switch self {
        case .notConfigured: return "Add your Moxie API key and email in Settings."
        case .missingClientOrProject: return "Pick a client first (project and ticket are optional)."
        case .invalidRange: return "Use at least one second ending no later than now."
        case .conflict: return "Resolve overlapping billable time in Review first."
        case .verification: return "Moxie may already have this time. Check it in Today before sending."
        case .possibleCopy(let detail): return detail + " Check before sending a second entry."
        case .changed: return "This entry has changed. Check the latest copy."
        }
    }
}

struct WorkClock: Codable, Identifiable, Equatable {
    var id = UUID()
    var draft: EntryDraft
    var session: TimerSession
    var syncAccount: String?
    var pendingRunning: Bool?
    var adjusted: Bool?
    var originalDraft: EntryDraft?
    struct Assignment: Codable, Equatable {
        let until: Date
        let draft: EntryDraft
    }
    var priorAssignments: [Assignment]?
    var title: String { draft.title }
    var isUntitled: Bool { draft.isUntitled }

    /// Flags a continuously running clock that crossed midnight or has been running longer than `threshold`.
    func isLongRunning(at now: Date, threshold: TimeInterval = 4 * 3600) -> Bool {
        guard let since = session.runningSince else { return false }
        if !Calendar.current.isDate(since, inSameDayAs: now) { return true }
        return now.timeIntervalSince(since) >= threshold
    }

    func entries(at now: Date) -> [LoggedEntry] {
        let intervals = session.intervals(at: now)
        // Flooring the two timestamps independently can add a billable second.
        // Share fractional seconds across spans and never extend a span into a pause.
        let whole = intervals.reduce(0.0) { $0 + $1.duration.rounded(.down) }
        var extra = max(0, session.elapsed(at: now).rounded(.down) - whole)
        let spans = intervals.map { interval in
            let start = interval.start.wholeSecond
            var duration = interval.duration.rounded(.down)
            if extra >= 1, interval.end.wholeSecond.timeIntervalSince(start) > duration {
                duration += 1
                extra -= 1
            }
            return DateInterval(start: start, duration: duration)
        }
        var rows: [LoggedEntry] = []
        func append(_ start: Date, _ end: Date, _ destination: EntryDraft) {
            guard start < end else { return }
            rows.append(LoggedEntry(id: "\(id.uuidString)-\(rows.count)", start: start, end: end, draft: destination,
                                    pending: true, excludedIdle: rows.isEmpty ? session.excludedIdle : nil))
        }
        // Split each actual interval, never the gap between a pause and resume.
        for span in Billing.union(spans) {
            var start = span.start
            for change in priorAssignments ?? [] where change.until > start {
                append(start, min(span.end, change.until), change.draft)
                start = min(span.end, change.until)
                if start == span.end { break }
            }
            append(start, span.end, draft)
        }
        return rows
    }
}

enum StartChoice: String, Codable, CaseIterable {
    case ask = "Ask each time", replace = "Switch", parallel = "Run both", pauseAll = "Pause all others"
}

@MainActor @Observable
final class TimerStore {
    private struct Persisted: Codable {
        var draft: EntryDraft
        var session: TimerSession?
        var clocks: [WorkClock]?
        var selected: UUID?
        var mirrored: UUID?
        var saved: [EntryDraft]?
    }

    private(set) var clocks: [WorkClock] = []
    private(set) var selectedID: UUID?
    private(set) var mirrorID: UUID?
    private(set) var saved: [EntryDraft] = []
    private var seed = EntryDraft()
    private var assignmentUndo: (original: WorkClock, revised: WorkClock)?
    var canUndoAssignment: Bool {
        guard let change = assignmentUndo else { return false }
        return clock(change.revised.id) == change.revised
    }
    @discardableResult
    func reassign(_ id: UUID, from original: EntryDraft, to draft: EntryDraft, splitAt: Date? = nil) -> Bool {
        guard !isSaving, let i = clocks.firstIndex(where: { $0.id == id }), clocks[i].draft == original,
              !draft.needsAssignmentReview else { return false }
        let prior = clocks[i]
        if let splitAt {
            var changes = prior.priorAssignments ?? []
            guard prior.session.isRunning, !prior.entries(at: splitAt).isEmpty,
                  changes.last.map({ $0.until < splitAt.wholeSecond }) ?? true else { return false }
            changes.append(.init(until: splitAt.wholeSecond, draft: prior.draft))
            clocks[i].priorAssignments = changes
        } else {
            clocks[i].priorAssignments = nil
        }
        clocks[i].draft = draft
        assignmentUndo = (prior, clocks[i])
        changed()
        notice = splitAt == nil ? "Updated the whole timer." : "Earlier work kept separately in Today."
        return true
    }

    func undoAssignment() {
        guard !isSaving, canUndoAssignment, let change = assignmentUndo,
              let i = clocks.firstIndex(where: { $0.id == change.original.id }) else { return }
        clocks[i] = change.original
        assignmentUndo = nil
        changed()
        notice = "Restored the original assignment."
    }

    private var undo: [WorkClock]?
    private var undoSelection: UUID?
    private var undoIdle = false
    var canUndo: Bool { undo != nil }
    var running: [WorkClock] { clocks.filter { $0.session.isRunning } }
    var working: WorkClock? { running.first { $0.draft.background != true } }
    var selected: WorkClock? { clock(selectedID) }
    var session: TimerSession? { selected?.session }
    var draft: EntryDraft {
        get { selected?.draft ?? seed }
        set {
            guard !isSaving else { return }
            if let index = clocks.firstIndex(where: { $0.id == selectedID }) {
                clocks[index].draft = newValue
            } else { seed = newValue }
            changed()
        }
    }

    func updateDraft(_ id: UUID, _ update: (inout EntryDraft) -> Void) {
        guard !isSaving, let index = clocks.firstIndex(where: { $0.id == id }) else { return }
        update(&clocks[index].draft)
        changed()
    }
    private(set) var isSaving = false
    private(set) var stoppingID: UUID?
    private(set) var stoppedAt: Date?
    private(set) var lastStopMessage: String?
    func dismissStopMessage() { lastStopMessage = nil }
    private var lastClick = Date.distantPast

    /// Capture the target before scheduling any async work. Debounce only UI clicks,
    /// so a second click cannot stop the newly selected clock.
    func requestStop(_ id: UUID) {
        let now = Date.now
        guard clock(id) != nil, !isSaving, now.timeIntervalSince(lastClick) > NSEvent.doubleClickInterval else { return }
        lastClick = now
        Task { await stopAndSave(id, at: now) }
    }

    private(set) var isSending = false
    private(set) var inFlight = Set<String>()
    @ObservationIgnored private var isSettling = false
    @ObservationIgnored private var attempts: [String: Date] = [:]
    var lastError: String?
    var notice: String?
    @ObservationIgnored let settings: AppSettings
    @ObservationIgnored let history: HistoryStore
    @ObservationIgnored private let storageKey = "timerState"
    @ObservationIgnored var live: MoxieLiveTimer?
    @ObservationIgnored var onChange: (() -> Void)?

    init(settings: AppSettings, history: HistoryStore) {
        self.settings = settings
        self.history = history
        if let data = UserDefaults.standard.data(forKey: storageKey),
           let state = try? JSONDecoder().decode(Persisted.self, from: data) {
            seed = state.draft
            saved = state.saved ?? []
            if let clocks = state.clocks {
                // The ledger is written before the clock is removed. Recover
                // cleanly if the app quit between these two durable writes.
                let savedIDs = Set(history.entries.map(\.id))
                self.clocks = clocks.filter { !savedIDs.contains($0.id.uuidString + "-0") }
                selectedID = self.clocks.first(where: { $0.id == state.selected })?.id ?? self.clocks.first?.id
                mirrorID = self.clocks.first(where: { $0.id == state.mirrored })?.id
                if self.clocks.count != clocks.count { persist() }
            } else if let session = state.session {
                let restored = WorkClock(draft: seed, session: session)
                clocks = [restored]
                selectedID = restored.id
                if UserDefaults.standard.bool(forKey: "mcpRemoteActive") { mirrorID = restored.id }
                persist()
            }
        }
    }

    func clock(_ id: UUID?) -> WorkClock? { clocks.first { $0.id == id } }
    func select(_ id: UUID) {
        guard clock(id) != nil, selectedID != id else { return }
        selectedID = id
        changed()
    }

    func saveForLater(_ draft: EntryDraft) {
        if !saved.contains(draft) { saved.insert(draft, at: 0) }
        persist()
    }

    func removeSaved(_ draft: EntryDraft) {
        saved.removeAll { $0 == draft }
        persist()
    }

    func start() {
        guard selected == nil else { return }
        begin(draft, choice: .parallel)
    }

    func begin(_ draft: EntryDraft, choice: StartChoice, since: Date = .now, resume id: UUID? = nil, now: Date = .now) {
        guard !isSaving, id == nil || clock(id) != nil else { return }
        lastStopMessage = nil
        notice = nil
        let previous = clocks
        let priorID = selectedID
        let current = switchTarget
        if choice != .parallel {
            for item in running where item.id != id && (choice == .pauseAll || item.id == current?.id) {
                setRunning(false, id: item.id, at: now)
            }
        }
        let first = previous.isEmpty
        if let id {
            selectedID = id
            setRunning(true, id: id, at: now)
        } else {
            var item = WorkClock(draft: draft, session: TimerSession(runningSince: min(since, now)))
            if now.timeIntervalSince(since) > 2 { item.adjusted = true }
            clocks.append(item)
            selectedID = item.id
            saved.removeAll { $0 == draft }
            if live?.enabled == true, !item.draft.needsAssignmentReview, mirrorID == nil, !previous.contains(where: { $0.session.isRunning }), item.draft.client != nil { mirror(item.id) }
        }
        lastError = nil
        changed()
        if !first {
            undo = previous
            undoSelection = priorID
            notice = "Now timing \(draft.title). \(running.count) running."
        }
    }

    func undoSwitch(at now: Date = .now) {
        guard let undo, !isSaving else { return }
        if let id = mirrorID, let prior = undo.first(where: { $0.id == id }),
           prior.session.isRunning != clock(id)?.session.isRunning {
            if let i = clocks.firstIndex(where: { $0.id == id }) { clocks[i].pendingRunning = prior.session.isRunning }
            if prior.session.isRunning { live?.resumed() } else { live?.paused() }
        }
        // Undo is itself a switch. Never charge the time spent on the new
        // task to the old one, and never lose time on a resumed task.
        if undoIdle {
            clocks = undo
        } else {
            for i in clocks.indices {
                let prior = undo.first { $0.id == clocks[i].id }
                if prior?.session.isRunning == true { clocks[i].session.resume(at: now) }
                else { clocks[i].session.pause(at: now) }
            }
        }
        selectedID = undoSelection
        notice = nil
        changed()
    }

    func toggle() {
        guard let session else { return start() }
        if session.isRunning { pause() } else { resume() }
    }

    func pause(mirror: Bool = true) { if let selectedID { setRunning(false, id: selectedID, mirror: mirror) } }
    func resume(mirror: Bool = true) { if let selectedID { setRunning(true, id: selectedID, mirror: mirror) } }
    func pauseAll() { for item in running { setRunning(false, id: item.id) } }

    func setRunning(_ running: Bool, id: UUID, at now: Date = .now, mirror: Bool = true) {
        guard !isSaving, let i = clocks.firstIndex(where: { $0.id == id }),
              clocks[i].session.isRunning != running else { return }
        if running { clocks[i].session.resume(at: now) } else { clocks[i].session.pause(at: now) }
        if mirror, id == mirrorID {
            clocks[i].pendingRunning = running
            if running { live?.resumed() } else { live?.paused() }
        }
        changed()
    }

    func confirmRunning(_ running: Bool, id: UUID) {
        guard let i = clocks.firstIndex(where: { $0.id == id }), clocks[i].pendingRunning == running else { return }
        clocks[i].pendingRunning = nil
        persist()
    }

    func mirror(_ id: UUID) {
        guard let live, live.isActive, mirrorID == nil, !live.remoteActive, live.pendingRemote == nil,
              let item = clock(id), item.session.isRunning else { return }
        guard recovery.isEmpty, let i = clocks.firstIndex(where: { $0.id == id }) else { return }
        clocks[i].syncAccount = accountKey
        clocks[i].originalDraft = item.draft
        mirrorID = id
        persist()
        live.started(item.draft)
    }

    func detachMirror() {
        mirrorID = nil
        persist()
    }

    func adopt(_ remote: MoxieTimeEntry, alongside: Bool = false, catalog: Catalog? = nil) {
        guard (alongside || session == nil), mirrorID == nil, let start = remote.start else { return }
        lastStopMessage = nil
        let now = Date.now
        let pausedAt = remote.pausedAt.flatMap(MoxieMCP.parseDate)
        let elapsed = max(0, (pausedAt ?? now).timeIntervalSince(start) - (remote.pausedSeconds ?? 0))
        let adopted = TimerSession(accumulated: elapsed, runningSince: pausedAt == nil ? now : nil, pausedAt: pausedAt)
        var item = WorkClock(draft: remote.resolvedDraft(using: catalog), session: adopted)
        item.syncAccount = accountKey
        item.originalDraft = item.draft
        clocks.append(item)
        selectedID = item.id
        mirrorID = item.id
        notice = "Picked up the timer running in Moxie."
        changed()
    }

    func remoteEnded() {
        guard let item = clock(mirrorID) else { detachMirror(); return }
        let now = Date.now
        let record = MirrorStop(owner: item.id, account: item.syncAccount ?? accountKey, requested: now,
                                identity: live?.confirmedKey, post: false, disputed: true, adjusted: item.adjusted == true)
        let rows = item.entries(at: now).map { row in
            var copy = row
            copy.needsVerification = true
            copy.mirrorStop = record
            copy.sendError = "Timer ended remotely. Check Moxie before sending."
            return copy
        }
        guard !rows.isEmpty, history.replace([], with: rows) else {
            lastError = history.storageError ?? "Moxie ended the timer before a full second was recorded."
            return
        }
        remove(item.id)
        notice = "The remote timer ended. Check Today before sending."
    }

    private func remove(_ id: UUID) {
        if let item = clock(id), selectedID == id { seed = item.draft.reusable; seed.ticket = nil }
        clocks.removeAll { $0.id == id }
        if id == mirrorID { mirrorID = nil }
        if selectedID == id { selectedID = running.first?.id ?? clocks.first?.id }
        changed()
    }

    private func editSession(_ id: UUID?, _ update: (inout TimerSession) -> Void) {
        guard !isSaving, let i = clocks.firstIndex(where: { $0.id == id }) else { return }
        clocks[i].adjusted = true
        update(&clocks[i].session)
        changed()
    }

    func correctIdle(_ interval: DateInterval, ids: Set<UUID>) {
        guard !ids.isEmpty else { return }
        lastStopMessage = nil
        let previous = clocks
        let now = Date.now
        for id in ids { editSession(id) { $0.removeIdle(interval, at: now) } }
        undo = previous
        undoIdle = true
        undoSelection = selectedID
        notice = ids.count == 1 ? "Idle time removed from one timer." : "Idle time removed from \(ids.count) timers."
    }

    func restoreIdle(_ id: UUID) {
        editSession(id) { $0.restoreIdle(at: .now) }
    }

    func exclude(_ interval: DateInterval, from id: UUID) {
        editSession(id) { $0.exclude(interval, at: .now) }
    }

    func adjust(by delta: TimeInterval) {
        let now = Date.now
        editSession(selectedID) { $0.setElapsed($0.elapsed(at: now) + delta, at: now) }
    }
    func setDuration(_ duration: TimeInterval) { editSession(selectedID) { $0.setElapsed(duration, at: .now) } }
    func setStart(_ start: Date) { editSession(selectedID) { $0.setStart(start, at: .now) } }

    func discard() {
        guard !isSaving, let selectedID else { return }
        if selectedID == mirrorID { live?.discarded() }
        remove(selectedID)
        lastError = nil
    }

    func startAgain(from entry: LoggedEntry) {
        guard session == nil else { return }
        begin(entry.draft.reusable, choice: .parallel)
    }

    @discardableResult
    func holdCurrent() -> TimeInterval {
        guard let item = selected, !isSaving, item.id != mirrorID else { return 0 }
        let rows = item.entries(at: .now)
        let duration = Billing.tracked(rows)
        if duration >= 60 && !history.replace([], with: rows) { lastError = history.storageError; return 0 }
        discard()
        return duration >= 60 ? duration : 0
    }

    func openEntries(at now: Date, excluding id: UUID? = nil) -> [LoggedEntry] {
        clocks.filter { $0.id != id && $0.id != stoppingID }.flatMap { $0.entries(at: now) }
    }

    func overlaps(_ item: LoggedEntry, excluding clock: UUID? = nil) -> Bool {
        guard item.isBillable else { return false }
        return (history.entries + openEntries(at: .now, excluding: clock)).contains { Billing.clash(item, $0) }
    }

    /// The same check against what Moxie holds now, at the times Moxie has. A row sent from here keeps its local ID,
    /// so choosing to bill both in full still counts after the first one is sent.
    private func overlaps(_ item: LoggedEntry, remote: [MoxieRemoteEntry]) -> Bool {
        remote.contains { row in
            guard item.isBillable, row.isBillable, let start = row.start else { return false }
            let end = row.end ?? start.addingTimeInterval(row.duration)
            guard item.start < end && start < item.end else { return false }
            guard var saved = row.logged else { return true }
            if let local = history.entries.first(where: { $0.moxieId == row.id }) {
                saved.id = local.id
                saved.billedWith = local.billedWith
            }
            return Billing.clash(item, saved)
        }
    }

    enum StopResult: Equatable { case held, sent, unconfirmed, failed }

    @discardableResult
    func stopAndSave(_ id: UUID? = nil, at now: Date = .now) async -> StopResult {
        guard let item = clock(id ?? selectedID), !isSaving else { return .failed }
        var rows = item.entries(at: now)
        if rows.isEmpty {
            // A very fast Stop can land in the same whole second as Start.
            // Keep the actual span locally instead of inventing billable time.
            for span in item.session.intervals(at: now) where span.duration > 0 {
                rows.append(LoggedEntry(id: "\(item.id.uuidString)-\(rows.count)", start: span.start, end: span.end,
                                        draft: item.draft, pending: true))
            }
        }
        guard !rows.isEmpty else {
            lastError = "No time recorded yet. Resume the timer or discard it in Details."
            return .failed
        }
        let linked = mirrorID == item.id
        let conflict = rows.contains { overlaps($0, excluding: item.id) }
        let hold = settings.holdForReview || rows.contains(where: \.needsDurationReview) || conflict || rows.count > 1 || !canSubmit(item.draft)
            || item.session.excludedIdle != nil || item.draft.needsAssignmentReview
            || (!linked && !settings.isConfigured && item.draft.standaloneID == nil)
        isSaving = true
        stoppingID = item.id
        stoppedAt = now
        lastError = nil
        lastStopMessage = nil
        let ids = Set(rows.map(\.id))
        inFlight.formUnion(ids)
        defer {
            isSaving = false
            stoppingID = nil
            stoppedAt = nil
            inFlight.subtract(ids)
        }

        var staged = rows
        if linked {
            let record = MirrorStop(owner: item.id, account: item.syncAccount ?? accountKey, requested: now,
                                    identity: live?.confirmedKey, post: !hold, disputed: live?.hasDrift == true,
                                    adjusted: item.adjusted == true || item.session.excludedIdle != nil)
            for i in staged.indices {
                staged[i].needsVerification = true
                staged[i].mirrorStop = record
            }
        }
        guard history.replace([], with: staged) else {
            lastError = history.storageError ?? "Couldn’t save your time. The timer is still open."
            return .failed
        }
        // Keep ownership while a slow start is still in the queue. Polls skip a frozen owner.
        if linked { await live?.waitForQueue() }
        remove(item.id)
        if linked {
            if let live { await live.finishMirror(item.id) }
            guard recoveryRows(item.id).isEmpty else {
                notice = "Stopped here · Moxie unconfirmed. Compare timers before sending."
                return .unconfirmed
            }
            lastStopMessage = notice
            return history.entries.contains { ids.contains($0.id) && $0.isPending } ? .held : .sent
        }
        if hold {
            notice = conflict ? "Shared time held in Today." : "Saved \(DurationFormat.short(Billing.tracked(rows))) in Today for review."
            lastStopMessage = notice
            return .held
        }
        do {
            try await send(rows[0])
            lastStopMessage = "Saved in Moxie."
            return .sent
        } catch {
            lastError = "Time kept in Today. " + error.localizedDescription
            return .failed
        }
    }

    var startChoice: StartChoice { settings.startChoice }
    var switchTarget: WorkClock? { selected?.session.isRunning == true ? selected : working ?? running.first }
    private func canSubmit(_ draft: EntryDraft) -> Bool {
        draft.client != nil || (draft.standaloneID != nil && live?.isConnected == true)
    }

    var canSaveCurrent: Bool { settings.holdForReview || draft.client != nil || draft.standaloneID != nil }
    var holdsForReview: Bool { settings.holdForReview }

    func lastProject(forClient clientId: String) -> Ref? {
        history.entries.first { $0.draft.client?.id == clientId && $0.draft.project != nil }?.draft.project
    }

    func log(start: Date, end: Date, draft: EntryDraft) async throws -> LoggedEntry {
        guard end.wholeSecond > start.wholeSecond, end <= .now else { throw LogError.invalidRange }
        let entry = LoggedEntry(id: UUID().uuidString, start: start.wholeSecond, end: end.wholeSecond,
                                draft: draft, pending: true)
        guard history.replace([], with: [entry]) else { throw LogError.changed }
        if settings.holdForReview || overlaps(entry) || !canSubmit(draft) { return entry }
        do { return try await send(entry) }
        catch { notice = "Saved for review. " + error.localizedDescription; return entry }
    }

    /// `confirmed`: you saw that Moxie may already have this time and chose to send it anyway.
    @discardableResult
    func send(_ entry: LoggedEntry, confirmed: Bool = false) async throws -> LoggedEntry {
        guard history.entries.contains(entry), entry.isPending, !inFlight.contains(entry.id) else { throw LogError.changed }
        guard !entry.needsDurationReview else { throw LogError.invalidRange }
        guard !entry.stopUnconfirmed, !entry.draft.needsAssignmentReview else { throw LogError.verification }
        guard !entry.maybeSent || confirmed || live?.isConnected == true else { throw LogError.verification }
        guard !overlaps(entry) else { throw LogError.conflict }
        let submit: () async throws -> TimerEvent?
        if entry.draft.standaloneID != nil {
            guard let live, live.isConnected else { throw UpdateError("Connect Moxie MCP to send standalone time.") }
            submit = { try await live.service.createStandaloneTime(entry) }
        } else {
            guard let api = settings.makeAPI(), settings.isConfigured else { throw LogError.notConfigured }
            guard let client = entry.draft.client else { throw LogError.missingClientOrProject }
            let request = TimeEntryRequest(
                timerStart: entry.start.formatted(.iso8601), timerEnd: entry.end.formatted(.iso8601),
                clientName: client.name, projectName: entry.draft.project?.name, deliverableName: entry.draft.task?.name,
                notes: entry.draft.composedNotes, userEmail: settings.userEmail.trimmingCharacters(in: .whitespaces),
                billable: entry.isBillable)
            submit = { try await api.createTimeEntry(request) }
        }
        guard entry.end > entry.start, entry.end <= .now else { throw LogError.invalidRange }
        let account = accountKey
        inFlight.insert(entry.id)
        defer { inFlight.remove(entry.id) }
        if let live, live.isConnected {
            // The REST create API has no idempotency key. Read Moxie again
            // immediately before sending, including entries created outside this app.
            let recent = try await live.service.listEntries(earliest: entry.start.addingTimeInterval(-Self.lookBack), latest: entry.end)
            guard accountKey == account, live.isConnected, history.entries.contains(entry), !overlaps(entry) else { throw LogError.changed }
            let candidates = Self.matchingEntries(entry, in: recent)
            if candidates.count > 1 {
                var disputed = entry
                disputed.needsVerification = true
                disputed.sendError = "More than one matching entry in Moxie. Check before sending."
                history.update(disputed)
                throw LogError.verification
            }
            if let match = candidates.first {
                var linked = entry
                linked.link(to: match)
                linked.needsVerification = nil
                linked.sendError = nil
                guard history.replace([entry], with: [linked]) else { throw LogError.changed }
                notice = "Matched an existing entry in Moxie."
                return linked
            }
            if overlaps(entry, remote: recent) { throw LogError.conflict }
            if entry.maybeSent, !confirmed, let copy = Self.sameClient(entry, in: recent) {
                throw LogError.possibleCopy(Self.describe(copy))
            }
        }
        var pending = entry
        pending.needsVerification = true
        attempts[entry.id] = .now
        guard history.replace([entry], with: [pending]) else { throw LogError.changed }
        do {
            let result = try await submit()
            guard let id = result?.id, !id.isEmpty, accountKey == account else { throw LogError.verification }
            var sent = entry
            sent.moxieId = id
            sent.moxieBillable = result?.billable
            sent.pending = nil
            sent.needsVerification = nil
            sent.sendError = nil
            if result?.billable != entry.isBillable {
                notice = "Verify the billable setting in Moxie for \(entry.draft.title)."
            }
            guard history.replace([pending], with: [sent]) else { throw LogError.verification }
            return sent
        } catch {
            if case MoxieAPI.APIError.http(let status, _) = error, (400..<500).contains(status), status != 408 {
                pending.needsVerification = entry.needsVerification
            }
            pending.sendError = error.localizedDescription
            history.update(pending)
            throw error
        }
    }

    private static func matchingEntries(_ entry: LoggedEntry, in remote: [MoxieRemoteEntry]) -> [MoxieRemoteEntry] {
        guard entry.hasCategory, !entry.needsDurationReview else { return [] }
        return remote.filter {
            guard let start = $0.start else { return false }
            let end = $0.end ?? start.addingTimeInterval($0.duration)
            return start.wholeSecond == entry.start.wholeSecond && end.wholeSecond == entry.end.wholeSecond &&
                $0.clientId == entry.draft.client?.id && $0.projectId == entry.draft.project?.id &&
                $0.taskId == entry.draft.task?.id && $0.isBillable == entry.isBillable &&
                (($0.ticketId == entry.draft.ticket?.id && ($0.notes ?? "") == entry.draft.notes) ||
                    ($0.ticketId == nil && ($0.notes ?? "") == (entry.draft.composedNotes ?? "")))
        }
    }

    static func match(_ entry: LoggedEntry, in remote: [MoxieRemoteEntry]) -> MoxieRemoteEntry? {
        let matches = matchingEntries(entry, in: remote)
        return matches.count == 1 ? matches.first : nil
    }

    /// A timer left running can start days before the time it overlaps, so look back further than one day.
    static let lookBack: TimeInterval = 7 * 86_400

    /// Time Moxie already has for the same client during this entry. Not proof of a copy, but worth a look.
    static func sameClient(_ entry: LoggedEntry, in remote: [MoxieRemoteEntry]) -> MoxieRemoteEntry? {
        guard let client = entry.draft.client?.id else { return nil }
        return remote.first { row in
            guard row.clientId == client, let start = row.start else { return false }
            return start < entry.end && entry.start < row.end ?? start.addingTimeInterval(row.duration)
        }
    }

    static func describe(_ row: MoxieRemoteEntry) -> String {
        guard let start = row.start else { return "Moxie already has time here." }
        let end = row.end ?? start.addingTimeInterval(row.duration)
        let sameDay = Calendar.current.isDate(start, inSameDayAs: end)
        let from = start.formatted(.dateTime.day().month(.abbreviated).hour().minute())
        let to = sameDay ? end.formatted(date: .omitted, time: .shortened) : end.formatted(.dateTime.day().month(.abbreviated).hour().minute())
        return "Moxie already has \(DurationFormat.short(row.duration)) for this client, \(from) – \(to)."
    }

    /// Settle entries whose earlier send was never confirmed, by reading Moxie. A copy gets linked. When Moxie
    /// has nothing for that client at that time, the entry goes back to being ordinary held time.
    /// Read-only in Moxie: nothing is sent, changed or deleted there.
    @discardableResult
    func settleUncertain(now: Date = .now) async -> (linked: Int, cleared: Int) {
        guard let live, live.isConnected, !isSaving, !isSending, !isSettling else { return (0, 0) }
        // A save from a moment ago might not be listed yet.
        let rows = history.pending.filter { row in
            row.maybeSent && !inFlight.contains(row.id) && attempts[row.id].map { now.timeIntervalSince($0) > 120 } ?? true
        }
        guard let first = rows.first, let last = rows.map(\.end).max() else { return (0, 0) }
        isSettling = true
        defer { isSettling = false }
        let account = accountKey
        guard let remote = try? await live.service.listEntries(earliest: first.start.addingTimeInterval(-Self.lookBack), latest: last),
              accountKey == account, live.isConnected, !isSending else { return (0, 0) }
        var linked = 0, cleared = 0
        for row in rows where history.entries.contains(row) && !inFlight.contains(row.id) {
            var next = row
            next.needsVerification = nil
            next.sendError = nil
            let copies = Self.matchingEntries(row, in: remote)
            if copies.count == 1, !history.entries.contains(where: { $0.moxieId == copies[0].id }) {
                next.link(to: copies[0])
                if history.replace([row], with: [next]) { linked += 1 }
            } else if copies.isEmpty, row.draft.client != nil || row.draft.standaloneID != nil, Self.sameClient(row, in: remote) == nil {
                if history.replace([row], with: [next]) { cleared += 1 }
            }
        }
        if linked > 0 { notice = "\(linked) held \(linked == 1 ? "entry was" : "entries were") already in Moxie." }
        return (linked, cleared)
    }

    /// `confirmed` lists the entries you agreed to send even though Moxie may already have them.
    func sendPending(ids: Set<String>? = nil, confirmed: Set<String> = []) async -> (sent: Int, failed: Int, skipped: Int) {
        guard !isSending else { return (0, 0, 0) }
        isSending = true
        defer { isSending = false }
        var sent = 0, failed = 0, skipped = 0
        for entry in history.pending where ids?.contains(entry.id) ?? true {
            let agreed = confirmed.contains(entry.id)
            guard entry.hasCategory, entry.editable, !entry.maybeSent || agreed, !entry.needsDurationReview, !overlaps(entry)
            else { skipped += 1; continue }
            do { try await send(entry, confirmed: agreed); sent += 1 }
            catch {
                if let latest = history.entries.first(where: { $0.id == entry.id }), latest.editable {
                    var copy = latest
                    copy.sendError = error.localizedDescription
                    history.update(copy)
                }
                failed += 1
            }
        }
        return (sent, failed, skipped)
    }

    private func changed() {
        if undo != nil { notice = nil }
        undo = nil
        undoIdle = false
        persist()
        onChange?()
    }

    private func persist() {
        let state = Persisted(draft: draft, session: session, clocks: clocks, selected: selectedID, mirrored: mirrorID, saved: saved)
        guard let data = try? JSONEncoder().encode(state) else { return }
        UserDefaults.standard.set(data, forKey: storageKey)
    }
}
