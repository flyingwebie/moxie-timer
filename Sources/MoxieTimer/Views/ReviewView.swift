import SwiftUI

struct ReviewDay {
    let day: DateInterval
    let entries: [LoggedEntry]
    let open: [LoggedEntry]
    let conflicts: [Billing.Conflict]
    let gaps: [DateInterval]
    let originals: [LoggedEntry]

    var held: [LoggedEntry] { entries.filter(\.isPending) }
    let mcpConnected: Bool
    var ready: [LoggedEntry] {
        held.filter { $0.editable && $0.hasCategory && ($0.draft.standaloneID == nil || mcpConnected) }
    }
    var canReview: Bool {
        conflicts.isEmpty && held.allSatisfy { $0.editable && (!$0.isBillable || $0.hasCategory) }
    }

    @MainActor init(date: Date, history: HistoryStore, timer: TimerStore, settings: AppSettings, now: Date) {
        let window = Calendar.current.dateInterval(of: .day, for: date)!
        mcpConnected = timer.live?.isConnected == true
        day = window
        let sentIDs = Set(history.entries.compactMap(\.moxieId))
        let remote = timer.live?.isActive == true ? MoxieEntriesCache.shared.reconciled(in: window, knownMoxieIds: sentIDs) : []
        let all = history.entries + remote
        let local = all.filter { $0.start < window.end && $0.end > window.start }
        entries = local.sorted { $0.start < $1.start }
        let active = timer.openEntries(at: now)
        open = active.filter { $0.start < window.end && $0.end > window.start }
        let visible = local + open
        let first = visible.map(\.start).min() ?? window.start
        let last = visible.map(\.end).max() ?? window.end
        let nearby = (all + active).filter { $0.end > first && $0.start < last }
        let ids = Set(visible.map(\.id))
        conflicts = Billing.conflicts(nearby).filter { conflict in conflict.entries.contains { ids.contains($0.id) } }
        gaps = Self.gaps(local + active, on: date, settings: settings)
        originals = Billing.originals(local + open)
    }

    @MainActor static func gaps(_ entries: [LoggedEntry], on day: Date, settings: AppSettings) -> [DateInterval] {
        guard let work = settings.workWindow(on: day), work.start < Date.now else { return [] }
        let end = min(Date.now, work.end)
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
        var ignored = UserDefaults.standard.dictionary(forKey: "ignoredGaps") as? [String: Double] ?? [:]
        ignored[String(gap.start.timeIntervalSince1970)] = gap.end.timeIntervalSince1970
        UserDefaults.standard.set(ignored, forKey: "ignoredGaps")
    }
}

private func exact(_ span: DateInterval) -> String {
    let date: Date.FormatStyle.DateStyle = Calendar.current.isDate(span.start, inSameDayAs: span.end) ? .omitted : .abbreviated
    return span.start.formatted(date: date, time: .standard) + " – " + span.end.formatted(date: date, time: .standard)
}

struct ReviewView: View {
    @Environment(HistoryStore.self) private var history
    @Environment(TimerStore.self) private var timer
    @Environment(AppSettings.self) private var settings
    @Environment(WidgetUI.self) private var ui
    @Environment(Clock.self) private var clock
    @Environment(PetStore.self) private var pet
    @State private var result: String?
    @State private var preview: [LoggedEntry]?
    @State private var selectedConflict: String?
    @State private var verify: LoggedEntry?
    @State private var didResolve = false
    @State private var showOriginals = false
    @State private var rate: LoggedEntry?

