import SwiftUI

struct RecentTab: View {
    @Environment(HistoryStore.self) private var history
    @Environment(TimerStore.self) private var timer
    @Environment(Clock.self) private var clock
    @Environment(WidgetUI.self) private var ui
    @Environment(StatsStore.self) private var focusStats
    /// The entry opened to show its details.
    private var openEntry: String? { get { ui.historyOpen } nonmutating set { ui.historyOpen = newValue } }
    /// 0 = this week, -1 = last week, …
    private var weekOffset: Int { get { ui.historyWeek } nonmutating set { ui.historyWeek = newValue } }
    /// Narrow the list to one day of the shown week (click a bar).
    private var selectedDay: Date? { get { ui.historyDay } nonmutating set { ui.historyDay = newValue } }
    /// A sent entry (local or Moxie-only) the user asked to permanently delete in Moxie.
    @State private var deleteConfirmEntry: LoggedEntry?
    @State private var remoteActionError: String?

    private var live: MoxieLiveTimer { AppModel.shared.live }

    /// Entries Moxie knows about for this week that aren't logged locally, marked "from Moxie" below.
    private var remoteOnly: [LoggedEntry] {
        guard live.isActive else { return [] }
        let known = Set(history.entries.compactMap(\.moxieId))
        return MoxieEntriesCache.shared.reconciled(in: weekInterval, knownMoxieIds: known)
    }

    private struct DisplayRow: Identifiable {
        let entry: LoggedEntry
        let fromMoxie: Bool
        var id: String { entry.id }
    }

    private struct DisplayDay: Identifiable {
        let day: Date
        let rows: [DisplayRow]
        let total: TimeInterval
        var id: Date { day }
    }

    /// Local entries plus Moxie-only ones, grouped and sorted together, newest day first.
    private func displayGroups(in interval: DateInterval) -> [DisplayDay] {
        let calendar = Calendar.current
        var byDay: [Date: [DisplayRow]] = [:]
        for entry in history.entries(in: interval) {
            byDay[calendar.startOfDay(for: entry.start), default: []].append(DisplayRow(entry: entry, fromMoxie: false))
        }
        for entry in remoteOnly {
            byDay[calendar.startOfDay(for: entry.start), default: []].append(DisplayRow(entry: entry, fromMoxie: true))
        }
        return byDay.keys.sorted(by: >).map { day in
            let rows = byDay[day]!.sorted { $0.entry.start > $1.entry.start }
            return DisplayDay(day: day, rows: rows, total: Billing.tracked(rows.map(\.entry)))
        }
    }

    private var weekInterval: DateInterval {
        let calendar = Calendar.current
        let anchor = calendar.date(byAdding: .weekOfYear, value: weekOffset, to: clock.now) ?? clock.now
        return calendar.dateInterval(of: .weekOfYear, for: anchor) ?? DateInterval(start: anchor, duration: 7 * 86_400)
    }

    private var weekTitle: String {
        switch weekOffset {
        case 0: return "This week"
        case -1: return "Last week"
        default: return "\(-weekOffset) weeks ago"
        }
    }

    private var weekRange: String {
        let end = weekInterval.end.addingTimeInterval(-1)
        let start = weekInterval.start
        let sameMonth = Calendar.current.isDate(start, equalTo: end, toGranularity: .month)
        let startText = start.formatted(.dateTime.month(.abbreviated).day())
        let endText = sameMonth ? end.formatted(.dateTime.day()) : end.formatted(.dateTime.month(.abbreviated).day())
        return "\(startText) – \(endText)"
    }

    /// Narrow the list to one client (click it in the comparison).
    @State private var client: String?
    @State private var onlyUnsent = false

