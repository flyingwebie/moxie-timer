import SwiftUI

/// Time already recorded on this Mac per task or ticket, open timers included. Worked out once per list, not per card.
enum TrackedTime {
    static func totals(_ rows: [LoggedEntry]) -> [String: TimeInterval] {
        var groups: [String: [LoggedEntry]] = [:]
        for row in rows {
            if let id = row.draft.task?.id ?? row.draft.ticket.map({ "ticket:" + $0.id }) { groups[id, default: []].append(row) }
        }
        return groups.mapValues { Billing.tracked($0) }
    }
}

/// A task you can start, open or tick off. What it shows is chosen in Settings → Views.
struct TaskCard: View {
    let task: MoxieTask
    var isNew = false
    var tracked: TimeInterval = 0
    /// Overrides the saved choice, for the live example in Settings.
    var fields: Set<TaskCardField>?
    var compact: Bool?
    var isExample = false
    @Environment(AppSettings.self) private var settings
    @Environment(FocusStore.self) private var focus
    @Environment(TaskInbox.self) private var inbox
    @Environment(MoxieLiveTimer.self) private var live
    @Environment(TimerStore.self) private var timer
    @Environment(WidgetUI.self) private var ui
    @Environment(Clock.self) private var clock
    @State private var hovering = false
    /// Ticked but not yet sent: Moxie is only updated after a short undo window.
    @State private var checked = false
    @State private var pending: Task<Void, Never>?
    @State private var showMakeTask = false

    private var shown: Set<TaskCardField> { fields ?? settings.taskCard }
    private var tight: Bool { compact ?? settings.compactTaskCards }
    private var active: WorkClock? {
        timer.clocks.first { task.isTicket ? $0.draft.ticket?.id == task.sourceTicketId : $0.draft.task?.id == task.id }
    }

