import SwiftUI

/// Project tasks and standalone tasks, side by side and equally wide.
struct TaskWorkspace: View {
    @Environment(WidgetUI.self) private var ui
    @Environment(FocusStore.self) private var focus
    @Environment(TimerStore.self) private var timer
    @Environment(TaskInbox.self) private var inbox
    @Environment(Clock.self) private var clock
    @FocusState private var searching: Bool
    @State private var options = false

    var body: some View {
        let focusing = ui.route == nil && ui.tab == .focus
        let narrow = ui.expandedSize.width < 860
        let layout = narrow ? AnyLayout(VStackLayout(spacing: 0)) : AnyLayout(HStackLayout(spacing: 0))
        VStack(spacing: 0) {
            bar(focusing: focusing)
            Divider()
            layout {
                Group {
                    if focusing {
                        ScrollView { VStack(spacing: 10) { CompanionMessage(); FocusTab() }.padding(.top, 12) }
                    } else {
                        TaskListView(standaloneIDs: Set(inbox.standaloneTasks.map(\.id)))
                    }
                }.frame(minWidth: 0, maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
                Divider()
                StandalonePane().frame(minWidth: 0, maxWidth: .infinity, maxHeight: .infinity, alignment: .top).background(Theme.lavender.opacity(0.65))
            }
        }
    }

    private func bar(focusing: Bool) -> some View {
        HStack(spacing: 10) {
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
            }.labelsHidden().pickerStyle(.segmented).frame(width: 150)
            HStack(spacing: 6) {
                Image(systemName: "magnifyingglass").foregroundStyle(Theme.muted)
                TextField("Find a task, client or project", text: Binding(get: { ui.taskSearch }, set: { ui.taskSearch = $0 }))
                    .textFieldStyle(.plain).focused($searching)
                if !ui.taskSearch.isEmpty {
                    Button { ui.taskSearch = "" } label: { Image(systemName: "xmark.circle.fill") }.buttonStyle(.plain).foregroundStyle(Theme.muted).help("Clear search")
                } else {
                    Button("⌘F") { searching = true }.keyboardShortcut("f").buttonStyle(.plain).font(.caption).foregroundStyle(Theme.muted)
                }
            }.padding(.horizontal, 11).frame(height: 32).background(Theme.cream, in: .rect(cornerRadius: 9))
                .overlay(RoundedRectangle(cornerRadius: 9).strokeBorder(Theme.border))
            Button { pick() } label: { Label("Pick for me", systemImage: "wand.and.stars") }.buttonStyle(ChipButtonStyle())
                .help("Open the most urgent task, project or standalone")
            Button { options = true } label: { Label("Cards", systemImage: "slider.horizontal.3") }.buttonStyle(ChipButtonStyle())
                .help("Choose what the task cards show")
                .popover(isPresented: $options, arrowEdge: .bottom) {
                    VStack(alignment: .leading, spacing: 12) {
                        Text("What task cards show").font(.headline)
                        TaskCardOptions()
                    }.padding(16).frame(width: 400).foregroundStyle(Theme.ink).background(Theme.cream)
                }
        }.padding(.horizontal, 16).frame(height: 50)
    }

    private func pick() {
        if let task = NextJob.tasks(inbox: inbox, now: clock.minute).first { ui.compose(task.timerDraft) } else { ui.compose() }
    }
}

/// Tasks without a client or project. As visible as project work, because they're just as easy to forget.
struct StandalonePane: View {
    /// Leaves out the add form and the completed list, for the main screen.
    var brief = false
    @Environment(WidgetUI.self) private var ui
    @Environment(TimerStore.self) private var timer
    @Environment(Clock.self) private var clock
    @Environment(HistoryStore.self) private var history
    @Environment(MoxieLiveTimer.self) private var live
    @Environment(TaskInbox.self) private var inbox
    @State private var title = ""
    @State private var due = DueChoice.none
    @State private var done = false

    private var name: String { title.trimmingCharacters(in: .whitespacesAndNewlines) }
    private var query: String { brief ? "" : ui.taskSearch.trimmingCharacters(in: .whitespaces) }

