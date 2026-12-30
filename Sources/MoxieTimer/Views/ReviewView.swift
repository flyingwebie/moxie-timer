import SwiftUI

/// Everything Review needs for one day, or for all time still held on this Mac.
struct ReviewDay {
    let day: DateInterval
    let entries: [LoggedEntry]
    let open: [LoggedEntry]
    let conflicts: [Billing.Conflict]
    let gaps: [DateInterval]
    let originals: [LoggedEntry]
    let mcpConnected: Bool
    /// What Moxie reports for this period, used to point out time it may already have.
    let remote: [MoxieRemoteEntry]
    private let disputed: Set<String>
    /// Entries billed in full although they share time with another one.
    let billedInFull: Set<String>

    var held: [LoggedEntry] { entries.filter(\.isPending) }
    /// Held time that can go to Moxie as it is. One entry with a problem never blocks the others.
    var ready: [LoggedEntry] { held.filter { blocker($0) == nil && !$0.maybeSent } }
    var canReview: Bool {
        conflicts.isEmpty && held.allSatisfy { $0.editable && !$0.needsDurationReview && !$0.draft.needsAssignmentReview && (!$0.isBillable || $0.hasCategory) }
    }

    enum Blocker: Equatable {
        case unconfirmedStop, duration, links, overlap, client, connection

        var label: String {
            switch self {
            case .unconfirmedStop: "Compare timers"
            case .duration: "Check time"
            case .links: "Check links"
            case .overlap: "Overlap"
            case .client: "Add client"
            case .connection: "Connect Moxie"
            }
        }
        var advice: String {
            switch self {
            case .unconfirmedStop: "Moxie hasn’t confirmed this timer stopped. Compare timers first."
            case .duration: "This entry is under a second. Edit the time first."
            case .links: "The client and task don’t match. Edit the entry first."
            case .overlap: "This overlaps other billable time. Split it or bill both in full first."
            case .client: "Moxie needs a client. Edit the entry first."
            case .connection: "Connect Moxie MCP to send standalone time."
            }
        }
    }

    func blocker(_ item: LoggedEntry) -> Blocker? {
        if item.stopUnconfirmed { return .unconfirmedStop }
        if item.needsDurationReview { return .duration }
        if item.draft.needsAssignmentReview { return .links }
        if disputed.contains(item.id) { return .overlap }
        if !item.hasCategory { return .client }
        if item.draft.standaloneID != nil && !mcpConnected { return .connection }
        return nil
    }

    @MainActor static func unsentWindow(_ history: HistoryStore, now: Date) -> DateInterval {
        let today = Calendar.current.dateInterval(of: .day, for: now)!
        let first = history.pending.first.map { Calendar.current.startOfDay(for: $0.start) } ?? today.start
        return DateInterval(start: min(first, today.start), end: today.end)
    }

    @MainActor init(date: Date, unsent: Bool = false, history: HistoryStore, timer: TimerStore, settings: AppSettings, now: Date) {
        let window = unsent ? Self.unsentWindow(history, now: now) : Calendar.current.dateInterval(of: .day, for: date)!
        let active = timer.openEntries(at: now)
        let live = timer.live?.isActive == true
        mcpConnected = timer.live?.isConnected == true
        day = window
        let sentIDs = Set(history.entries.compactMap(\.moxieId))
        remote = live ? MoxieEntriesCache.shared.entries(for: window) : []
        let all = history.entries + (live ? MoxieEntriesCache.shared.reconciled(in: window, knownMoxieIds: sentIDs) : [])
        let local = all.filter { $0.start < window.end && $0.end > window.start }
        entries = local.sorted { $0.start < $1.start }
        open = active.filter { $0.start < window.end && $0.end > window.start }
        let visible = local + open
        let first = visible.map(\.start).min() ?? window.start
        let last = visible.map(\.end).max() ?? window.end
        let nearby = (all + active).filter { $0.end > first && $0.start < last }
        let ids = Set(visible.map(\.id))
        let shared = Billing.shared(nearby)
        billedInFull = Set(shared.flatMap(\.billedInFull))
        conflicts = shared.filter(\.needsReview).filter { conflict in conflict.entries.contains { ids.contains($0.id) } }
        disputed = Set(conflicts.flatMap { $0.entries.map(\.id) })
        gaps = unsent ? [] : Self.gaps(local + active, on: date, settings: settings, now: now)
        originals = Billing.originals(local + open)
    }

    @MainActor static func gaps(_ entries: [LoggedEntry], on day: Date, settings: AppSettings, now: Date = .now) -> [DateInterval] {
        guard let work = settings.workWindow(on: day), work.start < now else { return [] }
        let end = min(now, work.end)
        let dismissed = UserDefaults.standard.dictionary(forKey: "ignoredGaps") as? [String: Double] ?? [:]
        let kept = entries.map(\.interval) + dismissed.compactMap { key, end -> DateInterval? in
            guard let start = Double(key), end > start else { return nil }
            return DateInterval(start: Date(timeIntervalSince1970: start), end: Date(timeIntervalSince1970: end))
        }
        let occupied = Billing.union(kept.filter { $0.end > work.start && $0.start < end })
        var cursor = work.start
        var gaps: [DateInterval] = []
        for span in occupied {
            if span.start.timeIntervalSince(cursor) >= 300 { gaps.append(DateInterval(start: cursor, end: span.start)) }
            cursor = max(cursor, span.end)
        }
        if end.timeIntervalSince(cursor) >= 300 { gaps.append(DateInterval(start: cursor, end: end)) }
        return gaps
    }