    var body: some View {
        let interval = weekInterval
        let calendar = Calendar.current
        let earlier = DateInterval(start: calendar.date(byAdding: .weekOfYear, value: -1, to: interval.start) ?? interval.start, end: interval.start)
        let entries = ReconciledTime.entries(in: interval, history: history, timer: timer, now: clock.minute, includeOpen: false).map(\.entry)
        let before = ReconciledTime.entries(in: earlier, history: history, timer: timer, now: clock.minute, includeOpen: false).map(\.entry)
        let week = HistoryWeek(week: interval, entries: entries, before: before, now: clock.minute)
        let narrow = ui.expandedSize.width < 860
        let layout = narrow ? AnyLayout(VStackLayout(spacing: 0)) : AnyLayout(HStackLayout(alignment: .top, spacing: 0))

        layout {
            VStack(alignment: .leading, spacing: 11) {
                weekNavigator
                ScrollView {
                    VStack(alignment: .leading, spacing: 11) {
                        stats(week, days: week.days.filter { $0.total > 0 }.count)
                        HistoryDaysChart(week: week, selected: Binding(get: { selectedDay }, set: { selectedDay = $0 }))
                        if !week.clients.isEmpty {
                            HistoryClientsChart(week: week, selected: $client)
                            HistoryHoursChart(week: week)
                        }
                    }.padding(.bottom, 14)
                }
            }.padding([.horizontal, .top], 16).frame(width: narrow ? nil : max(440, ui.expandedSize.width * 0.5))
            Divider()
            list(groups(in: interval), interval: interval).frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .task(id: interval) {
            await MoxieEntriesCache.shared.refresh(interval)
            await MoxieEntriesCache.shared.refresh(earlier)
        }
        .confirmationDialog("Delete this entry in Moxie?", isPresented: .init(get: { deleteConfirmEntry != nil }, set: { if !$0 { deleteConfirmEntry = nil } }), titleVisibility: .visible) {
            Button("Delete", role: .destructive) {
                guard let entry = deleteConfirmEntry else { return }
                deleteConfirmEntry = nil
                Task { await deleteInMoxie(entry) }
            }
            Button("Cancel", role: .cancel) { deleteConfirmEntry = nil }
        } message: {
            Text("This permanently removes it from Moxie. This can't be undone.")
        }
    }

    // MARK: Left: time, charts and comparisons

    private func stats(_ week: HistoryWeek, days: Int) -> some View {
        let today = Calendar.current.dateInterval(of: .day, for: clock.minute)!
        let focus = week.days.reduce(0) { $0 + focusStats.day($1.date).focusSeconds }
        return LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 8), count: 2), spacing: 8) {
            stat(weekTitle, DurationFormat.short(week.total)) {
                if week.beforeSoFar > 0 {
                    HistoryDelta(now: week.total, before: week.beforeSoFar)
                    Text(weekOffset == 0 ? "vs last week by now" : "vs the week before")
                } else { Text("Nothing the week before") }
            }
            if weekOffset == 0 {
                stat("Today", DurationFormat.short(ReconciledTime.tracked(in: today, history: history, timer: timer, now: clock.minute))) {
                    Text(timer.running.isEmpty ? "Nothing running" : "Running timers included")
                }
            } else {
                stat("Daily average", DurationFormat.short(days == 0 ? 0 : week.total / Double(days))) { Text("over \(days) \(days == 1 ? "day" : "days") with time") }
            }
            stat("Billable", week.total > 0 ? "\(Int((week.billable / week.total * 100).rounded()))%" : "—") {
                Text("\(DurationFormat.short(week.billable)) of \(DurationFormat.short(week.total))")
            }
            stat("Focus blocks", DurationFormat.short(focus)) { Text(focus > 0 ? "of deep work" : "None finished this week") }
        }
    }

    private func stat<Detail: View>(_ title: String, _ value: String, @ViewBuilder detail: () -> Detail) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            CapsLabel(title)
            Text(value).font(.system(size: 21, weight: .bold)).monospacedDigit()
            HStack(spacing: 4) { detail() }.font(.system(size: 11)).foregroundStyle(Theme.muted).lineLimit(1)
        }
        .padding(11).frame(maxWidth: .infinity, alignment: .leading).background(Theme.cream, in: .rect(cornerRadius: 13))
        .overlay(RoundedRectangle(cornerRadius: 13).strokeBorder(Theme.border))
    }

    // MARK: Right: the entries

    private func groups(in interval: DateInterval) -> [DisplayDay] {
        displayGroups(in: interval).compactMap { group in
            if let day = selectedDay, !Calendar.current.isDate(group.day, inSameDayAs: day) { return nil }
            let rows = group.rows.filter { (client == nil || HistoryWeek.client($0.entry) == client) && (!onlyUnsent || $0.entry.isPending) }
            return rows.isEmpty ? nil : DisplayDay(day: group.day, rows: rows, total: Billing.tracked(rows.map(\.entry)))
        }
    }

    private func list(_ groups: [DisplayDay], interval: DateInterval) -> some View {
        let count = groups.reduce(0) { $0 + $1.rows.count }
        let unsent = history.entries(in: interval).filter(\.isPending).count
        return VStack(alignment: .leading, spacing: 9) {
            HStack(spacing: 8) {
                Text("Entries").font(.system(size: 15, weight: .bold))
                Text("\(count)").font(.system(size: 11.5, weight: .bold)).monospacedDigit().foregroundStyle(Theme.navy)
                    .padding(.horizontal, 8).frame(height: 20).background(Theme.lavender, in: .capsule)
                Spacer(minLength: 0)
                Button { ui.route = .addEntry } label: { Label("Add time", systemImage: "plus") }.buttonStyle(ChipButtonStyle()).help("Add a time entry by hand")
            }
            if unsent > 0 || selectedDay != nil || client != nil {
                HStack(spacing: 6) {
                    if unsent > 0 {
                        Button { onlyUnsent.toggle() } label: {
                            Label("Not sent · \(unsent)", systemImage: onlyUnsent ? "checkmark" : "tray.full")
                        }.buttonStyle(ComicButtonStyle(filled: onlyUnsent)).help(onlyUnsent ? "Show every entry" : "Show only what still has to be reviewed and sent")
                    }
                    if let day = selectedDay { clear(day.formatted(.dateTime.weekday(.wide).day())) { selectedDay = nil } }
                    if let client { clear(client) { self.client = nil } }
                }
            }
            if let remoteActionError { ErrorBanner(message: remoteActionError) { self.remoteActionError = nil } }
            if groups.isEmpty {
                VStack(spacing: 6) {
                    Image(systemName: "clock.badge.checkmark").font(.system(size: 26)).foregroundStyle(Theme.faint)
                    Text(history.entries.isEmpty ? "Entries you log from this widget show up here." : selectedDay != nil || client != nil || onlyUnsent ? "Nothing matches." : "Nothing logged this week.")
                        .font(.system(size: 12.5)).foregroundStyle(Theme.muted).multilineTextAlignment(.center)
                }.frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 0, pinnedViews: [.sectionHeaders]) {
                        ForEach(groups) { group in
                            Section { ForEach(group.rows) { row($0) } } header: {
                                HStack {
                                    CapsLabel(group.day.formatted(.dateTime.weekday(.wide).day().month(.abbreviated)))
                                    Spacer()
                                    Text(DurationFormat.short(group.total)).font(.system(size: 12, weight: .bold)).monospacedDigit()
                                }.padding(.vertical, 8).background(.white)
                            }
                        }
                    }.padding(.horizontal, 7)
                }.padding(.horizontal, -7)
            }
            Text("Click an entry for its details. Unsent ones are edited in Today" + (live.isActive ? "; sent ones can be edited here." : "."))
                .font(.system(size: 11)).foregroundStyle(Theme.muted)
        }.padding(16)
    }

    private func clear(_ title: String, _ action: @escaping () -> Void) -> some View {
        Button { withAnimation(.easeOut(duration: 0.15)) { action() } } label: {
            HStack(spacing: 5) { Text(title).lineLimit(1); Image(systemName: "xmark").font(.system(size: 8, weight: .heavy)) }
        }.buttonStyle(ChipButtonStyle()).help("Stop filtering by this")
    }

    private func row(_ row: DisplayRow) -> some View {
        let entry = row.entry
        let editable = row.fromMoxie && entry.needsVerification != true && live.isActive && entry.moxieId != nil
            && entry.moxieId.flatMap { MoxieEntriesCache.shared.entry(moxieId: $0)?.isInvoiced } != true
        return EntryRow(entry: entry, canStart: true, fromMoxie: row.fromMoxie, canEditRemote: editable, isOpen: openEntry == entry.id, onToggle: {
            withAnimation(.easeOut(duration: 0.15)) { openEntry = openEntry == entry.id ? nil : entry.id }
        }, onReview: { ui.reviewDate = entry.start; ui.reviewEntryID = entry.id; ui.route = .review }) {
            ui.compose(entry.draft.reusable)
        } onRemove: {
            history.remove(entry)
        } onEdit: {
            if entry.stopUnconfirmed { ui.reviewDate = entry.start; ui.reviewEntryID = entry.id; ui.route = .review; return }
            ui.editorSeed = .init(editId: entry.id)
            ui.route = .addEntry
        } onDeleteInMoxie: {
            deleteConfirmEntry = entry
        }
    }

    private func deleteInMoxie(_ entry: LoggedEntry) async {
        do {
            try await MoxieEntryEditing.delete(entry, history: history)
        } catch {
            remoteActionError = error.localizedDescription
        }
    }

    private var weekNavigator: some View {
        HStack(spacing: 6) {
            navButton("chevron.left", help: "Previous week") { shiftWeek(-1) }
            VStack(alignment: .leading, spacing: 0) {
                Text(weekTitle)
                    .font(.system(size: 14, weight: .bold))
                    .foregroundStyle(Theme.ink)
                Text(weekRange)
                    .font(.system(size: 11))
                    .foregroundStyle(Theme.muted)
            }
            .frame(minWidth: 110, alignment: .leading)
            navButton("chevron.right", help: "Next week") { shiftWeek(1) }
                .disabled(weekOffset >= 0)
                .opacity(weekOffset >= 0 ? 0.35 : 1)
            Spacer()
            if weekOffset != 0 {
                Button("This week") { shiftWeek(-weekOffset) }
                    .buttonStyle(ChipButtonStyle())
            }
        }
    }

    private func navButton(_ systemName: String, help: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: systemName)
                .font(.system(size: 11, weight: .bold))
                .foregroundStyle(Theme.ink.opacity(0.75))
                .frame(width: 26, height: 26)
                .background(Circle().fill(Theme.cream))
                .overlay(Circle().strokeBorder(Theme.border))
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .help(help)
    }

    private func shiftWeek(_ delta: Int) {
        withAnimation(.easeOut(duration: 0.15)) {
            weekOffset = min(0, weekOffset + delta)
            selectedDay = nil
            client = nil
            openEntry = nil
        }
    }
}

