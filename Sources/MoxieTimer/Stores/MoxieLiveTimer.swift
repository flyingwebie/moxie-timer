import AppKit
import Observation

@MainActor protocol TimerMirrorService: AnyObject {
    func createStandaloneTime(_ entry: LoggedEntry) async throws -> TimerEvent
    func timerGet() async throws -> MoxieTimeEntry?
    func timerStart(_ draft: EntryDraft) async throws -> MoxieTimeEntry?
    func timerPause() async throws
    func timerResume() async throws
    func timerStop() async throws -> MoxieTimeEntry?
    func updateEntry(id: String, start: Date, end: Date, draft: EntryDraft) async throws -> MoxieTimeEntry?
    func timerDiscard() async throws
    func listEntries(earliest: Date, latest: Date) async throws -> [MoxieRemoteEntry]
}

extension MoxieMCP: TimerMirrorService {}

/// Only TimerStore.mirrorID may control the live clock. Confirm identity before
/// mutations, including after relaunch. Entries go through the local review ledger.
@MainActor @Observable
final class MoxieLiveTimer {
    private(set) var isConnected: Bool
    private(set) var isConnecting = false
    /// False for sign-ins without `account:read`: the timer works, standalone tasks and reports don't.
    private(set) var hasAccountAccess: Bool
    var needsReconnect: Bool { isConnected && !hasAccountAccess }
    var lastError: String?
    /// Short status for Settings ("Live timer in sync · 13:05").
    private(set) var lastSync: Date?

    /// Off unless the user turns it on: new timers stay on this Mac. Only governs starting and offering live
    /// timers; a timer already linked to Moxie is still followed and released properly.
    var enabled: Bool {
        didSet {
            UserDefaults.standard.set(enabled, forKey: "mcpLiveTimer")
            if !enabled {
                generation += 1  // a poll already in flight must not bring the offer back
                pendingRemote = nil
            }
        }
    }

    /// Whether Moxie's timer is currently running for our session (as far as we know).
    private(set) var remoteActive: Bool {
        didSet { UserDefaults.standard.set(remoteActive, forKey: "mcpRemoteActive") }
    }

    /// Use the server identity, never the selected row or the task title.
    private var identity: String? {
        get { UserDefaults.standard.string(forKey: "mirrorIdentity") }
        set { UserDefaults.standard.set(newValue, forKey: "mirrorIdentity") }
    }
    private(set) var pendingRemote: MoxieTimeEntry?
    private(set) var observed: MoxieTimeEntry?
    private(set) var hasDrift = false
    private var driftReads = 0
    private(set) var syncIssue: String?
    private(set) var diagnostics: [TimerDiagnostic] = []
    private(set) var checking = false
    var confirmedKey: String? { remoteActive ? identity : nil }

    private func log(_ action: String, _ id: UUID? = nil) {
        diagnostics.insert(TimerDiagnostic(reference: (id ?? timer?.mirrorID).map { String($0.uuidString.prefix(6)) } ?? "—",
                                           action: action), at: 0)
        if diagnostics.count > 30 { diagnostics.removeLast() }
    }

    private func sample(_ remote: MoxieTimeEntry?) {
        observed = remote
        lastSync = .now
    }

    private func compare(_ item: WorkClock, _ remote: MoxieTimeEntry) {
        let now = Date.now
        let delta = abs(item.session.elapsed(at: now) - remote.elapsed(at: now))
        driftReads = delta > 30 ? driftReads + 1 : 0
        hasDrift = driftReads >= 2 || delta >= 120
        if hasDrift {
            syncIssue = item.adjusted == true || item.session.excludedIdle != nil
                ? "Adjusted locally · Compare times before sending" : "Times differ · Compare timers"
        } else if item.pendingRunning == nil { syncIssue = nil }
    }


    /// Moxie can be reached (tickets, entries, stop recovery). Says nothing about live timers; see `enabled`.
    var isActive: Bool { isConnected }

