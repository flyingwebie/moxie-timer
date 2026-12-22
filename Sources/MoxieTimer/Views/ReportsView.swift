import SwiftUI

struct ReportsView: View {
    @Environment(ReportStore.self) private var reports
    @Environment(WidgetUI.self) private var ui
    @Environment(Clock.self) private var clock
    @Environment(HistoryStore.self) private var history
    @Environment(Catalog.self) private var catalog
    @State private var search = ""
    @State private var editing: ReportPlan?
    @State private var adding = false
    @State private var archive = false
    @State private var tryingSample = false

    private var clients: [Ref] {
        let options = reports.clients + catalog.clients.map { Ref(id: $0.id, name: $0.name) } + history.entries.compactMap { $0.draft.client }
        var seen = Set<String>()
        return options.filter { ref in
            seen.insert(ref.id).inserted && !reports.plans.contains { $0.id == ref.id } &&
                (search.isEmpty || ref.name.localizedCaseInsensitiveContains(search))
        }.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }

    var body: some View {
        HStack(spacing: 0) {
            sidebar
            Divider()
            VStack(alignment: .leading, spacing: 12) {
                if let editing {
                    AgreementEditor(plan: editing) { self.editing = nil }.id(editing.id)
                } else if adding {
                    addClient
                } else if archive {
                    ReportHistory()
                } else if let plan = reports.plans.first(where: { $0.id == reports.selected }) {
                    ClientReportView(plan: plan) { editing = plan }.id(plan.id)
                } else {
                    welcome
                }
                if let problem = reports.problem {
                    Text(problem).foregroundStyle(Theme.danger).lineLimit(3).help(problem)
                } else if let message = reports.message {
                    Text(message).foregroundStyle(Theme.mint).lineLimit(2)
                }
                if reports.busy || tryingSample { ProgressView().progressViewStyle(.linear) }
            }.padding(.horizontal, 26).padding(.vertical, 18)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        }.frame(maxHeight: .infinity)
            .background(.white)
    }

    private func select(_ id: String?) {
        editing = nil
        adding = false
        archive = false
        reports.selected = id
        reports.message = nil
    }
    private func add() {
        select(nil)
        adding = true
        search = ""
        Task { await catalog.loadClients(); await reports.loadClients() }
    }

