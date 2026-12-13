import SwiftUI

struct WidgetRoot: View {
    /// Reports the content size so the panel can hug it.
    let onSize: (CGSize) -> Void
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
            if pet.rewardVisible && !calls.inCall && !activity.checkInDue && activity.nudge != .prompted && activity.drift != .prompted && rootSettings.petEnabled && rootSettings.prompts.enabled { QuestWin() }
            else if rootSettings.petEnabled && rootSettings.prompts.enabled && !ui.expanded && !activity.checkInDue && activity.nudge != .prompted && activity.drift != .prompted {
                PetBubble()
            }
            if activity.checkInDue && rootSettings.prompts.enabled {
                CheckInBubble()
            }
            if callFollowUp.offer != nil {
                CallEndedBanner()
            }
            if ui.expanded {
                ExpandedCard()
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
