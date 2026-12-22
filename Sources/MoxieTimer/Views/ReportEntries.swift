import SwiftUI

/// The entries behind a report, each editable in place: project, billable or not, and notes.
struct ReportEntryList: View {
    enum Filter: String, CaseIterable { case all = "All", unassigned = "No project", nonBillable = "Non-billable" }

    let rows: [ReportEntry]
    let plan: ReportPlan?
    let cycle: ReportCycle
    @Binding var filter: Filter
    @Environment(ReportStore.self) private var reports
    @State private var editing: String?
    @State private var group: Ref?

    private func shown(_ filter: Filter) -> [ReportEntry] {
        switch filter {
        case .all: return rows
        case .unassigned: return rows.filter { !$0.hasProject }
        case .nonBillable: return rows.filter { $0.billable == false }
        }
    }

    var body: some View {
        let visible = shown(filter)
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 10) {
                Picker("Show", selection: $filter) {
                    ForEach(Filter.allCases, id: \.self) { Text("\($0.rawValue) (\(shown($0).count))").tag($0) }
                }.pickerStyle(.segmented).labelsHidden().fixedSize()
                Spacer()
                if plan != nil { Text("Click an entry to change it").font(.caption).foregroundStyle(Theme.muted) }
            }
            if let plan, filter == .unassigned, visible.count > 1 { assignAll(visible, plan) }
            if visible.isEmpty { Text(filter == .unassigned ? "Every entry has a project." : "Nothing here.").foregroundStyle(Theme.muted).padding(.vertical, 8) }
            LazyVStack(spacing: 0) {
                ForEach(visible) { row in
                    if editing == row.id, let plan {
                        ReportEntryEditor(entry: row, plan: plan, cycle: cycle) { editing = nil }.id(row.id)
                    } else {
                        line(row)
                    }
                    Divider()
                }
            }
        }
    }

    private func line(_ row: ReportEntry) -> some View {
        Button { editing = row.id } label: {
            HStack(alignment: .firstTextBaseline, spacing: 10) {
                Text(MoxieMCP.parseDate(row.timerStart).map { ReportCycle.format($0, "d MMM, HH:mm") } ?? row.timerStart)
                    .foregroundStyle(Theme.muted).monospacedDigit().frame(width: 92, alignment: .leading)
                VStack(alignment: .leading, spacing: 2) {
                    Text(row.title).lineLimit(2).multilineTextAlignment(.leading)
                    if row.hasProject {
                        Text(row.projectName ?? "").font(.caption).foregroundStyle(Theme.muted).lineLimit(1)
                    } else {
                        Text("No project").font(.caption.bold()).foregroundStyle(Theme.danger)
                    }
                }.frame(maxWidth: .infinity, alignment: .leading)
                Text(row.billable == false ? "Non-billable" : "Billable").font(.caption)
                    .foregroundStyle(row.billable == false ? Theme.mint : Theme.muted)
                Text(String(format: "%.2f h", (row.durationSeconds ?? 0) / 3600)).monospacedDigit().bold()
                if plan != nil { Image(systemName: "pencil").font(.caption.bold()).foregroundStyle(Theme.navy) }
            }.font(.callout).padding(.vertical, 7).contentShape(Rectangle())
        }
        .buttonStyle(.plain).disabled(plan == nil || reports.busy)
        .accessibilityHint(plan == nil ? "" : "Change the project, billing or notes")
    }

    private func assignAll(_ entries: [ReportEntry], _ plan: ReportPlan) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Put all \(entries.count) in one project").font(.callout.bold())
            HStack(spacing: 10) {
                ReportProjectField(plan: plan, project: $group)
                Button("Move \(entries.count) entries") {
                    let work = entries.map { entry in
                        var change = ReportEntryChange(entry)
                        change.project = group
                        return (entry: entry, change: change)
                    }
                    Task { if await reports.edit(work, plan: plan, cycle: cycle) { group = nil } }
                }.buttonStyle(PrimaryButtonStyle()).disabled(group == nil || reports.busy)
            }
        }.padding(12).background(.white, in: .rect(cornerRadius: 12))
    }
}

struct ReportEntryEditor: View {
    let entry: ReportEntry
    let plan: ReportPlan
    let cycle: ReportCycle
    let close: () -> Void
    @Environment(ReportStore.self) private var reports
    @State private var change: ReportEntryChange

