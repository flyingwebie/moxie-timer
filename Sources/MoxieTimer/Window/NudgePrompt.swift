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
    let close: () -> Void

    var body: some View {
        let drift = activity.promptKind == .drift
        let since = activity.untrackedSince ?? Date.now
        let time = since.formatted(date: .omitted, time: .shortened)
        VStack(spacing: 12) {
            HStack {
                if settings.petEnabled { PetPortrait(size: 66) }
                VStack(alignment: .leading, spacing: 5) {
                    Text(pet.question(drift ? .change : .missed) ?? (drift ? "Still on this task?" : "Did that time count?"))
                        .font(.system(size: 16, weight: .bold)).fixedSize(horizontal: false, vertical: true)
                    Text(drift ? "\(activity.driftLabel ?? "Another task") for 3 minutes. Your timers are still running." :
                            "Activity since \(time). You can adjust the start.").foregroundStyle(Theme.muted)
                }
                Spacer()
                CircleIconButton(systemName: "xmark", size: 25, help: "Dismiss") { dismiss(drift) }
            }
            HStack {
                if drift {
                    Button("Back to task") { activity.backToWork(dropDrift: false); close() }.buttonStyle(PrimaryButtonStyle())
                    Button("Switch task") { activity.allowForWork(); close(); ui.compose() }.buttonStyle(ChipButtonStyle())
                    Button("This is work") { dismiss(true) }.buttonStyle(ChipButtonStyle())
                } else {
                    Button("Track from \(time)") {
                        let suggested = activity.suggestion?.choice
                        activity.acceptedSuggestion()
                        close()
                        ui.compose(EntryDraft(client: suggested?.client, project: suggested?.project), since: since)
                    }.buttonStyle(PrimaryButtonStyle())
                    Button("Start now") { activity.acceptedSuggestion(); close(); ui.compose() }.buttonStyle(ChipButtonStyle())
                    Button("Skip") { dismiss(false) }.buttonStyle(ChipButtonStyle())
                }
            }
        }
        .padding(18).frame(width: 440).foregroundStyle(Theme.ink).background(.white, in: .rect(cornerRadius: 20))
        .shadow(color: .black.opacity(0.18), radius: 12, y: 6).padding(18).onExitCommand { dismiss(drift) }
    }

    private func dismiss(_ drift: Bool) {
        if drift { activity.allowForWork() } else { activity.notWorking() }
        close()
    }
}
