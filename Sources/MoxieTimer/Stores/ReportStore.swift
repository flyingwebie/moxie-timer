import Foundation
import Observation

struct ReportRecord: Codable, Identifiable {
    enum Status: String, Codable {
        case saved = "PDF saved"
        case drafted = "Opened in Mail"
        case submitted = "Submitted to Mail"
        case verify = "Check Mail"
        case blocked = "Needs review"
        case reviewed = "Reviewed manually"
    }
    var id = UUID()
    let client: Ref
    let cycleKey: String
    let period: String
    var date: Date = .now
    var status: Status
    var file: String?
    var detail: String
    var scheduled: Bool
    var selection: ReportSelection?
    var url: URL? {
        guard let file, file == (file as NSString).lastPathComponent else { return nil }
        return ReportRenderer.directory.appendingPathComponent(file)
    }
}

@MainActor @Observable
final class ReportStore {
    private struct Ledger: Codable {
        var plans: [ReportPlan] = []
        var done: Set<String> = []
        var reminders: [String: String] = [:]
        var records: [ReportRecord] = []
    }
    private var ledger = Ledger()
    private(set) var busy = false
    private(set) var clients: [Ref] = []
    private(set) var projects: [String: [Ref]] = [:]
    private(set) var discoveredProjects: [String: [Ref]] = [:]
    private var previews: [String: ReportSnapshot] = [:]
    var selected: String?
    var problem: String?
    var message: String?
    private var loadFailed = false
    @ObservationIgnored private let file: URL
    @ObservationIgnored private let source: ReportSource
    @ObservationIgnored private let connected: () -> Bool
    @ObservationIgnored private let localPending: (ReportPlan, ReportCycle) -> Int
    @ObservationIgnored private let renderer: (Ref, ReportCycle, ReportPayload) async throws -> URL
    @ObservationIgnored private let mailer: (ReportPlan, ReportCycle, URL, Bool) throws -> Void
    @ObservationIgnored var notify: (String) -> Void = { _ in }
    @ObservationIgnored private var scheduler: Timer?

    init(source: ReportSource, connected: @escaping () -> Bool,
         localPending: @escaping (ReportPlan, ReportCycle) -> Int,
         file: URL = ReportRenderer.directory.appendingPathComponent("agreements.json"),
         renderer: @escaping (Ref, ReportCycle, ReportPayload) async throws -> URL = {
             try await ReportRenderer.render(client: $0, cycle: $1, payload: $2)
         }, mailer: @escaping @MainActor (ReportPlan, ReportCycle, URL, Bool) throws -> Void = {
             try ReportMail.deliver($0, cycle: $1, url: $2, send: $3)
         }) {
        self.file = file
        self.source = source
        self.connected = connected
        self.localPending = localPending
        self.renderer = renderer
        self.mailer = mailer
        if FileManager.default.fileExists(atPath: file.path) {
            do { ledger = try JSONDecoder().decode(Ledger.self, from: Data(contentsOf: file)) }
            catch {
                loadFailed = true
                problem = "Can’t read saved agreements. Scheduling is paused and the original file is untouched."
            }
        }
        selected = ledger.plans.first?.id
    }

    var plans: [ReportPlan] { ledger.plans }
    var records: [ReportRecord] { ledger.records }
    var isConnected: Bool { connected() }
    var attention: Int { records.filter { $0.status == .verify || $0.status == .blocked }.count }
    func pending(_ plan: ReportPlan, _ cycle: ReportCycle) -> Int { localPending(plan, cycle) }

    @discardableResult private func commit(_ edit: (inout Ledger) -> Void) -> Bool {
        guard !loadFailed else { return false }
        do {
            var next = ledger
            edit(&next)
            let fm = FileManager.default
            try fm.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
            try JSONEncoder().encode(next).write(to: file, options: .atomic)
            ledger = next
            return true
        } catch { problem = "Couldn’t save report settings. " + error.localizedDescription; return false }
    }

    @discardableResult func save(_ value: ReportPlan, approved: Bool, now: Date = .now) -> Bool {
        guard !busy else { return false }
        if let message = value.problem { problem = message; return false }
        guard !value.delivery.usesMail || approved else { problem = "Confirm the address and delivery choice first."; return false }
        var plan = value
        let previous = plans.first { $0.id == plan.id }
        plan.enabledAt = plan.delivery == .manual ? nil : now
        if plan.delivery == previous?.delivery && plan.paymentDay == previous?.paymentDay &&
            plan.delayDays == previous?.delayDays && plan.hour == previous?.hour && plan.recipient == previous?.recipient &&
            plan.matches(previous?.selection) {
            plan.enabledAt = previous?.enabledAt
        }
        guard commit({ state in
            state.plans.removeAll { $0.id == plan.id }
            state.plans.append(plan)
            state.plans.sort { $0.client.name.localizedStandardCompare($1.client.name) == .orderedAscending }
        }) else { return false }
        selected = plan.id
        previews.removeAll()
        problem = nil
        message = "Saved for " + plan.client.name + "."
        return true
    }

