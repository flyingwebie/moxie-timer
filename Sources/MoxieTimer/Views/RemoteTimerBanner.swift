import SwiftUI

/// A timer already running in Moxie is offered for explicit adoption right alongside local active timers.
/// "Use this timer" adopts it, "Discard" deletes it from Moxie (permanent, confirmed), "Keep mine local" leaves it be.
struct RemoteTimerBanner: View {
    @Environment(MoxieLiveTimer.self) private var live
    @Environment(TimerStore.self) private var timer
    @Environment(Clock.self) private var clock
    @Environment(Catalog.self) private var catalog
    @State private var confirmDiscard = false

    var body: some View {
        if let remote = live.pendingRemote {
            let resolved = remote.resolvedDraft(using: catalog)
            let title = Self.workLabel(remote, resolved: resolved)
            let context = Self.contextLabel(remote, resolved: resolved)
            let elapsed = remote.elapsed(at: clock.now)
            VStack(alignment: .leading, spacing: 8) {
                HStack(alignment: .top, spacing: 8) {
                    Image(systemName: "cloud.fill")
                        .font(.system(size: 12))
                        .foregroundStyle(Theme.navy)
                        .padding(.top, 2)
                    VStack(alignment: .leading, spacing: 2) {
                        HStack(spacing: 5) {
                            Circle().fill(remote.isPaused ? Theme.muted : Theme.mint).frame(width: 7, height: 7)
                            Text(remote.isPaused ? "Paused in Moxie" : "Running in Moxie")
                                .font(.system(size: 11, weight: .semibold))
                                .foregroundStyle(remote.isPaused ? Theme.muted : Theme.mint)
                            if let start = remote.start {
                                Text("· started \(start.formatted(date: .omitted, time: .shortened))")
                                    .font(.system(size: 11))
                                    .foregroundStyle(Theme.muted)
                            }
                        }
                        Text(title)
                            .font(.system(size: 13.5, weight: .bold))
                            .foregroundStyle(Theme.ink)
                            .lineLimit(1)
                        if !context.isEmpty {
                            Text(context)
                                .font(.system(size: 11.5))
                                .foregroundStyle(Theme.muted)
                                .lineLimit(1)
                        }
                    }
                    Spacer(minLength: 6)
                    Text((elapsed < 36000 ? "0" : "") + DurationFormat.clock(elapsed))
                        .font(.system(size: 16, weight: .bold).monospacedDigit())
                        .foregroundStyle(remote.isPaused ? Theme.muted : Theme.ink)
                        .fixedSize()
                }
                HStack(spacing: 6) {
                    Button("Use this timer") { live.acceptPendingRemote() }.disabled(!timer.recovery.isEmpty)
                        .buttonStyle(ChipButtonStyle())
                    Button("Discard") { confirmDiscard = true }.disabled(!timer.recovery.isEmpty)
                        .buttonStyle(ChipButtonStyle())
                    Button("Keep local") { live.ignorePendingRemote() }
                        .buttonStyle(ChipButtonStyle())
                    Spacer(minLength: 0)
                }
            }
            .padding(12)
            .background(RoundedRectangle(cornerRadius: 14).fill(Theme.navy.opacity(0.06)))
            .overlay(
                RoundedRectangle(cornerRadius: 14)
                    .strokeBorder(Theme.navy.opacity(0.28), style: StrokeStyle(lineWidth: 1, dash: [5, 3]))
            )
            .padding(.horizontal, 16)
            .padding(.top, 8)
            .confirmationDialog(
                "Discard Moxie's running timer?",
                isPresented: $confirmDiscard,
                titleVisibility: .visible
            ) {
                Button("Discard — this time is lost", role: .destructive) { live.discardPendingRemote() }
                Button("Cancel", role: .cancel) {}
            } message: {
                Text("This permanently deletes the \(DurationFormat.clock(elapsed)) running on \(title) in Moxie. It can't be recovered.")
            }
        }
    }

    static func workLabel(_ remote: MoxieTimeEntry, resolved: EntryDraft? = nil) -> String {
        if let resolved, !resolved.isUntitled { return resolved.title }
        return remote.taskName ?? remote.ticketName ?? remote.projectName ?? remote.clientName
            ?? (remote.notes?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty == false ? remote.notes! : "Moxie timer")
    }

    static func contextLabel(_ remote: MoxieTimeEntry, resolved: EntryDraft? = nil) -> String {
        let title = workLabel(remote, resolved: resolved)
        let parts = [resolved?.client?.name ?? remote.clientName, resolved?.project?.name ?? remote.projectName]
            .compactMap { $0 }
            .filter { !$0.isEmpty && $0 != title }
        return parts.joined(separator: "  /  ")
    }
}