    private var sidebar: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("Reports & SLAs").font(.title2.bold())
            Button(action: add) { Label("Add client", systemImage: "plus").frame(maxWidth: .infinity) }
                .buttonStyle(PrimaryButtonStyle())
            CapsLabel("Agreements")
            ScrollView {
                VStack(spacing: 6) {
                    if reports.plans.isEmpty {
                        Text("Set a payment day and choose what each client receives.").font(.callout).foregroundStyle(Theme.muted)
                    }
                    ForEach(reports.plans) { plan in
                        let active = reports.selected == plan.id && !archive && !adding
                        let due = reports.reminders(at: clock.now, onlyDue: true).contains { $0.plan.id == plan.id }
                        Button { select(plan.id) } label: {
                            HStack {
                                VStack(alignment: .leading, spacing: 4) {
                                    Text(plan.client.name).fontWeight(.semibold).lineLimit(1)
                                    Text(due ? "Maintenance due" : "Day \(plan.paymentDay) · \(plan.delivery.rawValue)")
                                        .font(.caption).foregroundStyle(active ? .white.opacity(0.9) : Theme.muted)
                                }
                                Spacer()
                                if due, !active, ui.hasNew("client:" + plan.id, reports.signals(at: clock.now, client: plan.id)) {
                                    Circle().fill(Theme.coral).frame(width: 8, height: 8).accessibilityLabel("New")
                                }
                            }.padding(11).foregroundStyle(active ? .white : Theme.ink)
                                .background(active ? Theme.navy : .clear, in: .rect(cornerRadius: 10)).contentShape(Rectangle())
                        }.buttonStyle(.plain).help(due ? plan.client.name + ": maintenance is due. Open it to tick it off or skip it this month." : plan.client.name)
                    }
                }
            }
            Divider()
            Button { select(nil); archive = true } label: {
                Label("Report history" + (reports.attention > 0 ? " (\(reports.attention))" : ""), systemImage: "tray.full")
            }.buttonStyle(.plain).fontWeight(.medium).foregroundStyle(archive ? Theme.navy : Theme.ink)
            Button { ui.settingsPage = "Moxie account"; ui.route = .settings } label: {
                Label(reports.isConnected ? "Moxie connected" : "Connect Moxie MCP", systemImage: reports.isConnected ? "checkmark.circle" : "link")
            }.buttonStyle(.link)
        }.padding(18).frame(width: 236).background(Theme.cream)
    }

    private var welcome: some View {
        VStack(alignment: .leading, spacing: 18) {
            Spacer()
            HStack {
                VStack(alignment: .leading, spacing: 9) {
                    CapsLabel("Flying Web Solutions")
                    Text("Keep every client covered").font(.system(size: 24, weight: .bold))
                    Text("Plan routine work and prepare a branded time report each payment cycle.").foregroundStyle(Theme.muted)
                }
                Spacer()
                PetPortrait(size: 114, pose: "Work")
            }.padding(20).background(Theme.lavender, in: .rect(cornerRadius: 18))
            Label("Set the included hours for each SLA project.", systemImage: "calendar")
            Label("Get reminders for updates and a general review.", systemImage: "checklist")
            Label("Save a PDF, prepare a Mail draft or approve automatic email.", systemImage: "envelope")
            HStack {
                Button("Set up a client", action: add).buttonStyle(PrimaryButtonStyle())
                Button("Open example PDF") {
                    tryingSample = true
                    Task {
                        defer { tryingSample = false }
                        do { NSWorkspace.shared.open(try await ReportRenderer.example()) }
                        catch { reports.problem = error.localizedDescription }
                    }
                }.buttonStyle(ChipButtonStyle()).disabled(tryingSample)
            }
            Text("The example uses fictional data. Client reports use the FWS workspace in Moxie MCP.").font(.caption).foregroundStyle(Theme.muted)
            Spacer()
        }
    }

    private var addClient: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Choose a client").font(.title2.bold())
            Text("Choose the exact client ID. Archived clients are available through Moxie MCP.").foregroundStyle(Theme.muted)
            TextField("Search client names", text: $search).textFieldStyle(.roundedBorder)
            if !reports.isConnected {
                Button("Connect to FWS for reports") { ui.settingsPage = "Moxie account"; ui.route = .settings }.buttonStyle(.link)
            }
            ScrollView {
                LazyVStack {
                    if clients.isEmpty && !reports.busy { Text("No matching clients available.").foregroundStyle(Theme.muted).padding() }
                    ForEach(clients, id: \.id) { ref in
                        Button {
                            adding = false
                            editing = ReportPlan(client: ref)
                        } label: {
                            HStack {
                                Text(ref.name).bold()
                                Spacer()
                                Text(ref.id).font(.caption.monospaced()).foregroundStyle(Theme.muted)
                                Image(systemName: "chevron.right")
                            }.padding(12).background(Theme.cream, in: .rect(cornerRadius: 10))
                        }.buttonStyle(.plain)
                    }
                }
            }
        }
    }
}

private struct ClientReportView: View {
    let agreement: ReportPlan
    let edit: () -> Void
    @State private var selection: ReportSelection?
    private var plan: ReportPlan { agreement.selecting(selection) }
    init(plan: ReportPlan, edit: @escaping () -> Void) {
        agreement = plan
        self.edit = edit
        _selection = State(initialValue: plan.selection)
    }
    @Environment(ReportStore.self) private var reports
    @Environment(WidgetUI.self) private var ui
    @Environment(Clock.self) private var clock
    @State private var offset = -1
    @State private var custom = false
    @State private var first = Date.now.addingTimeInterval(-86400 * 7)
    @State private var last = Date.now
    @State private var confirmDraft = false

