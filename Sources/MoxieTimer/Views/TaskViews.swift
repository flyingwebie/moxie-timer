import SwiftUI

/// All open Moxie tasks, grouped by when they're due.
struct TaskListView: View {
    let standaloneIDs: Set<String>
    @Environment(ReportStore.self) private var reports
    @Environment(Clock.self) private var clock
    @Environment(TaskInbox.self) private var inbox
    @Environment(FocusStore.self) private var focus
    @Environment(WidgetUI.self) private var ui
    @Environment(MoxieLiveTimer.self) private var live

    @Environment(TimerStore.self) private var timer
    @Environment(AppSettings.self) private var settings
    @State private var query = ""
    @FocusState private var searching: Bool

    var body: some View {
        @Bindable var inbox = inbox
        let maintenance = maintenanceItems

        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Label("Moxie tasks", systemImage: "checklist").font(.headline)
                WindowDragArea().frame(maxWidth: .infinity).frame(height: 24)
                if inbox.isLoading {
                    ProgressView().controlSize(.small)
                } else {
                    Button { Task { await inbox.refresh(mcp: live.isActive ? live.mcp : nil) } } label: { Image(systemName: "arrow.clockwise") }
                        .buttonStyle(.plain)
                        .foregroundStyle(Theme.muted)
                        .help("Reload from Moxie")
                }
                Button { ui.route = .addTask } label: { Image(systemName: "plus") }
                    .buttonStyle(.plain)
                    .foregroundStyle(Theme.navy)
                    .help("New task")
            }

            FieldBox {
                HStack(spacing: 6) {
                    Image(systemName: "magnifyingglass").foregroundStyle(Theme.muted)
                    TextField("Find a task, project or ticket", text: $query).textFieldStyle(.plain).focused($searching)
                    Button("⌘F") { searching = true }.keyboardShortcut("f").buttonStyle(.plain)
                }
            }

            HStack(spacing: 14) {
                Toggle("Only mine", isOn: $inbox.onlyMine)
                Toggle("Include tickets", isOn: $inbox.includeTickets)
            }
            .toggleStyle(.switch)
            .tint(Theme.navy)
            .controlSize(.mini)
            .font(.system(size: 12))

            InboxFilterBar()

            if let banner = focus.banner {
                CelebrationBanner(message: banner) { focus.banner = nil }
            }
            if let error = inbox.lastError {
                ErrorBanner(message: error) { inbox.lastError = nil }
            }

            HStack {
                if settings.isConfigured { AddTaskRow() } else { Button("+  Add a local task") { ui.compose() }.buttonStyle(.link); Spacer() }
                Button("Pick for me") {
                    if let first = maintenance.first(where: { $0.item.due(at: clock.now) }) {
                        ui.compose(first.item.draft(first.work))
                    } else if let task = groups.first?.tasks.first { ui.compose(task.timerDraft) }
                    else if let first = maintenance.first { ui.compose(first.item.draft(first.work)) }
                }.buttonStyle(.link).disabled(groups.isEmpty && maintenance.isEmpty)
            }

