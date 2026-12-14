import Foundation
import Observation

enum LogError: LocalizedError {
    case notConfigured, missingClientOrProject, invalidRange, conflict, verification, changed
    var errorDescription: String? {
        switch self {
        case .notConfigured: return "Add your Moxie API key and email in Settings."
        case .missingClientOrProject: return "Pick a client first (project and ticket are optional)."
        case .invalidRange: return "Use at least one second ending no later than now."
        case .conflict: return "Resolve overlapping billable time in Review first."
        case .verification: return "Check this time in Moxie before retrying."
        case .changed: return "This entry has changed. Check the latest copy."
        }
    }
}

struct WorkClock: Codable, Identifiable, Equatable {
    var id = UUID()
    var draft: EntryDraft
    var session: TimerSession
    var title: String { draft.title }

    func entries(at now: Date) -> [LoggedEntry] {
        let spans = session.intervals(at: now).map { DateInterval(start: $0.start.wholeSecond, end: $0.end.wholeSecond) }
        return Billing.union(spans).enumerated().map {
            LoggedEntry(id: "\(id.uuidString)-\($0.offset)", start: $0.element.start, end: $0.element.end,
                        draft: draft, pending: true, excludedIdle: $0.offset == 0 ? session.excludedIdle : nil)
        }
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
            if let index = clocks.firstIndex(where: { $0.id == selectedID }) {
                clocks[index].draft = newValue
            } else { seed = newValue }
            changed()
        }
    }
    private(set) var isSaving = false
    private(set) var isSending = false
    private(set) var inFlight = Set<String>()
    var lastError: String?
    var notice: String?
    @ObservationIgnored private let settings: AppSettings
    @ObservationIgnored private let history: HistoryStore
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
            let item = WorkClock(draft: draft, session: TimerSession(runningSince: min(since, now)))
            clocks.append(item)
            selectedID = item.id
            saved.removeAll { $0 == draft }
            if mirrorID == nil, !previous.contains(where: { $0.session.isRunning }), item.draft.client != nil { mirror(item.id) }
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
            if running { live?.resumed() } else { live?.paused() }
        }
        changed()
    }

    func mirror(_ id: UUID) {
        guard let live, live.isActive, mirrorID == nil, !live.remoteActive, live.pendingRemote == nil,
              let item = clock(id), item.session.isRunning else { return }
        mirrorID = id
        persist()
        live.started(item.draft)
    }

    func detachMirror() {
        mirrorID = nil
        persist()
    }

    func adopt(_ remote: MoxieTimeEntry, alongside: Bool = false) {
        guard (alongside || session == nil), mirrorID == nil, let start = remote.start else { return }
        let now = Date.now
        let pausedAt = remote.pausedAt.flatMap(MoxieMCP.parseDate)
        let elapsed = max(0, (pausedAt ?? now).timeIntervalSince(start) - (remote.pausedSeconds ?? 0))
        let adopted = TimerSession(accumulated: elapsed, runningSince: pausedAt == nil ? now : nil, pausedAt: pausedAt)
        let item = WorkClock(draft: remote.draft, session: adopted)
        clocks.append(item)
        selectedID = item.id
        mirrorID = item.id
        notice = "Picked up the timer running in Moxie."
        changed()
    }

    func remoteEnded() {
        guard let item = clock(mirrorID) else { detachMirror(); return }
        let rows = item.entries(at: .now).map { row in
            var copy = row
            copy.needsVerification = true
            copy.sendError = "Timer ended remotely. Check Moxie before sending."
            return copy
        }
        if history.replace([], with: rows) { remove(item.id) }
        notice = "The remote timer ended. Check Review before sending."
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
        update(&clocks[i].session)
        changed()
    }

    func correctIdle(_ interval: DateInterval, ids: Set<UUID>) {
        guard !ids.isEmpty else { return }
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
        guard let item = selected, !isSaving else { return 0 }
        let rows = item.entries(at: .now)
        let duration = Billing.tracked(rows)
        if duration >= 60 && !history.replace([], with: rows) { lastError = history.storageError; return 0 }
        discard()
        return duration >= 60 ? duration : 0
    }

    func openEntries(at now: Date, excluding id: UUID? = nil) -> [LoggedEntry] {
        clocks.filter { $0.id != id }.flatMap { $0.entries(at: now) }
    }

    func overlaps(_ item: LoggedEntry, excluding clock: UUID? = nil) -> Bool {
        guard item.isBillable else { return false }
        let others = history.entries + openEntries(at: .now, excluding: clock)
        return others.contains { $0.id != item.id && $0.isBillable && $0.start < item.end && item.start < $0.end }
    }

    func stopAndSave(_ id: UUID? = nil) async {
        guard let item = clock(id ?? selectedID), !isSaving else { return }
        let now = Date.now
        let rows = item.entries(at: now)
        guard !rows.isEmpty else { lastError = LogError.invalidRange.localizedDescription; return }
        let conflict = rows.contains { overlaps($0, excluding: item.id) }
        if !settings.holdForReview && !settings.isConfigured && item.draft.standaloneID == nil {
            setRunning(false, id: item.id)
            lastError = LogError.notConfigured.localizedDescription
            return
        }
        let hold = settings.holdForReview || conflict || rows.count > 1 || !canSubmit(item.draft) || item.session.excludedIdle != nil
        isSaving = true
        defer { isSaving = false }
        lastError = nil
        if mirrorID == item.id { await live?.waitForQueue() }
        guard clock(item.id) == item else { lastError = LogError.changed.localizedDescription; return }
        let ownsRemote = mirrorID == item.id
        var staged = rows
        if ownsRemote {
            // A crash between saving locally and releasing a mirror must not leave a sendable duplicate.
            for i in staged.indices { staged[i].needsVerification = true }
        }
        guard history.replace([], with: staged) else { lastError = history.storageError; return }
        remove(item.id)
        if ownsRemote {
            let ids = Set(rows.map(\.id))
            inFlight.formUnion(ids)
            defer { inFlight.subtract(ids) }
            guard let live, await live.releaseMirror() else {
                notice = "Check your live timer in Moxie. These entries are held for verification."
                return
            }
            guard history.replace(staged, with: rows) else { lastError = history.storageError; return }
        }
        if hold {
            notice = conflict ? "Shared time held for review." : "Saved \(DurationFormat.short(Billing.tracked(rows))) for review."
            return
        }
        do { try await send(rows[0]) }
        catch { lastError = "Time kept in Review. " + error.localizedDescription }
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

    @discardableResult
    func send(_ entry: LoggedEntry) async throws -> LoggedEntry {
        guard history.entries.contains(entry), entry.isPending, !inFlight.contains(entry.id) else { throw LogError.changed }
        guard entry.needsVerification != true else { throw LogError.verification }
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
        inFlight.insert(entry.id)
        defer { inFlight.remove(entry.id) }
        if let live, live.isConnected {
            // The REST create API has no idempotency key. Read Moxie again
            // immediately before sending, including entries created outside this app.
            let recent = try await live.service.listEntries(earliest: entry.start.addingTimeInterval(-86400), latest: entry.end)
            guard history.entries.contains(entry), !overlaps(entry) else { throw LogError.changed }
            if let match = Self.match(entry, in: recent) {
                var linked = entry
                linked.moxieId = match.id
                linked.moxieBillable = match.billable
                linked.pending = nil
                linked.sendError = nil
                guard history.replace([entry], with: [linked]) else { throw LogError.changed }
                notice = "Matched an existing entry in Moxie."
                return linked
            }
            if entry.isBillable && recent.contains(where: { row in
                guard row.isBillable, let start = row.start else { return false }
                let end = row.end ?? start.addingTimeInterval(row.duration)
                return entry.start < end && start < entry.end
            }) { throw LogError.conflict }
        }
        var pending = entry
        pending.needsVerification = true
        guard history.replace([entry], with: [pending]) else { throw LogError.changed }
        do {
            let result = try await submit()
            var sent = entry
            sent.moxieId = result?.id
            sent.moxieBillable = result?.billable
            sent.pending = nil
            sent.sendError = nil
            if result?.billable != entry.isBillable {
                notice = "Verify the billable setting in Moxie for \(entry.draft.title)."
            }
            guard history.replace([pending], with: [sent]) else { throw LogError.verification }
            return sent
        } catch {
            if case MoxieAPI.APIError.http(let status, _) = error, (400..<500).contains(status), status != 408 {
                pending.needsVerification = nil
            }
            pending.sendError = error.localizedDescription
            history.update(pending)
            throw error
        }
    }

    static func match(_ entry: LoggedEntry, in remote: [MoxieRemoteEntry]) -> MoxieRemoteEntry? {
        guard entry.hasCategory else { return nil }
        return remote.first {
            guard let start = $0.start else { return false }
            let end = $0.end ?? start.addingTimeInterval($0.duration)
            return start.wholeSecond == entry.start.wholeSecond && end.wholeSecond == entry.end.wholeSecond &&
                $0.clientId == entry.draft.client?.id && $0.projectId == entry.draft.project?.id &&
                $0.taskId == entry.draft.task?.id && $0.isBillable == entry.isBillable &&
                (($0.ticketId == entry.draft.ticket?.id && ($0.notes ?? "") == entry.draft.notes) ||
                    ($0.ticketId == nil && ($0.notes ?? "") == (entry.draft.composedNotes ?? "")))
        }
    }

    func sendPending(ids: Set<String>? = nil) async -> (sent: Int, failed: Int, skipped: Int) {
        guard !isSending else { return (0, 0, 0) }
        isSending = true
        defer { isSending = false }
        var sent = 0, failed = 0, skipped = 0
        for entry in history.pending where ids?.contains(entry.id) ?? true {
            guard entry.hasCategory, entry.editable, !overlaps(entry) else { skipped += 1; continue }
            do { try await send(entry); sent += 1 }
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
