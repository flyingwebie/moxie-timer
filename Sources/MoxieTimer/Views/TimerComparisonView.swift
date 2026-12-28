import SwiftUI

struct TimerSyncStrip: View {
    let compact: Bool
    @Environment(TimerStore.self) private var timer
    @Environment(MoxieLiveTimer.self) private var live
    @Environment(WidgetUI.self) private var ui

    private var issue: String? {
        if let error = timer.lastError { return error }
        if let row = timer.recovery.first {
            return row.sendError ?? "Stopped here · Moxie unconfirmed"
        }
        if let item = timer.clock(timer.mirrorID) {
            if let issue = live.syncIssue { return issue }
            if item.pendingRunning != nil || live.lastError != nil || !live.isActive { return "Check the Moxie timer" }
        }
        return nil
    }

    var body: some View {
        if timer.stoppingID != nil || live.checking {
            Text(timer.stoppingID == timer.mirrorID || live.checking ? "Stopping… Checking Moxie" : "Stopping…")
                .font(.callout).padding(.bottom, 10)
        } else if let issue {
            Button { ui.expand(route: .sync) } label: {
                HStack {
                    Label(issue, systemImage: "exclamationmark.triangle.fill").lineLimit(2)
                    Spacer()
                    Text("Compare ›").bold().fixedSize()
                }.font(.callout).foregroundStyle(compact ? Color.orange : Theme.danger)
            }.buttonStyle(.plain).padding(.horizontal, 18).padding(.vertical, 8)
        } else if compact, let message = timer.lastStopMessage {
            HStack {
                Label(message, systemImage: "checkmark.circle.fill").lineLimit(1)
                Spacer()
                Button("Today") { ui.reviewDate = .now; ui.expand(route: .review) }.foregroundStyle(.white)
                Button("Dismiss", systemImage: "xmark") { timer.dismissStopMessage() }.labelStyle(.iconOnly).foregroundStyle(.white)
            }.font(.callout).foregroundStyle(Color.mint).padding(.horizontal, 20).padding(.bottom, 10)
        }
    }
}

struct TimerComparisonView: View {
    @Environment(TimerStore.self) private var timer
    @Environment(MoxieLiveTimer.self) private var live
    @Environment(WidgetUI.self) private var ui
    @Environment(Clock.self) private var clock
    @Environment(Catalog.self) private var catalog
    @State private var retry: MirrorStop?
    @State private var confirm: LoggedEntry?
    @State private var refreshing = false

    private var item: WorkClock? { timer.clock(timer.mirrorID) ?? timer.selected }
    private var rows: [LoggedEntry] {
        guard let owner = timer.recovery.first?.mirrorStop?.owner else { return [] }
        return timer.recoveryRows(owner)
    }

