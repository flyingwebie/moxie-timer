import SwiftUI

/// The figures shown before a PDF exists. Uses the exact entries the PDF will contain.
struct ReportSummary {
    struct Day: Identifiable {
        let date: Date
        var billable: Double = 0
        var nonBillable: Double = 0
        var id: Date { date }
        var seconds: Double { billable + nonBillable }
    }

    let days: [Day]
    let billable: Double
    let nonBillable: Double
    /// Entries over 12 hours are usually a timer left running.
    let long: [ReportEntry]
    var daysWorked: Int { days.filter { $0.seconds > 0 }.count }

    init(_ entries: [ReportEntry], cycle: ReportCycle) {
        let calendar = ReportCycle.calendar
        var totals: [Date: Day] = [:]
        var cursor = calendar.startOfDay(for: cycle.start)
        while cursor < cycle.end {
            totals[cursor] = Day(date: cursor)
            cursor = calendar.date(byAdding: .day, value: 1, to: cursor) ?? cycle.end
        }
        for entry in entries {
            guard let start = MoxieMCP.parseDate(entry.timerStart) else { continue }
            let day = calendar.startOfDay(for: start)
            let seconds = entry.durationSeconds ?? 0
            if entry.billable == false { totals[day, default: Day(date: day)].nonBillable += seconds }
            else { totals[day, default: Day(date: day)].billable += seconds }
        }
        days = totals.values.sorted { $0.date < $1.date }
        billable = days.reduce(0) { $0 + $1.billable }
        nonBillable = days.reduce(0) { $0 + $1.nonBillable }
        long = entries.filter { ($0.durationSeconds ?? 0) > 12 * 3600 }
    }
}

struct ReportOverview: View {
    let snapshot: ReportSnapshot
    let cycle: ReportCycle
    /// Set when the entries may be changed.
    var plan: ReportPlan?
    @State private var showEntries = false
    @State private var filter = ReportEntryList.Filter.all

    var body: some View {
        let payload = snapshot.payload
        let summary = ReportSummary(payload.timeEntries, cycle: cycle)
        VStack(alignment: .leading, spacing: 14) {
            HStack(alignment: .top, spacing: 26) {
                figure("Total", hours(payload.seconds))
                figure("Billable", hours(summary.billable))
                figure("Non-billable", hours(summary.nonBillable))
                figure("Days worked", "\(summary.daysWorked)")
                figure("Entries", "\(payload.timeEntries.count)")
            }
            if payload.timeEntries.isEmpty {
                Text("No finished entries in Moxie for this period.").foregroundStyle(Theme.muted)
            } else {
                chart(summary)
                VStack(spacing: 8) { projects(payload) }
            }
            warnings(summary)
            if !payload.timeEntries.isEmpty {
                Button { showEntries.toggle() } label: {
                    Label(showEntries ? "Hide entries" : "Show all \(payload.timeEntries.count) entries", systemImage: showEntries ? "chevron.up" : "chevron.down")
                }.buttonStyle(.link)
                if showEntries { ReportEntryList(rows: payload.timeEntries, plan: plan, cycle: cycle, filter: $filter) }
            }
        }.padding(15).background(Theme.cream, in: .rect(cornerRadius: 14))
    }

    private func hours(_ seconds: Double) -> String { String(format: "%.2f h", seconds / 3600) }

