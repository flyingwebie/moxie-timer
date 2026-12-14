import SwiftUI

struct WidgetRoot: View {
    /// Reports the content size so the panel can hug it.
    let onSize: (CGSize) -> Void
    @Environment(IdleMonitor.self) private var idle
    @Environment(WidgetUI.self) private var ui
    @Environment(CallDetector.self) private var calls
    @Environment(ActivityWatcher.self) private var activity
    @Environment(AppSettings.self) private var rootSettings
    @Environment(FocusStore.self) private var rootFocus
    @Environment(PetStore.self) private var pet
    @Environment(CallFollowUp.self) private var callFollowUp

    var body: some View {
        VStack(alignment: .trailing, spacing: 8) {
            if !ui.expanded { PillBar() }
            if let away = idle.pending, !calls.inCall {
                if !ui.expanded { IdleDecisionView(away: away) }
            } else {
                if activity.checkInDue && rootSettings.prompts.enabled {
                    CheckInBubble()
                } else if !calls.inCall && activity.nudge != .prompted && activity.drift != .prompted &&
                            rootSettings.petEnabled && rootSettings.prompts.enabled {
                    if pet.rewardVisible { QuestWin() }
                    else if !ui.expanded { PetBubble() }
                }
                if callFollowUp.offer != nil { CallEndedBanner() }
            }
            if ui.expanded {
                ExpandedCard()
                    .overlay {
                        if let away = idle.pending, !calls.inCall {
                            Color.black.opacity(0.16).clipShape(.rect(cornerRadius: 22))
                            IdleDecisionView(away: away)
                        }
                    }
            }
        }
        // Room for the drop shadows inside the transparent window.
        .padding(EdgeInsets(top: 6, leading: 18, bottom: 22, trailing: 10))
        .fixedSize()
        .onChange(of: rootSettings.prompts.enabled) { _, enabled in if !enabled { activity.silence(); pet.clearLine() } }
        // Something got done: confetti over the widget (drawn inside it, never resizes it).
        .overlay { ConfettiView(trigger: rootFocus.celebrations) }
        .onGeometryChange(for: CGSize.self, of: \.size) { onSize($0) }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topTrailing)
    }
}

/// Non-fatal message from the last save, e.g. Moxie ignoring the billable toggle.
struct SaveNoticeBanner: View {
    @Environment(TimerStore.self) private var timer

    var body: some View {
        if let notice = timer.notice {
            HStack(alignment: .top, spacing: 8) {
                Image(systemName: "info.circle.fill").foregroundStyle(Theme.navy)
                Text(notice).fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 0)
                if timer.canUndo { Button("Undo") { timer.undoSwitch() }.buttonStyle(.link) }
                Button { timer.notice = nil } label: { Image(systemName: "xmark") }.buttonStyle(.plain)
            }
            .font(.system(size: 12))
            .foregroundStyle(Theme.ink)
            .padding(10)
            .background(RoundedRectangle(cornerRadius: 10).fill(Theme.navy.opacity(0.07)))
            .padding(.horizontal, 16)
            .padding(.top, 14)
        }
    }
}

struct CheckInBubble: View {
    @Environment(PetStore.self) private var pet
    @Environment(ActivityWatcher.self) private var activity
    @Environment(WidgetUI.self) private var ui

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(pet.question(.check) ?? "Still on “\(activity.currentTaskName)”?")
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(Theme.ink)
                .lineLimit(2)
            HStack(spacing: 6) {
                Button("Yes 👍") { activity.answerCheckIn(.yes) }
                    .buttonStyle(ChipButtonStyle())
                Button("Switch task") {
                    activity.answerCheckIn(.switchTask)
                    ui.compose()
                }
                .buttonStyle(ChipButtonStyle())
                Button("Break") { activity.answerCheckIn(.takeBreak) }
                    .buttonStyle(ChipButtonStyle())
            }
        }
        .padding(12)
        .frame(width: 280, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(.white))
        .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(Theme.warmup.opacity(0.5)))
        .shadow(color: .black.opacity(0.15), radius: 8, y: 3)
    }
}

/// Keep this decision visible even when an outside click collapses the dashboard.
struct IdleDecisionView: View {
    let away: IdleMonitor.Away
    @Environment(IdleMonitor.self) private var idle
    @Environment(TimerStore.self) private var timer
    @State private var excluded = Set<UUID>()

    var body: some View {
        let clocks = timer.clocks.filter { away.affected.contains($0.id) }
        VStack(alignment: .leading, spacing: 10) {
            Label("You were away for \(DurationFormat.short(away.duration))", systemImage: "moon.zzz.fill")
                .font(.system(size: 15, weight: .bold))
            Text("\(away.start.formatted(date: .omitted, time: .shortened)) – \(away.end.formatted(date: .omitted, time: .shortened))")
                .foregroundStyle(Theme.muted)
            if clocks.count > 1 {
                Text("Choose which timers to remove this time from.")
                ScrollView {
                    VStack(alignment: .leading, spacing: 6) {
                        ForEach(clocks) { item in
                            Toggle(item.title, isOn: Binding(get: { excluded.contains(item.id) }, set: { value in
                                if value { excluded.insert(item.id) } else { excluded.remove(item.id) }
                            })).lineLimit(1)
                        }
                    }.frame(maxWidth: .infinity, alignment: .leading)
                }.frame(height: min(120, CGFloat(clocks.count) * 26))
                HStack {
                    Button("Keep all") { idle.keep() }.buttonStyle(PrimaryButtonStyle())
                    Button("Discard selected") { idle.resolve(excluding: excluded) }
                        .buttonStyle(ChipButtonStyle()).disabled(excluded.isEmpty)
                }
            } else if let clock = clocks.first {
                Text("Keep this time on “\(clock.title)”?").lineLimit(2)
                HStack(spacing: 6) {
                    Button("Keep") { idle.keep() }.buttonStyle(PrimaryButtonStyle())
                    Button("Discard") { idle.discard(andPause: false) }.buttonStyle(ChipButtonStyle())
                    if clock.session.isRunning {
                        Button("Discard & pause") { idle.discard(andPause: true) }.buttonStyle(ChipButtonStyle())
                    }
                }
            } else {
                Button("Close") { idle.keep() }.buttonStyle(ChipButtonStyle())
            }
        }
        .disabled(timer.isSaving)
        .font(.system(size: 12)).foregroundStyle(Theme.ink).tint(Theme.navy)
        .padding(16).frame(width: 350, alignment: .leading)
        .background(.white, in: .rect(cornerRadius: 16))
        .overlay(RoundedRectangle(cornerRadius: 16).strokeBorder(Theme.warmup.opacity(0.5)))
        .shadow(color: .black.opacity(0.16), radius: 10, y: 4)
    }
}