            ScrollView {
                LazyVStack(alignment: .leading, spacing: 0, pinnedViews: [.sectionHeaders]) {
                    if !timer.clocks.isEmpty {
                        CapsLabel("In progress").padding(.vertical, 6)
                        ForEach(timer.clocks.filter { matches($0.draft) }) { item in
                            ClockRow(item: item)
                        }
                    }
                    if !maintenance.isEmpty {
                        CapsLabel("Monthly maintenance").padding(.vertical, 8)
                        ForEach(maintenance) { row in
                            let item = row.item
                            HStack {
                                Button { reports.toggle(row.work, in: item) } label: { Image(systemName: "circle") }
                                    .help("Mark \(row.work.rawValue) complete for this cycle")
                                Button { reports.selected = item.plan.id; ui.route = .reports } label: {
                                    VStack(alignment: .leading, spacing: 3) {
                                        Text(row.work.rawValue).bold()
                                        Text(item.plan.client.name + " · " + item.project.name).font(.caption).foregroundStyle(Theme.muted)
                                    }.lineLimit(1)
                                }
                                Spacer()
                                Text("By " + ReportCycle.format(item.cycle.end.addingTimeInterval(-1), "d MMM"))
                                    .font(.caption.bold()).foregroundStyle(item.due(at: clock.now) ? Theme.danger : Theme.muted)
                                Button("Start") { ui.compose(item.draft(row.work)) }.buttonStyle(ChipButtonStyle())
                            }.buttonStyle(.plain).padding(.vertical, 6)
                            Divider()
                        }
                    }
                    if !timer.saved.isEmpty {
                        CapsLabel("Up next").padding(.vertical, 6)
                        ForEach(timer.saved.filter(matches), id: \.self) { draft in
                            HStack {
                                Text(draft.title).lineLimit(1)
                                Spacer()
                                Button("Start") { ui.compose(draft) }.buttonStyle(ChipButtonStyle())
                                Button { timer.removeSaved(draft) } label: { Image(systemName: "xmark") }
                                    .buttonStyle(.plain).help("Remove from Up next")
                            }.padding(.vertical, 6)
                        }
                    }
                    ForEach(groups, id: \.title) { group in
                        Section {
                            ForEach(group.tasks) { task in
                                TaskRow(task: task, isNew: inbox.justAdded.contains(task.id)) {
                                    ui.compose(task.timerDraft)
                                }
                            }
                        } header: {
                            HStack {
                                CapsLabel(group.title)
                                Spacer()
                                Text("\(group.tasks.count)").font(.system(size: 11)).foregroundStyle(Theme.faint)
                            }
                            .padding(.vertical, 6)
                            .background(.white)
                        }
                    }
                    if groups.isEmpty && !inbox.isLoading && maintenance.isEmpty && timer.saved.isEmpty && timer.clocks.isEmpty {
                        Text(query.isEmpty ? "No open tasks in Moxie." : "No tasks match “\(query)”.")
                            .font(.system(size: 12))
                            .foregroundStyle(Theme.muted)
                            .padding(.vertical, 30)
                            .frame(maxWidth: .infinity)
                    }
                }
            }
            .frame(maxHeight: .infinity)
        }
        .padding(16)
        .task { if settings.isConfigured { await inbox.refreshIfStale(mcp: live.isActive ? live.mcp : nil) } }
    }

    private struct Maintenance: Identifiable {
        let item: SLAReminder
        let work: SLAWork
        var id: String { item.completionID(work) }
    }

    private var maintenanceItems: [Maintenance] {
        reports.reminders(at: clock.now).flatMap { item in
            item.remaining.filter { matches(item.draft($0)) }.map { Maintenance(item: item, work: $0) }
        }
    }

    private func matches(_ draft: EntryDraft) -> Bool {
        (inbox.filterClient == nil || inbox.filterClient?.id == draft.client?.id) &&
        (inbox.filterProject == nil || inbox.filterProject?.id == draft.project?.id) &&
        (query.isEmpty || [draft.title, draft.client?.name, draft.project?.name].compactMap { $0 }.joined(separator: " ").localizedCaseInsensitiveContains(query))
    }

    private struct Group {
        let title: String
        let tasks: [MoxieTask]
    }

    private var groups: [Group] {
        let q = query.trimmingCharacters(in: .whitespaces)
        let tasks = inbox.visibleTasks.filter { task in
            guard !standaloneIDs.contains(task.id) else { return false }
            return q.isEmpty || task.name.localizedCaseInsensitiveContains(q)
                || (task.client?.name ?? "").localizedCaseInsensitiveContains(q)
                || (task.project?.name ?? "").localizedCaseInsensitiveContains(q)
        }
        let calendar = Calendar.current
        let today = calendar.startOfDay(for: .now)
        func bucket(_ task: MoxieTask) -> Int {
            guard let due = task.due else { return 4 }
            let days = calendar.dateComponents([.day], from: today, to: due).day ?? 0
            switch days {
            case ..<0: return 0
            case 0: return 1
            case 1...7: return 2
            default: return 3
            }
        }
        let titles = ["Overdue", "Today", "This week", "Later", "No due date"]
        let grouped = Dictionary(grouping: tasks, by: bucket)
        return (0..<titles.count).compactMap { index in
            guard let items = grouped[index], !items.isEmpty else { return nil }
            return Group(title: titles[index], tasks: items)
        }
    }
}

