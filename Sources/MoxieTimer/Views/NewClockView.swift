import SwiftUI

struct NewClockView: View {
    @Environment(WidgetUI.self) private var ui
    @Environment(TimerStore.self) private var timer
    @Environment(AppSettings.self) private var settings
    @Environment(TaskInbox.self) private var inbox
    @Environment(ActivityWatcher.self) private var activity
    @State var draft: EntryDraft
    @State var since: Date?
    let resume: UUID?
    @State private var choice = StartChoice.replace
    @State private var rate = false
    @FocusState private var typing: Bool
    @State private var originalID: UUID?

    private var matches: [MoxieTask] {
        let q = draft.notes.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !q.isEmpty, draft.task == nil, draft.ticket == nil else { return [] }
        return Array(inbox.visibleTasks.filter {
            ($0.name + " " + $0.timerDraft.contextLabel).localizedCaseInsensitiveContains(q)
        }.prefix(3))
    }

    var body: some View {
        VStack(spacing: 14) {
            HStack {
                Text(resume == nil ? "New timer" : "Resume \(draft.title)").font(.title2.bold()).lineLimit(1)
                WindowDragArea().frame(minWidth: 12, maxWidth: .infinity).frame(height: 24)
                Text(HotKey.captureDescription).font(.caption).foregroundStyle(Theme.muted)
                CircleIconButton(systemName: "xmark", size: 26, help: "Cancel") { ui.home() }
            }
            if resume == nil {
                HStack {
                    Image(systemName: "magnifyingglass").foregroundStyle(Theme.navy)
                    TextField("What are you working on?", text: $draft.notes).focused($typing)
                        .textFieldStyle(.plain).font(.title3).onSubmit(start)
                    if !draft.notes.isEmpty {
                        Button { draft.notes = "" } label: { Image(systemName: "xmark") }.buttonStyle(.plain)
                    }
                }
                .padding(.horizontal).frame(height: 48).background(Theme.cream, in: .rect(cornerRadius: 10))
                .overlay(RoundedRectangle(cornerRadius: 10).stroke(Theme.navy.opacity(0.65)))
                if !matches.isEmpty {
                    ForEach(matches) { task in
                        Button { draft = task.timerDraft } label: {
                            HStack {
                                Text(task.name).bold()
                                Spacer()
                                Text(task.timerDraft.contextLabel).foregroundStyle(Theme.muted)
                            }.lineLimit(1).contentShape(Rectangle())
                        }.buttonStyle(.plain)
                    }
                }
            }
            ScrollView {
                VStack(alignment: .leading, spacing: 9) {
                    if resume == nil {
                        EntryFields(draft: $draft, showNotes: false)
                        HStack {
                            Toggle("Set start", isOn: Binding(get: { since != nil }, set: { since = $0 ? .now : nil }))
                            if since != nil {
                                DatePicker("Start", selection: Binding(get: { since ?? .now }, set: { since = $0 }),
                                           in: ...Date.now, displayedComponents: [.date,.hourAndMinute]).labelsHidden()
                            } else { Text("Now").foregroundStyle(Theme.muted) }
                            Spacer()
                            Button("Set rate") { rate = true }.disabled(draft.client == nil).buttonStyle(.link)
                                .popover(isPresented: $rate) { RateEditor(draft: draft).padding().frame(width: 350) }
                        }
                        Toggle("Background task", isOn: Binding(get: { draft.background == true }, set: { draft.background = $0 }))
                            .help("An export or other background job won’t silence missed timer reminders.")
                    }
                    if let current = timer.switchTarget {
                        Divider()
                        Text("\(current.title) is running").bold()
                        option(.replace, "Switch to \(draft.title)", "Pause \(current.title) and save your place.")
                        option(.parallel, timer.running.count == 1 ? "Run both timers" : "Keep all timers running",
                               "Shared billable time waits for review.")
                        if timer.running.count > 1 {
                            option(.pauseAll, "Pause all others", "Only \(draft.title) will run.")
                            let others = timer.running.filter { choice == .parallel || ($0.id != current.id && choice != .pauseAll) }
                            if !others.isEmpty { Text("Still running: " + others.map(\.title).joined(separator: ", ")).font(.caption) }
                        }
                    }
                }.padding(.horizontal, 2)
            }.frame(height: resume != nil ? 220 : (timer.running.isEmpty ? 313 : 404))
            HStack {
                if resume == nil {
                    Button("Save for later") { timer.saveForLater(draft); ui.home() }.buttonStyle(ChipButtonStyle())
                }
                Button(action: start) {
                    Text(timer.running.isEmpty ? (resume == nil ? "Start timer  ↵" : "Resume  ↵") :
                            (choice == .parallel ? "Start alongside  ↵" : "Switch  ↵")).frame(maxWidth: .infinity)
                }.buttonStyle(PrimaryButtonStyle()).keyboardShortcut(.defaultAction).disabled(timer.isSaving)
            }
        }
        .padding(20)
        .onAppear {
            choice = settings.startChoice == .ask ? .replace : settings.startChoice
            originalID = timer.switchTarget?.id
            typing = resume == nil
        }
        .task { if settings.isConfigured { await inbox.refreshIfStale(mcp: timer.live?.isActive == true ? timer.live?.mcp : nil) } }
    }