    private func figure(_ label: String, _ value: String) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            CapsLabel(label)
            Text(value).font(.system(size: 20, weight: .bold)).monospacedDigit()
        }.fixedSize()
    }

    private func chart(_ summary: ReportSummary) -> some View {
        let highest = summary.days.map(\.seconds).max() ?? 0
        // A timer left running for days would flatten every other bar, so the scale stops at 12 hours.
        let top = min(max(highest, 3600), 12 * 3600)
        let every = max(1, Int((Double(summary.days.count) / 8).rounded(.up)))
        return VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text("Hours per day").font(.callout.bold())
                Spacer()
                Text("Highest day " + hours(highest)).font(.caption).foregroundStyle(Theme.muted)
            }
            HStack(alignment: .bottom, spacing: summary.days.count > 40 ? 1 : 3) {
                ForEach(summary.days) { day in
                    let fit = 80 / max(top, day.seconds)
                    VStack(spacing: 1) {
                        Spacer(minLength: 0)
                        if day.seconds > top {
                            Text("\(Int(day.seconds / 3600)) h").font(.caption2.bold()).foregroundStyle(Theme.danger).fixedSize()
                        }
                        if day.nonBillable > 0 {
                            RoundedRectangle(cornerRadius: 2).fill(TimeColor.nonBillable).frame(height: max(2, fit * day.nonBillable))
                        }
                        if day.billable > 0 {
                            RoundedRectangle(cornerRadius: 2).fill(TimeColor.billable).frame(height: max(2, fit * day.billable))
                        }
                    }
                    .frame(maxWidth: 24).frame(height: 98)
                    .contentShape(Rectangle())
                    .help(ReportCycle.format(day.date, "EEE d MMM") + " · " + hours(day.seconds) +
                          (day.nonBillable > 0 ? " (\(hours(day.nonBillable)) non-billable)" : ""))
                }
            }.overlay(alignment: .bottom) { Rectangle().fill(Theme.border).frame(height: 1) }
            HStack(spacing: summary.days.count > 40 ? 1 : 3) {
                ForEach(Array(summary.days.enumerated()), id: \.element.id) { index, day in
                    Color.clear.frame(maxWidth: 24).frame(height: 12).overlay {
                        if index % every == 0 {
                            Text(ReportCycle.format(day.date, "d MMM")).font(.caption2).foregroundStyle(Theme.muted).fixedSize()
                        }
                    }
                }
            }
            HStack(spacing: 14) {
                LegendItem(title: "Billable", color: TimeColor.billable)
                LegendItem(title: "Non-billable", color: TimeColor.nonBillable)
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Hours per day. \(summary.daysWorked) days worked, highest day \(hours(highest)).")
    }

    @ViewBuilder private func projects(_ payload: ReportPayload) -> some View {
        ForEach(payload.projects, id: \.id) { project in
            let seconds = payload.seconds(for: project.id)
            HStack {
                Text(project.name).lineLimit(1)
                Spacer()
                if let allowance = project.allowance_hours, seconds > allowance * 3600 {
                    Text(String(format: "%.2f h extra", seconds / 3600 - allowance)).foregroundStyle(Theme.danger)
                } else if let allowance = project.allowance_hours {
                    Text("of \(allowance.formatted()) h").foregroundStyle(Theme.muted)
                }
                Text(hours(seconds)).monospacedDigit().bold()
            }
        }
        let unassigned = payload.timeEntries.filter { ($0.projectId ?? "").isEmpty }
        if !unassigned.isEmpty {
            HStack {
                Text("No project")
                if plan != nil {
                    Button("Choose a project") { filter = .unassigned; showEntries = true }.buttonStyle(.link)
                }
                Spacer()
                Text(hours(unassigned.reduce(0) { $0 + ($1.durationSeconds ?? 0) })).monospacedDigit().bold()
            }
        }
    }

    @ViewBuilder private func warnings(_ summary: ReportSummary) -> some View {
        ForEach(summary.long) { entry in
            let start = MoxieMCP.parseDate(entry.timerStart).map { ReportCycle.format($0, "d MMM, HH:mm") } ?? entry.timerStart
            Label("One entry from \(start) is \(hours(entry.durationSeconds ?? 0)). A timer may have been left running.", systemImage: "exclamationmark.triangle.fill")
                .foregroundStyle(Theme.danger)
        }
        if snapshot.undescribed > 0 {
            Text("\(snapshot.undescribed) \(snapshot.undescribed == 1 ? "entry has" : "entries have") no description. Check before sharing.").foregroundStyle(Theme.danger)
        }
        if !snapshot.running.isEmpty {
            Text("\(snapshot.running.count) running \(snapshot.running.count == 1 ? "timer isn’t" : "timers aren’t") included.").foregroundStyle(Theme.danger)
        }
    }
}