/// Quick capture (also opened with the global hotkey): get the thought out of your head and into Moxie.
struct CaptureView: View {
    @Environment(TaskInbox.self) private var inbox
    @Environment(FocusStore.self) private var focus
    @Environment(TimerStore.self) private var timer
    @Environment(Catalog.self) private var catalog
    @Environment(WidgetUI.self) private var ui

    @State private var name = ""
    @State private var draft = EntryDraft()
    @State private var dueChoice: DueChoice = .none
    @State private var isSaving = false
    @State private var error: String?
    @State private var didPrefill = false
    @FocusState private var nameFocused: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                Button { ui.route = .tasks } label: {
                    Label("Capture a task", systemImage: "chevron.left")
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundStyle(Theme.ink)
                }
                .buttonStyle(.plain)
                WindowDragArea().frame(maxWidth: .infinity).frame(height: 24)
                Text(HotKey.captureDescription)
                    .font(.system(size: 10, weight: .semibold).monospaced())
                    .foregroundStyle(Theme.faint)
            }

            FieldBox {
                TextField("What needs doing?", text: $name)
                    .textFieldStyle(.plain)
                    .font(.system(size: 15))
                    .focused($nameFocused)
                    .onSubmit { save(focusNow: true) }
            }

            VStack(alignment: .leading, spacing: 10) {
                if draft.client == nil, let current = currentLink {
                    Button {
                        draft.setClient(current.client)
                        if let project = current.project { draft.setProject(project) }
                    } label: {
                        Label("Use current: \([current.client.name, current.project?.name].compactMap { $0 }.joined(separator: " · "))",
                              systemImage: "link")
                            .lineLimit(1)
                    }
                    .buttonStyle(ChipButtonStyle())
                }

                linkField("Client") {
                    SearchPicker(
                        icon: "person.2", placeholder: "No client",
                        selection: draft.client?.name, items: catalog.clients, title: \.name,
                        isLoading: catalog.isLoading("clients"),
                        onOpen: { await catalog.loadClients() },
                        onRefresh: { await catalog.loadClients(force: true) },
                        onSelect: { client in
                            draft.setClient(client.map { Ref(id: $0.id, name: $0.name) })
                            if let ref = draft.client { Task { await catalog.loadProjects(for: ref) } }
                        }
                    )
                }
                linkField("Project") {
                    SearchPicker(
                        icon: "folder", placeholder: draft.client == nil ? "Pick a client first" : "No project",
                        selection: draft.project?.name,
                        items: draft.client.flatMap { catalog.projectsByClient[$0.id] } ?? [], title: \.name,
                        badge: { $0.isActive ? nil : "Completed" },
                        isLoading: draft.client.map { catalog.isLoading("projects:\($0.id)") } ?? false,
                        disabled: draft.client == nil,
                        onOpen: { if let c = draft.client { await catalog.loadProjects(for: c) } },
                        onRefresh: { if let c = draft.client { await catalog.loadProjects(for: c, force: true) } },
                        onSelect: { project in draft.setProject(project.map { Ref(id: $0.id, name: $0.name) }) }
                    )
                }
                Text("Leave both empty to add the task without a client or project.")
                    .font(.system(size: 10))
                    .foregroundStyle(Theme.faint)
            }

            HStack(spacing: 6) {
                ForEach(DueChoice.allCases) { choice in
                    Button { dueChoice = choice } label: {
                        Text(choice.title)
                            .font(.system(size: 12, weight: dueChoice == choice ? .bold : .medium))
                            .foregroundStyle(dueChoice == choice ? .white : Theme.ink.opacity(0.8))
                            .padding(.horizontal, 10)
                            .frame(height: 26)
                            .background(Capsule().fill(dueChoice == choice ? Theme.navy : .white))
                            .overlay(Capsule().strokeBorder(dueChoice == choice ? .clear : Theme.border))
                    }
                    .buttonStyle(.plain)
                }
            }

            if let error {
                ErrorBanner(message: error) { self.error = nil }
            }

            HStack(spacing: 8) {
                Button { save(focusNow: false) } label: {
                    Text("Add for later").frame(maxWidth: .infinity)
                }
                .buttonStyle(ChipButtonStyle())
                .frame(maxWidth: 150)
                .help("Add to Moxie and keep it in Up next")
                Button { save(focusNow: true) } label: {
                    HStack(spacing: 6) {
                        if isSaving { ProgressView().controlSize(.small).tint(.white) } else { Image(systemName: "play.fill") }
                        Text("Add & focus now")
                    }
                    .frame(maxWidth: .infinity)
                }
                .buttonStyle(PrimaryButtonStyle())
                .keyboardShortcut(.defaultAction)
                .help("Add to Moxie and start focusing on it (Enter)")
            }
            .disabled(isSaving || name.trimmingCharacters(in: .whitespaces).isEmpty)
        }
        .padding(16)
        .onAppear {
            nameFocused = true
            guard !didPrefill else { return }
            didPrefill = true
            // Start from the Up next filter (so the new task shows there); otherwise unlinked, with the
            // timer's client/project offered as a one-click chip.
            draft = EntryDraft()
            if let client = inbox.filterClient {
                draft.setClient(client)
                if let project = inbox.filterProject { draft.setProject(project) }
                Task { await catalog.loadProjects(for: client) }
            }
        }
    }

    /// The client/project the timer is currently on, offered as a shortcut.
    private var currentLink: (client: Ref, project: Ref?)? {
        guard let client = timer.draft.client else { return nil }
        return (client, timer.draft.project)
    }

    private func linkField<Content: View>(_ label: String, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 4) {
                CapsLabel(label)
                Text("· optional").font(.system(size: 10)).foregroundStyle(Theme.faint)
            }
            content()
                .padding(.horizontal, 12)
                .background(RoundedRectangle(cornerRadius: 10).fill(Theme.cream))
                .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(Theme.border))
        }
    }

    private var dueDate: Date? { dueChoice.date }

    private func save(focusNow: Bool) {
        let trimmed = name.trimmingCharacters(in: .whitespaces)
        guard !trimmed.isEmpty, !isSaving else { return }
        isSaving = true
        error = nil
        Task {
            defer { isSaving = false }
            do {
                let task = try await inbox.create(name: trimmed, client: draft.client, project: draft.project, due: dueDate)
                name = ""
                if focusNow {
                    ui.compose(task.timerDraft)
                } else {
                    focus.banner = inbox.matchesFilter(task)
                        ? "Added “\(trimmed)” to Moxie — it’s pinned in your list."
                        : "Added “\(trimmed)” to Moxie. It's outside your current filter — clear the filter to see it."
                    ui.route = .tasks
                }
            } catch {
                self.error = error.localizedDescription
            }
        }
    }
}

