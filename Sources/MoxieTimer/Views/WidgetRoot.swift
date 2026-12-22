import SwiftUI

struct WidgetRoot: View {
    /// Reports the content size so the panel can hug it.
    let onSize: (CGSize) -> Void
    @Environment(IdleMonitor.self) private var idle
    @Environment(WidgetUI.self) private var ui
    @Environment(TimerStore.self) private var mainTimer
    @Environment(MoxieLiveTimer.self) private var live
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(CallDetector.self) private var calls
    @Environment(ActivityWatcher.self) private var activity
    @Environment(AppSettings.self) private var rootSettings
    @Environment(FocusStore.self) private var rootFocus
    @Environment(PetStore.self) private var pet
    @Environment(CallFollowUp.self) private var callFollowUp

    var body: some View {
        VStack(alignment: .trailing, spacing: 8) {
            if !ui.expanded {
                PillBar()
                let width = PillBar.width(ui.displaySize)
                Group {
                    if let away = idle.pending, !calls.inCall {
                        IdleDecisionView(away: away, tail: .top(31))
                    } else if activity.checkInDue && rootSettings.prompts.enabled {
                        CheckInBubble(tail: .top(31))
                    } else if pet.rewardVisible && rootSettings.petEnabled && rootSettings.prompts.enabled && !calls.inCall {
                        QuestWin(tail: .top(31))
                    } else if activity.nudge != .prompted && activity.drift != .prompted {
                        BarBubble(width: width)
                    }
                }.frame(width: width, alignment: .leading)
                if idle.pending == nil || calls.inCall, callFollowUp.offer != nil { CallEndedBanner() }
            }
            if ui.expanded {
                ExpandedCard()
                    .overlay {
                        if let away = idle.pending, !calls.inCall {
                            Color.black.opacity(0.16).clipShape(.rect(cornerRadius: 22))
                            HStack(alignment: .bottom, spacing: 2) {
                                if rootSettings.petEnabled { PetPortrait(size: 104) }
                                IdleDecisionView(away: away, tail: rootSettings.petEnabled ? .leading(44) : .none)
                            }
                        }
                    }
                    .overlay(alignment: .bottomTrailing) {
                        if idle.pending == nil || calls.inCall {
                            VStack(alignment: .trailing, spacing: 8) {
                                if activity.checkInDue && rootSettings.prompts.enabled {
                                    HStack(alignment: .bottom, spacing: 2) {
                                        if rootSettings.petEnabled { PetPortrait(size: 92, mode: .talk) }
                                        CheckInBubble(tail: rootSettings.petEnabled ? .leading(38) : .none)
                                    }
                                } else if !calls.inCall && activity.nudge != .prompted && activity.drift != .prompted &&
                                            rootSettings.petEnabled && rootSettings.prompts.enabled && pet.rewardVisible {
                                    HStack(alignment: .bottom, spacing: 2) {
                                        PetPortrait(size: 104, pose: "Win", mode: .cheer)
                                        QuestWin(tail: .leading(44))
                                    }
                                }
                                if callFollowUp.offer != nil { CallEndedBanner() }
                            }
                            .padding(16)
                        }
                    }
            }
        }
        // Room for the drop shadows inside the transparent window.
        .padding(EdgeInsets(top: 6, leading: 18, bottom: 22, trailing: 10))
        .fixedSize()
        .onChange(of: rootSettings.prompts.enabled) { _, enabled in if !enabled { activity.silence(); pet.clearLine() } }
        // Something got done: confetti over the widget (drawn inside it, never resizes it).
        .overlay { if !reduceMotion { ConfettiView(trigger: rootFocus.celebrations) } }
        .transaction { if reduceMotion { $0.animation = nil } }
        .onChange(of: mainTimer.lastStopMessage ?? mainTimer.lastError ?? mainTimer.recovery.first?.sendError ?? live.syncIssue) { _, message in
            if let message { AccessibilityNotification.Announcement(message).post() }
        }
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
                if timer.canUndoAssignment { Button("Undo") { timer.undoAssignment() }.buttonStyle(.link) }
                if timer.canUndo { Button("Undo") { timer.undoSwitch() }.buttonStyle(.link) }
                Button { timer.notice = nil } label: { Image(systemName: "xmark") }.buttonStyle(.plain)
            }
            .font(.system(size: 12))
            .foregroundStyle(Theme.ink)
            .padding(10)
            .background(RoundedRectangle(cornerRadius: 10).fill(Theme.navy.opacity(0.07)))
        }
    }
}

struct CheckInBubble: View {
    var tail = BubbleShape.Tail.none
    @Environment(PetStore.self) private var pet
    @Environment(ActivityWatcher.self) private var activity
    @Environment(WidgetUI.self) private var ui

    var body: some View {
        ComicBubble(tail: tail, tint: Theme.warmup) {
            VStack(alignment: .leading, spacing: 10) {
                ComicText(pet.question(.check) ?? "Still working on this task?", size: 14.5)
                HStack(spacing: 6) {
                    Button("Keep going") { activity.answerCheckIn(.yes) }.buttonStyle(ComicButtonStyle(filled: true))
                    Button("Switch") {
                        activity.answerCheckIn(.switchTask)
                        ui.compose()
                    }.buttonStyle(ComicButtonStyle())
                    Button("Take a break") { activity.answerCheckIn(.takeBreak) }.buttonStyle(ComicButtonStyle())
                }
            }.frame(maxWidth: .infinity, alignment: .leading)
        }.frame(width: 340)
    }
}

/// Keep this decision visible even when an outside click collapses the dashboard.
struct IdleDecisionView: View {
    let away: IdleMonitor.Away
    var tail = BubbleShape.Tail.none
    @Environment(IdleMonitor.self) private var idle
    @Environment(TimerStore.self) private var timer
    @State private var excluded = Set<UUID>()

    var body: some View {
        let clocks = timer.clocks.filter { away.affected.contains($0.id) }
        ComicBubble(tail: tail, tint: Theme.warmup, padding: 16) { question(clocks) }
            .disabled(timer.isSaving)
            .font(.system(size: 12)).tint(Theme.navy)
            .frame(width: 370)
    }

    private func question(_ clocks: [WorkClock]) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            ComicText("You were away for \(DurationFormat.short(away.duration))", size: 15.5)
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
                    Button("Keep all") { idle.keep() }.buttonStyle(ComicButtonStyle(filled: true))
                    Button("Discard selected") { idle.resolve(excluding: excluded) }
                        .buttonStyle(ComicButtonStyle()).disabled(excluded.isEmpty)
                }
            } else if let clock = clocks.first {
                Text("Keep this time on “\(clock.title)”?").lineLimit(2)
                HStack(spacing: 6) {
                    Button("Keep") { idle.keep() }.buttonStyle(ComicButtonStyle(filled: true))
                    Button("Discard") { idle.discard(andPause: false) }.buttonStyle(ComicButtonStyle())
                    if clock.session.isRunning {
                        Button("Discard & pause") { idle.discard(andPause: true) }.buttonStyle(ComicButtonStyle())
                    }
                }
            } else {
                Button("Close") { idle.keep() }.buttonStyle(ComicButtonStyle())
            }
        }.frame(maxWidth: .infinity, alignment: .leading)
    }
}