    var body: some View {
        let local = rows.first?.draft ?? item?.draft
        let now = clock.now
        let duration = rows.isEmpty ? item?.session.elapsed(at: now) : Billing.tracked(rows)
        let remote = live.observed ?? live.pendingRemote
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                HStack {
                    Button("Timers", systemImage: "chevron.left") { ui.home() }
                    Text("Compare timers").font(.title2.bold())
                    Spacer()
                    Button(refreshing ? "Checking…" : "Check again") {
                        refreshing = true
                        live.poll(force: true)
                        Task { await live.waitForQueue(); refreshing = false }
                    }.disabled(!live.isActive || refreshing || live.checking)
                    Link("Open Moxie", destination: URL(string: "https://create.withmoxie.com/")!)
                }
                if !live.isActive {
                    Button("Connect Moxie in Settings") { ui.settingsPage = "Moxie account"; ui.route = .settings }
                }
                if let error = timer.lastError ?? live.lastError ?? rows.first?.sendError ?? live.syncIssue {
                    Text(error).foregroundStyle(Theme.danger).textSelection(.enabled)
                }
                if let last = live.lastSync {
                    Text("Last checked \(last.formatted(date: .abbreviated, time: .standard))").font(.caption)
                }
                card(rows.isEmpty ? "This Mac" : "Stopped on this Mac", local, rows.map({ $0.start }).min() ?? item?.session.start(at: now), duration)
                card(remote == nil ? (live.lastSync == nil ? "Moxie · Unconfirmed" : "Moxie · No active timer at last check") :
                        remote?.isPaused == true ? "Moxie · Paused" : "Moxie · Running",
                     remote?.resolvedDraft(using: catalog), remote?.start, remote?.elapsed(at: now))
                if let remote, let duration {
                    Text(DurationFormat.comparison(local: duration, remote: remote.elapsed(at: now))).bold()
                    Text("Check the task and start times. Pauses, idle time and manual edits can change the total.")
                }
                if let row = rows.first, let request = row.mirrorStop, !live.canRetry(request) {
                    if let id = request.savedID {
                        Text("Saved entry " + id + " · Check the times and assignment in Moxie.").textSelection(.enabled)
                    }
                    Button("I checked this entry in Moxie…") { confirm = row }
                        .disabled(live.checking || timer.isSaving || refreshing)
                }
                if let running = item?.pendingRunning {
                    Button(running ? "Retry resume" : "Retry pause") {
                        if running { live.resumed() } else { live.paused() }
                    }.disabled(!live.isActive)
                }
                HStack {
                    Button("Review intervals") {
                        ui.reviewDate = rows.first?.start ?? item?.session.start(at: now) ?? now
                        ui.reviewEntryID = rows.first?.id
                        ui.route = .review
                    }
                    if let request = rows.first?.mirrorStop, live.canRetry(request) {
                        Button(request.post && !request.disputed ? "Retry stop and save…" : "End linked timer…") { retry = request }
                    }
                    if live.pendingRemote != nil {
                        Button("Leave running in Moxie") { live.ignorePendingRemote(); ui.home() }
                    }
                }
                DisclosureGroup("Recent sync checks") {
                    ForEach(live.diagnostics) { event in
                        HStack {
                            Text(event.time.formatted(date: .omitted, time: .standard))
                            Text(event.reference).monospaced()
                            Text(event.action)
                            Spacer()
                        }.font(.caption)
                    }
                }
            }.padding(24).frame(maxWidth: 740)
        }
        .confirmationDialog("What did you find in Moxie?", isPresented: Binding(get: { confirm != nil }, set: { if !$0 { confirm = nil } }),
                            titleVisibility: .visible, presenting: confirm) { entry in
            Button("Already saved in Moxie") {
                guard !timer.isSaving, !live.checking else { return }
                timer.history.verify(entry, sent: true)
            }
            if entry.mirrorStop?.savedID == nil {
                Button("No saved entry and no running timer") {
                    guard !timer.isSaving, !live.checking, let request = entry.mirrorStop, !live.canRetry(request) else { return }
                    timer.history.verify(entry, sent: false)
                }
            }
            Button("Cancel", role: .cancel) {}
        } message: { entry in
            Text(entry.draft.destination + " · " + entry.start.formatted() + " – " + entry.end.formatted())
        }
        .confirmationDialog("End the linked timer in Moxie?", isPresented: Binding(get: { retry != nil }, set: { if !$0 { retry = nil } }),
                            titleVisibility: .visible, presenting: retry) { record in
            Button("End linked timer") { Task { await live.finishMirror(record.owner, retry: true) } }
            Button("Cancel", role: .cancel) {}
        } message: { record in
            Text(record.post && !record.disputed ? "Moxie will save this entry." :
                    "Only the intervals recorded on this Mac will be kept in Today. Check both totals first.")
        }
    }

    private func card(_ label: String, _ draft: EntryDraft?, _ start: Date?, _ elapsed: TimeInterval?) -> some View {
        HStack {
            VStack(alignment: .leading, spacing: 5) {
                Text(label).font(.headline)
                if let draft {
                    Text(draft.title).bold()
                    if !draft.contextLabel.isEmpty && draft.contextLabel != draft.title { Text(draft.contextLabel) }
                }
                if let start { Text(start.formatted(date: .abbreviated, time: .standard)).font(.caption) }
            }
            Spacer()
            if let elapsed { Text(DurationFormat.clock(elapsed)).font(.title2.bold().monospacedDigit()) }
        }.padding().background(Theme.cream, in: .rect(cornerRadius: 14))
    }
}