    func remove(_ plan: ReportPlan) {
        guard !busy, commit({ $0.plans.removeAll { $0.id == plan.id } }) else { return }
        selected = plans.first?.id
        previews.removeAll()
        message = "Schedule removed. Previous reports are still in History."
    }

    func reminders(at now: Date, onlyDue: Bool = false) -> [SLAReminder] {
        plans.flatMap { plan in
            plan.sla.map { SLAReminder(plan: plan, project: $0, cycle: plan.current(now), done: ledger.done) }
        }.filter { !onlyDue || $0.due(at: now) }.sorted { $0.cycle.end < $1.cycle.end }
    }

    func toggle(_ work: SLAWork, in reminder: SLAReminder) {
        let id = reminder.completionID(work)
        commit { if $0.done.remove(id) == nil { $0.done.insert(id) } }
    }

    func loadClients() async {
        guard !busy, connected() else { return }
        busy = true
        defer { busy = false }
        do { clients = try await source.reportClients(); problem = nil }
        catch { problem = error.localizedDescription }
    }

    func loadProjects(_ client: Ref) async {
        guard connected() else { return }
        do { projects[client.id] = try await source.reportProjects(for: client); problem = nil }
        catch { problem = error.localizedDescription }
    }

    func snapshot(_ plan: ReportPlan, _ cycle: ReportCycle) -> ReportSnapshot? {
        guard let preview = previews[plan.id + cycle.key], plan.matches(preview.selection) else { return nil }
        return preview
    }

    func usage(_ project: ReportProject, in plan: ReportPlan, cycle: ReportCycle) -> Double? {
        previews[plan.id + cycle.key].map { $0.projectUsage[project.id] ?? 0 }
    }

    func lastPDF(_ plan: ReportPlan, _ cycle: ReportCycle) -> URL? {
        records.first {
            $0.client.id == plan.id && $0.cycleKey == cycle.key && plan.matches($0.selection) && $0.url != nil
        }?.url
    }

    private func fetch(_ plan: ReportPlan, _ cycle: ReportCycle) async throws -> ReportSnapshot {
        previews[plan.id + cycle.key] = nil
        guard connected() else { throw ReportProblem("Connect Moxie MCP for verified client reports.") }
        let snapshot = try await source.snapshot(plan: plan, cycle: cycle)
        guard connected() else { throw ReportProblem("Moxie disconnected during download.") }
        // Archived projects may only appear in historical time entries.
        var seen = Set<String>()
        discoveredProjects[plan.id] = (snapshot.discovered + (discoveredProjects[plan.id] ?? []))
            .filter { seen.insert($0.id).inserted }
        if previews.count >= 6 { previews.removeAll() }
        previews[plan.id + cycle.key] = snapshot
        return snapshot
    }

    func refresh(_ plan: ReportPlan, _ cycle: ReportCycle) async {
        guard !busy else { return }
        busy = true
        problem = nil
        message = nil
        defer { busy = false }
        do { _ = try await fetch(plan, cycle) }
        catch { problem = error.localizedDescription }
    }

    private func record(_ item: ReportRecord) -> Bool {
        commit { state in
            state.records.removeAll { old in
                old.id == item.id || (item.scheduled && old.status == .blocked && old.client.id == item.client.id && old.cycleKey == item.cycleKey)
            }
            state.records.insert(item, at: 0)
        }
    }