    var body: some View {
        let now = clock.now
        let cycle = custom ? try? ReportCycle(firstDay: first, through: last) : plan.current(now).shift(offset)
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text(plan.client.name).font(.title2.bold()).lineLimit(1).help(plan.client.name)
                Spacer()
                Button("Edit agreement", action: edit).buttonStyle(ChipButtonStyle()).disabled(reports.busy)
            }
            Text(schedule(now)).font(.callout).foregroundStyle(Theme.muted)
            let due = reports.reminders(at: now, onlyDue: true).filter { $0.plan.id == agreement.id }
            ScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    ForEach(due) { dueNow($0) }
                    HStack {
                        Text("Client time report").font(.headline)
                        Spacer()
                        Button(custom ? "Payment cycles" : "Custom dates") { custom.toggle() }.buttonStyle(.link)
                    }
                    if custom {
                        HStack {
                            DatePicker("From", selection: $first, displayedComponents: .date)
                            DatePicker("Through", selection: $last, displayedComponents: .date)
                        }.environment(\.timeZone, ReportCycle.calendar.timeZone)
                    } else {
                        HStack {
                            Button { offset -= 1 } label: { Image(systemName: "chevron.left") }.help("Previous cycle")
                            Text(cycle?.label ?? "").fontWeight(.semibold).monospacedDigit()
                            Button { offset += 1 } label: { Image(systemName: "chevron.right") }.disabled(offset >= 0).help("Next cycle")
                            Spacer()
                            Button("Last closed") { offset = -1 }
                            Button("Current") { offset = 0 }
                        }.buttonStyle(ChipButtonStyle())
                    }
                    ReportProjectPicker(plan: agreement, selection: $selection)
                        .disabled(reports.busy)
                        .onChange(of: selection) { reports.message = nil }
                    if let cycle {
                        details(cycle, now: now)
                    } else { Text("The end date must follow the start date.").foregroundStyle(Theme.danger) }
                    let maintenance = reports.reminders(at: now).filter { $0.plan.id == plan.id }
                    if !maintenance.isEmpty {
                        Text("Current maintenance").font(.headline).padding(.top, 4)
                        ForEach(maintenance) { item in
                            coverage(item, now: now)
                        }
                    }
                }.padding(2)
            }
            if let cycle {
                HStack {
                    Button("Refresh hours") { Task { await reports.refresh(plan, cycle) } }.buttonStyle(ChipButtonStyle())
                    Button("Generate PDF") {
                        Task {
                            await reports.run(plan, cycle)
                            if reports.problem == nil, let url = reports.lastPDF(plan, cycle) { NSWorkspace.shared.open(url) }
                        }
                    }.buttonStyle(PrimaryButtonStyle())
                    if plan.validAddress {
                        Button("Draft in Mail") { confirmDraft = true }.buttonStyle(ChipButtonStyle())
                            .confirmationDialog("Prepare a report for \(plan.recipient)?", isPresented: $confirmDraft, titleVisibility: .visible) {
                                Button("Open draft in Mail") { Task { await reports.run(plan, cycle, draft: true) } }
                            } message: { Text("Included work · \(plan.selectionLabel). The PDF includes recorded notes. A draft also prevents a second scheduled email for the same cycle.") }
                    }
                    Spacer()
                    if let url = reports.lastPDF(plan, cycle) {
                        Button("Last PDF") { NSWorkspace.shared.open(url) }.buttonStyle(.link)
                    }
                }.disabled(reports.busy || !reports.isConnected || plan.problem != nil)
            }
        }
        .task(id: Overview(plan: plan, cycle: cycle, connected: reports.isConnected)) { await loadOverview(cycle) }
        .onChange(of: reports.signals(at: now, client: agreement.id), initial: true) { _, signals in
            ui.markSeen("client:" + agreement.id, signals)
        }
    }

    /// Says why this client was marked, and clears it.
    private func dueNow(_ item: SLAReminder) -> some View {
        HStack(spacing: 12) {
            Image(systemName: "checklist").font(.system(size: 17, weight: .semibold)).foregroundStyle(Theme.coral)
            VStack(alignment: .leading, spacing: 2) {
                Text("Maintenance due by " + ReportCycle.format(item.cycle.end.addingTimeInterval(-1), "d MMM")).font(.callout.bold())
                Text(item.project.name + ": " + item.remaining.map(\.rawValue).joined(separator: ", "))
                    .font(.caption).foregroundStyle(Theme.muted).lineLimit(1)
            }
            Spacer(minLength: 0)
            Button("Skip this month") { reports.skip(item) }.buttonStyle(ChipButtonStyle())
            Button("Mark all done") { reports.finish(item) }.buttonStyle(PrimaryButtonStyle())
        }
        .padding(12).background(Theme.coral.opacity(0.1), in: .rect(cornerRadius: 12))
        .overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(Theme.coral.opacity(0.35)))
    }

    private struct Overview: Equatable {
        let plan: ReportPlan
        let cycle: ReportCycle?
        let connected: Bool
    }

    /// Show the hours as soon as a period is picked. Only reads from Moxie.
    private func loadOverview(_ cycle: ReportCycle?) async {
        guard let cycle, plan.problem == nil else { return }
        let plan = plan
        try? await Task.sleep(for: .milliseconds(250))
        while reports.busy && !Task.isCancelled { try? await Task.sleep(for: .milliseconds(150)) }
        guard !Task.isCancelled, reports.isConnected, reports.snapshot(plan, cycle) == nil else { return }
        // Moving to another month must not cut this read off halfway and show up as an error.
        await Task { await reports.refresh(plan, cycle) }.value
    }

    private func schedule(_ date: Date) -> String {
        guard plan.delivery != .manual else { return "Payment day \(plan.paymentDay)   ·   Manual reports   ·   Europe/Dublin" }
        return "\(plan.delivery.rawValue)   ·   Next \(ReportCycle.format(plan.nextDelivery(after: date), "d MMM, HH:mm")) Dublin" +
            (plan.delivery.usesMail ? "   ·   " + plan.recipient : "")
    }

    private func coverage(_ item: SLAReminder, now: Date) -> some View {
        let hours = item.project.allowance ?? 0
        let logged = reports.usage(item.project, in: agreement, cycle: item.cycle)
        return VStack(alignment: .leading, spacing: 9) {
            HStack {
                Label(item.project.name, systemImage: "checklist").font(.headline).lineLimit(1)
                Spacer()
                Text(item.project.tasks.isEmpty ? "Allowance" : item.remaining.isEmpty ? "Covered" : "By " + ReportCycle.format(item.cycle.end.addingTimeInterval(-1), "d MMM"))
                    .fontWeight(.semibold).foregroundStyle(item.remaining.isEmpty ? Theme.mint : Theme.navy)
            }
            HStack {
                Text("\(hours.formatted()) h included per cycle")
                Spacer()
                if let logged {
                    Text(String(format: "%.2f h recorded", logged / 3600)).bold()
                } else {
                    Button("Check current usage") { Task { await reports.refresh(plan.problem == nil ? plan : agreement, item.cycle) } }.buttonStyle(.link).disabled(reports.busy || !reports.isConnected)
                }
            }.font(.callout)
            if let logged {
                ProgressView(value: min(1, logged / max(hours * 3600, 1))).tint(logged > hours * 3600 ? Theme.danger : Theme.navy)
                Text(String(format: "%.2f h %@", abs(hours - logged / 3600), logged > hours * 3600 ? "over allowance" : "remaining"))
                    .font(.caption).foregroundStyle(Theme.muted)
            }
            if reports.isSkipped(item) {
                HStack {
                    Text("Skipped this month, so no reminders.").foregroundStyle(Theme.muted)
                    Button("Bring it back") { reports.skip(item, false) }.buttonStyle(.link)
                }.font(.callout)
            }
            ForEach(item.project.tasks, id: \.self) { work in
                HStack {
                    Button { reports.toggle(work, in: item) } label: {
                        Label(work.rawValue, systemImage: item.remaining.contains(work) ? "circle" : "checkmark.circle.fill")
                    }.buttonStyle(.plain).foregroundStyle(item.remaining.contains(work) ? Theme.ink : Theme.mint)
                    Spacer()
                    Button { ui.compose(item.draft(work)) } label: { Label("Start timer", systemImage: "play.fill") }.buttonStyle(.link)
                }
            }
        }.padding(15).background(Theme.cream, in: .rect(cornerRadius: 14))
    }

    @ViewBuilder private func details(_ cycle: ReportCycle, now: Date) -> some View {
        let pending = reports.pending(plan, cycle)
        if cycle.end > now { Label("Interim report · this period is still open", systemImage: "clock") }
        if pending > 0 {
            HStack {
                Text("\(pending) \(pending == 1 ? "entry" : "entries") on this Mac \(pending == 1 ? "isn’t" : "aren’t") in Moxie yet, so not counted here.").foregroundStyle(Theme.danger)
                Button("Review and send") { ui.openUnsent() }.buttonStyle(.link)
            }
        }
        if let problem = plan.problem {
            Text(problem).foregroundStyle(Theme.danger)
        } else if let snapshot = reports.snapshot(plan, cycle) {
            ReportOverview(snapshot: snapshot, cycle: cycle, plan: plan)
        } else if reports.isConnected {
            HStack(spacing: 10) {
                if reports.problem == nil { ProgressView().controlSize(.small) }
                Text(reports.problem == nil ? "Adding up the hours in Moxie…" : "The hours didn’t load. Press Refresh hours to try again.").foregroundStyle(Theme.muted)
            }.padding(.vertical, 12)
        }
        if !reports.isConnected { Button("Connect Moxie MCP to generate reports") { ui.settingsPage = "Moxie account"; ui.route = .settings }.buttonStyle(.link) }
    }
}