    var body: some View {
        let active = isExample ? nil : active
        HStack(alignment: .top, spacing: 10) {
            TodoCheckbox(color: ring, checked: checked || !task.isOpen) { if task.isOpen { toggle() } }
                .padding(.top, 1)
                .disabled(!task.isOpen || active != nil)
                .help(active != nil ? "Stop the timer before completing" : checked ? "Undo" : task.isTicket ? "Close this ticket in Moxie" : "Complete in Moxie")
            Button(action: open) {
                VStack(alignment: .leading, spacing: tight ? 4 : 7) {
                    HStack(alignment: .firstTextBaseline, spacing: 6) {
                        Text(task.name).font(.system(size: 13.5, weight: .semibold)).lineLimit(tight ? 1 : 2)
                            .multilineTextAlignment(.leading).strikethrough(checked || !task.isOpen, color: Theme.faint)
                            .foregroundStyle(checked || !task.isOpen ? Theme.muted : Theme.ink)
                        if isNew, !checked { tag("New", color: Theme.running) }
                    }
                    if !place.isEmpty {
                        HStack(spacing: 6) {
                            if shown.contains(.client), let client = task.client?.name { ClientAvatar(name: client, size: 16) }
                            Text(place).font(.system(size: 11.5, weight: .medium)).foregroundStyle(Theme.muted).lineLimit(1)
                        }
                    }
                    if !tight, shown.contains(.notes), let notes = notes {
                        Text(notes).font(.system(size: 11.5)).foregroundStyle(Theme.muted).lineLimit(2).multilineTextAlignment(.leading)
                    }
                    let facts = facts(active)
                    if !facts.isEmpty {
                        TagFlow(spacing: 5) { ForEach(facts) { fact in tag(fact.text, icon: fact.icon, color: fact.color) } }
                    }
                }.frame(maxWidth: .infinity, alignment: .leading).contentShape(Rectangle())
            }.buttonStyle(.plain).help(task.name)
            trailing(active)
        }
        .padding(.horizontal, 11).padding(.vertical, tight ? 8 : 11)
        .background(active?.session.isRunning == true ? Theme.lavender : .white, in: .rect(cornerRadius: 12))
        .overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(active != nil ? Theme.navy.opacity(0.5) : hovering ? Theme.navy.opacity(0.4) : Theme.border))
        .shadow(color: .black.opacity(hovering ? 0.08 : 0.03), radius: hovering ? 5 : 2, y: 1)
        .animation(.easeOut(duration: 0.15), value: hovering)
        .animation(.easeOut(duration: 0.15), value: checked)
        .onHover { hovering = $0 }
        .contextMenu {
            Button("Open") { open() }
            if task.isTicket, live.isActive { Button("Make a task from this ticket") { showMakeTask = true } }
            if task.isStandalone, live.isConnected, inbox.standaloneUserId != nil {
                Button("Check its hours in Moxie") { Task { await inbox.loadStandaloneHours(task, mcp: live.mcp) } }
            }
            Divider()
            Button("Choose what cards show…") { ui.settingsPage = "Views"; ui.route = .settings }
        }
        .sheet(isPresented: $showMakeTask) { MakeTaskFromTicketSheet(ticket: task) }
        .allowsHitTesting(!isExample)
        .accessibilityElement(children: .contain)
    }

    // MARK: What it shows

    private struct Fact: Identifiable {
        let text: String, icon: String?, color: Color
        var id: String { text }
    }

    private var place: String {
        [shown.contains(.client) ? task.client?.name : nil, shown.contains(.project) ? task.project?.name : nil]
            .compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: " · ")
    }

    private var notes: String? { task.plainNotes }

    private func facts(_ active: WorkClock?) -> [Fact] {
        var facts: [Fact] = []
        if task.isTicket { facts.append(Fact(text: "Ticket", icon: "ticket", color: Theme.warmup)) }
        if shown.contains(.due), let due = task.due, task.isOpen {
            let badge = DueBadge(date: due)
            facts.append(Fact(text: badge.label, icon: "calendar", color: badge.color))
        }
        if shown.contains(.priority), let priority = priority { facts.append(priority) }
        if shown.contains(.status), let status = task.status, !status.isEmpty { facts.append(Fact(text: status, icon: "circle.dashed", color: Theme.muted)) }
        if shown.contains(.tracked) {
            let seconds = tracked
            if seconds >= 60 { facts.append(Fact(text: DurationFormat.short(seconds), icon: "timer", color: Theme.navy)) }
            if let saved = inbox.standaloneRemoteHours[task.id], saved >= 60 {
                facts.append(Fact(text: DurationFormat.short(saved) + " in Moxie", icon: "checkmark.icloud", color: Theme.mint))
            }
        }
        if shown.contains(.reason), let reason = inbox.moxieReason(for: task) { facts.append(Fact(text: reason, icon: "sparkles", color: Theme.navy)) }
        if shown.contains(.age), let age = age { facts.append(Fact(text: age, icon: "hourglass", color: Theme.muted)) }
        return facts
    }

    private var priority: Fact? {
        switch task.priorityRank {
        case 4: return Fact(text: "Urgent", icon: "flag.fill", color: Theme.danger)
        case 3: return Fact(text: "High", icon: "flag.fill", color: Theme.onBreak)
        case 2: return Fact(text: "Medium", icon: "flag", color: Color(red: 0.25, green: 0.45, blue: 0.85))
        default: return nil
        }
    }

    private var age: String? {
        guard let created = task.created.flatMap(MoxieMCP.parseDate) else { return nil }
        let days = Calendar.current.dateComponents([.day], from: created, to: clock.minute).day ?? 0
        return days < 1 ? nil : days == 1 ? "1 day old" : days < 60 ? "\(days) days old" : "\(days / 30) months old"
    }

    private func tag(_ text: String, icon: String? = nil, color: Color) -> some View {
        HStack(spacing: 3) {
            if let icon { Image(systemName: icon).font(.system(size: 8.5, weight: .bold)) }
            Text(text).lineLimit(1)
        }
        .font(.system(size: 10.5, weight: .semibold)).foregroundStyle(color)
        .padding(.horizontal, 7).frame(height: 19).background(color.opacity(0.11), in: .capsule)
    }

    @ViewBuilder private func trailing(_ active: WorkClock?) -> some View {
        if checked {
            Button("Undo") { toggle() }.buttonStyle(.link).font(.system(size: 11.5, weight: .semibold))
        } else if let active {
            Button { timer.select(active.id); ui.home() } label: {
                HStack(spacing: 4) {
                    Circle().fill(active.session.isRunning ? Theme.running : Theme.muted).frame(width: 7, height: 7)
                    Text(active.elapsed(clock.now)).monospacedDigit()
                }.font(.system(size: 11.5, weight: .bold)).foregroundStyle(Theme.navy)
            }.buttonStyle(.plain).help("Go to this timer")
        } else if task.isOpen {
            Button(action: start) {
                Image(systemName: "play.fill").font(.system(size: 10, weight: .bold)).foregroundStyle(hovering ? .white : Theme.navy)
                    .frame(width: 28, height: 28).background(hovering ? Theme.navy : Theme.lavender, in: .circle).contentShape(Circle())
            }.buttonStyle(.plain).help(timer.running.isEmpty ? "Start now" : "Start this one").accessibilityLabel("Start " + task.name)
        }
    }

    // MARK: Actions

    private func open() {
        if let active { timer.select(active.id); ui.home() } else if task.isOpen { ui.compose(task.timerDraft) }
    }

    /// One click when nothing is running. Otherwise the form asks what to do with the other timer.
    private func start() {
        if timer.running.isEmpty || timer.startChoice != .ask { timer.begin(task.timerDraft, choice: timer.running.isEmpty ? .parallel : timer.startChoice) }
        else { ui.compose(task.timerDraft) }
    }

    /// Tick: celebrate now, send to Moxie after the undo window. Tick again to undo.
    private func toggle() {
        if checked {
            pending?.cancel()
            pending = nil
            checked = false
            return
        }
        checked = true
        focus.celebrate()
        pending = Task {
            try? await Task.sleep(for: TaskRow.undoWindow)
            guard !Task.isCancelled else { return }
            if task.isStandalone, inbox.standaloneTasks.contains(where: { $0.id == task.id }) {
                await inbox.finishStandalone(task, mcp: live.mcp)
            } else { await focus.complete(task) }
            // Still on screen means Moxie refused it; untick it.
            checked = false
            pending = nil
        }
    }

    /// P1 red, P2 orange, P3 blue, otherwise grey. Tickets are teal-blue.
    private var ring: Color {
        if task.isTicket { return Theme.warmup }
        return priority?.color ?? Color.black.opacity(0.35)
    }
}