    static func skip(_ gap: DateInterval) {
        let cutoff = Date.now.addingTimeInterval(-14 * 86_400).timeIntervalSince1970
        var ignored = (UserDefaults.standard.dictionary(forKey: "ignoredGaps") as? [String: Double] ?? [:])
            .filter { $0.value >= cutoff }
        ignored[String(gap.start.timeIntervalSince1970)] = gap.end.timeIntervalSince1970
        UserDefaults.standard.set(ignored, forKey: "ignoredGaps")
    }
}

private func exact(_ span: DateInterval) -> String {
    let date: Date.FormatStyle.DateStyle = Calendar.current.isDate(span.start, inSameDayAs: span.end) ? .omitted : .abbreviated
    return span.start.formatted(date: date, time: .standard) + " – " + span.end.formatted(date: date, time: .standard)
}

/// To the minute, with the date only when an entry crosses midnight.
private func short(_ span: DateInterval) -> String {
    if Calendar.current.isDate(span.start, inSameDayAs: span.end) {
        return span.start.formatted(date: .omitted, time: .shortened) + " – " + span.end.formatted(date: .omitted, time: .shortened)
    }
    let style = Date.FormatStyle.dateTime.day().month(.abbreviated).hour().minute()
    return span.start.formatted(style) + " – " + span.end.formatted(style)
}

struct ReviewView: View {
    @Environment(HistoryStore.self) private var history
    @Environment(TimerStore.self) private var timer
    @Environment(AppSettings.self) private var settings
    @Environment(WidgetUI.self) private var ui
    @Environment(Clock.self) private var clock
    @Environment(PetStore.self) private var pet
    @State private var result: String?
    /// IDs lined up to send. The panel always shows their latest details.
    @State private var preview: [String]?
    @State private var unticked: Set<String> = []
    @State private var fixing = true
    @State private var selectedConflict: String?
    @State private var deleting: LoggedEntry?
    @State private var didResolve = false
    @State private var showOriginals = false
    @State private var rate: LoggedEntry?

    private static let portal = URL(string: "https://create.withmoxie.com/")!

    var body: some View {
        let _ = clock.minute
        let data = ReviewDay(date: ui.reviewDate, unsent: ui.reviewUnsent, history: history, timer: timer, settings: settings, now: Date.now)
        let narrow = ui.expandedSize.width < 860
        let layout = narrow ? AnyLayout(VStackLayout(spacing: 0)) : AnyLayout(HStackLayout(spacing: 0))
        layout {
            ledger(data).padding(22).frame(maxWidth: .infinity)
            Divider()
            VStack(alignment: .leading, spacing: 15) {
                if let preview { confirmation(data, ids: preview) }
                else if fixing, let problem = data.conflicts.first(where: { $0.id == selectedConflict }) ?? data.conflicts.first {
                    overlap(problem, data: data)
                } else { summary(data) }
                if let message = history.storageError ?? result ?? pet.question(.review) {
                    Text(message).font(.caption).foregroundStyle(Theme.muted).fixedSize(horizontal: false, vertical: true)
                }
            }.padding(24).frame(maxWidth: narrow ? .infinity : 384, maxHeight: .infinity, alignment: .topLeading).background(Theme.cream)
        }.frame(maxHeight: .infinity)
        .onAppear { fixing = !ui.reviewUnsent }
        .task(id: data.day) {
            guard timer.live?.isActive == true else { return }
            let settled = await timer.settleUncertain()
            if settled.linked > 0 { result = "\(settled.linked) held \(settled.linked == 1 ? "entry was" : "entries were") already in Moxie." }
            await MoxieEntriesCache.shared.refresh(data.day, force: true)
        }
        .onChange(of: ui.reviewDate) { reset() }
        .onChange(of: ui.reviewUnsent) { reset() }
        .popover(item: $rate) { RateEditor(draft: $0.draft).padding().frame(width: 350) }
        .confirmationDialog("Delete this entry from this Mac?", isPresented: Binding(get: { deleting != nil }, set: { if !$0 { deleting = nil } }),
                            titleVisibility: .visible, presenting: deleting) { item in
            Button("Delete", role: .destructive) {
                guard !timer.inFlight.contains(item.id) else { return }
                history.remove(item)
                result = "Deleted from this Mac."
            }
            Button("Cancel", role: .cancel) {}
        } message: { item in Text(item.draft.title + " · " + exact(item.interval) + "\nIt was never confirmed in Moxie. This can’t be undone.") }
    }

    private func reset() {
        preview = nil
        selectedConflict = nil
        result = nil
        didResolve = false
        fixing = !ui.reviewUnsent
    }

    // MARK: Entries