    var body: some View {
        let data = ReviewDay(date: ui.reviewDate, history: history, timer: timer, settings: settings, now: clock.now)
        HStack(spacing: 0) {
            ledger(data).padding(22).frame(maxWidth: .infinity)
            Divider()
            VStack(alignment: .leading, spacing: 15) {
                if let preview { confirmation(data, snapshot: preview) }
                else if let problem = data.conflicts.first(where: { $0.id == selectedConflict }) ?? data.conflicts.first {
                    let blocked = problem.entries.contains { item in data.open.contains { $0.id == item.id } || item.needsVerification == true }
                    if blocked {
                        Text("Shared time").font(.title.bold())
                        Text("Stop the overlapping timers and verify any uncertain saves before splitting the time.")
                        ScrollView {
                            ForEach(data.open.filter { problem.entries.contains($0) }) { row in
                                Text(row.draft.title + " · " + DurationFormat.clock(row.duration))
                            }
                        }
                        Button("View timers") { ui.home() }.buttonStyle(PrimaryButtonStyle())
                        Spacer()
                    } else {
                        AllocationPanel(problem: problem, entries: data.entries, count: data.conflicts.count) { parts in
                            let old = problem.entries.filter(\.editable)
                            if history.applyAllocation(old: old, parts: parts) {
                                selectedConflict = nil
                                result = "Saved on this Mac."
                                didResolve = true
                            }
                        }.id(problem.id)
                    }
                } else { summary(data) }
                if let message = history.storageError ?? result ?? pet.question(.review) {
                    Text(message).font(.caption).foregroundStyle(Theme.muted).fixedSize(horizontal: false, vertical: true)
                }
            }.padding(28).frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading).background(Theme.cream)
        }.frame(maxHeight: .infinity)
        .task(id: data.day) {
            if timer.live?.isActive == true {
                await MoxieEntriesCache.shared.refresh(data.day, force: true)
                let remote = MoxieEntriesCache.shared.entries(for: data.day)
                for entry in history.pending where entry.needsVerification == true && !timer.isSaving && !timer.inFlight.contains(entry.id) {
                    if let match = TimerStore.match(entry, in: remote) {
                        var linked = entry
                        linked.moxieId = match.id
                        linked.pending = nil
                        linked.needsVerification = nil
                        linked.sendError = nil
                        history.update(linked)
                    }
                }
            }
        }
        .onChange(of: ui.reviewDate) { preview = nil; selectedConflict = nil; result = nil; didResolve = false }
        .popover(item: $rate) { RateEditor(draft: $0.draft).padding().frame(width: 350) }
        .confirmationDialog("Did you find this entry in Moxie?", isPresented: Binding(get: { verify != nil }, set: { if !$0 { verify = nil } }),
                            titleVisibility: .visible, presenting: verify) { item in
            Button("Yes, already saved") { guard !timer.inFlight.contains(item.id) else { return }; history.verify(item, sent: true) }
            Button("I checked. It wasn’t saved or running.") { guard !timer.inFlight.contains(item.id) else { return }; history.verify(item, sent: false) }
            Button("Cancel", role: .cancel) {}
        } message: { item in Text(item.draft.title + " · " + exact(item.interval)) }
    }

    private func ledger(_ data: ReviewDay) -> some View {
        @Bindable var ui = ui
        let rows = showOriginals ? data.originals.sorted { $0.start < $1.start } : data.entries + data.open
        return VStack(alignment: .leading, spacing: 14) {
            HStack {
                CircleIconButton(systemName: "xmark", size: 25, help: "Back to timers") { ui.home() }
                Text("Review time").font(.title2.bold())
                WindowDragArea().frame(maxWidth: .infinity).frame(height: 30)
                Button { move(-1) } label: { Image(systemName: "chevron.left") }
                DatePicker("Day", selection: $ui.reviewDate, in: ...Date.now, displayedComponents: .date)
                    .labelsHidden().datePickerStyle(.field)
                Button { move(1) } label: { Image(systemName: "chevron.right") }.disabled(Calendar.current.isDateInToday(ui.reviewDate))
            }.buttonStyle(.plain)
            HStack(spacing: 34) {
                metric("Time tracked", Billing.tracked(data.entries + data.open, in: data.day))
                metric("Timer total", data.originals.reduce(0) { $0 + ($1.interval.intersection(with: data.day)?.duration ?? 0) })
                Spacer()
                Menu {
                    Button("Today") { ui.reviewDate = .now }
                    Button("Recent & weekly view") { ui.home(.recent) }
                    Button("Insights") { ui.home(.insights) }
                    Toggle("Original intervals", isOn: $showOriginals)
                    Divider()
                    ForEach(Array(Set(history.pending.map { Calendar.current.startOfDay(for: $0.start) })).sorted(by: >), id: \.self) { date in
                        Button("Held · " + date.formatted(date: .abbreviated, time: .omitted)) { ui.reviewDate = date }
                    }
                } label: { Image(systemName: "ellipsis.circle") }.fixedSize().menuStyle(.borderlessButton).help("Weekly view, original timers and held days")
            }
            Divider()
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 0) {
                    if showOriginals { Text("Original intervals · read only").bold().foregroundStyle(Theme.navy) }
                    if rows.isEmpty { Text("No time recorded yet.").foregroundStyle(Theme.muted).padding(.vertical, 16) }
                    ForEach(rows) { row in
                        rowView(row, data: data).disabled(showOriginals || timer.isSending)
                        Divider()
                    }
                    ForEach(data.gaps, id: \.self) { gap in
                        HStack {
                            Text("Gap · " + exact(gap)).font(.caption).foregroundStyle(Theme.muted)
                            Spacer()
                            Button("Add") { add(gap) }
                            Button("Not work") { ReviewDay.skip(gap); result = "Gap dismissed." }
                        }.buttonStyle(.link).padding(.vertical, 10)
                    }
                }
            }
            HStack {
                Button("+  Add time") { add(nil) }.buttonStyle(.link)
                Spacer()
                Button("Weekly view") { ui.home(.recent) }.buttonStyle(.link)
                Button("Insights") { ui.home(.insights) }.buttonStyle(.link)
            }
            Divider()
            HStack {
                Text("\(data.held.count) held on this Mac").foregroundStyle(Theme.muted)
                Spacer()
                Button("Preview send") { preview = data.ready }.buttonStyle(PrimaryButtonStyle())
                    .disabled(data.ready.isEmpty || !data.canReview || timer.isSending || preview != nil)
            }
        }
    }

    private func metric(_ label: String, _ amount: Double) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            CapsLabel(label)
            Text(DurationFormat.short(amount)).font(.system(size: 26, weight: .bold)).monospacedDigit()
                .help(DurationFormat.clock(amount))
        }
    }

    private func rowView(_ item: LoggedEntry, data: ReviewDay) -> some View {
        let conflict = data.conflicts.first { $0.entries.contains(item) }
        let active = data.open.contains(item)
        let status = active ? "Open" : item.localOnly == true ? "Local" : !item.isPending ? "Sent" :
            item.needsVerification == true ? "Verify" : conflict != nil ? "Overlap" : !item.hasCategory ? "Add client" :
            !item.isBillable ? "Non-billable" : settings.rates.estimate([item])
        return HStack(spacing: 10) {
            Capsule().fill(item.isBillable ? Theme.navy : Theme.coral).frame(width: 4, height: 39)
            Button {
                if active { ui.home() }
                else if item.needsVerification == true { verify = item }
                else if let conflict { selectedConflict = conflict.id; preview = nil }
                else if item.editable { edit(item) }
            } label: {
                VStack(alignment: .leading, spacing: 4) {
                    Text(item.draft.title).fontWeight(.semibold).lineLimit(1)
                    Text((item.draft.client?.name ?? (item.draft.standaloneID != nil ? "Standalone" : "No client")) + " · " + exact(item.interval))
                        .font(.caption).foregroundStyle(Theme.muted).lineLimit(1)
                    if let error = item.sendError { Text(error).font(.caption).foregroundStyle(Theme.danger).lineLimit(2) }
                }.frame(maxWidth: .infinity, alignment: .leading).contentShape(Rectangle())
            }.buttonStyle(.plain)
            Text(DurationFormat.short(item.duration)).bold().monospacedDigit()
            Menu {
                if !active && item.editable { Button("Edit time or client") { edit(item) } }
                if item.needsVerification == true { Button("Verify in Moxie…") { verify = item } }
                if !active, item.editable, item.allocation == nil, let removed = item.excludedIdle {
                    Button("Restore \(DurationFormat.short(removed.reduce(0) { $0 + $1.duration })) of idle time") {
                        history.restoreIdle(item)
                    }
                }
                if item.draft.client != nil { Button("Hourly rate") { rate = item } }
                if let conflict { Button("See overlap") { preview = nil; selectedConflict = conflict.id } }
                if let group = item.allocation?.group, history.canUndoAllocation(group) {
                    Button("Undo split") { history.undoAllocation(group) }
                }
                Button("View original intervals") { showOriginals = true }
            } label: {
                Text(status).font(.caption.bold()).foregroundStyle(conflict != nil ? Theme.danger : Theme.navy)
            }.menuStyle(.borderlessButton).frame(width: 108)
        }.disabled(timer.inFlight.contains(item.id)).padding(.vertical, 12).help(item.draft.title + "\n" + exact(item.interval))
    }

    private func summary(_ data: ReviewDay) -> some View {
        let held = data.held
        let billable = held.filter(\.isBillable)
        let reviewed = settings.quest == .invoice && pet.rewardDay == StatsStore.key(ui.reviewDate)
        return VStack(alignment: .leading, spacing: 16) {
            Text("Day summary").font(.title.bold())
            Text(ui.reviewDate.formatted(date: .complete, time: .omitted)).foregroundStyle(Theme.muted)
            metric("Estimated billable total · held", billable.reduce(0) { $0 + $1.duration })
            Text(settings.rates.estimate(billable)).font(.title2.bold()).foregroundStyle(Theme.mint)
            Divider()
            if !data.canReview { Text("Add missing clients and verify uncertain saves to continue.").foregroundStyle(Theme.danger) }
            if !data.open.isEmpty { Text("\(data.open.count) open intervals are excluded from sending.") }
            if held.contains(where: { !$0.isBillable && !$0.hasCategory }) { Text("Non-billable entries without a client or task stay on this Mac.") }
            if !data.mcpConnected && held.contains(where: { $0.draft.standaloneID != nil }) {
                Text("Connect Moxie MCP to send standalone time. These entries are held on this Mac.")
            }
            if !data.gaps.isEmpty { Text("\(data.gaps.count) possible gaps. Add work or dismiss breaks.") }
            if let error = MoxieEntriesCache.shared.lastError { Text(error).font(.caption).foregroundStyle(Theme.danger) }
            if settings.showQuest && settings.petEnabled && Calendar.current.isDateInToday(ui.reviewDate) {
                QuestProgress(compact: true)
            }
            Spacer()
            Button(reviewed ? "Review complete" : "Finish review") {
                pet.completeQuest(.invoice, facts: PhraseFacts(missingClients: held.filter { !$0.hasCategory }.count, resolvedOverlap: didResolve))
                result = "Review complete. Time stays here until you send it."
            }.buttonStyle(PrimaryButtonStyle())
                .disabled(!data.canReview || !data.gaps.isEmpty || !data.entries.contains(where: \.hasCategory) || !Calendar.current.isDateInToday(ui.reviewDate))
        }
    }

    private func confirmation(_ data: ReviewDay, snapshot: [LoggedEntry]) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Confirm time entries").font(.title.bold())
            Text("Sending records time in Moxie. It won’t issue an invoice.").foregroundStyle(Theme.muted)
            ScrollView {
                let ids = Set(snapshot.map(\.id))
                let current = snapshot.map { proposed in data.entries.first { $0.id == proposed.id } ?? proposed }
                ForEach(current + data.entries.filter { !$0.isPending && !ids.contains($0.id) }) { item in
                    VStack(alignment: .leading, spacing: 4) {
                        Text(item.draft.title + " · " + item.draft.contextLabel).bold()
                        Text(item.start.formatted() + " · " + exact(item.interval))
                        Text((item.localOnly == true ? "Local only" : item.isPending ? "To send" : "Already sent") + (item.isBillable ? " · Billable" : " · Non-billable"))
                            .foregroundStyle(Theme.mint)
                    }.frame(maxWidth: .infinity, alignment: .leading).padding(10).background(.white, in: .rect(cornerRadius: 10))
                }
            }
            Text(settings.rates.estimate(snapshot)).bold()
            let needsSetup = !settings.isConfigured && snapshot.contains { $0.draft.client != nil }
            if needsSetup { Button("Set up Moxie") { ui.settingsPage = "Moxie account"; ui.route = .settings } }
            HStack {
                Button("Back") { preview = nil }.buttonStyle(ChipButtonStyle())
                Spacer()
                Button(timer.isSending ? "Sending…" : "Send \(snapshot.count) to Moxie") {
                    Task {
                        let outcome = await timer.sendPending(ids: Set(snapshot.map(\.id)))
                        result = "\(outcome.sent) sent · \(outcome.failed) failed · \(outcome.skipped) held"
                        preview = nil
                    }
                }.buttonStyle(PrimaryButtonStyle()).disabled(needsSetup || timer.isSending || data.ready != snapshot || !data.canReview)
            }
        }
    }

    private func edit(_ item: LoggedEntry) {
        ui.editorSeed = .init(editId: item.id, returnTo: .review)
        ui.route = .addEntry
    }

    private func add(_ gap: DateInterval?) {
        let end = min(Date.now, Calendar.current.dateInterval(of: .day, for: ui.reviewDate)!.end)
        ui.editorSeed = .init(start: gap?.start, end: gap?.end ?? end, returnTo: .review)
        ui.route = .addEntry
    }

    private func move(_ step: Int) { ui.reviewDate = Calendar.current.date(byAdding: .day, value: step, to: ui.reviewDate) ?? .now }
}