private struct ReportProjectPicker: View {
    let plan: ReportPlan
    @Binding var selection: ReportSelection?
    var savingDefault = false
    @Environment(ReportStore.self) private var reports
    @Environment(Catalog.self) private var catalog
    @Environment(HistoryStore.self) private var history
    @State private var expanded = false
    @State private var search = ""
    @State private var loading = false

    private var options: [Ref] {
        let rules = plan.projects.map { Ref(id: $0.id, name: $0.name) }
        let remote = reports.projects[plan.id] ?? []
        let past = reports.discoveredProjects[plan.id] ?? []
        let cached = (catalog.projectsByClient[plan.id] ?? []).filter { $0.clientId == plan.id }.map { Ref(id: $0.id, name: $0.name) }
        let local = history.entries.filter { $0.draft.client?.id == plan.id }.compactMap { $0.draft.project }
        let stored = (plan.selection?.projects ?? []) + (selection?.projects ?? [])
        var seen = Set<String>()
        return (remote + past + rules + cached + local + stored)
            .filter { !$0.id.isEmpty && seen.insert($0.id).inserted }
            .sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }

    private func checked(_ project: Ref) -> Binding<Bool> {
        Binding(get: { selection?.includes(project.id) == true }, set: { include in
            guard var value = selection else { return }
            value.projects.removeAll { $0.id == project.id }
            if include { value.projects.append(project) }
            selection = value
        })
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Button { expanded.toggle() } label: {
                HStack {
                    Label(savingDefault ? "Default projects" : "Projects in this report", systemImage: "folder")
                        .fontWeight(.semibold).fixedSize()
                    Spacer()
                    Text(selection?.label ?? "All projects").lineLimit(1).foregroundStyle(Theme.navy)
                        .help(selection?.label ?? "All projects and time without a project")
                    Image(systemName: expanded ? "chevron.up" : "chevron.down").font(.caption.bold())
                }.contentShape(Rectangle())
            }.buttonStyle(.plain)
            if expanded {
                Picker("Include", selection: Binding(get: { selection != nil }, set: { limited in
                    selection = limited ? ReportSelection() : nil
                })) {
                    Text("All projects").tag(false)
                    Text("Only selected").tag(true)
                }.pickerStyle(.segmented).labelsHidden()
                if selection == nil {
                    Text("Includes future projects and time without a project.").font(.callout).foregroundStyle(Theme.muted)
                } else {
                    choices
                }
                Text(savingDefault ? "Applies to new reports and scheduled deliveries. SLA reminders stay active for every agreement." :
                        "This choice applies to this report. Use Edit agreement to change the default for future deliveries.")
                    .font(.callout).foregroundStyle(Theme.muted)
            }
            if !savingDefault && !plan.matches(selection) {
                HStack {
                    Text("This report only").font(.caption.bold()).foregroundStyle(Theme.navy)
                    Spacer()
                    Button("Restore default") { selection = plan.selection }.buttonStyle(.link)
                }
            }
        }.padding(12).background(Theme.cream, in: .rect(cornerRadius: 12))
    }

    private var choices: some View {
        let all = options
        let visible = all.filter { search.isEmpty || $0.name.localizedCaseInsensitiveContains(search) || $0.id.localizedCaseInsensitiveContains(search) }
        return VStack(alignment: .leading, spacing: 9) {
            if all.count > 6 || !search.isEmpty {
                TextField("Search projects", text: $search).textFieldStyle(.roundedBorder)
            }
            if loading { ProgressView().progressViewStyle(.linear) }
            if visible.count > 1 {
                HStack {
                    Button(search.isEmpty ? "Select listed projects" : "Select matches") {
                        guard var value = selection else { return }
                        value.projects += visible.filter { !value.includes($0.id) }
                        selection = value
                    }
                    Spacer()
                    Button("Clear selection") { selection = ReportSelection() }.disabled(selection?.isEmpty == true)
                }.buttonStyle(.link).font(.callout)
            }
            if !loading && visible.isEmpty {
                Text(all.isEmpty ? "No projects loaded. Connect to Moxie or check time for this period." : "No matching projects.")
                    .font(.callout).foregroundStyle(Theme.muted)
            }
            ForEach(visible, id: \.id) { ref in
                Toggle(isOn: checked(ref)) {
                    HStack {
                        Text(ref.name).lineLimit(2)
                        Spacer()
                        Text(ref.id.suffix(8)).font(.caption.monospaced()).foregroundStyle(Theme.muted)
                    }
                }.help(ref.id)
            }
            Divider()
            Toggle("Time without a project", isOn: Binding(get: { selection?.includeUnassigned ?? false },
                                                           set: { selection?.includeUnassigned = $0 }))
        }.toggleStyle(.checkbox)
        .task {
            guard !savingDefault else { return }
            loading = true
            defer { loading = false }
            await reports.loadProjects(plan.client)
            await catalog.loadProjects(for: plan.client)
        }
    }
}