    private func ledger(_ data: ReviewDay) -> some View {
        @Bindable var ui = ui
        let unsent = ui.reviewUnsent
        let total = history.pending.count
        return VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 10) {
                CircleIconButton(systemName: "xmark", size: 25, help: "Back to timers") { ui.home() }
                Text("Review time").font(.title2.bold()).fixedSize()
                Picker("Show", selection: Binding(get: { ui.reviewUnsent }, set: { ui.reviewUnsent = $0 })) {
                    Text("Day").tag(false)
                    Text(total == 0 ? "Unsent" : "Unsent · \(total)").tag(true)
                }.pickerStyle(.segmented).labelsHidden().fixedSize()
                WindowDragArea().frame(maxWidth: .infinity).frame(height: 30)
                if !unsent {
                    Button { move(-1) } label: { Image(systemName: "chevron.left") }.help("Previous day")
                    DatePicker("Day", selection: $ui.reviewDate, in: ...Date.now, displayedComponents: .date)
                        .labelsHidden().datePickerStyle(.field)
                    Button { move(1) } label: { Image(systemName: "chevron.right") }.help("Next day").disabled(Calendar.current.isDateInToday(ui.reviewDate))
                }
            }.buttonStyle(.plain)
            if unsent { unsentTotals(data) } else { dayTotals(data) }
            Divider()
            if !unsent {
                DayTimeline(rows: data.entries + data.open, day: data.day, overlaps: Billing.union(data.conflicts.map(\.span)),
                            working: settings.workWindow(on: ui.reviewDate)) { row in ui.reviewEntryID = row.id } onAdd: { add($0) }
            }
            ScrollViewReader { reader in
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 0) {
                        if unsent { unsentRows(data) } else { dayRows(data) }
                    }
                }
                .onAppear {
                    if let id = ui.reviewEntryID ?? ui.reviewPosition { reader.scrollTo(id, anchor: .center) }
                }
                .onChange(of: ui.reviewEntryID) { _, id in
                    if let id { withAnimation { reader.scrollTo(id, anchor: .center) } }
                }
            }
            Divider()
            HStack {
                Button("+  Add time") { add(nil) }.buttonStyle(.link)
                Text(data.held.isEmpty ? "Nothing waiting to send" : "\(data.held.count) not sent yet").foregroundStyle(Theme.muted)
                Spacer()
                Button(data.ready.isEmpty ? "Send to Moxie" : "Send \(data.ready.count) ready to Moxie…") { offer(data.ready) }
                    .buttonStyle(PrimaryButtonStyle()).disabled(data.ready.isEmpty || timer.isSending || preview != nil)
                    .help("You see the full list before anything is sent.")
            }
        }
    }

    private func dayTotals(_ data: ReviewDay) -> some View {
        let rows = data.entries + data.open
        return HStack(spacing: 18) {
            metric("Time tracked", Billing.tracked(rows, in: data.day))
            metric("Billable", Billing.billable(rows, in: data.day))
                .help("Shared time counts once, unless you chose to bill it in full on each entry.")
            metric("Timer total", rows.reduce(0) { $0 + ($1.clipped(to: data.day)?.duration ?? 0) })
                .help("All entries added up. It’s higher than time tracked when timers ran together.")
            Spacer()
            Menu {
                Button("Today") { ui.reviewDate = .now }
                Button("Recent & weekly view") { ui.home(.recent) }
                Button("Insights") { ui.home(.insights) }
                Toggle("Show times before splits", isOn: $showOriginals)
            } label: { Image(systemName: "ellipsis.circle") }.fixedSize().menuStyle(.borderlessButton).help("Today, weekly view and original times")
        }
    }

    private func unsentTotals(_ data: ReviewDay) -> some View {
        let held = data.held
        return VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 18) {
                metric("Not sent", held.reduce(0) { $0 + $1.duration })
                metric("Billable", held.filter(\.isBillable).reduce(0) { $0 + $1.duration })
                VStack(alignment: .leading, spacing: 6) {
                    CapsLabel("Ready")
                    Text("\(data.ready.count) of \(held.count)").font(.system(size: 26, weight: .bold)).monospacedDigit()
                }
                Spacer()
            }
            Text("Time saved on this Mac, from every day. Edit it here, then send it to Moxie when you’re happy with it.")
                .font(.caption).foregroundStyle(Theme.muted).fixedSize(horizontal: false, vertical: true)
        }
    }

    @ViewBuilder private func dayRows(_ data: ReviewDay) -> some View {
        let rows = data.entries + data.open
        let sections = Dictionary(grouping: rows) { row in
            if data.open.contains(row) { return 1 }
            if !row.isPending { return 3 }
            return data.blocker(row) != nil || row.maybeSent || row.sendError != nil ? 0 : 2
        }
        if rows.isEmpty { Text("No time recorded yet.").foregroundStyle(Theme.muted).padding(.vertical, 16) }
        ForEach(showOriginals ? [4] : [0, 1, 2, 3], id: \.self) { section in
            let group = section == 4 ? data.originals : sections[section] ?? []
            if !group.isEmpty {
                Text(["Check before sending", "Open timers", "Ready to send", "Recorded", "Times before splits · read only"][section])
                    .font(.headline).padding(.vertical, 8)
                rowList(group, data: data)
            }
        }
        ForEach(data.gaps, id: \.self) { gap in
            HStack {
                Text("No time recorded · " + exact(gap)).font(.caption).foregroundStyle(Theme.muted)
                Spacer()
                Button("Add time") { add(gap) }
                Button("Wasn’t work") { ReviewDay.skip(gap); result = "Gap dismissed." }
            }.buttonStyle(.link).padding(.vertical, 10)
        }
    }

    @ViewBuilder private func unsentRows(_ data: ReviewDay) -> some View {
        let days = Dictionary(grouping: data.held) { Calendar.current.startOfDay(for: $0.start) }
        if days.isEmpty {
            Text("Everything is in Moxie. New time waits here until you send it.").foregroundStyle(Theme.muted).padding(.vertical, 16)
        }
        ForEach(days.keys.sorted(by: >), id: \.self) { day in
            let group = days[day] ?? []
            HStack {
                Text(day.formatted(.dateTime.weekday(.wide).day().month(.wide))).font(.headline)
                Text(DurationFormat.short(group.reduce(0) { $0 + $1.duration })).foregroundStyle(Theme.muted).monospacedDigit()
                Spacer()
                Button("See day") { ui.reviewDate = day }.buttonStyle(.link)
            }.padding(.vertical, 8)
            rowList(group, data: data)
        }
    }

    private func rowList(_ rows: [LoggedEntry], data: ReviewDay) -> some View {
        ForEach(rows.sorted { $0.start < $1.start }) { row in
            rowView(row, data: data).disabled(showOriginals && !ui.reviewUnsent || timer.isSending)
                .background(ui.reviewEntryID == row.id ? Theme.lavender : .clear)
                .id(row.id)
            Divider()
        }
    }

    private func metric(_ label: String, _ amount: Double) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            CapsLabel(label)
            Text(DurationFormat.short(amount)).font(.system(size: 26, weight: .bold)).monospacedDigit()
                .help(DurationFormat.clock(amount))
        }
    }

    private func status(_ item: LoggedEntry, data: ReviewDay) -> (text: String, color: Color) {
        if data.open.contains(item) { return ("Open timer", Theme.muted) }
        if item.localOnly == true { return ("Stays on this Mac", Theme.muted) }
        if !item.isPending { return (item.isBillable ? "In Moxie" : "In Moxie · non-billable", Theme.muted) }
        if let blocker = data.blocker(item) { return (blocker.label, Theme.danger) }
        if item.maybeSent { return ("May be in Moxie", Theme.danger) }
        return (item.isBillable ? settings.rates.estimate([item]) : "Non-billable", Theme.mint)
    }

    private func note(_ item: LoggedEntry, data: ReviewDay) -> String? {
        guard item.editable else { return nil }
        if let copy = TimerStore.sameClient(item, in: data.remote) { return TimerStore.describe(copy) }
        if item.maybeSent {
            return data.mcpConnected ? "An earlier send didn’t get an answer from Moxie." :
                "An earlier send didn’t get an answer. Connect Moxie MCP to check for a copy."
        }
        return item.sendError
    }

    private func rowView(_ item: LoggedEntry, data: ReviewDay) -> some View {
        let conflict = data.conflicts.first { $0.entries.contains(item) }
        let active = data.open.contains(item)
        let held = item.editable && !active
        let status = status(item, data: data)
        let blocker = held ? data.blocker(item) : nil
        return HStack(spacing: 10) {
            Capsule().fill(TimeColor.of(item)).frame(width: 4, height: 39)
            Button {
                if active { ui.home() }
                else if item.stopUnconfirmed { ui.route = .sync }
                else if held { edit(item) }
                else { ui.reviewEntryID = item.id }
            } label: {
                VStack(alignment: .leading, spacing: 4) {
                    Text(item.draft.title).fontWeight(.semibold).lineLimit(1)
                    Text((item.draft.client?.name ?? (item.draft.standaloneID != nil ? "Standalone" : "No client")) + " · " + short(item.interval) + (item.pauseNote.map { " · " + $0 } ?? ""))
                        .font(.caption).foregroundStyle(Theme.muted).lineLimit(1)
                    if let note = note(item, data: data) {
                        Text(note).font(.caption).foregroundStyle(Theme.danger).lineLimit(2).fixedSize(horizontal: false, vertical: true)
                    }
                }.frame(maxWidth: .infinity, alignment: .leading).contentShape(Rectangle())
            }.buttonStyle(.plain)
            VStack(alignment: .trailing, spacing: 4) {
                Text(item.needsDurationReview ? "<1s" : DurationFormat.clock(item.duration)).bold().monospacedDigit()
                Text(status.text).font(.caption.weight(.medium)).foregroundStyle(status.color).lineLimit(1)
            }.fixedSize()
            if held {
                rowButton("pencil", "Edit time, client or notes") { edit(item) }
                rowButton("paperplane", blocker?.advice ?? "Send this entry to Moxie…") { offer([item]) }.disabled(blocker != nil)
            }
            Menu { actions(item, data: data, conflict: conflict, active: active) } label: {
                Image(systemName: "ellipsis").frame(width: 20, height: 26).contentShape(Rectangle())
            }.menuStyle(.borderlessButton).menuIndicator(.hidden).frame(width: 22).help("More actions").accessibilityLabel("More actions")
        }.disabled(timer.inFlight.contains(item.id)).padding(.vertical, 10).help(item.draft.title + "\n" + exact(item.interval) + (item.pauseNote.map { "\n" + $0 } ?? ""))
    }

    private func rowButton(_ icon: String, _ help: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: icon).font(.system(size: 12, weight: .semibold)).foregroundStyle(Theme.navy)
                .frame(width: 28, height: 28).background(Theme.navy.opacity(0.08), in: .rect(cornerRadius: 8)).contentShape(Rectangle())
        }.buttonStyle(.plain).help(help).accessibilityLabel(help)
    }

    @ViewBuilder private func actions(_ item: LoggedEntry, data: ReviewDay, conflict: Billing.Conflict?, active: Bool) -> some View {
        if active {
            Button("Show timer") { ui.home() }
        } else if item.stopUnconfirmed {
            Button("Compare timers…") { ui.route = .sync }
        } else if item.editable {
            Button("Edit…") { edit(item) }
            Button("Send to Moxie…") { offer([item]) }.disabled(data.blocker(item) != nil)
            Button(item.isBillable ? "Make non-billable" : "Make billable") {
                var copy = item
                copy.draft.isBillable.toggle()
                copy.moxieBillable = nil
                history.update(copy)
            }
            if let conflict { Button("Fix overlap…") { preview = nil; fixing = true; selectedConflict = conflict.id } }
            if data.billedInFull.contains(item.id) {
                Button("Undo billing in full") {
                    history.undoBillInFull(item)
                    result = "The overlap needs a decision again."
                }
            }
            if item.allocation == nil, let removed = item.excludedIdle {
                Button("Restore \(DurationFormat.short(removed.reduce(0) { $0 + $1.duration })) of idle time") { history.restoreIdle(item) }
            }
            if let group = item.allocation?.group, history.canUndoAllocation(group) {
                Button("Undo split") { history.undoAllocation(group) }
            }
            if item.draft.client != nil { Button("Set hourly rate…") { rate = item } }
            Divider()
            Button("Already in Moxie, don’t send") {
                history.markSent(item)
                result = "Marked as already in Moxie. Use the entry’s menu to undo."
            }
            Button("Delete…", role: .destructive) { deleting = item }
        } else {
            if item.localOnly != true { Link("Open Moxie", destination: Self.portal) }
            if canEditInMoxie(item) { Button("Edit saved entry…") { edit(item) } }
            if let group = item.allocation?.group, history.canUndoAllocation(group) {
                Button("Undo split") { history.undoAllocation(group) }
            }
            if item.draft.client != nil { Button("Set hourly rate…") { rate = item } }
            if item.moxieId == nil && item.localOnly != true {
                Button("Not in Moxie? Hold it again") {
                    history.holdAgain(item)
                    result = "Back in your unsent time."
                }
            }
        }
    }

    private func canEditInMoxie(_ item: LoggedEntry) -> Bool {
        guard item.id.hasPrefix("moxie-"), let id = item.moxieId, timer.live?.isActive == true else { return false }
        return MoxieEntriesCache.shared.entry(moxieId: id)?.isInvoiced == false
    }

    // MARK: Side panel

    @ViewBuilder private func overlap(_ problem: Billing.Conflict, data: ReviewDay) -> some View {
        Button { fixing = false; selectedConflict = nil } label: { Label("Back to summary", systemImage: "chevron.left") }.buttonStyle(.link)
        if problem.entries.contains(where: { item in data.open.contains { $0.id == item.id } || item.stopUnconfirmed }) {
            Text("Shared time").font(.title.bold())
            Text("Stop these timers before splitting the time.")
            ScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    ForEach(problem.entries) { row in
                        HStack(alignment: .firstTextBaseline, spacing: 14) {
                            VStack(alignment: .leading, spacing: 4) {
                                Text(row.draft.title).fontWeight(.medium).lineLimit(2).help(row.draft.title)
                                Text(status(row, data: data).text).font(.caption).foregroundStyle(Theme.muted)
                            }
                            Spacer()
                            Text(DurationFormat.clock(row.duration)).monospacedDigit().fixedSize()
                        }
                    }
                }.frame(maxWidth: .infinity, alignment: .leading)
            }
            if problem.entries.contains(where: \.stopUnconfirmed) {
                Button("Compare timers") { ui.route = .sync }.buttonStyle(PrimaryButtonStyle())
            } else {
                Button("View timers") { ui.home() }.buttonStyle(PrimaryButtonStyle())
            }
            Spacer()
        } else {
            AllocationPanel(problem: problem, entries: data.entries, count: data.conflicts.count) { parts in
                let saved = parts.map { history.applyAllocation(old: problem.entries.filter(\.editable), parts: $0) } ?? history.billInFull(problem)
                if saved {
                    selectedConflict = nil
                    result = "Overlap settled on this Mac. Nothing is sent until you send it."
                    didResolve = true
                }
            }.id(problem.id)
        }
    }

    private func summary(_ data: ReviewDay) -> some View {
        let held = data.held
        let billable = held.filter(\.isBillable)
        let unsent = ui.reviewUnsent
        let blocked = held.filter { data.blocker($0) != nil && data.blocker($0) != .overlap }.count
        let doubtful = held.filter { data.blocker($0) == nil && $0.maybeSent }.count
        let reviewed = pet.questsDone(on: ui.reviewDate).contains(.invoice)
        return VStack(alignment: .leading, spacing: 14) {
            Text(unsent ? "Before you send" : "Day summary").font(.title.bold())
            if !unsent { Text(ui.reviewDate.formatted(date: .complete, time: .omitted)).foregroundStyle(Theme.muted) }
            metric("Unsent billable time", billable.reduce(0) { $0 + $1.duration })
            Text(settings.rates.estimate(billable)).font(.title2.bold()).foregroundStyle(Theme.mint)
            Divider()
            if !data.conflicts.isEmpty {
                Button("Fix \(data.conflicts.count) \(data.conflicts.count == 1 ? "overlap" : "overlaps")") { fixing = true }.buttonStyle(ChipButtonStyle())
            }
            if doubtful > 0 {
                Text("\(doubtful) \(doubtful == 1 ? "entry" : "entries") may already be in Moxie. Check the time, then send or remove \(doubtful == 1 ? "it" : "them").")
                    .foregroundStyle(Theme.danger)
            }
            if blocked > 0 { Text("\(blocked) \(blocked == 1 ? "entry needs" : "entries need") a client or a time check first.").foregroundStyle(Theme.danger) }
            if held.isEmpty { Text("Nothing is waiting to be sent.").foregroundStyle(Theme.muted) }
            if !data.open.isEmpty && !unsent { Text("\(data.open.count) open \(data.open.count == 1 ? "timer isn’t" : "timers aren’t") included until stopped.") }
            if !data.mcpConnected && held.contains(where: { $0.draft.standaloneID != nil }) {
                Text("Connect Moxie MCP to send standalone time.")
            }
            if !data.gaps.isEmpty { Text("\(data.gaps.count) \(data.gaps.count == 1 ? "gap" : "gaps") with no time recorded. Add work, or mark it as not work.") }
            if let error = MoxieEntriesCache.shared.lastError { Text(error).font(.caption).foregroundStyle(Theme.danger) }
            if settings.showQuest && settings.petEnabled && !unsent && Calendar.current.isDateInToday(ui.reviewDate) {
                QuestProgress(compact: true)
            }
            Spacer()
            if !unsent {
                Button(reviewed ? "Review complete" : "Finish review") {
                    pet.completeQuest(.invoice, facts: PhraseFacts(missingClients: held.filter { !$0.hasCategory }.count, resolvedOverlap: didResolve))
                    result = "Review complete. Time stays here until you send it."
                }.buttonStyle(PrimaryButtonStyle())
                    .disabled(!data.canReview || !data.gaps.isEmpty || !data.entries.contains(where: \.hasCategory) || !Calendar.current.isDateInToday(ui.reviewDate))
            }
        }.fixedSize(horizontal: false, vertical: false)
    }

    private func offer(_ rows: [LoggedEntry]) {
        unticked = []
        result = nil
        preview = rows.map(\.id)
    }

    private func confirmation(_ data: ReviewDay, ids: [String]) -> some View {
        let rows = data.held.filter { ids.contains($0.id) }
        let chosen = rows.filter { !unticked.contains($0.id) && data.blocker($0) == nil }
        let doubtful = chosen.filter(\.maybeSent)
        let needsSetup = !settings.isConfigured && chosen.contains { $0.draft.client != nil }
        return VStack(alignment: .leading, spacing: 12) {
            Text("Send to Moxie").font(.title.bold())
            Text("This records the time in Moxie. It doesn’t create an invoice.").foregroundStyle(Theme.muted)
            if rows.isEmpty { Text("These entries are no longer waiting to be sent.") }
            ScrollView {
                LazyVStack(spacing: 8) {
                    ForEach(rows) { item in
                        let blocker = data.blocker(item)
                        HStack(alignment: .top, spacing: 10) {
                            Toggle("Send " + item.draft.title, isOn: Binding(get: { blocker == nil && !unticked.contains(item.id) }, set: {
                                if $0 { unticked.remove(item.id) } else { unticked.insert(item.id) }
                            })).labelsHidden().toggleStyle(.checkbox).disabled(blocker != nil)
                            VStack(alignment: .leading, spacing: 4) {
                                Text(item.draft.title).bold().lineLimit(2)
                                Text(item.draft.contextLabel).font(.caption).lineLimit(1)
                                Text(item.start.formatted(.dateTime.weekday().day().month()) + " · " + short(item.interval)).font(.caption).foregroundStyle(Theme.muted)
                                Text(DurationFormat.clock(item.duration) + (item.isBillable ? " · Billable" : " · Non-billable")).font(.caption.bold())
                                    .foregroundStyle(item.isBillable ? Theme.navy : Theme.mint).monospacedDigit()
                                if blocker == nil && data.billedInFull.contains(item.id) {
                                    Text("Includes shared time that’s billed in full on another entry too.").font(.caption).foregroundStyle(Theme.muted)
                                        .fixedSize(horizontal: false, vertical: true)
                                }
                                if let warning = blocker?.advice ?? note(item, data: data) {
                                    Text(warning).font(.caption).foregroundStyle(Theme.danger).fixedSize(horizontal: false, vertical: true)
                                }
                            }.frame(maxWidth: .infinity, alignment: .leading)
                            rowButton("pencil", "Edit time, client or notes") { edit(item) }
                        }.padding(10).background(.white, in: .rect(cornerRadius: 10))
                    }
                }
            }
            Text(DurationFormat.short(chosen.reduce(0) { $0 + $1.duration }) + " · " + settings.rates.estimate(chosen)).bold()
            if needsSetup { Button("Set up Moxie") { ui.settingsPage = "Moxie account"; ui.route = .settings } }
            HStack {
                Button("Back") { preview = nil }.buttonStyle(ChipButtonStyle())
                Spacer()
                Button(timer.isSending ? "Sending…" : doubtful.isEmpty ? "Send \(chosen.count) to Moxie" : "Send \(chosen.count) anyway") {
                    Task {
                        let outcome = await timer.sendPending(ids: Set(chosen.map(\.id)), confirmed: Set(doubtful.map(\.id)))
                        let missed = outcome.failed + outcome.skipped
                        result = "\(outcome.sent) sent to Moxie." + (missed > 0 ? " \(missed) not sent. The reason is on each entry." : "")
                        preview = nil
                        await MoxieEntriesCache.shared.refresh(data.day, force: true)
                    }
                }.buttonStyle(PrimaryButtonStyle()).disabled(needsSetup || timer.isSending || chosen.isEmpty)
            }
        }
    }

    // MARK: Navigation

    private func edit(_ item: LoggedEntry) {
        ui.reviewPosition = item.id
        ui.reviewEntryID = nil
        ui.editorSeed = .init(editId: item.id, returnTo: .review)
        ui.route = .addEntry
    }

    private func add(_ gap: DateInterval?) {
        let end = ui.reviewUnsent ? Date.now : min(Date.now, Calendar.current.dateInterval(of: .day, for: ui.reviewDate)!.end)
        ui.editorSeed = .init(start: gap?.start, end: gap?.end ?? end, returnTo: .review)
        ui.route = .addEntry
    }

    private func move(_ step: Int) { ui.reviewDate = Calendar.current.date(byAdding: .day, value: step, to: ui.reviewDate) ?? .now }
}