    var body: some View {
        let local = history.entries + timer.openEntries(at: clock.minute)
        let totals = StandaloneTime.totals(local)
        let open = inbox.standaloneTasks.filter(\.isOpen)
        let shown = (done && !brief ? inbox.standaloneTasks.filter { !$0.isOpen } : TaskInbox.ranked(open, now: clock.minute) { inbox.isFlagged($0) })
            .filter { query.isEmpty || $0.name.localizedCaseInsensitiveContains(query) }
        VStack(alignment: .leading, spacing: 11) {
            HStack(spacing: 8) {
                Label("Standalone tasks", systemImage: "checkmark.circle").font(.system(size: 15, weight: .bold))
                Text("\(open.count)").font(.system(size: 11.5, weight: .bold)).monospacedDigit().foregroundStyle(.white)
                    .padding(.horizontal, 8).frame(height: 20).background(Theme.navy, in: .capsule).accessibilityLabel("\(open.count) open")
                Spacer(minLength: 0)
                if inbox.standaloneLoading { ProgressView().controlSize(.small) }
                if !brief, live.isConnected {
                    Picker("Standalone tasks", selection: $done) {
                        Text("Open").tag(false)
                        Text("Completed").tag(true)
                    }.labelsHidden().pickerStyle(.segmented).fixedSize()
                }
            }
            connection
            if live.isConnected && live.hasAccountAccess && !live.needsReconnect && inbox.standaloneUserId != nil { addField }
            if let error = inbox.standaloneError { ErrorBanner(message: error) { inbox.standaloneError = nil } }
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 7) {
                    ForEach(groups(shown), id: \.title) { group in
                        if !group.title.isEmpty {
                            HStack {
                                CapsLabel(group.title)
                                Spacer()
                                Text("\(group.tasks.count)").font(.system(size: 11, weight: .semibold)).foregroundStyle(Theme.muted)
                            }.padding(.top, 5)
                        }
                        ForEach(group.tasks) { TaskCard(task: $0, tracked: totals[$0.id] ?? 0) }
                    }
                    if shown.isEmpty && !inbox.standaloneLoading && inbox.standaloneUserId != nil {
                        Text(!query.isEmpty ? "No standalone tasks match “\(query)”." : done ? "No completed tasks yet." : "Nothing here. Add small jobs that don’t belong to a client.")
                            .font(.system(size: 12.5)).foregroundStyle(Theme.muted).padding(.vertical, 24).frame(maxWidth: .infinity)
                    }
                    if inbox.standaloneTasks.isEmpty, !live.isConnected || inbox.standaloneUserId == nil {
                        ForEach(StandaloneTime.recordedTasks(local), id: \.id) { ref in
                            HStack {
                                Text(ref.name).lineLimit(2)
                                Spacer()
                                Text(DurationFormat.clock(totals[ref.id] ?? 0)).monospacedDigit()
                            }.padding(11).background(.white, in: .rect(cornerRadius: 12))
                        }
                    }
                }.padding(.horizontal, 1).padding(.bottom, 8)
            }
        }
        .padding(16).frame(maxHeight: .infinity, alignment: .top)
        .task(id: live.isConnected && live.hasAccountAccess) {
            if live.isConnected && live.hasAccountAccess { await inbox.refreshStandaloneIfStale(mcp: live.mcp) }
            else if inbox.standaloneUserId != nil { inbox.clearStandalone() }
        }
        .onChange(of: inbox.justAdded) { _, added in
            guard let first = added.first, let task = inbox.tasks.first(where: { $0.id == first }) else { return }
            inbox.syncNewlyAddedStandalone(task)
        }
    }

    private func groups(_ tasks: [MoxieTask]) -> [(title: String, tasks: [MoxieTask])] {
        guard !done || brief else { return [("", tasks)] }
        let today = Calendar.current.startOfDay(for: clock.minute)
        let titles = ["Overdue", "Today", "Coming up", "No due date"]
        let grouped = Dictionary(grouping: tasks) { task -> Int in
            guard let due = task.due else { return 3 }
            return due < today ? 0 : Calendar.current.isDate(due, inSameDayAs: today) ? 1 : 2
        }
        return titles.indices.compactMap { index in grouped[index].map { (titles[index], $0) } }
    }

    /// What's missing when Moxie can't list them yet.
    @ViewBuilder private var connection: some View {
        if live.needsReconnect {
            Text("Moxie needs your permission to look up your workspace user. Reconnect and allow account access (read only).")
                .font(.callout).fixedSize(horizontal: false, vertical: true)
            Button(live.isConnecting ? "Waiting for the browser…" : "Reconnect Moxie MCP") {
                Task {
                    await live.connect()
                    inbox.standaloneError = live.lastError
                }
            }.buttonStyle(ChipButtonStyle()).disabled(live.isConnecting)
        } else if live.isConnected && inbox.standaloneUserId == nil {
            // Signed in: what's missing (if anything) is the workspace email, not the connection.
            if !inbox.standaloneLoading {
                Button("Open Moxie account settings") {
                    ui.settingsPage = "Moxie account"
                    ui.route = .settings
                }.buttonStyle(ChipButtonStyle())
            }
        } else if !live.isConnected, inbox.standaloneTasks.isEmpty {
            Text("Connect Moxie MCP to see and add standalone tasks.").font(.callout).foregroundStyle(Theme.muted)
            Button("Connect Moxie MCP") {
                ui.settingsPage = "Moxie account"
                ui.route = .settings
            }.buttonStyle(ChipButtonStyle()).disabled(inbox.standaloneLoading)
        }
    }

    private var addField: some View {
        HStack(spacing: 8) {
            Image(systemName: "plus.circle.fill").foregroundStyle(Theme.navy)
            TextField("Add a standalone task…", text: $title).textFieldStyle(.plain).onSubmit(add)
            if !name.isEmpty {
                Picker("Due", selection: $due) {
                    ForEach(DueChoice.allCases) { choice in Text(choice.title).tag(choice) }
                }.labelsHidden().fixedSize()
                Button("Add", action: add).buttonStyle(ComicButtonStyle(filled: true))
            }
        }.padding(.horizontal, 11).frame(height: 40).background(.white, in: .rect(cornerRadius: 11))
            .overlay(RoundedRectangle(cornerRadius: 11).strokeBorder(Theme.navy.opacity(0.35)))
            .disabled(inbox.standaloneLoading)
    }

    private func add() {
        guard inbox.standaloneUserId != nil, !name.isEmpty, !inbox.standaloneLoading else { return }
        let titleToAdd = name
        let dueDate = due.date
        Task {
            do {
                try await inbox.addStandalone(name: titleToAdd, due: dueDate, mcp: live.mcp)
                title = ""
                due = .none
                done = false
            } catch {
                inbox.standaloneError = error.localizedDescription
            }
        }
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