private struct AgreementEditor: View {
    @State var plan: ReportPlan
    let close: () -> Void
    @Environment(ReportStore.self) private var reports
    @Environment(Catalog.self) private var catalog
    @Environment(HistoryStore.self) private var history
    @State private var approving = false
    @State private var removing = false

    private var available: [Ref] {
        let local = history.entries.filter { $0.draft.client?.id == plan.id }.compactMap { $0.draft.project }
        let cached = (catalog.projectsByClient[plan.id] ?? []).filter { $0.clientId == plan.id }.map { Ref(id: $0.id, name: $0.name) }
        var seen = Set(plan.projects.map(\.id))
        let remote = (reports.projects[plan.id] ?? []) + (reports.discoveredProjects[plan.id] ?? [])
        return (remote + cached + local + (plan.selection?.projects ?? [])).filter { seen.insert($0.id).inserted }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text(plan.client.name).font(.title2.bold()).lineLimit(1)
                Spacer()
                Button("Cancel", action: close).buttonStyle(.link)
            }
            ScrollView {
                VStack(alignment: .leading, spacing: 17) {
                    HStack {
                        Stepper("Payment day   \(plan.paymentDay)", value: $plan.paymentDay, in: 1...31).fixedSize()
                        Spacer()
                        Text("Europe/Dublin").font(.caption).foregroundStyle(Theme.muted)
                    }
                    Text("Current cycle   " + plan.current(.now).label).font(.callout).foregroundStyle(Theme.muted)
                    ReportProjectPicker(plan: plan, selection: $plan.selection, savingDefault: true)
                    Divider()
                    HStack {
                        Text("Project agreements").font(.headline)
                        Spacer()
                        OptionMenu(title: available.isEmpty ? "No more projects" : "Add project") {
                            ForEach(available, id: \.id) { ref in
                                Button(ref.name) { plan.projects.append(ReportProject(id: ref.id, name: ref.name)) }
                            }
                        }.frame(width: 158).disabled(available.isEmpty)
                    }
                    Text("Set confirmed hours or estimates here. Billing rules and reminders are independent of the report selection.")
                        .font(.callout).foregroundStyle(Theme.muted)
                    ForEach($plan.projects) { $project in
                        let projectID = project.id
                        VStack(alignment: .leading, spacing: 11) {
                            HStack {
                                Text(project.name).bold()
                                Spacer()
                                Button("Remove") { plan.projects.removeAll { $0.id == projectID } }.buttonStyle(.link)
                            }
                            Picker("Project type", selection: $project.kind) {
                                ForEach(ReportKind.allCases, id: \.self) { Text($0.label) }
                            }.labelsHidden().pickerStyle(.segmented)
                            if project.kind == .sla {
                                HStack {
                                    Text("Included hours")
                                    number("1", $project.allowance)
                                    Spacer()
                                    Toggle("Updates", isOn: $project.updates)
                                    Toggle("General review", isOn: $project.review)
                                }
                            } else if project.kind == .fixed {
                                HStack {
                                    Text("Minimum hours")
                                    number("Unknown", $project.minimum)
                                    Text("Maximum hours")
                                    number("Unknown", $project.maximum)
                                }
                            }
                        }.padding(14).background(Theme.cream, in: .rect(cornerRadius: 12))
                    }
                    if !plan.sla.isEmpty {
                        Toggle("Remind me about unfinished maintenance", isOn: $plan.reminders)
                        if plan.reminders {
                            Stepper("Daily in the last \(plan.leadDays) days of each cycle", value: $plan.leadDays, in: 1...27)
                        }
                    }
                    Divider()
                    Text("Report delivery").font(.headline)
                    Picker("Delivery", selection: $plan.delivery) {
                        ForEach(ReportDelivery.allCases, id: \.self) { Text($0.rawValue) }
                    }.labelsHidden().pickerStyle(.segmented)
                    if plan.delivery != .manual {
                        Stepper(plan.delayDays == 0 ? "On payment day" : "\(plan.delayDays) days after payment day", value: $plan.delayDays, in: 0...14)
                    }
                    if plan.delivery != .manual || !plan.sla.isEmpty {
                        Stepper(String(format: "Delivery and reminders at %02d:00 Dublin time", plan.hour), value: $plan.hour, in: 0...23)
                    }
                    TextField("Client email for Mail", text: $plan.recipient).textFieldStyle(.roundedBorder)
                    if plan.delivery.usesMail || !plan.recipient.isEmpty {
                        TextField("Email message", text: $plan.message, axis: .vertical).lineLimit(2...5).textFieldStyle(.roundedBorder)
                        Text("Mail uses its default sending account. The attachment includes all users’ notes for the selected work.")
                            .foregroundStyle(Theme.muted).font(.callout)
                    }
                    if plan.delivery == .automatic {
                        Toggle("Allow automatic email with undescribed entries", isOn: Binding(
                            get: { plan.allowUndescribed == true }, set: { plan.allowUndescribed = $0 }))
                        Text("Otherwise, reports with missing descriptions wait for review.").font(.caption).foregroundStyle(Theme.muted)
                    }
                    if plan.delivery != .manual {
                        Text("Next run · " + ReportCycle.format(plan.nextDelivery(after: .now), "d MMM yyyy, HH:mm") +
                             ". Keep Moxie Timer open or enable Open at login. Missed cycles run when the app returns.")
                            .font(.callout).foregroundStyle(Theme.muted)
                    }
                }.padding(3)
            }
            if let problem = plan.problem { Text(problem).foregroundStyle(Theme.danger) }
            HStack {
                if reports.plans.contains(where: { $0.id == plan.id }) {
                    Button("Remove agreement", role: .destructive) { removing = true }.buttonStyle(.link)
                        .confirmationDialog("Stop this schedule and remove its reminders?", isPresented: $removing, titleVisibility: .visible) {
                            Button("Remove", role: .destructive) { reports.remove(plan); close() }
                        }
                }
                Spacer()
                Button(plan.delivery.usesMail ? "Review schedule…" : "Save agreement") {
                    if plan.delivery.usesMail { approving = true } else { save(false) }
                }.buttonStyle(PrimaryButtonStyle()).disabled(plan.problem != nil || reports.busy)
                    .confirmationDialog(plan.delivery == .automatic ? "Allow automatic sending to \(plan.recipient)?" : "Prepare monthly drafts for \(plan.recipient)?",
                                        isPresented: $approving, titleVisibility: .visible) {
                        Button(plan.delivery == .automatic ? "Enable automatic email" : "Enable Mail drafts") { save(true) }
                    } message: {
                        Text("\(plan.client.name) · \(plan.recipient) · \(plan.delivery.rawValue). Included work · \(plan.selectionLabel). Next run \(ReportCycle.format(plan.nextDelivery(after: .now), "d MMM yyyy, HH:mm")) Dublin. Recorded notes are included. Mail uses its default account.")
                    }
            }
        }.task { await reports.loadProjects(plan.client); await catalog.loadProjects(for: plan.client) }
    }
    private func number(_ title: String, _ binding: Binding<Double?>) -> some View {
        TextField(title, value: binding, format: .number).textFieldStyle(.roundedBorder).frame(width: 82)
    }
    private func save(_ approved: Bool) {
        if reports.save(plan, approved: approved) {
            if plan.delivery != .manual || (plan.reminders && !plan.sla.isEmpty) { Notifier.shared.requestAuthorization() }
            close()
            Task { await reports.tick() }
        }
    }
}