/// "Client ▾  Project ▾" filter chips for the inbox. Lists only clients/projects with open items.
struct InboxFilterBar: View {
    @Environment(TaskInbox.self) private var inbox
    @Environment(Catalog.self) private var catalog
    @Environment(MoxieLiveTimer.self) private var live

    var body: some View {
        HStack(spacing: 6) {
            Image(systemName: "line.3.horizontal.decrease")
                .font(.system(size: 10, weight: .bold))
                .foregroundStyle(inbox.isFiltered ? Theme.navy : Theme.faint)
            Menu {
                Button("All clients") { inbox.filterClient = nil }
                Divider()
                ForEach(inbox.filterClients, id: \.ref.id) { item in
                    Button("\(item.ref.name)  (\(item.count))") { inbox.filterClient = item.ref }
                }
            } label: {
                chip(inbox.filterClient?.name ?? "All clients", active: inbox.filterClient != nil)
            }
            .menuStyle(.button)
            .buttonStyle(.plain)
            .menuIndicator(.hidden)
            .fixedSize()

            Menu {
                Button("All projects") { inbox.filterProject = nil }
                Divider()
                ForEach(inbox.filterProjects, id: \.ref.id) { item in
                    Button("\(item.ref.name)  (\(item.count))") {
                        inbox.filterProject = item.ref
                    }
                }
            } label: {
                chip(inbox.filterProject?.name ?? "All projects", active: inbox.filterProject != nil)
            }
            .menuStyle(.button)
            .buttonStyle(.plain)
            .menuIndicator(.hidden)
            .fixedSize()
            .disabled(inbox.filterProjects.isEmpty)

            if inbox.isFiltered {
                Button {
                    inbox.filterClient = nil
                    inbox.filterProject = nil
                } label: {
                    Image(systemName: "xmark.circle.fill").font(.system(size: 12)).foregroundStyle(Theme.faint)
                }
                .buttonStyle(.plain)
                .help("Clear filter")
            }
            Spacer(minLength: 0)
            if inbox.isLoading || catalog.isLoading("clients") {
                ProgressView().controlSize(.mini)
            } else {
                Button {
                    Task {
                        // Clients/projects/tickets caches are dropped so pickers reload them too.
                        catalog.reset()
                        await catalog.loadClients(force: true)
                        await inbox.refresh(mcp: live.isActive ? live.mcp : nil)
                    }
                } label: {
                    Image(systemName: "arrow.clockwise").font(.system(size: 11, weight: .semibold)).foregroundStyle(Theme.muted)
                }
                .buttonStyle(.plain)
                .help("Reload clients, projects, tasks and tickets from Moxie")
            }
        }
    }