private struct AllocationPanel: View {
    let problem: Billing.Conflict
    let entries: [LoggedEntry]
    let count: Int
    let apply: ([LoggedEntry]) -> Void
    @Environment(AppSettings.self) private var settings
    @State private var shares: [String: String] = [:]
    @State private var selection = "split"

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
        let proposal = entries.filter { !editable.contains($0) } + (parts ?? [])
        VStack(alignment: .leading, spacing: 15) {
            HStack {
                Text((problem.seconds < 60 ? "\(problem.seconds)s" : DurationFormat.short(problem.span.duration)) + " overlap").font(.title.bold())
                Spacer()
                Text("\(count) remaining").foregroundStyle(Theme.danger).font(.caption.bold())
            }
            Text(exact(problem.span)).foregroundStyle(Theme.muted)
            ScrollView {
                VStack(alignment: .leading, spacing: 15) {
                    timeline
                    Text(problem.locked ? "Already recorded in Moxie" : "Who should be billed?").font(.headline)
                    if problem.locked {
                        Text("Keep the saved entry and exclude this interval from the remaining timers.")
                    } else {
                        Picker("Allocate", selection: $selection) {
                            Text("Split time").tag("split")
                            ForEach(editable) { item in Text([item.draft.client?.name, item.draft.title].compactMap { $0 }.joined(separator: " · ")).tag(item.id) }
                            Text("Bill none of this time").tag("none")
                        }.labelsHidden().onChange(of: selection) { choose() }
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
                    Text(count > 1 ? "Other overlaps still need review. The total includes those minutes for now." : "Use 6m or 6m 30s. Leftover time stays local and non-billable.").font(.caption).foregroundStyle(Theme.muted)
                }
            }
            Divider()
            if parts != nil {
                HStack {
                    Text(count > 1 ? "Provisional total" : "After this split").bold()
                    Text(DurationFormat.short(proposal.filter(\.isBillable).reduce(0) { $0 + $1.duration }))
                    Spacer()
                    Text(settings.rates.estimate(proposal)).foregroundStyle(Theme.mint).bold()
                }
            } else { Text("Allocate up to \(problem.seconds) seconds.").foregroundStyle(Theme.danger) }
            Button { if let parts { apply(parts) } } label: { Text("Apply split").frame(maxWidth: .infinity) }
                .buttonStyle(PrimaryButtonStyle()).disabled(parts == nil)
        }.onAppear { choose() }
    }

    private func choose() {
        let editable = problem.entries.filter(\.editable)
        for (index, item) in editable.enumerated() {
            let even = problem.seconds / editable.count + (index < problem.seconds % editable.count ? 1 : 0)
            let seconds = problem.locked ? 0 : (selection == "split" ? even : selection == item.id ? problem.seconds : 0)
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
                        .frame(width: max(3, unit * item.duration))
                        .offset(x: unit * item.start.timeIntervalSince(start))
                        .overlay(alignment: .leading) { Text(item.draft.title).font(.caption.bold()).lineLimit(1).padding(.horizontal, 8).background(.white.opacity(0.9), in: Capsule()) }
                }.frame(height: 30)
            }
        }
    }
}
