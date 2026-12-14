import SwiftUI

struct TaskWorkspace: View {
    @State private var standalone: [MoxieTask] = []
    @Environment(WidgetUI.self) private var ui
    @Environment(FocusStore.self) private var focus
    @Environment(TimerStore.self) private var timer

    var body: some View {
        let focusing = ui.route == nil && ui.tab == .focus
        HStack(spacing: 0) {
            VStack(spacing: 0) {
                HStack {
                    Picker("Task view", selection: Binding(get: { focusing }, set: { showFocus in
                        if showFocus {
                            if let id = focus.block?.ownerID { timer.select(id) }
                            ui.home(.focus)
                        } else {
                            ui.route = .tasks
                        }
                    })) {
                        Text("List").tag(false)
                        Text(focus.block == nil ? "Focus" : "Focus •").tag(true)
                    }
                    .labelsHidden().pickerStyle(.segmented).frame(width: 188)
                    Spacer()
                    if let block = focus.block, let owner = timer.clock(block.ownerID) {
                        Button {
                            timer.select(owner.id)
                            ui.home(.focus)
                        } label: {
                            Label(owner.draft.title, systemImage: block.pausedAt == nil ? "scope" : "pause.circle")
                                .lineLimit(1)
                        }.buttonStyle(.link)
                    }
                }.padding(.horizontal, 16).padding(.top, 12)
                if focusing {
                    ScrollView { FocusTab() }
                } else {
                    TaskListView(standaloneIDs: Set(standalone.map(\.id)))
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
            Divider()
            StandalonePane(tasks: $standalone).frame(width: 368).background(Theme.cream)
        }
    }
}

private struct StandalonePane: View {
    @Environment(WidgetUI.self) private var ui
    @Environment(TimerStore.self) private var timer
    @Environment(Clock.self) private var clock
    @Environment(HistoryStore.self) private var history
    @Environment(AppSettings.self) private var settings
    @Environment(MoxieLiveTimer.self) private var live
    @Environment(TaskInbox.self) private var inbox
    @Binding var tasks: [MoxieTask]
    @State private var user: Int?
    @State private var title = ""
    @State private var due = DueChoice.none
    @State private var done = false
    @State private var busy = false
    @State private var error: String?
    @State private var remote: [String: TimeInterval] = [:]

    private var name: String { title.trimmingCharacters(in: .whitespacesAndNewlines) }

    var body: some View {
        let local = history.entries + timer.openEntries(at: clock.now)
        let totals = StandaloneTime.totals(local)
        let shown = tasks.filter { $0.isOpen != done }
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Label("Standalone tasks", systemImage: "checkmark.circle").font(.headline)
                Spacer()
                if busy { ProgressView().controlSize(.small) }
                else if live.isConnected && live.hasAccountAccess {
                    Button { Task { await refresh() } } label: { Image(systemName: "arrow.clockwise") }
                        .buttonStyle(.plain).help("Refresh my standalone tasks")
                }
            }
            Text("Assigned to you · Visible in your workspace").font(.caption).foregroundStyle(Theme.muted)
            if live.needsReconnect {
                Text("Moxie needs your permission to look up your workspace user. Reconnect and allow account access (read only).")
                    .font(.callout).fixedSize(horizontal: false, vertical: true)
                Button(live.isConnecting ? "Waiting for the browser…" : "Reconnect Moxie MCP") {
                    Task {
                        await live.connect()
                        error = live.lastError
                    }
                }.buttonStyle(ChipButtonStyle()).disabled(live.isConnecting)
            } else if live.isConnected && user == nil {
                // Signed in: what's missing (if anything) is the workspace email, not the connection.
                if !busy {
                    Button("Open Moxie account settings") {
                        ui.settingsPage = "Moxie account"
                        ui.route = .settings
                    }.buttonStyle(ChipButtonStyle())
                }
            } else if !live.isConnected {
                Button("Connect Moxie MCP") {
                    ui.settingsPage = "Moxie account"
                    ui.route = .settings
                }.buttonStyle(ChipButtonStyle()).disabled(busy)
            } else {
                VStack(spacing: 10) {
                    TextField("Add a standalone task…", text: $title).textFieldStyle(.plain).onSubmit(add)
                    HStack {
                        Picker("Due", selection: $due) {
                            ForEach(DueChoice.allCases) { choice in Text(choice.title).tag(choice) }
                        }.frame(width: 148)
                        Spacer()
                        Button("Add task", action: add).buttonStyle(ChipButtonStyle()).disabled(name.isEmpty)
                    }
                }.disabled(busy).padding(12).background(.white, in: .rect(cornerRadius: 12))
                Picker("Standalone tasks", selection: $done) {
                    Text("Open").tag(false)
                    Text("Completed").tag(true)
                }.labelsHidden().pickerStyle(.segmented)
            }
            if let error { ErrorBanner(message: error) { self.error = nil } }
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 8) {
                    if shown.isEmpty && !busy && user != nil {
                        Text(done ? "No completed tasks yet." : "No open standalone tasks.")
                            .foregroundStyle(Theme.muted).padding(.vertical, 14)
                    }
                    ForEach(shown) { task in
                        row(task, seconds: totals[task.id] ?? 0)
                    }
                    if !live.isConnected || user == nil {
                        ForEach(StandaloneTime.recordedTasks(local), id: \.id) { ref in
                            HStack {
                                Text(ref.name).lineLimit(2)
                                Spacer()
                                Text(DurationFormat.clock(totals[ref.id] ?? 0)).monospacedDigit()
                            }.padding(10).background(.white, in: .rect(cornerRadius: 10))
                        }
                    }
                }
            }
            Text("Time on this Mac includes open timers and entries awaiting review. New timers default to non-billable.")
                .font(.caption).foregroundStyle(Theme.muted)
        }
        .padding(16).frame(maxHeight: .infinity, alignment: .top)
        .task(id: live.isConnected && live.hasAccountAccess) {
            if live.isConnected && live.hasAccountAccess { await refresh() }
            else { user = nil; tasks = []; remote = [:] }
        }
        .onChange(of: inbox.justAdded) { _, added in
            guard let first = added.first, let task = inbox.tasks.first(where: { $0.id == first }),
                  task.isStandalone, task.timerDraft.standaloneID != nil, user != nil,
                  !tasks.contains(where: { $0.id == first }) else { return }
            tasks.insert(task, at: 0)
        }
    }

    private func row(_ task: MoxieTask, seconds: TimeInterval) -> some View {
        let active = timer.clocks.first { $0.draft.standaloneID == task.id }
        return VStack(alignment: .leading, spacing: 8) {
            HStack {
                Button {
                    Task { await finish(task) }
                } label: {
                    Image(systemName: task.isOpen ? "circle" : "checkmark.circle.fill")
                        .foregroundStyle(Theme.navy).font(.title3)
                }.buttonStyle(.plain).disabled(busy || active != nil || !task.isOpen)
                    .help(active == nil ? "Complete in Moxie" : "Stop the timer before completing")
                Text(task.name).fontWeight(.semibold).lineLimit(2)
                Spacer()
                if task.isOpen {
                    Button(active == nil ? "Start" : "View timer") {
                        if let active { timer.select(active.id); ui.home() }
                        else { ui.compose(task.timerDraft) }
                    }.buttonStyle(ChipButtonStyle())
                }
            }
            HStack {
                Label(DurationFormat.clock(seconds), systemImage: "timer").monospacedDigit()
                    .foregroundStyle(active == nil ? Theme.muted : Theme.navy)
                if let due = task.due, task.isOpen { DueBadge(date: due) }
                Spacer()
                Button("Moxie hours") {
                    Task { await loadTime(task) }
                }.buttonStyle(.link).disabled(busy)
            }.font(.caption)
            if let saved = remote[task.id] {
                Text("Saved in Moxie · " + DurationFormat.clock(saved)).font(.caption).foregroundStyle(Theme.muted)
            }
        }.padding(12).background(.white, in: .rect(cornerRadius: 12))
    }

    private func refresh() async {
        guard !busy else { return }
        busy = true
        defer { busy = false }
        do {
            let id = try await live.mcp.workspaceUser(email: settings.userEmail)
            let rows = try await live.mcp.standaloneTasks(user: id)
            try Task.checkCancellation()
            user = id
            tasks = rows
            remote = [:]
            error = nil
        } catch is CancellationError {} catch { self.error = error.localizedDescription }
    }

    private func add() {
        guard let user, !name.isEmpty, !busy else { return }
        busy = true
        error = nil
        Task {
            defer { busy = false }
            do {
                let task = try await live.mcp.createStandalone(name: name, due: due.date, user: user)
                tasks.insert(task, at: 0)
                title = ""
                due = .none
                done = false
            } catch { self.error = error.localizedDescription }
        }
    }

    private func finish(_ task: MoxieTask) async {
        guard !busy else { return }
        busy = true
        defer { busy = false }
        do {
            try await live.mcp.finishStandalone(task)
            if let i = tasks.firstIndex(where: { $0.id == task.id }) { tasks[i].completed = Date.now.formatted(.iso8601) }
            inbox.removeCompletedTask(task.id)
            error = nil
        } catch { self.error = error.localizedDescription }
    }

    private func loadTime(_ task: MoxieTask) async {
        guard let user, !busy else { return }
        busy = true
        defer { busy = false }
        do {
            remote[task.id] = try await live.mcp.taskHours(id: task.id, user: user)
            error = nil
        } catch { self.error = error.localizedDescription }
    }
}

enum StandaloneTime {
    static func totals(_ rows: [LoggedEntry]) -> [String: TimeInterval] {
        var groups: [String: [LoggedEntry]] = [:]
        for row in rows {
            if let id = row.draft.standaloneID { groups[id, default: []].append(row) }
        }
        return groups.mapValues { Billing.tracked($0) }
    }

    static func recordedTasks(_ rows: [LoggedEntry]) -> [Ref] {
        var seen = Set<String>()
        return rows.compactMap {
            guard let id = $0.draft.standaloneID, seen.insert(id).inserted else { return nil }
            return $0.draft.task
        }
    }
}