    private func chip(_ title: String, active: Bool) -> some View {
        HStack(spacing: 3) {
            Text(title).lineLimit(1).truncationMode(.tail).frame(maxWidth: 110, alignment: .leading)
            Image(systemName: "chevron.down").font(.system(size: 8, weight: .bold))
        }
        .font(.system(size: 11, weight: active ? .semibold : .regular))
        .foregroundStyle(active ? Theme.navy : Theme.ink.opacity(0.75))
        .padding(.horizontal, 8)
        .frame(height: 22)
        .background(Capsule().fill(active ? Theme.navy.opacity(0.1) : .white))
        .overlay(Capsule().strokeBorder(active ? Theme.navy.opacity(0.4) : Theme.border))
    }
}


/// Todoist-style quick add: type and press Enter. The task lands in Moxie, assigned to you, under the
/// current client/project filter, and stays pinned at the top of the list.
struct AddTaskRow: View {
    @Environment(TaskInbox.self) private var inbox
    @State private var name = ""
    @State private var saving = false
    @State private var error: String?
    @FocusState private var focused: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 10) {
                ZStack {
                    Circle().strokeBorder(Theme.faint, style: StrokeStyle(lineWidth: 1.5, dash: focused ? [] : [2.5, 2.5]))
                    if saving {
                        ProgressView().controlSize(.mini)
                    } else {
                        Image(systemName: "plus").font(.system(size: 8.5, weight: .heavy)).foregroundStyle(Theme.muted)
                    }
                }
                .frame(width: 18, height: 18)
                TextField(placeholder, text: $name)
                    .textFieldStyle(.plain)
                    .font(.system(size: 13))
                    .focused($focused)
                    .disabled(saving)
                    .onSubmit(add)
            }
            .padding(.leading, 8)
            .padding(.vertical, 7)
            .background(RoundedRectangle(cornerRadius: 6).fill(focused ? Theme.cream : .clear))
            if let error {
                ErrorBanner(message: error) { self.error = nil }
            }
        }
    }

    private var placeholder: String {
        if let project = inbox.filterProject { return "Add a task in \(project.name)…" }
        if let client = inbox.filterClient { return "Add a task for \(client.name)…" }
        return "Add a task…"
    }

    private func add() {
        let text = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty, !saving else { return }
        saving = true
        error = nil
        Task {
            defer { saving = false; focused = true }
            do {
                try await inbox.create(name: text, client: inbox.filterClient, project: inbox.filterProject, due: nil)
                name = ""
            } catch {
                self.error = error.localizedDescription
            }
        }
    }
}

extension MoxieTask {
    var timerDraft: EntryDraft {
        EntryDraft(client: clientRef, project: projectRef, task: isTicket ? nil : Ref(id: id, name: name),
                   ticket: sourceTicketId.map { Ref(id: $0, name: name) }, billable: !isStandalone)
    }
}
