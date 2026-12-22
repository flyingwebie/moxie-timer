import AppKit
import CoreGraphics
import Observation

/// Notices when you walk away (or the Mac sleeps) while the timer runs, and asks what to do with that time.
@MainActor @Observable
final class IdleMonitor {
    struct Away: Equatable {
        var affected = Set<UUID>()
        let start: Date
        let end: Date
        var duration: TimeInterval { end.timeIntervalSince(start) }
    }

    /// Set when you come back; the widget shows Keep / Discard / Discard & pause.
    private(set) var pending: Away?

    var thresholdMinutes: Int {
        didSet {
            UserDefaults.standard.set(thresholdMinutes, forKey: "idleThresholdMinutes")
            if thresholdMinutes == 0 { awaySince = nil }
        }
    }

    @ObservationIgnored var onReturn: (() -> Void)?
    @ObservationIgnored private let timer: TimerStore
    @ObservationIgnored private let focus: FocusStore
    @ObservationIgnored private let awayKey = "idleAwaySince"
    @ObservationIgnored private let sleepKey = "idleSleepStart"
    @ObservationIgnored private var awaySince: Date? {
        didSet {
            if let awaySince { UserDefaults.standard.set(awaySince.timeIntervalSince1970, forKey: awayKey) }
            else { UserDefaults.standard.removeObject(forKey: awayKey) }
        }
    }
    @ObservationIgnored private var sleepStart: Date? {
        didSet {
            if let sleepStart { UserDefaults.standard.set(sleepStart.timeIntervalSince1970, forKey: sleepKey) }
            else { UserDefaults.standard.removeObject(forKey: sleepKey) }
        }
    }
    var isAway: Bool { awaySince != nil }
    @ObservationIgnored private var poller: Timer?
    @ObservationIgnored private var observers: [NSObjectProtocol] = []

    init(timer: TimerStore, focus: FocusStore) {
        self.timer = timer
        self.focus = focus
        thresholdMinutes = UserDefaults.standard.object(forKey: "idleThresholdMinutes") as? Int ?? 5

        // Recover an away/sleep interval if the app relaunched while the Mac was idle or asleep.
        let savedAway = UserDefaults.standard.double(forKey: awayKey)
        if savedAway > 0 { awaySince = Date(timeIntervalSince1970: savedAway) }
        let savedSleep = UserDefaults.standard.double(forKey: sleepKey)
        if savedSleep > 0 { sleepStart = Date(timeIntervalSince1970: savedSleep) }
        if sleepStart != nil {
            didWake(at: .now)
        } else if awaySince != nil {
            cameBack(at: .now)
        }

        let poller = Timer(timeInterval: 5, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self else { return }
                self.poll(now: .now, secondsIdle: self.secondsIdle)
            }
        }
        RunLoop.main.add(poller, forMode: .common)
        self.poller = poller

        let center = NSWorkspace.shared.notificationCenter
        observers.append(center.addObserver(forName: NSWorkspace.willSleepNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.willSleep(at: .now) }
        })
        observers.append(center.addObserver(forName: NSWorkspace.didWakeNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.didWake(at: .now) }
        })
    }

    func willSleep(at now: Date) {
        guard thresholdMinutes > 0, !timer.running.isEmpty else { return }
        if sleepStart == nil { sleepStart = awaySince ?? now }
        if awaySince == nil && pending == nil { awaySince = now }
    }

    func didWake(at now: Date) {
        let recordedSleep = sleepStart
        sleepStart = nil
        if let start = recordedSleep ?? awaySince {
            awaySince = nil
            guard thresholdMinutes > 0,
                  now.timeIntervalSince(start) >= TimeInterval(thresholdMinutes * 60) else { return }
            recordAway(start: start, end: now)
        }
    }

    /// Seconds since the last keyboard/mouse/trackpad event anywhere in the session. No permission needed.
    private var secondsIdle: TimeInterval {
        CGEventSource.secondsSinceLastEventType(.combinedSessionState, eventType: CGEventType(rawValue: ~0)!)
    }

    /// Set by the app: on a call you may not touch the keyboard for a long time, so that isn't "away".
    @ObservationIgnored var isInCall: () -> Bool = { false }
    @ObservationIgnored private var lastCallSeen: Date?

    func poll(now: Date, secondsIdle: TimeInterval) {
        if isInCall() {
            awaySince = nil
            lastCallSeen = now
            return
        }
        guard thresholdMinutes > 0, pending == nil else { return }
        // Exclude the call itself, even if nobody touched the keyboard during it.
        let sinceCall = lastCallSeen.map { now.timeIntervalSince($0) } ?? .infinity
        let idle = min(secondsIdle, sinceCall)
        let lastInput = now.addingTimeInterval(-idle)
        if let start = awaySince {
            // A single click can already be over five seconds old when a delayed poll fires.
            if lastInput.timeIntervalSince(start) > 1 { cameBack(at: lastInput) }
        } else if !timer.running.isEmpty, idle >= TimeInterval(thresholdMinutes * 60) {
            awaySince = lastInput
        }
    }

    private func cameBack(at end: Date) {
        guard let start = awaySince else { return }
        awaySince = nil
        guard thresholdMinutes > 0, pending == nil, !isInCall(),
              end.timeIntervalSince(start) >= TimeInterval(thresholdMinutes * 60) else { return }
        recordAway(start: start, end: end)
    }

    private func recordAway(start: Date, end: Date) {
        let mergedStart = pending.map { min($0.start, start) } ?? start
        let mergedEnd = pending.map { max($0.end, end) } ?? end
        let interval = DateInterval(start: mergedStart, end: mergedEnd)
        let affected = timer.clocks.filter { clock in
            clock.session.intervals(at: mergedEnd).contains { ($0.intersection(with: interval)?.duration ?? 0) > 0 }
        }
        let ids = (pending?.affected ?? []).union(affected.map(\.id))
        guard !ids.isEmpty else { return }
        pending = Away(affected: ids, start: mergedStart, end: mergedEnd)
        onReturn?()
    }

    func keep() {
        pending = nil
    }

    func discard(andPause: Bool) {
        guard let away = pending else { return }
        if andPause {
            for id in away.affected { timer.setRunning(false, id: id) }
        }
        resolve(excluding: away.affected)
    }

    func resolve(excluding ids: Set<UUID>) {
        guard let away = pending else { return }
        pending = nil
        let interval = DateInterval(start: away.start, end: away.end)
        let affected = ids.intersection(away.affected).intersection(timer.clocks.map(\.id))
        if let block = focus.block, let id = block.ownerID, affected.contains(id) {
            focus.discardIdle(max(0, away.end.timeIntervalSince(max(block.startedAt, away.start))))
        }
        timer.correctIdle(interval, ids: affected)
    }
}