    @ObservationIgnored private let auth: MCPAuth
    /// Shared MCP client; other features (tickets, entries, dashboard) call Moxie through it.
    @ObservationIgnored private(set) lazy var mcp = MoxieMCP(auth: auth)
    @ObservationIgnored private var transport: TimerMirrorService?
    var service: TimerMirrorService { transport ?? mcp }
    func waitForQueue() async { await queue?.value }

    @ObservationIgnored weak var timer: TimerStore?
    @ObservationIgnored weak var catalog: Catalog?
    @ObservationIgnored private var queue: Task<Void, Never>?
    @ObservationIgnored private var poller: Timer?
    @ObservationIgnored private var isStopping = false
    /// Bumped by every local start / discard / stop, so a poll answered before it can't undo it.
    @ObservationIgnored private var generation = 0
    /// Key of a remote timer the user chose to ignore, so the same one isn't offered again.
    @ObservationIgnored private var ignoredRemoteKey: String?

    /// `skipKeychainForTesting` forwards to `MCPAuth`'s own Keychain seam, so tests never trigger a
    /// one-time system access prompt for the "mcpTokens" item.
    init(skipKeychainForTesting: Bool = false, service: TimerMirrorService? = nil) {
        transport = service
        auth = MCPAuth(skipKeychainForTesting: skipKeychainForTesting)
        isConnected = service != nil || auth.isSignedIn
        hasAccountAccess = service != nil || auth.canReadAccount
        enabled = UserDefaults.standard.object(forKey: "mcpLiveTimer") as? Bool ?? false
        remoteActive = UserDefaults.standard.bool(forKey: "mcpRemoteActive")
        let poller = Timer(timeInterval: 30, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.poll() }
        }
        RunLoop.main.add(poller, forMode: .common)
        self.poller = poller
        NSWorkspace.shared.notificationCenter.addObserver(forName: NSWorkspace.didWakeNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.poll() }
        }
    }

    // MARK: Connection

    func connect() async {
        guard !isConnecting else { return }
        isConnecting = true
        defer { isConnecting = false }
        lastError = nil
        do {
            try await auth.signIn()
            // Explicit sign-in may switch workspaces even when REST settings are unchanged.
            UserDefaults.standard.set(UUID().uuidString, forKey: "timerConnectionID")
            resetObservations()
            mcp.resetSession()
            isConnected = true
            hasAccountAccess = auth.canReadAccount
            _ = try await service.timerGet()  // proves the token works end to end
            lastSync = .now
            poll()
        } catch {
            isConnected = auth.isSignedIn
            hasAccountAccess = auth.canReadAccount
            lastError = error.localizedDescription
        }
    }

    private func resetObservations() {
        generation += 1
        observed = nil
        pendingRemote = nil
        ignoredRemoteKey = nil
        identity = nil
        remoteActive = false
        lastSync = nil
        hasDrift = false
        driftReads = 0
        syncIssue = nil
    }

    func disconnect() {
        resetObservations()
        auth.signOut()
        mcp.resetSession()
        isConnected = false
        hasAccountAccess = false
        remoteActive = false
        lastSync = nil
    }

    // MARK: Mirroring local actions (fire and forget, in order)

    func started(_ draft: EntryDraft) {
        guard isActive, let owner = timer?.mirrorID, let account = timer?.accountKey else { return }
        generation += 1
        identity = nil
        remoteActive = false
        hasDrift = false
        driftReads = 0
        syncIssue = nil
        observed = nil
        log("Start requested", owner)
        enqueue {
            guard self.isActive, self.timer?.mirrorID == owner, self.timer?.accountKey == account else { return }
            if let other = try await self.service.timerGet() {
                guard self.isActive, self.timer?.accountKey == account else { return }
                self.sample(other)
                if Self.key(other) != self.ignoredRemoteKey {
                    self.pendingRemote = other
                }
                if self.timer?.mirrorID == owner { self.timer?.detachMirror() }
                return
            }
            guard self.isActive, self.timer?.mirrorID == owner, self.timer?.accountKey == account else { return }
            let started = try await self.service.timerStart(draft)
            let result: MoxieTimeEntry?
            if let started { result = started } else { result = try await self.service.timerGet() }
            guard self.isActive, self.timer?.accountKey == account else { return }
            guard let result, Self.isOurs(result, draft), !Self.key(result).isEmpty else {
                self.pendingRemote = result
                if self.timer?.mirrorID == owner { self.timer?.detachMirror() }
                return
            }
            self.pendingRemote = nil
            self.sample(result)
            self.log("Start confirmed", owner)
            self.identity = Self.key(result)
            self.remoteActive = true
        }
    }

    private func ownsRemote() async throws -> Bool {
        guard remoteActive, let identity, !identity.isEmpty,
              let remote = try await service.timerGet() else { return false }
        return Self.key(remote) == identity
    }

    func paused() { changeRunning(false) }
    func resumed() { changeRunning(true) }

    private func changeRunning(_ running: Bool) {
        guard let timer, let owner = timer.mirrorID else { return }
        let account = timer.accountKey
        generation += 1
        syncIssue = running ? "Resume unconfirmed" : "Pause unconfirmed"
        log(syncIssue ?? "Checking state", owner)
        guard isActive else { return }
        enqueue {
            guard let item = timer.clock(owner), item.pendingRunning == running, timer.mirrorID == owner,
                  item.syncAccount == nil || item.syncAccount == timer.accountKey,
                  self.isActive, let remote = try await self.service.timerGet(),
                  self.confirmedKey == Self.key(remote), timer.clock(owner)?.pendingRunning == running,
                  self.isActive, timer.accountKey == account, timer.mirrorID == owner else { return }
            if remote.isPaused == running {
                if running { try await self.service.timerResume() } else { try await self.service.timerPause() }
            }
            guard let after = try await self.service.timerGet(), Self.key(after) == self.confirmedKey,
                  self.isActive, timer.accountKey == account, timer.mirrorID == owner,
                  after.isPaused != running, timer.clock(owner)?.pendingRunning == running else { return }
            self.sample(after)
            timer.confirmRunning(running, id: owner)
            self.syncIssue = nil
            self.log(running ? "Resume confirmed" : "Pause confirmed", owner)
        }
    }

    func discarded() {
        guard isActive, let timer, let item = timer.clock(timer.mirrorID) else { return }
        let account = timer.accountKey
        guard item.syncAccount == nil || item.syncAccount == account else { return }
        generation += 1
        enqueue {
            guard self.isActive, timer.accountKey == account, try await self.ownsRemote(),
                  self.isActive, timer.accountKey == account else { return }
            try await self.service.timerDiscard()
            self.remoteActive = false
            self.identity = nil
            self.poll()
        }
    }

    func finishMirror(_ owner: UUID, retry: Bool = false) async {
        guard !isStopping, let timer, var record = timer.recoveryRows(owner).first?.mirrorStop else { return }
        isStopping = true
        checking = true
        generation += 1
        defer { isStopping = false; checking = false }
        if !retry, record.identity == nil, let key = confirmedKey {
            record.identity = key
            do { try timer.recordStop(record, message: nil) }
            catch { lastError = error.localizedDescription; return }
        }
        let request = record
        enqueue { try await self.reconcile(request, change: true, retry: retry) }
        await waitForQueue()
    }

    func canRetry(_ stop: MirrorStop) -> Bool {
        guard let observed, let key = stop.identity, !key.isEmpty else { return false }
        return isActive && !checking && stop.account == timer?.accountKey && key == Self.key(observed)
            && stop.savedID == nil && timer?.mirrorID == nil
    }

    /// The API acts on the current clock. Look it up immediately before the action,
    /// then verify both the live clock and ledger. Never fall back to a second POST.
    private func reconcile(_ request: MirrorStop, change: Bool, retry: Bool = false) async throws {
        guard let timer, let row = timer.recoveryRows(request.owner).first, row.mirrorStop == request else { return }
        var record = request
        let rows = timer.recoveryRows(request.owner)
        let owner = record.owner
        func hold(_ message: String) throws {
            if syncIssue != message { log(message, owner) }
            syncIssue = message
            try timer.recordStop(record, message: message)
        }
        guard isActive, record.account == timer.accountKey else {
            try hold("Stopped here · Check the Moxie account")
            return
        }
        let from = rows.map(\.start).min() ?? row.start
        let until = max(Date.now, record.requested).addingTimeInterval(60)
        // A timed-out save may have succeeded. Check the ledger before retrying,
        // then read the current clock immediately before any mutation.
        if retry && record.post && !record.disputed {
            let recent = try await service.listEntries(earliest: from.addingTimeInterval(-86400), latest: until)
            guard isActive, timer.accountKey == record.account, timer.recoveryRows(owner) == rows else { return }
            if recent.contains(where: { entry in
                guard let start = entry.start else { return true }
                let end = entry.end ?? start.addingTimeInterval(entry.duration)
                return entry.id == record.identity || (start < row.end && row.start < end)
            }) {
                try hold("Possible existing save · Check Moxie before retrying")
                return
            }
        }
        let before = try await service.timerGet()
        guard isActive, timer.accountKey == record.account, timer.recoveryRows(owner) == rows else { return }
        sample(before)
        var released = false
        if let before, Self.key(before) == record.identity {
            pendingRemote = nil
            let gap = abs(before.elapsed(at: record.requested) - Billing.tracked(rows))
            if gap >= 120 && !record.adjusted { record.disputed = true }
            guard change, record.savedID == nil, !record.disputed || retry else {
                try hold(record.disputed ? "Times differ · Moxie still has this timer" : "Still active in Moxie")
                return
            }
            if record.disputed {
                record.post = false
                try timer.recordStop(record, message: "Review adjusted time in Today.")
            }
            log(record.post ? "Stop and save requested" : "Release requested", owner)
            if record.post {
                let saved = try await service.timerStop()
                guard isActive, timer.accountKey == record.account,
                      let saved, let id = saved.id, !id.isEmpty, Self.belongsToClock(saved, before) else {
                    try hold("Save unconfirmed · Check Moxie")
                    return
                }
                record.savedID = id
                try timer.recordStop(record, message: "Checking saved time…")
            } else {
                try await service.timerDiscard()
                released = true
            }
            let after = try await service.timerGet()
            guard isActive, timer.accountKey == record.account else { return }
            sample(after)
            if let after, Self.key(after) == record.identity {
                try hold(after.isPaused ? "Still paused in Moxie" : "Still running in Moxie")
                return
            }
            if let after { pendingRemote = after }
        } else {
            pendingRemote = before
        }
        guard isActive, timer.accountKey == record.account else { return }
        remoteActive = false
        identity = nil
        if let id = record.savedID, change, row.draft.needsAssignmentReview == false {
            _ = try await service.updateEntry(id: id, start: row.start, end: row.end, draft: row.draft)
        }
        let saved = try await service.listEntries(earliest: from.addingTimeInterval(-86400), latest: until)
        guard isActive, timer.accountKey == record.account, timer.recoveryRows(owner).first?.mirrorStop == record else { return }
        var matches: [String: MoxieRemoteEntry] = [:]
        for entry in rows {
            if let match = TimerStore.match(entry, in: saved),
               record.savedID == nil || match.id == record.savedID, match.billable != nil {
                matches[entry.id] = match
            }
        }
        let ambiguous = saved.contains { candidate in
            guard let start = candidate.start, candidate.end != nil || candidate.duration > 0 else { return true }
            let end = candidate.end ?? start.addingTimeInterval(candidate.duration)
            return candidate.id == record.identity || rows.contains { $0.start < end && start < $0.end }
        }
        guard matches.count == rows.count || (released && matches.isEmpty && !ambiguous) else {
            try hold(record.savedID == nil ? "Check Moxie before sending" : "Saved in Moxie · Verify the entry details")
            return
        }
        try timer.resolveStop(record, matches: matches)
        syncIssue = nil
        hasDrift = false
        driftReads = 0
        log(matches.isEmpty ? "Release verified" : "Saved entry verified", owner)
    }

    // MARK: Picking up changes made elsewhere

    /// With live timers off there is nothing to ask Moxie, unless a linked timer, an unconfirmed stop or an offer
    /// is still open. `force` is for the user's own "Check again".
    func poll(force: Bool = false) {
        guard isActive, !isStopping, let timer, timer.stoppingID == nil,
              force || enabled || timer.mirrorID != nil || pendingRemote != nil || !timer.recovery.isEmpty else { return }
        let asked = generation
        let account = timer.accountKey
        enqueue {
            guard asked == self.generation, !self.isStopping, timer.stoppingID == nil else { return }
            if let stop = timer.recovery.first?.mirrorStop {
                try await self.reconcile(stop, change: false)
                return
            }
            let remote = try await self.service.timerGet()
            guard self.isActive, timer.accountKey == account, !self.isStopping,
                  timer.stoppingID == nil, asked == self.generation else { return }
            self.sample(remote)
            if let id = timer.mirrorID, let item = timer.clock(id) {
                guard item.syncAccount == nil || item.syncAccount == timer.accountKey else {
                    self.syncIssue = "Account changed · Check Moxie"
                    return
                }
                if !self.remoteActive {
                    // A previous start was interrupted. Only reattach a previously
                    // confirmed identity. Everything else requires explicit review.
                    if let remote, let identity = self.identity, Self.key(remote) == identity {
                        self.remoteActive = true
                    } else {
                        timer.detachMirror()
                        self.pendingRemote = remote
                        timer.notice = "Live sync wasn’t confirmed. Check Moxie before sending."
                        return
                    }
                }
                if let remote, self.identity == nil {
                    // Migrate old single-clock links only when the start and links agree.
                    if let start = remote.start, abs(start.timeIntervalSince(item.session.start(at: .now))) < 2,
                       Self.isOurs(remote, item.draft, now: start) {
                        self.identity = Self.key(remote)
                    } else {
                        self.remoteActive = false
                        timer.detachMirror()
                        self.pendingRemote = remote
                        return
                    }
                }
                guard let remote, self.identity != nil, Self.key(remote) == self.identity else {
                    timer.remoteEnded()
                    self.remoteActive = false
                    self.identity = nil
                    self.pendingRemote = remote
                    return
                }
                self.pendingRemote = nil
                self.compare(item, remote)
                if let desired = item.pendingRunning {
                    if desired == remote.isPaused {
                        self.syncIssue = desired ? "Resume unconfirmed" : "Pause unconfirmed"
                        return
                    }
                    timer.confirmRunning(desired, id: id)
                    if !self.hasDrift { self.syncIssue = nil }
                } else if remote.isPaused == item.session.isRunning {
                    timer.setRunning(!remote.isPaused, id: id, mirror: false)
                }
            } else {
                self.remoteActive = false
                self.syncIssue = nil
                self.hasDrift = false
                self.driftReads = 0
                if let remote, Self.key(remote) != self.ignoredRemoteKey {
                    self.pendingRemote = remote
                } else {
                    self.pendingRemote = nil
                    if remote == nil { self.ignoredRemoteKey = nil }
                }
            }
        }
    }

    /// Adopts the offered remote timer — same as `TimerStore.adopt`, picked by the user.
    func acceptPendingRemote() {
        guard let remote = pendingRemote, remote.start != nil, !Self.key(remote).isEmpty,
              let timer, timer.mirrorID == nil, timer.recovery.isEmpty, !timer.isSaving else { return }
        pendingRemote = nil
        ignoredRemoteKey = nil
        timer.adopt(remote, alongside: true, catalog: catalog)
        sample(remote)
        syncIssue = nil
        hasDrift = false
        identity = Self.key(remote)
        remoteActive = timer.mirrorID != nil
    }

    /// Leaves the remote timer running in Moxie untouched, and stops re-offering this same one.
    func ignorePendingRemote() {
        guard let remote = pendingRemote else { return }
        ignoredRemoteKey = Self.key(remote)
        pendingRemote = nil
    }

    /// Permanently deletes the offered timer in Moxie without saving it. The caller must confirm first.
    func discardPendingRemote() {
        guard isActive, let offered = pendingRemote, let account = timer?.accountKey, timer?.recovery.isEmpty == true else { return }
        pendingRemote = nil
        ignoredRemoteKey = nil
        generation += 1
        enqueue {
            guard let other = try await self.service.timerGet(), !Self.key(other).isEmpty, Self.key(other) == Self.key(offered),
                  self.isActive, self.timer?.accountKey == account, self.timer?.recovery.isEmpty == true else { return }
            try await self.service.timerDiscard()
        }
    }

    /// Clears any pending offer without touching Moxie (e.g. the user started a local timer instead).
    func clearPendingOffer() {
        pendingRemote = nil
    }

    /// Whether the timer Moxie returned from `timer_start` is the one we just started. It isn't when it started
    /// minutes ago (Moxie kept an older timer) or its links conflict with ours. Links missing from the reply
    /// count as matching, so a terse reply doesn't break mirroring.
    static func isOurs(_ remote: MoxieTimeEntry, _ draft: EntryDraft, now: Date = .now) -> Bool {
        if let start = remote.start, abs(now.timeIntervalSince(start)) > 120 { return false }
        func agrees(_ id: String?, _ ref: Ref?) -> Bool {
            guard let id, !id.isEmpty else { return true }
            return id == ref?.id
        }
        return agrees(remote.clientId, draft.client) && agrees(remote.projectId, draft.project)
            && agrees(remote.taskId, draft.task) && agrees(remote.ticketId, draft.ticket)
    }

    /// Some workspaces allocate a new ID at save time. In that case require the
    /// same original start and destination before correcting the returned entry.
    private static func belongsToClock(_ saved: MoxieTimeEntry, _ live: MoxieTimeEntry) -> Bool {
        if saved.id == live.id, live.id != nil { return true }
        guard let start = live.start, let savedStart = saved.start, abs(savedStart.timeIntervalSince(start)) <= 1 else { return false }
        return saved.clientId == live.clientId && saved.projectId == live.projectId &&
            saved.taskId == live.taskId && saved.ticketId == live.ticketId
    }

    private static func workLabel(_ draft: EntryDraft) -> String {
        draft.task?.name ?? draft.ticket?.name ?? draft.project?.name ?? draft.client?.name ?? "something else"
    }

    /// Identifies a remote timer across polls, so a dismissed one isn't re-offered.
    private static func key(_ entry: MoxieTimeEntry) -> String {
        if let id = entry.id, !id.isEmpty { return id }
        guard let start = entry.timerStart, entry.start != nil else { return "" }
        // A start alone is ambiguous when the workspace omits timer IDs.
        let links = [entry.clientId, entry.projectId, entry.taskId, entry.ticketId]
        return ([start] + links.map { $0 ?? "" }).joined(separator: "|")
    }

    private func enqueue(_ work: @escaping @MainActor () async throws -> Void) {
        let previous = queue
        queue = Task {
            await previous?.value
            do {
                try await work()
                self.lastError = nil
            } catch {
                self.log("Request failed · Check connection")
                self.lastError = error.localizedDescription
                if case MCPAuth.AuthError.notSignedIn = error { self.isConnected = false }
            }
        }
    }
}