private struct ReportHistory: View {
    @Environment(ReportStore.self) private var reports
    @State private var retry: ReportRecord?
    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                Text("Report history").font(.title2.bold())
                Spacer()
                Button("Open folder") { NSWorkspace.shared.open(ReportRenderer.directory) }.buttonStyle(.link)
            }
            Text("Mail submission confirms the handoff. Check Mail for delivery and any returned messages.")
                .font(.callout).foregroundStyle(Theme.muted)
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 14) {
                    if reports.records.isEmpty { Text("Generated PDFs and scheduled deliveries will appear here.") }
                    ForEach(reports.records) { record in
                        VStack(alignment: .leading, spacing: 6) {
                            HStack {
                                Text(record.client.name).bold()
                                Text(record.period).foregroundStyle(Theme.muted)
                                Spacer()
                                Text(record.status.rawValue).fontWeight(.semibold)
                                    .foregroundStyle([.blocked, .verify].contains(record.status) ? Theme.danger : Theme.mint)
                            }
                            Text(record.detail).font(.callout)
                            Text(record.selection?.label ?? "All projects").font(.caption).foregroundStyle(Theme.muted)
                            HStack {
                                Text(record.date.formatted()).font(.caption).foregroundStyle(Theme.muted)
                                Spacer()
                                if let url = record.url {
                                    Button("Open PDF") { if !NSWorkspace.shared.open(url) { reports.problem = "PDF moved or unavailable." } }
                                }
                                if record.status == .blocked {
                                    Button("Retry…") { retry = record }
                                }
                                if record.status == .verify || record.status == .blocked {
                                    Button("Reviewed · skip retry") { reports.acknowledge(record) }
                                }
                            }.buttonStyle(.link).disabled(reports.busy)
                        }.padding(15).background(Theme.cream, in: .rect(cornerRadius: 12))
                    }
                }
            }
        }
        .confirmationDialog("Retry this delivery using the current agreement?", isPresented: Binding(get: { retry != nil }, set: { if !$0 { retry = nil } }),
                            titleVisibility: .visible, presenting: retry) { record in
            Button("Retry delivery") { Task { await reports.retry(record) } }
        } message: { record in
            let plan = reports.plans.first { $0.id == record.client.id }
            Text([record.client.name, record.period, plan?.selectionLabel, plan?.delivery.rawValue, plan?.recipient].compactMap { $0 }.joined(separator: " · "))
        }
    }
}
