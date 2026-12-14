import AppKit
import SwiftUI

@main
struct MoxieTimerApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate
    private let model = AppModel.shared

    var body: some Scene {
        MenuBarExtra {
            MenuBarMenu(delegate: appDelegate)
                .environment(model.timer)
                .environment(model.ui)
                .environment(model.updater)
                .environment(model.focus)
                .environment(model.history)
                .environment(model.calls)
                .environment(model.live)
        } label: {
            MenuBarLabel()
                .environment(model.timer)
                .environment(model.clock)
                .environment(model.focus)
        }
    }
}

final class AppDelegate: NSObject, NSApplicationDelegate {
    private(set) var panelController: PanelController?
    private var breakOverlay: BreakOverlayController?
    private var nudgePrompt: NudgePromptController?
    private var captureHotKey: HotKey?

    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.setActivationPolicy(.accessory)
        MainActor.assumeIsolated {
            let model = AppModel.shared
            let panel = PanelController(model: model)
            panelController = panel
            if !model.settings.isConfigured { model.ui.home() }

            let overlay = BreakOverlayController(model: model)
            breakOverlay = overlay
            model.focus.onPhaseChange = { [weak overlay] in overlay?.sync() }
            overlay.sync()

            model.idle.onReturn = { [weak panel] in
                model.activity.silence()
                panel?.setVisible(true)
            }

            // Not-tracking reminder: visual cue followed by one question.
            let prompt = NudgePromptController(model: model)
            nudgePrompt = prompt
            let notifier = Notifier.shared
            notifier.setUp()
            notifier.onReports = { [weak panel] in
                panel?.setVisible(true)
                model.ui.expand(route: .reports)
            }
            model.reports.notify = { message in notifier.reportAlert(message) }
            model.reports.start { model.calls.inCall }
            notifier.onStart = { model.activity.startTracking(useSuggestion: model.activity.suggestion != nil) }
            notifier.onNotWorking = { model.activity.notWorking() }
            notifier.onOpen = { [weak panel] in
                panel?.setVisible(true)
                model.ui.tab = .timer
                model.ui.expand()
            }
            model.activity.onNotify = {
                notifier.postNotTracking(since: model.activity.untrackedSince, suggestion: model.activity.suggestion?.choice.label)
            }
            model.activity.onDriftNotify = {
                notifier.postDrift(label: model.activity.driftLabel ?? "something else", task: model.activity.currentTaskName)
            }
            notifier.onBack = { model.activity.backToWork(dropDrift: false) }
            notifier.onAllow = { model.activity.allowForWork() }
            model.calls.onChange = { [weak overlay, weak prompt] in
                // Hide the break screen and prompts when a call starts; show a waiting break once it ends.
                overlay?.sync()
                if model.calls.inCall { model.voice.stop(); model.pet.clearLine(); model.activity.silence(); prompt?.hide() }
                model.callFollowUp.callStateChanged(inCall: model.calls.inCall)
            }
            model.activity.onPrompt = { [weak prompt] in
                prompt?.hide()
                prompt?.show()
            }
            model.activity.onDismissPrompt = { [weak prompt] in prompt?.hide() }
            model.activity.onReviewDue = { [weak panel] in
                panel?.setVisible(true)
                guard model.ui.route == nil else {
                    model.timer.notice = "Time is ready for review in Today."
                    return
                }
                model.ui.reviewDate = model.history.pending.last?.start ?? .now
                model.ui.expand(route: .review)
            }

            captureHotKey = HotKey { [weak panel] in
                MainActor.assumeIsolated {
                    panel?.setVisible(true)
                    model.ui.compose()
                }
            }
        }
    }

    func applicationWillTerminate(_ notification: Notification) {
        MainActor.assumeIsolated {
            AppModel.shared.activity.learner.save()
            AppModel.shared.pet.saveNow()
        }
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        MainActor.assumeIsolated { panelController?.setVisible(true) }
        return true
    }
}

private struct MenuBarLabel: View {
    @Environment(TimerStore.self) private var timer
    @Environment(Clock.self) private var clock

    @Environment(FocusStore.self) private var focus