    func run(_ plan: ReportPlan, _ cycle: ReportCycle, scheduled: Bool = false, draft: Bool = false, now: Date = .now) async {
        guard !busy, !loadFailed, let saved = plans.first(where: { $0.id == plan.id }) else { return }
        // A manual report can change the project list for this run only. Automated
        // deliveries must use the exact agreement and selection the user approved.
        guard (scheduled ? saved : saved.selecting(plan.selection)) == plan else {
            problem = "The agreement changed. Check the report settings and try again."
            return
        }
        if scheduled {
            guard plan.dueCycles(at: now).contains(cycle), !handled(plan, cycle) else { return }
        }
        let delivery: ReportDelivery = scheduled ? plan.delivery : (draft ? .draft : .pdf)
        guard !delivery.usesMail || plan.validAddress else { problem = "Set a recipient in the client agreement first."; return }
        busy = true
        defer { busy = false }
        message = nil
        problem = nil
        var item = ReportRecord(client: plan.client, cycleKey: cycle.key, period: cycle.label,
                                status: .saved, detail: "", scheduled: scheduled, selection: plan.selection)
        do {
            let data = try await fetch(plan, cycle)
            let payload = data.payload
            let local = pending(plan, cycle)
            if scheduled && (local > 0 || !data.running.isEmpty) {
                throw ReportProblem("Review \(local) local intervals and \(data.running.count) running Moxie timers before delivery.")
            }
            if delivery == .automatic && data.undescribed > 0 && plan.allowUndescribed != true {
                throw ReportProblem("\(data.undescribed) entries need descriptions. Check them in Moxie or prepare a draft for review.")
            }
            if delivery.usesMail && payload.timeEntries.isEmpty { throw ReportProblem("No closed entries. Email held for review.") }
            let url = try await renderer(plan.client, cycle, payload)
            item.file = url.lastPathComponent
            item.detail = String(format: "%.2f h · %d entries", payload.seconds / 3600, payload.timeEntries.count)
            if local + data.running.count > 0 { item.detail += " · \(local + data.running.count) excluded" }
            if delivery.usesMail {
                if scheduled && (!connected() || pending(plan, cycle) > 0) { throw ReportProblem("Check unsent time and reconnect before delivery.") }
                // Persist an in-doubt handoff BEFORE interacting with Mail. No blind retries.
                item.status = .verify
                item.detail += " · " + plan.recipient
                guard record(item) else { return }
                try mailer(plan, cycle, url, delivery == .automatic)
                item.status = delivery == .automatic ? .submitted : .drafted
            }
            guard record(item) else { return }
            message = item.status.rawValue + " · " + item.detail
            if scheduled { notify("Your scheduled report is ready. Open Reports to check delivery.") }
        } catch {
            if item.status == .verify {
                problem = "Check Mail before retrying. " + error.localizedDescription
                notify("A Mail handoff needs verification. Automatic retry is paused.")
            } else {
                problem = error.localizedDescription
                if scheduled {
                    item.status = .blocked
                    item.detail = error.localizedDescription
                    if record(item) { notify("A scheduled report needs review. Open Reports to resolve it.") }
                }
            }
        }
    }

    private func handled(_ plan: ReportPlan, _ cycle: ReportCycle) -> Bool {
        records.contains { entry in
            entry.client.id == plan.id && entry.cycleKey == cycle.key && (entry.scheduled || entry.status == .verify || entry.status == .drafted)
        }
    }

    func retry(_ entry: ReportRecord, now: Date = .now) async {
        guard !busy, entry.status == .blocked, records.contains(where: { $0.id == entry.id }),
              let plan = plans.first(where: { $0.id == entry.client.id }),
              let cycle = plan.dueCycles(at: now).first(where: { $0.key == entry.cycleKey }) else {
            problem = "The schedule changed. Generate this report manually."
            return
        }
        guard commit({ $0.records.removeAll { $0.id == entry.id } }) else { return }
        await run(plan, cycle, scheduled: true, now: now)
    }

    func acknowledge(_ item: ReportRecord) {
        guard !busy, item.status == .verify || item.status == .blocked else { return }
        commit { state in
            guard let index = state.records.firstIndex(where: { $0.id == item.id }) else { return }
            state.records[index].status = .reviewed
            state.records[index].scheduled = true
        }
    }

    func tick(now: Date = .now) async {
        guard !busy, !loadFailed else { return }
        let today = ReportCycle.format(now, "yyyy-MM-dd")
        let due = reminders(at: now, onlyDue: true).filter { ledger.reminders[$0.id] != today &&
            ReportCycle.calendar.component(.hour, from: now) >= $0.plan.hour }
        if !due.isEmpty, commit({ state in for reminder in due { state.reminders[reminder.id] = today } }) {
            notify("\(due.count) maintenance \(due.count == 1 ? "checklist needs" : "checklists need") attention. Review updates and general checks.")
        }
        for plan in plans {
            for cycle in plan.dueCycles(at: now) where !handled(plan, cycle) {
                await run(plan, cycle, scheduled: true, now: now)
            }
        }
    }

    func start(onCall: @escaping () -> Bool) {
        guard scheduler == nil else { return }
        let timer = Timer(timeInterval: 300, repeats: true) { [weak self] _ in
            Task { @MainActor in if !onCall() { await self?.tick() } }
        }
        scheduler = timer
        RunLoop.main.add(timer, forMode: .common)
        Task { if !onCall() { await tick() } }
    }
}