    init(entry: ReportEntry, plan: ReportPlan, cycle: ReportCycle, close: @escaping () -> Void) {
        self.entry = entry
        self.plan = plan
        self.cycle = cycle
        self.close = close
        _change = State(initialValue: ReportEntryChange(entry))
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .firstTextBaseline) {
                Text(entry.title).font(.callout.bold()).lineLimit(2)
                Spacer()
                Text((MoxieMCP.parseDate(entry.timerStart).map { ReportCycle.format($0, "EEE d MMM, HH:mm") } ?? "") +
                     String(format: " · %.2f h", (entry.durationSeconds ?? 0) / 3600)).font(.callout).foregroundStyle(Theme.muted).monospacedDigit()
            }
            HStack(alignment: .top, spacing: 14) {
                VStack(alignment: .leading, spacing: 6) {
                    CapsLabel("Project")
                    ReportProjectField(plan: plan, project: $change.project)
                }
                VStack(alignment: .leading, spacing: 6) {
                    CapsLabel("Payable")
                    Picker("Payable", selection: $change.billable) {
                        Text("Billable").tag(true)
                        Text("Non-billable").tag(false)
                    }.pickerStyle(.segmented).labelsHidden().fixedSize().frame(height: 40)
                }
            }
            VStack(alignment: .leading, spacing: 6) {
                CapsLabel("Notes")
                TextField("Notes", text: $change.notes, prompt: Text("What was this time for?").foregroundStyle(Theme.faint), axis: .vertical).textFieldStyle(.plain).lineLimit(1...4)
                    .padding(10).background(Theme.cream, in: .rect(cornerRadius: 10))
                    .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(Theme.border))
            }
            if let name = change.dropped(from: entry) {
                Label(change.project != nil && !(entry.ticketName ?? "").isEmpty
                      ? "Moxie links time to a project or a ticket, not both. The ticket link goes, and “\(name)” is kept in the notes."
                      : "The task belongs to the old project, so that link goes. “\(name)” is kept in the notes.", systemImage: "info.circle")
                    .font(.caption).foregroundStyle(Theme.muted).fixedSize(horizontal: false, vertical: true)
            }
            HStack(spacing: 8) {
                Button("Save to Moxie") {
                    Task { if await reports.edit([(entry: entry, change: change)], plan: plan, cycle: cycle) { close() } }
                }.buttonStyle(PrimaryButtonStyle()).disabled(reports.busy || change.arguments(for: entry) == nil)
                Button("Cancel", action: close).buttonStyle(ChipButtonStyle()).disabled(reports.busy)
                if reports.busy { ProgressView().controlSize(.small) }
                Spacer()
            }
        }
        .padding(14).background(.white, in: .rect(cornerRadius: 12))
        .overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(Theme.navy.opacity(0.35)))
        .padding(.vertical, 8)
        .onExitCommand(perform: close)
    }
}

/// Searchable list of one client's projects.
struct ReportProjectField: View {
    private struct Option: Identifiable, Hashable { let id: String, name: String }

    let plan: ReportPlan
    @Binding var project: Ref?
    @Environment(ReportStore.self) private var reports
    @State private var loading = false

    private var options: [Option] {
        var seen = Set<String>()
        let known = (reports.projects[plan.id] ?? []) + (reports.discoveredProjects[plan.id] ?? []) + plan.projects.map { Ref(id: $0.id, name: $0.name) }
        return known.filter { !$0.id.isEmpty && seen.insert($0.id).inserted }.map { Option(id: $0.id, name: $0.name) }
            .sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }

    var body: some View {
        SearchPicker(icon: "folder", placeholder: "No project", selection: project?.name, items: options, title: \.name, isLoading: loading,
                     onOpen: { if reports.projects[plan.id] == nil { await load() } }, onRefresh: load) { option in
            project = option.map { Ref(id: $0.id, name: $0.name) }
        }
        .padding(.horizontal, 12).frame(height: 40)
        .background(.white, in: .rect(cornerRadius: 10)).overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(Theme.border))
        .frame(maxWidth: 340)
    }

    private func load() async {
        loading = true
        await reports.loadProjects(plan.client)
        loading = false
    }
}
