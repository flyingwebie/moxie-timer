import Foundation
import Observation

/// Once a call ends, offers one-click ways to pick back up: resume the task that was paused for the
/// call, and/or log the call's own time if nothing was tracking it. Builds the offer from what the
/// timer was doing when the call started and what it's doing now; never fires during the call itself.
@MainActor @Observable
final class CallFollowUp {
    struct Offer: Identifiable {
        let id = UUID()
        var clockID: UUID?
        var taskName: String?
        var callStart: Date
        var callEnd: Date
        /// The paused task can be resumed with one click.
        var canResume: Bool
        /// The call's own time wasn't tracked by anything, so it's worth logging as an entry.
        var canLogCall: Bool
    }

    private(set) var offer: Offer?

    @ObservationIgnored private let timer: TimerStore
    @ObservationIgnored private let ui: WidgetUI
    @ObservationIgnored private var clockID: UUID?
    @ObservationIgnored private var callStart: Date?
    @ObservationIgnored private var pausedAtCallStart = false
    @ObservationIgnored private var draftAtCallStart: EntryDraft?
    @ObservationIgnored private var dismissTimer: Timer?

    /// Calls shorter than this aren't worth a follow-up.
    private static let minCallLength: TimeInterval = 60
    /// Auto-dismiss so a stale offer doesn't linger once the moment has passed.
    private static let autoDismissAfter: TimeInterval = 240

    init(timer: TimerStore, ui: WidgetUI) {
        self.timer = timer
        self.ui = ui
    }

    /// Call whenever `CallDetector.inCall` changes.
    func callStateChanged(inCall: Bool, now: Date = .now) {
        if inCall {
            callStart = now
            clockID = timer.selectedID
            draftAtCallStart = timer.session != nil ? timer.draft : nil
            pausedAtCallStart = timer.session?.isRunning == false
        } else {
            handleCallEnded(now: now)
        }
    }

    private func handleCallEnded(now: Date) {
        defer { callStart = nil }
        guard let start = callStart else { return }
        let end = now
        let callDuration = end.timeIntervalSince(start)
        guard callDuration >= Self.minCallLength else { return }

        let stillPaused = timer.clock(clockID)?.session.isRunning == false
        let sameTask = sameWork(timer.clock(clockID)?.draft ?? timer.draft, draftAtCallStart)
        let canResume = draftAtCallStart != nil && stillPaused && sameTask

        // If any timer tracked at least half of the call window (either the original running timer or a
        // timer started specifically for the call), treat the call's time as already covered.
        let callWindow = DateInterval(start: start, end: end)
        let trackedSeconds = Billing.tracked(timer.openEntries(at: end), in: callWindow)
        let trackedThroughout = (draftAtCallStart != nil && !pausedAtCallStart && !stillPaused)
            || trackedSeconds >= callDuration * 0.5
        let canLogCall = !trackedThroughout

        guard canResume || canLogCall else { return }
        let resumeName: String? = {
            guard let draft = draftAtCallStart else { return nil }
            return draft.isUntitled ? "your timer" : draft.title
        }()
        offer = Offer(clockID: clockID, taskName: resumeName,
                       callStart: start, callEnd: end, canResume: canResume, canLogCall: canLogCall)
        scheduleAutoDismiss()
    }

    private func sameWork(_ a: EntryDraft, _ b: EntryDraft?) -> Bool {
        guard let b else { return false }
        return a.client?.id == b.client?.id && a.project?.id == b.project?.id
            && a.task?.id == b.task?.id && a.ticket?.id == b.ticket?.id
            && a.notes.trimmingCharacters(in: .whitespacesAndNewlines) == b.notes.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// Resumes the task that was paused for the call.
    func resume() {
        if let item = timer.clock(offer?.clockID) { ui.resume(item, timer: timer) }
        dismiss()
    }

    /// Opens the manual entry editor, prefilled with the call's start/end.
    func logCall() {
        guard let offer else { return }
        ui.editorSeed = .init(start: offer.callStart, end: offer.callEnd)
        ui.expand(route: .addEntry)
        dismiss()
    }

    func dismiss() {
        offer = nil
        dismissTimer?.invalidate()
        dismissTimer = nil
    }

    private func scheduleAutoDismiss() {
        dismissTimer?.invalidate()
        let timer = Timer(timeInterval: Self.autoDismissAfter, repeats: false) { [weak self] _ in
            MainActor.assumeIsolated { self?.dismiss() }
        }
        RunLoop.main.add(timer, forMode: .common)
        dismissTimer = timer
    }
}