struct AllocationPanel: View {
    let problem: Billing.Conflict
    let entries: [LoggedEntry]
    let count: Int
    /// The new pieces, or nil to bill every entry in full.
    let apply: ([LoggedEntry]?) -> Void
    @Environment(AppSettings.self) private var settings
    @State private var shares: [String: String] = [:]
    @State var selection = "split"

    private var full: Bool { selection == "full" }
    private var fullLabel: String { problem.entries.count == 2 ? "Bill both in full" : "Bill all \(problem.entries.count) in full" }
    private var length: String { problem.seconds < 60 ? "\(problem.seconds)s" : DurationFormat.short(problem.span.duration) }
    private var sameClient: Bool {
        let clients = problem.entries.compactMap { $0.draft.client?.id }
        return Set(clients).count < clients.count
    }

    private var parts: [LoggedEntry]? {
        var amounts: [String: Int] = [:]
        for item in problem.entries.filter(\.editable) {
            let text = (shares[item.id] ?? "").trimmingCharacters(in: .whitespaces)
            guard text.range(of: #"^(?:\d+(?:[.,]\d+)?[hms]?\s*)+$"#, options: .regularExpression) != nil,
                  let value = DurationFormat.parse(text), value.isFinite,
                  value >= 0, value <= Double(problem.seconds) else { return nil }
            amounts[item.id] = Int(value.rounded())
        }
        return problem.resolve(amounts)
    }

    var body: some View {
        let editable = problem.entries.filter(\.editable)
        let proposal = full ? entries : entries.filter { !editable.contains($0) } + (parts ?? [])
        VStack(alignment: .leading, spacing: 15) {
            HStack {
                Text(length + " overlap").font(.title.bold())
                Spacer()
                Text("\(count) remaining").foregroundStyle(Theme.danger).font(.caption.bold())
            }
            Text(exact(problem.span)).foregroundStyle(Theme.muted)
            ScrollView {
                VStack(alignment: .leading, spacing: 15) {
                    timeline
                    Text(problem.locked ? "Already recorded" : "Who should be billed?").font(.headline)
                    if problem.locked {
                        Picker("Allocate", selection: $selection) {
                            Text("Keep Moxie’s time").tag("split")
                            Text(fullLabel).tag("full")
                        }.labelsHidden().onChange(of: selection) { choose() }
                    }
                    if problem.locked && !full {
                        Text("Moxie keeps its entry. This time comes off your held entry, so it isn’t billed twice.").fixedSize(horizontal: false, vertical: true)
                        if let paused = problem.entries.first(where: { !$0.editable && $0.pauseNote != nil })?.paused {
                            Text("Moxie’s entry was paused for \(DurationFormat.short(paused)), but Moxie doesn’t say when. If you did this work during a pause, don’t apply this.")
                                .foregroundStyle(Theme.danger).fixedSize(horizontal: false, vertical: true)
                        }
                    } else if !problem.locked {
                        Picker("Allocate", selection: $selection) {
                            Text("Split time").tag("split")
                            Text(fullLabel).tag("full")
                            ForEach(editable) { item in Text([item.draft.client?.name, item.draft.title].compactMap { $0 }.joined(separator: " · ")).tag(item.id) }
                            Text("Bill none of this time").tag("none")
                        }.labelsHidden().onChange(of: selection) { choose() }
                    }
                    if full {
                        Text("The same \(length) is billed on each entry. They keep their full times.").fixedSize(horizontal: false, vertical: true)
                        if sameClient {
                            Text("These entries are for the same client, so that client is billed more than once for this time.")
                                .foregroundStyle(Theme.danger).fixedSize(horizontal: false, vertical: true)
                        }
                    }
                    ForEach(editable) { item in
                        HStack {
                            VStack(alignment: .leading) {
                                Text(item.draft.title).bold().lineLimit(1)
                                Text(item.draft.client?.name ?? "Unassigned").font(.caption).foregroundStyle(Theme.muted)
                            }
                            Spacer()
                            if let rate = settings.rates.rate(for: item.draft) {
                                let total = item.duration - problem.span.duration + (DurationFormat.parse(shares[item.id] ?? "") ?? 0)
                                VStack(alignment: .trailing) {
                                    Text(rate.cost(total.isFinite ? total : 0).formatted(.currency(code: rate.currency))).bold()
                                    Text(rate.amount.formatted(.currency(code: rate.currency)) + "/h").font(.caption)
                                }
                            } else { Text("Rate missing").font(.caption) }
                            TextField("0m", text: Binding(get: { shares[item.id] ?? "" }, set: { shares[item.id] = $0 }))
                                .frame(width: 82).textFieldStyle(.roundedBorder).disabled(selection != "split" || problem.locked)
                        }.padding(12).background(.white, in: .rect(cornerRadius: 10))
                    }
                    if count > 1 {
                        Text("Other overlaps still need review. The total includes those minutes for now.").font(.caption).foregroundStyle(Theme.muted)
                    } else if !full && !problem.locked {
                        Text("Use 6m or 6m 30s. Leftover time stays local and non-billable.").font(.caption).foregroundStyle(Theme.muted)
                    }
                }
            }
            Divider()
            if full || parts != nil {
                HStack {
                    Text(count > 1 ? "Provisional total" : full ? "Billed in full" : "After this split").bold()
                    Text(DurationFormat.short(proposal.filter(\.isBillable).reduce(0) { $0 + $1.duration }))
                    Spacer()
                    Text(settings.rates.estimate(proposal)).foregroundStyle(Theme.mint).bold()
                }
            } else { Text("Allocate up to \(problem.seconds) seconds.").foregroundStyle(Theme.danger) }
            Text("These entries can’t be sent until you confirm.").font(.caption).foregroundStyle(Theme.muted)
            Button { if full { apply(nil) } else if let parts { apply(parts) } } label: { Text(full ? fullLabel : problem.locked ? "Keep Moxie’s time" : "Apply split").frame(maxWidth: .infinity) }
                .buttonStyle(PrimaryButtonStyle()).disabled(!full && parts == nil)
        }.onAppear { choose() }
    }

    private func choose() {
        let editable = problem.entries.filter(\.editable)
        for (index, item) in editable.enumerated() {
            let even = problem.seconds / editable.count + (index < problem.seconds % editable.count ? 1 : 0)
            let seconds = full ? problem.seconds : problem.locked ? 0 : (selection == "split" ? even : selection == item.id ? problem.seconds : 0)
            shares[item.id] = seconds % 60 == 0 ? "\(seconds / 60)m" : "\(seconds)s"
        }
    }

    private var timeline: some View {
        let start = problem.entries.map(\.start).min()!
        let end = problem.entries.map(\.end).max()!
        let width = end.timeIntervalSince(start)
        return VStack(spacing: 4) {
            ForEach(Array(problem.entries.enumerated()), id: \.element.id) { index, item in
                GeometryReader { geo in
                    let unit = geo.size.width / width
                    RoundedRectangle(cornerRadius: 7).fill(index == 0 ? Theme.navy : Theme.coral)
                        .frame(width: max(3, unit * item.interval.duration))
                        .offset(x: unit * item.start.timeIntervalSince(start))
                        .overlay(alignment: .leading) { Text(item.draft.title).font(.caption.bold()).lineLimit(1).padding(.horizontal, 8).background(.white.opacity(0.9), in: Capsule()) }
                }.frame(height: 30)
            }
        }
    }
}