private struct EntryRow: View {
    let entry: LoggedEntry
    let canStart: Bool
    /// Logged elsewhere (web app, another Mac, an AI assistant) — not in this Mac's local history.
    var fromMoxie: Bool = false
    /// Moxie's live timer is on and this entry has a `moxieId`, so it can be edited/deleted in Moxie.
    var canEditRemote: Bool = false
    let isOpen: Bool
    let onToggle: () -> Void
    let onReview: () -> Void
    let onStart: () -> Void
    let onRemove: () -> Void
    var onEdit: (() -> Void)? = nil
    var onDeleteInMoxie: (() -> Void)? = nil

    @State private var hovering = false

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            summary
            if isOpen { details }
        }
        .background(RoundedRectangle(cornerRadius: 10).fill(isOpen ? Theme.cream : .clear).padding(.horizontal, -6))
        .contextMenu {
            Button("Start timer for this", action: onStart).disabled(!canStart)
            if entry.editable, let onEdit {
                Button("Edit before sending…", action: onEdit)
            } else if canEditRemote, let onEdit {
                Button("Edit in Moxie…", action: onEdit)
            }
            if canEditRemote, let onDeleteInMoxie {
                Button("Delete in Moxie…", role: .destructive, action: onDeleteInMoxie)
            }
            if !fromMoxie && (entry.editable || entry.localOnly == true) {
                Divider()
                Button("Remove from this list", role: .destructive, action: onRemove)
            }
        }
    }

    private var summary: some View {
        HStack(alignment: .top, spacing: 10) {
            ClientAvatar(name: entry.draft.client?.name ?? "?", size: 30)
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 5) {
                    Text(entry.draft.client?.name ?? "No client yet")
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(Theme.ink)
                        .lineLimit(1)
                    if fromMoxie {
                        Text("FROM MOXIE")
                            .font(.system(size: 8, weight: .bold))
                            .tracking(0.3)
                            .foregroundStyle(Theme.navy)
                            .padding(.horizontal, 5).padding(.vertical, 1.5)
                            .background(Capsule().fill(Theme.navy.opacity(0.1)))
                    }
                }
                Text(detail)
                    .font(.system(size: 12))
                    .foregroundStyle(Theme.ink.opacity(0.7))
                    .lineLimit(isOpen ? nil : 2)
            }
            Spacer(minLength: 6)
            if hovering && canStart && !isOpen {
                Button(action: onStart) {
                    Image(systemName: "play.fill")
                        .font(.system(size: 10, weight: .bold))
                        .foregroundStyle(.white)
                        .frame(width: 26, height: 26)
                        .background(Circle().fill(Theme.navy))
                }
                .buttonStyle(.plain)
                .help("Start a new timer for this")
            } else {
                VStack(alignment: .trailing, spacing: 2) {
                    Text(DurationFormat.clock(entry.duration))
                        .font(.system(size: 13, weight: .semibold).monospacedDigit())
                        .foregroundStyle(Theme.ink)
                    if entry.isPending {
                        Text("NOT SENT")
                            .font(.system(size: 8, weight: .bold))
                            .tracking(0.4)
                            .foregroundStyle(Theme.onBreak)
                    } else if !entry.isBillable {
                        Text("NON-BILLABLE")
                            .font(.system(size: 8, weight: .bold))
                            .tracking(0.4)
                            .foregroundStyle(Theme.muted)
                    }
                }
                .padding(.top, 6)
            }
        }
        .padding(.vertical, 8)
        .contentShape(Rectangle())
        .onHover { hovering = $0 }
        .onTapGesture(perform: onToggle)
        .help(isOpen ? "Click to close" : "Click for details")
    }

    /// Everything stored about the entry, with its actions.
    private var details: some View {
        VStack(alignment: .leading, spacing: 6) {
            field("When", "\(entry.start.formatted(.dateTime.weekday(.abbreviated).month(.abbreviated).day())) · \(entry.start.formatted(date: .omitted, time: .shortened)) – \(entry.end.formatted(date: .omitted, time: .shortened)) (\(DurationFormat.short(entry.duration))\(entry.pauseNote.map { ", " + $0 } ?? ""))")
            field("Client", entry.draft.client?.name ?? "None yet")
            if let project = entry.draft.project { field("Project", project.name) }
            if let task = entry.draft.task { field("Task", task.name) }
            if let ticket = entry.draft.ticket { field("Ticket", ticket.name) }
            let notes = entry.draft.notes.trimmingCharacters(in: .whitespacesAndNewlines)
            field("Notes", notes.isEmpty ? "—" : notes)
            field("Billable", billableText)
            field("Status", statusText, color: entry.isPending || entry.sendError != nil ? Theme.onBreak : Theme.running)
            if let moxieId = entry.moxieId { field("Moxie ID", moxieId) }

            HStack(spacing: 6) {
                Button("Start timer", action: onStart).buttonStyle(ChipButtonStyle()).disabled(!canStart)
                if entry.isPending {
                    if entry.editable, let onEdit { Button("Edit", action: onEdit).buttonStyle(ChipButtonStyle()) }
                    Button("Review and send", action: onReview).buttonStyle(ChipButtonStyle())
                } else if canEditRemote, let onEdit {
                    Button("Edit", action: onEdit).buttonStyle(ChipButtonStyle())
                        .help("Edit this entry in Moxie. Already-invoiced entries can't be changed.")
                }
                if !notes.isEmpty {
                    Button("Copy notes") {
                        NSPasteboard.general.clearContents()
                        NSPasteboard.general.setString(notes, forType: .string)
                    }
                    .buttonStyle(ChipButtonStyle())
                }
                Spacer()
                if canEditRemote, let onDeleteInMoxie {
                    Button(role: .destructive, action: onDeleteInMoxie) { Image(systemName: "trash") }
                        .buttonStyle(.plain)
                        .foregroundStyle(Theme.danger)
                        .help("Permanently delete this entry in Moxie. Can't be undone.")
                } else if !fromMoxie && (entry.editable || entry.localOnly == true) {
                    Button(role: .destructive, action: onRemove) { Image(systemName: "trash") }
                        .buttonStyle(.plain)
                        .foregroundStyle(Theme.danger)
                        .help("Remove from this list (doesn't delete it in Moxie)")
                }
            }
            .controlSize(.small)
            .padding(.top, 4)
        }
        .padding(.leading, 40)
        .padding(.bottom, 10)
    }

    private func field(_ label: String, _ value: String, color: Color = Theme.ink) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Text(label.uppercased())
                .font(.system(size: 9, weight: .bold))
                .tracking(0.4)
                .foregroundStyle(Theme.muted)
                .frame(width: 62, alignment: .leading)
            Text(value)
                .font(.system(size: 12))
                .foregroundStyle(color)
                .textSelection(.enabled)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private var billableText: String {
        if let stored = entry.moxieBillable, stored != entry.draft.isBillable {
            return stored ? "Yes (Moxie made it billable)" : "No (asked for billable, Moxie stored non-billable)"
        }
        return entry.isBillable ? "Yes" : "No"
    }

    private var statusText: String {
        if let error = entry.sendError { return "Not sent: \(error)" }
        if entry.isPending { return "Held on this Mac for review" }
        return "Sent to Moxie"
    }

    private var detail: String {
        let primary = entry.draft.task?.name ?? entry.draft.project?.name ?? ""
        let notes = entry.draft.notes.trimmingCharacters(in: .whitespacesAndNewlines)
        return notes.isEmpty ? primary : (primary.isEmpty ? notes : "\(primary) · \(notes)")
    }
}
