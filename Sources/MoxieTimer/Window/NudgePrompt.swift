import AppKit
import SwiftUI

/// The last step of the not-tracking reminder: a small prompt in the middle of the screen.
@MainActor
final class NudgePromptController {
    private var panel: NSPanel?
    private let model: AppModel

    init(model: AppModel) {
        self.model = model
    }

    func show() {
        guard panel == nil else { return }
        let panel = NSPanel(
            contentRect: NSRect(x: 0, y: 0, width: 420, height: 260),
            styleMask: [.borderless, .nonactivatingPanel, .fullSizeContentView],
            backing: .buffered, defer: false
        )
        panel.isFloatingPanel = true
        panel.level = .floating
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = false
        panel.isReleasedWhenClosed = false
        panel.hidesOnDeactivate = false
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        panel.appearance = NSAppearance(named: .aqua)

        let root = NudgePromptView { [weak self] in self?.hide() }
            .environment(model.activity)
            .environment(model.ui)
            .environment(model.pet)
            .environment(model.settings)
            .environment(model.inbox)
            .environment(model.focus)
            .environment(model.timer)
        let host = NSHostingView(rootView: root)
        panel.contentView = host
        self.panel = panel
        fit()
        panel.orderFrontRegardless()
        panel.makeKey()  // nonactivating, so this doesn't steal focus from whatever app you're in
    }

    /// Sizes the panel to its content, centred a little above the middle of the screen.
    private func fit() {
        guard let panel, let host = panel.contentView else { return }
        let size = host.fittingSize
        guard let screen = NSScreen.main?.visibleFrame else { return }
        panel.setFrame(NSRect(x: screen.midX - size.width / 2, y: screen.midY - size.height / 2 + screen.height * 0.12,
                              width: size.width, height: size.height), display: true)
    }

    func hide() {
        panel?.orderOut(nil)
        panel = nil
    }
}

struct NudgePromptView: View {
    @Environment(ActivityWatcher.self) private var activity
    @Environment(WidgetUI.self) private var ui
    @Environment(PetStore.self) private var pet
    @Environment(AppSettings.self) private var settings
    @Environment(TaskInbox.self) private var inbox
    @Environment(TimerStore.self) private var timer
    @Environment(\.accessibilityReduceMotion) private var still
    let close: () -> Void

    var body: some View {
        let drift = activity.promptKind == .drift
        let since = activity.untrackedSince ?? Date.now
        let time = since.formatted(date: .omitted, time: .shortened)
        HStack(alignment: .center, spacing: 0) {
            if settings.petEnabled {
                PetPortrait(size: 148, mode: still ? .still : drift ? .worried : .talk)
                    .padding(.top, 40).padding(.trailing, 2)
            }
            ComicBubble(tail: settings.petEnabled ? .leading(86) : .none, tint: drift ? Theme.onBreak : Theme.navy, padding: 18) {
                VStack(alignment: .leading, spacing: 13) {
                    HStack(alignment: .top) {
                        ComicText(pet.question(drift ? .change : .missed) ?? (drift ? "Still on this task?" : "Did that time count?"), size: 19)
                        Spacer(minLength: 8)
                        CircleIconButton(systemName: "xmark", size: 24, help: "Dismiss") { dismiss(drift) }
                    }
                    Text(drift ? "\(activity.driftLabel ?? "Another task") for 3 minutes. Your timers are still running." :
                            "You’ve been active since \(time). You can still change the start.")
                        .font(.system(size: 12.5, weight: .medium)).foregroundStyle(Theme.muted).fixedSize(horizontal: false, vertical: true)
                    if !drift, let job { NextJobRow(job: job) }
                    HStack(spacing: 7) {
                        if drift {
                            Button("Back to task") { activity.backToWork(dropDrift: false); close() }.buttonStyle(ComicButtonStyle(filled: true))
                            Button("Switch task") { activity.allowForWork(); close(); ui.compose() }.buttonStyle(ComicButtonStyle())
                            Button("This is work") { dismiss(true) }.buttonStyle(ComicButtonStyle())
                        } else {
                            Button("Track from \(time)") { track(job?.draft, since: since) }.buttonStyle(ComicButtonStyle(filled: true))
                            Button("Start now") { activity.acceptedSuggestion(); close(); ui.compose(job?.draft ?? EntryDraft()) }.buttonStyle(ComicButtonStyle())
                            Button("Skip") { dismiss(false) }.buttonStyle(ComicButtonStyle())
                        }
                    }.lineLimit(1)
                }
            }.frame(width: 408)
        }
        .padding(18).onExitCommand { dismiss(drift) }
    }

    /// A likely job for the untracked time: only offered when no project was recognised from the app in use.
    private var job: NextJob? {
        guard activity.suggestion == nil else { return nil }
        return NextJob.list(timer: timer, inbox: inbox, now: .now).first { $0.clock == nil }
    }

    private func track(_ draft: EntryDraft?, since: Date) {
        let suggested = activity.suggestion?.choice
        activity.acceptedSuggestion()
        close()
        ui.compose(suggested.map { EntryDraft(client: $0.client, project: $0.project) } ?? draft ?? EntryDraft(), since: since)
    }

    private func dismiss(_ drift: Bool) {
        if drift { activity.allowForWork() } else { activity.notWorking() }
        close()
    }
}