/// Small tags that wrap onto the next line instead of being cut off.
struct TagFlow: Layout {
    var spacing: CGFloat = 5

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        place(subviews, width: proposal.width ?? .infinity).size
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        for (view, point) in zip(subviews, place(subviews, width: bounds.width).points) {
            view.place(at: CGPoint(x: bounds.minX + point.x, y: bounds.minY + point.y),
                       proposal: ProposedViewSize(width: min(view.sizeThatFits(.unspecified).width, bounds.width), height: nil))
        }
    }

    private func place(_ subviews: Subviews, width: CGFloat) -> (points: [CGPoint], size: CGSize) {
        var points: [CGPoint] = [], x: CGFloat = 0, y: CGFloat = 0, row: CGFloat = 0, widest: CGFloat = 0
        for view in subviews {
            let size = view.sizeThatFits(.unspecified)
            if x > 0, x + size.width > width { x = 0; y += row + spacing; row = 0 }
            points.append(CGPoint(x: x, y: y))
            x += size.width + spacing
            row = max(row, size.height)
            widest = max(widest, min(x - spacing, width))
        }
        return (points, CGSize(width: widest, height: y + row))
    }
}

extension MoxieTask {
    /// The description without the HTML Moxie may store in it. Nil when there's nothing to read.
    var plainNotes: String? {
        let text = (description ?? "").replacingOccurrences(of: "<[^>]+>", with: " ", options: .regularExpression)
            .replacingOccurrences(of: "&nbsp;", with: " ").replacingOccurrences(of: "&amp;", with: "&")
            .split(whereSeparator: \.isWhitespace).joined(separator: " ")
        return text.isEmpty ? nil : text
    }
}

/// Due date, status and description of the task a timer is about to start for.
struct TaskFacts: View {
    let task: MoxieTask
    var body: some View {
        let status = task.status ?? ""
        if task.due != nil || !status.isEmpty || task.plainNotes != nil {
            VStack(alignment: .leading, spacing: 6) {
                if task.due != nil || !status.isEmpty {
                    HStack(spacing: 6) {
                        if let due = task.due { DueBadge(date: due) }
                        if !status.isEmpty { Text(status).font(.system(size: 11, weight: .semibold)).foregroundStyle(Theme.muted) }
                    }
                }
                if let notes = task.plainNotes {
                    Text(notes).font(.system(size: 12)).foregroundStyle(Theme.muted).lineLimit(3).help(notes)
                }
            }.padding(.leading, 26)
        }
    }
}

/// What a task card shows, with a live example. Used in Settings and from the Tasks page.
struct TaskCardOptions: View {
    @Environment(AppSettings.self) private var settings

    static var example: MoxieTask {
        var task = MoxieTask(id: "example", name: "Swap the hero photo for the winter menu", projectId: "p", status: "In progress", parentTaskId: nil,
                             client: .init(id: "c", name: "Harbour Cafe"), project: .init(id: "p", name: "Website"))
        task.taskPriority = "High"
        task.description = "Use the photo from the shared folder and keep the old caption."
        task.dueDate = MoxieTask.dayFormatter.string(from: .now)
        task.created = Date.now.addingTimeInterval(-12 * 86_400).formatted(.iso8601)
        return task
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            TaskCard(task: Self.example, tracked: 5400, isExample: true)
            LazyVGrid(columns: [GridItem(.flexible(), alignment: .leading), GridItem(.flexible(), alignment: .leading)], alignment: .leading, spacing: 9) {
                ForEach(TaskCardField.allCases) { field in
                    Toggle(isOn: Binding(get: { settings.taskCard.contains(field) }, set: { on in
                        if on { settings.taskCard.insert(field) } else { settings.taskCard.remove(field) }
                    })) { Label(field.title, systemImage: field.icon) }
                }
                Toggle(isOn: Binding(get: { settings.compactTaskCards }, set: { settings.compactTaskCards = $0 })) {
                    Label("Small cards", systemImage: "rectangle.compress.vertical")
                }
            }.toggleStyle(.checkbox).font(.system(size: 12.5))
            Button("Back to the usual") { settings.taskCard = TaskCardField.usual; settings.compactTaskCards = false }.buttonStyle(.link)
                .disabled(settings.taskCard == TaskCardField.usual && !settings.compactTaskCards)
        }
    }
}
