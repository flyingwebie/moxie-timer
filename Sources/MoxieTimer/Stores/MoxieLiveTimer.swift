import AppKit
import Observation

@MainActor protocol TimerMirrorService: AnyObject {
    func createStandaloneTime(_ entry: LoggedEntry) async throws -> TimerEvent
    func timerGet() async throws -> MoxieTimeEntry?
    func timerStart(_ draft: EntryDraft) async throws -> MoxieTimeEntry?
    func timerPause() async throws
    func timerResume() async throws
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

    var enabled: Bool {
        didSet { UserDefaults.standard.set(enabled, forKey: "mcpLiveTimer") }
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

    var isActive: Bool { isConnected && enabled }

    @ObservationIgnored private let auth: MCPAuth
    /// Shared MCP client; other features (tickets, entries, dashboard) call Moxie through it.
    @ObservationIgnored private(set) lazy var mcp = MoxieMCP(auth: auth)
    @ObservationIgnored private var transport: TimerMirrorService?
    var service: TimerMirrorService { transport ?? mcp }
    func waitForQueue() async { await queue?.value }

    @ObservationIgnored weak var timer: TimerStore?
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
        enabled = UserDefaults.standard.object(forKey: "mcpLiveTimer") as? Bool ?? true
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

    func disconnect() {
        auth.signOut()
        mcp.resetSession()
        isConnected = false
        hasAccountAccess = false
        remoteActive = false
        lastSync = nil
    }

    // MARK: Mirroring local actions (fire and forget, in order)

    func started(_ draft: EntryDraft) {
        guard isActive, let owner = timer?.mirrorID else { return }
        generation += 1
        enqueue {
            guard self.timer?.mirrorID == owner else { return }
            if let other = try await self.service.timerGet() {
                self.pendingRemote = other
                if self.timer?.mirrorID == owner { self.timer?.detachMirror() }
                return
            }
            guard self.timer?.mirrorID == owner else { return }
            let started = try await self.service.timerStart(draft)
            let result: MoxieTimeEntry?
            if let started { result = started } else { result = try await self.service.timerGet() }
            guard let result, Self.isOurs(result, draft), !Self.key(result).isEmpty else {
                self.pendingRemote = result
                if self.timer?.mirrorID == owner { self.timer?.detachMirror() }
                return
            }
            self.identity = Self.key(result)
            self.remoteActive = true
        }
    }

    private func ownsRemote() async throws -> Bool {
        guard remoteActive, let identity, !identity.isEmpty,
              let remote = try await service.timerGet() else { return false }
        return Self.key(remote) == identity
    }

    func paused() {
        guard isActive else { return }
        generation += 1
        enqueue { if try await self.ownsRemote() { try await self.service.timerPause() } }
    }

    func resumed() {
        guard isActive else { return }
        generation += 1
        enqueue { if try await self.ownsRemote() { try await self.service.timerResume() } }
    }

    func discarded() {
        guard isActive else { return }
        generation += 1
        enqueue {
            if try await self.ownsRemote() { try await self.service.timerDiscard() }
            self.remoteActive = false
            self.identity = nil
        }
    }

    func releaseMirror() async -> Bool {
        guard isActive else { return false }
        generation += 1
        isStopping = true
        defer { isStopping = false }
        await queue?.value
        do {
            guard try await ownsRemote() else { return false }
            try await service.timerDiscard()
            remoteActive = false
            identity = nil
            return true
        } catch {
            lastError = error.localizedDescription
            return false
        }
    }

    /// Stops Moxie's timer (which saves the entry) and sets the exact times and links.
    /// A nil result is inconclusive. Require verification before a retry.
    func stop(start: Date, end: Date, draft: EntryDraft) async -> (entry: MoxieTimeEntry, warning: String?)? {
        guard isActive, remoteActive else { return nil }
        isStopping = true
        generation += 1
        defer { isStopping = false }
        await queue?.value
        do {
            guard try await ownsRemote() else { return nil }
            guard let stopped = try await mcp.timerStop(), let id = stopped.id else {
                remoteActive = false
                return nil
            }
            remoteActive = false
            lastSync = .now
            do {
                let updated = try await mcp.updateEntry(id: id, start: start, end: end, draft: draft)
                return (updated ?? stopped, nil)
            } catch {
                return (stopped, "Saved in Moxie, but its times or links couldn't be corrected: \(error.localizedDescription)")
            }
        } catch {
            // Status unknown. Never post another entry based on this response.
            remoteActive = false
            lastError = error.localizedDescription
            return nil
        }
    }

    // MARK: Picking up changes made elsewhere

    func poll() {
        guard isActive, !isStopping, let timer else { return }
        enqueue {
            let asked = self.generation
            let remote = try await self.service.timerGet()
            self.lastSync = .now
            // The timer changed here while Moxie answered: its reply is already out of date.
            guard !self.isStopping, asked == self.generation else { return }
            if let id = timer.mirrorID, let item = timer.clock(id) {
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
                    self.remoteActive = false
                    self.identity = nil
                    timer.remoteEnded()
                    self.pendingRemote = remote
                    return
                }
                self.pendingRemote = nil
                if remote.isPaused == item.session.isRunning {
                    timer.setRunning(!remote.isPaused, id: id, mirror: false)
                }
            } else {
                self.remoteActive = false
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
              let timer, timer.mirrorID == nil else { return }
        pendingRemote = nil
        ignoredRemoteKey = nil
        timer.adopt(remote, alongside: true)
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
        guard let offered = pendingRemote else { return }
        pendingRemote = nil
        ignoredRemoteKey = nil
        generation += 1
        enqueue {
            guard let other = try await self.service.timerGet(), !Self.key(other).isEmpty, Self.key(other) == Self.key(offered) else { return }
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

    private static func workLabel(_ draft: EntryDraft) -> String {
        draft.task?.name ?? draft.ticket?.name ?? draft.project?.name ?? draft.client?.name ?? "something else"
    }

    /// Identifies a remote timer across polls, so a dismissed one isn't re-offered.
    private static func key(_ entry: MoxieTimeEntry) -> String {
        if let id = entry.id, !id.isEmpty { return id }
        return entry.timerStart ?? ""
    }

    private func enqueue(_ work: @escaping @MainActor () async throws -> Void) {
        let previous = queue
        queue = Task {
            await previous?.value
            do {
                try await work()
                self.lastError = nil
            } catch {
                self.lastError = error.localizedDescription
                if case MCPAuth.AuthError.notSignedIn = error { self.isConnected = false }
            }
        }
    }
}