    private func start() {
        guard !timer.isSaving, ui.route == .capture else { return }
        if originalID != timer.switchTarget?.id { originalID = timer.switchTarget?.id; return }
        timer.begin(draft, choice: choice, since: since ?? .now, resume: resume)
        if since != nil { activity.acceptedSuggestion() }
        ui.home()
    }

    private func option(_ value: StartChoice, _ title: String, _ detail: String) -> some View {
        Button { choice = value } label: {
            HStack(alignment: .top, spacing: 9) {
                Image(systemName: choice == value ? "largecircle.fill.circle" : "circle").foregroundStyle(Theme.navy)
                VStack(alignment: .leading, spacing: 4) {
                    Text(title).fontWeight(.semibold)
                    Text(detail).font(.caption).foregroundStyle(Theme.muted)
                }
                Spacer()
            }.padding(10).background(choice == value ? Theme.lavender : .clear, in: .rect(cornerRadius: 10)).contentShape(Rectangle())
        }.buttonStyle(.plain)
    }
}

struct FocusDashboard: View {
    @Environment(WidgetUI.self) private var ui
    @Environment(FocusStore.self) private var focus
    @Environment(Clock.self) private var clock
    @Environment(AppSettings.self) private var settings
    @Environment(TimerStore.self) private var timer

    var body: some View {
        VStack(spacing: 15) {
            HStack {
                Button { ui.home() } label: { Label("Focus block", systemImage: "scope").font(.headline) }
                WindowDragArea().frame(maxWidth: .infinity).frame(height: 26)
                SoundMenu()
                Button { ui.collapse() } label: { Image(systemName: "chevron.up") }
            }
            if let block = focus.block, let owner = timer.clock(block.ownerID) {
                let left = Int(block.remaining(at: clock.now).rounded(.up))
                ZStack {
                    Landscape(dark: true)
                    HStack {
                        VStack(alignment: .leading, spacing: 9) {
                            Text(owner.title).font(.title2.bold()).lineLimit(1)
                            Text(String(format: "%02d:%02d", left / 60, left % 60))
                                .font(.system(size: 46, weight: .bold).monospacedDigit())
                            Text(block.pausedAt == nil ? "left of \(Int(block.length/60)) min" : "Paused")
                            ProgressView(value: block.progress(at: clock.now)).tint(.mint)
                        }
                        Spacer()
                        if settings.petEnabled { PetPortrait(size: 155, pose: "Work") }
                    }.padding(18)
                }.frame(height: 188).clipShape(.rect(cornerRadius: 16))
                HStack {
                    VStack(alignment: .leading) {
                        Text("Next step").foregroundStyle(.white.opacity(0.75))
                        Text(owner.draft.nextStep ?? "Add a step in Timer details").lineLimit(2)
                    }
                    Spacer()
                    Button(block.pausedAt == nil ? "Pause" : "Resume") {
                        if block.pausedAt == nil { focus.pauseBlock() } else { focus.resumeBlock() }
                    }
                    Button("End block") { focus.stopBlock(leaveRunning: true); ui.home() }
                        .padding(10).background(.white.opacity(0.14), in: .rect(cornerRadius: 10))
                }
                Divider().overlay(.white.opacity(0.2))
                HStack {
                    Text((owner.session.isRunning ? "Tracking " : "Paused ") + owner.elapsed(clock.now))
                    Spacer()
                    Button("\(timer.running.count) running  ›") { ui.home() }
                }.font(.caption)
            }
        }.buttonStyle(.plain).padding(20).foregroundStyle(.white).background(Theme.night)
    }
}

struct IdleDecisionView: View {
    @Environment(IdleMonitor.self) private var idle
    @Environment(TimerStore.self) private var timer
    @State private var excluded = Set<UUID>()
    var body: some View {
        if let away = idle.pending {
            VStack(alignment: .leading, spacing: 8) {
                Text("Away \(away.start.formatted(date: .omitted, time: .shortened)) – \(away.end.formatted(date: .omitted, time: .shortened))").bold()
                ForEach(timer.clocks.filter { away.affected.contains($0.id) }) { item in
                    Toggle("Remove from \(item.title)", isOn: Binding(get: { excluded.contains(item.id) }, set: { value in
                        if value { excluded.insert(item.id) } else { excluded.remove(item.id) }
                    }))
                }
                Button(excluded.isEmpty ? "Keep all" : "Apply correction") { idle.resolve(excluding: excluded) }
            }.padding(10).frame(maxWidth: .infinity, alignment: .leading).background(Theme.lavender, in: .rect(cornerRadius: 12)).padding(.horizontal)
        }
    }
}
