import SwiftUI

struct TimerTab: View {
    @Environment(TimerStore.self) private var timer
    @Environment(FocusStore.self) private var focus
    @Environment(WidgetUI.self) private var ui
    @Environment(Clock.self) private var clock

    @State private var showingRate = false
    @State private var confirmingDiscard = false
    @State private var durationText = ""
    @FocusState private var durationFocused: Bool

    var body: some View {
        @Bindable var timer = timer
        let now = clock.now

        VStack(alignment: .leading, spacing: 14) {
            HStack(alignment: .center) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(DurationFormat.clock(timer.session?.elapsed(at: now) ?? 0))
                        .font(.system(size: 36, weight: .bold).monospacedDigit())
                        .foregroundStyle(Theme.ink)
                    Text(subtitle(now: now))
                        .font(.system(size: 12))
                        .foregroundStyle(Theme.muted)
                }
                Spacer()
                CircleIconButton(
                    systemName: timer.session?.isRunning == true ? "pause.fill" : "play.fill",
                    size: 44,
                    filled: timer.session == nil,
                    help: timer.session == nil ? "Start" : (timer.session!.isRunning ? "Pause" : "Resume")
                ) { if let item = timer.selected, !item.session.isRunning { ui.resume(item, timer: timer) } else { timer.toggle() } }
            }

            if let session = timer.session {
                Text(timer.draft.title).font(.title2.bold())
                TextField("Next step", text: Binding(get: { timer.draft.nextStep ?? "" }, set: { timer.draft.nextStep = $0 }))
                    .textFieldStyle(.roundedBorder)
                Toggle("Background task", isOn: Binding(get: { timer.draft.background == true }, set: { timer.draft.background = $0 }))
                HStack {
                    Button("Edit rate") { showingRate = true }.disabled(timer.draft.client == nil).buttonStyle(.link)
                        .popover(isPresented: $showingRate) { RateEditor(draft: timer.draft).padding().frame(width: 350) }
                    Spacer()
                    Button("Focus options & finish task") { ui.home(.focus) }.buttonStyle(.link)
                        .disabled(focus.block != nil && timer.selectedID != focus.block?.ownerID)
                }
                if let idle = session.excludedIdle, let id = timer.selectedID {
                    Button("Restore \(DurationFormat.short(idle.reduce(0) { $0 + $1.duration })) of idle time") {
                        timer.restoreIdle(id)
                    }.buttonStyle(.link)
                }
                DisclosureGroup("Adjust time") { adjustBox(session: session, now: now) }

                if focus.block == nil {
                    Button {
                        focus.startFromTimer()
                        ui.route = .block
                    } label: {
                        Label("Focus on this · \(focus.suggestedMinutes) min block", systemImage: "scope")
                            .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(ChipButtonStyle())
                    .help("Turn this timer into a focus block with a countdown and a break at the end")
                } else if let block = focus.block, block.isWorking {
                    Button("Show active focus block") { ui.route = .block }.buttonStyle(.link)
                        .font(.system(size: 11))
                        .foregroundStyle(Theme.running)
                }
            }

            if timer.draft.client == nil {
                SuggestionChip()
            }

            EntryFields(draft: $timer.draft)

            if let error = timer.lastError {
                ErrorBanner(message: error) { timer.lastError = nil }
            }

            footer
        }
        .padding(16)
        .onAppear { syncDurationText(now) }
        .onChange(of: now) { _, newValue in syncDurationText(newValue) }
    }

    private func subtitle(now: Date) -> String {
        guard let session = timer.session else { return "Pick what you're working on, then start." }
        let start = session.start(at: now)
        var text = "Started at \(start.formatted(date: .omitted, time: .shortened)) · \(start.relativeDayName)"
        if !session.isRunning { text += " · paused" }
        return text
    }

    private func adjustBox(session: TimerSession, now: Date) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 12) {
                VStack(alignment: .leading, spacing: 6) {
                    CapsLabel("Started")
                    FieldBox {
                        HStack(spacing: 6) {
                            Image(systemName: "clock").foregroundStyle(Theme.muted)
                            DatePicker(
                                "Started",
                                selection: Binding(get: { session.start(at: now) }, set: { timer.setStart($0) }),
                                in: ...now,
                                displayedComponents: .hourAndMinute
                            )
                            .labelsHidden()
                            .datePickerStyle(.field)
                        }
                    }
                }
                VStack(alignment: .leading, spacing: 6) {
                    CapsLabel("Duration")
                    FieldBox {
                        TextField("0:00:00", text: $durationText)
                            .textFieldStyle(.plain)
                            .font(.system(size: 14).monospacedDigit())
                            .focused($durationFocused)
                            .onSubmit { applyDuration() }
                            .onChange(of: durationFocused) { _, focused in if !focused { applyDuration() } }
                    }
                }
            }

            HStack(spacing: 6) {
                ForEach([-15, -5, 5, 15], id: \.self) { minutes in
                    Button(minutes < 0 ? "−\(-minutes)m" : "+\(minutes)m") {
                        timer.adjust(by: TimeInterval(minutes * 60))
                        syncDurationText(.now, force: true)
                    }
                    .buttonStyle(ChipButtonStyle())
                }
            }

            (Text("Type ") + code("45m") + Text(", ") + code("1.5h") + Text(" or ") + code("1:30")
                + Text(" — the start time follows along."))
                .font(.system(size: 12))
                .foregroundStyle(Theme.muted)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(14)
        .background(RoundedRectangle(cornerRadius: 14).fill(Theme.cream))
        .overlay(RoundedRectangle(cornerRadius: 14).strokeBorder(Theme.border))
    }

    private func code(_ text: String) -> Text {
        Text(text).font(.system(size: 11, weight: .semibold).monospaced()).foregroundStyle(Theme.ink)
    }

    @ViewBuilder
    private var footer: some View {
        if timer.session != nil {
            HStack {
                Button(role: .destructive) { confirmingDiscard = true } label: {
                    Label("Discard", systemImage: "trash")
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(Theme.danger)
                }
                .buttonStyle(.plain)
                .confirmationDialog("Discard this timer and all of its time?", isPresented: $confirmingDiscard, titleVisibility: .visible) {
                    Button("Discard timer", role: .destructive) { timer.discard(); ui.home() }
                    Button("Cancel", role: .cancel) {}
                }
                Spacer()
                Button { Task { await timer.stopAndSave(); if timer.lastError == nil { ui.home() } } } label: {
                    HStack(spacing: 8) {
                        if timer.isSaving {
                            ProgressView().controlSize(.small).tint(.white)
                        } else {
                            Image(systemName: "stop.fill").font(.system(size: 10))
                        }
                        Text(timer.isSaving ? "Saving…" : "Stop & save entry")
                    }
                    .frame(width: 190)
                }
                .buttonStyle(PrimaryButtonStyle())
                .disabled(timer.isSaving)
            }
        } else {
            Button { timer.start() } label: {
                Label("Start timer", systemImage: "play.fill").frame(maxWidth: .infinity)
            }
            .buttonStyle(PrimaryButtonStyle())
        }
    }

    private func syncDurationText(_ now: Date, force: Bool = false) {
        guard force || !durationFocused else { return }
        durationText = DurationFormat.clock(timer.session?.elapsed(at: now) ?? 0)
    }

    private func applyDuration() {
        if let value = DurationFormat.parse(durationText) {
            timer.setDuration(value)
        }
        syncDurationText(.now, force: true)
    }
}