    var body: some View {
        if let block = focus.block, block.isWorking {
            let remaining = Int(block.remaining(at: clock.now).rounded(.up))
            Text("◎ " + String(format: "%d:%02d", remaining / 60, remaining % 60) + (block.pausedAt == nil ? "" : " ⏸"))
                .monospacedDigit()
        } else if let session = timer.session {
            Text(DurationFormat.clock(session.elapsed(at: clock.now)) + (session.isRunning ? "" : " ⏸"))
                .monospacedDigit()
        } else {
            Image(systemName: "stopwatch")
        }
    }
}

private struct MenuBarMenu: View {
    let delegate: AppDelegate
    @Environment(TimerStore.self) private var timer
    @Environment(WidgetUI.self) private var ui
    @Environment(Updater.self) private var updater
    @Environment(HistoryStore.self) private var history
    @Environment(CallDetector.self) private var calls

    var body: some View {
        Button("Reports & SLAs…") {
            delegate.panelController?.setVisible(true)
            ui.expand(route: .reports)
        }
        Button("Insights…") { delegate.panelController?.setVisible(true); ui.home(.insights) }
        Button("Weekly History…") { delegate.panelController?.setVisible(true); ui.home(.recent) }
        Button("Tasks…") { delegate.panelController?.setVisible(true); ui.expand(route: .tasks) }
        Button("Companions…") { delegate.panelController?.setVisible(true); ui.home(.pet) }
        Divider()
        if !history.pending.isEmpty {
            Button("Review & Send (\(history.pending.count))…") {
                delegate.panelController?.setVisible(true)
                ui.reviewDate = history.pending.last?.start ?? .now
                ui.expand(route: .review)
            }
            Divider()
        }
        if let release = updater.latest {
            Button("Install Update \(release.version)…") {
                delegate.panelController?.setVisible(true)
                ui.expand()
            }
            Divider()
        }
        if let session = timer.session {
            Menu("Timers · \(timer.running.count) running") {
                ForEach(timer.clocks) { item in
                    Button(item.title + (item.session.isRunning ? " •" : " ⏸")) { timer.select(item.id) }
                }
                Button("Pause all") { timer.pauseAll() }
            }
            Button(session.isRunning ? "Pause" : "Resume") {
                if session.isRunning { timer.pause() }
                else if let item = timer.selected {
                    delegate.panelController?.setVisible(true)
                    ui.resume(item, timer: timer)
                }
            }
            Button("Stop & Save") {
                guard let id = timer.selectedID else { return }
                Task {
                    await timer.stopAndSave(id)
                    if timer.lastError != nil {
                        delegate.panelController?.setVisible(true)
                        ui.home()
                    }
                }
            }.disabled(timer.isSaving)
            Button("Timer Details…") { delegate.panelController?.setVisible(true); ui.expand(route: .details) }
        } else {
            Button("Start Timer") { timer.start() }
        }
        Divider()
        Button("New Timer…  (\(HotKey.captureDescription))") {
            delegate.panelController?.setVisible(true)
            ui.compose()
        }
        Button("Focus…") {
            delegate.panelController?.setVisible(true)
            if let owner = AppModel.shared.focus.block?.ownerID { timer.select(owner) }
            ui.home(.focus)
        }
        Button("Add Time Entry…") {
            delegate.panelController?.setVisible(true)
            ui.expand(route: .addEntry)
        }
        Toggle("I'm in a Call", isOn: Binding(get: { calls.inCall }, set: { if $0 != calls.inCall { calls.toggle() } }))
            .help("Pauses breaks and nudges while the timer keeps tracking. Calls using the microphone are detected automatically.")
        Button("Show / Hide Widget") {
            delegate.panelController?.setVisible(!(delegate.panelController?.isVisible ?? false))
        }
        Button("Reset Widget Position") {
            delegate.panelController?.setVisible(true)
            delegate.panelController?.resetPosition()
        }
        Button("Check for Updates…") {
            delegate.panelController?.setVisible(true)
            ui.expand(route: .settings)
            Task { await updater.check(userInitiated: true) }
        }
        .disabled(updater.isBusy)
        Button("Settings…") {
            delegate.panelController?.setVisible(true)
            ui.expand(route: .settings)
        }
        Divider()
        Button("Quit Moxie Timer") { NSApp.terminate(nil) }
            .keyboardShortcut("q")
    }
}
