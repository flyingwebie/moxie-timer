import Foundation

struct ReportProblem: LocalizedError {
    let reason: String
    init(_ reason: String) { self.reason = reason }
    var errorDescription: String? { reason }
}

/// Calendar arithmetic stays in Dublin, including days that are 23 or 25 hours long.
struct ReportCycle: Equatable, Hashable {
    static let calendar: Calendar = {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "Europe/Dublin")!
        return calendar
    }()

    let start: Date
    let end: Date
    let paymentDay: Int
    var custom: Bool { paymentDay == 0 }

    init(endingIn month: Date, day: Int) {
        let c = Self.calendar
        let first = c.dateInterval(of: .month, for: month)!.start
        func boundary(_ first: Date) -> Date {
            let last = c.range(of: .day, in: .month, for: first)!.count
            return c.date(byAdding: .day, value: max(1, min(day, last)) - 1, to: first)!
        }
        paymentDay = min(31, max(day, 1))
        start = boundary(c.date(byAdding: .month, value: -1, to: first)!)
        end = boundary(first)
    }

    init(firstDay: Date, through last: Date) throws {
        let c = Self.calendar
        let start = c.startOfDay(for: firstDay)
        let end = c.date(byAdding: .day, value: 1, to: c.startOfDay(for: last))!
        guard end > start else { throw ReportProblem("Choose a final date on or after the first day.") }
        self.start = start
        self.end = end
        paymentDay = 0
    }

    static func containing(_ date: Date, day: Int) -> Self {
        let cycle = Self(endingIn: date, day: day)
        return date < cycle.end ? cycle : cycle.shift(1)
    }

    func shift(_ months: Int) -> Self {
        Self(endingIn: Self.calendar.date(byAdding: .month, value: months, to: end)!, day: paymentDay)
    }
    static func format(_ date: Date, _ pattern: String = "d MMM yyyy") -> String {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_IE")
        f.calendar = calendar
        f.timeZone = calendar.timeZone
        f.dateFormat = pattern
        return f.string(from: date)
    }
    var key: String { Self.format(start, "yyyy-MM-dd") + "_" + Self.format(end, "yyyy-MM-dd") }
    var month: String { Self.format(end, "yyyy-MM") }
    var label: String { Self.format(start) + " – " + Self.format(end.addingTimeInterval(-1)) }
    var earliest: String { start.formatted(.iso8601) }
    var latest: String { String(end.addingTimeInterval(-1).formatted(.iso8601).dropLast()) + ".999999Z" }
    func contains(_ date: Date) -> Bool { start <= date && date < end }
    func due(after days: Int, hour: Int) -> Date {
        let c = Self.calendar
        let day = c.date(byAdding: .day, value: days, to: end)!
        return c.date(bySettingHour: hour, minute: 0, second: 0, of: day) ?? day
    }
}

enum ReportKind: String, Codable, CaseIterable {
    case other, fixed, sla
    var label: String {
        switch self { case .sla: "SLA"; case .fixed: "Fixed project"; case .other: "Recorded effort" }
    }
}

enum SLAWork: String, Codable, CaseIterable {
    case updates = "Updates"
    case review = "General review"
}

struct ReportProject: Codable, Equatable, Identifiable {
    var id: String
    var name: String
    var kind: ReportKind = .other
    var allowance: Double?
    var minimum: Double?
    var maximum: Double?
    var updates = true
    var review = true
    var tasks: [SLAWork] {
        guard kind == .sla else { return [] }
        return SLAWork.allCases.filter { $0 == .updates ? updates : review }
    }
    var valid: Bool {
        switch kind {
        case .other: return true
        case .sla: return allowance.map { $0.isFinite && $0 > 0 } ?? false
        case .fixed:
            if minimum == nil && maximum == nil { return true }
            guard let minimum, let maximum else { return false }
            return minimum.isFinite && maximum.isFinite && minimum >= 0 && maximum >= minimum
        }
    }

    struct Metadata: Encodable {
        let id, name, billing_type: String
        let allowance_hours, min_hours, max_hours: Double?
    }
    var metadata: Metadata {
        Metadata(id: id, name: name, billing_type: kind.rawValue,
                 allowance_hours: kind == .sla ? allowance : nil,
                 min_hours: kind == .fixed ? minimum : nil, max_hours: kind == .fixed ? maximum : nil)
    }
}

enum ReportDelivery: String, Codable, CaseIterable {
    case manual = "Manual only"
    case pdf = "Save PDF"
    case draft = "Prepare in Mail"
    case automatic = "Send automatically"
    var usesMail: Bool { self == .automatic || self == .draft }
}

/// A missing selection means all current and future projects, including unassigned time.
/// A saved selection is an explicit list of IDs, independent of the client's billing rules.
struct ReportSelection: Codable, Equatable {
    var projects: [Ref] = []
    var includeUnassigned = false

    var isEmpty: Bool { projects.isEmpty && !includeUnassigned }
    var label: String {
        let names = projects.map(\.name) + (includeUnassigned ? ["No project"] : [])
        return names.isEmpty ? "Choose projects" : names.joined(separator: ", ")
    }
    func includes(_ projectID: String?) -> Bool {
        guard let projectID, !projectID.isEmpty else { return includeUnassigned }
        return projects.contains { $0.id == projectID }
    }
    func matches(_ other: ReportSelection?) -> Bool {
        guard let other else { return false }
        return includeUnassigned == other.includeUnassigned && Set(projects.map(\.id)) == Set(other.projects.map(\.id))
    }
}

struct ReportPlan: Codable, Identifiable, Equatable {
    var client: Ref
    var id: String { client.id }
    var paymentDay = 1
    var projects: [ReportProject] = []
    var selection: ReportSelection?
    var reminders = true
    var leadDays = 7
    var hour = 9
    var delivery: ReportDelivery = .manual
    var delayDays = 0
    var recipient = ""
    var message = "Please find your time report attached. Let me know if you have any questions."
    var allowUndescribed: Bool?
    var enabledAt: Date?
    var sla: [ReportProject] { projects.filter { $0.kind == .sla } }
    var selectionLabel: String { selection?.label ?? "All projects" }
    func includes(_ projectID: String?) -> Bool { selection?.includes(projectID) ?? true }
    func matches(_ other: ReportSelection?) -> Bool { selection?.matches(other) ?? (other == nil) }
    func selecting(_ value: ReportSelection?) -> ReportPlan {
        var copy = self
        copy.selection = value
        return copy
    }
    var validAddress: Bool {
        recipient.count <= 254 && recipient.range(of: #"^[A-Za-z0-9._%+'-]+@[A-Za-z0-9-]+(?:\.[A-Za-z0-9-]+)+\z"#, options: .regularExpression) != nil
    }
    var problem: String? {
        if client.name.isEmpty || id.isEmpty { return "Choose a client." }
        if let selection, selection.isEmpty || selection.projects.contains(where: { $0.id.isEmpty }) {
            return "Choose at least one project or include time without a project."
        }
        if !(1...31).contains(paymentDay) || !(0...23).contains(hour) || !(0...14).contains(delayDays) ||
            !(1...27).contains(leadDays) { return "Check the payment day, reminders and schedule." }
        if let bad = projects.first(where: { !$0.valid }) {
            return bad.kind == .sla ? "Enter the confirmed monthly hours for \(bad.name)." : "Set both estimates in order or leave both empty."
        }
        if delivery.usesMail && !validAddress { return "Enter one valid client email address." }
        return nil
    }

    func current(_ now: Date) -> ReportCycle { ReportCycle.containing(now, day: paymentDay) }
    func nextDelivery(after now: Date) -> Date {
        let cycle = current(now)
        let last = cycle.shift(-1).due(after: delayDays, hour: hour)
        return last > now ? last : cycle.due(after: delayDays, hour: hour)
    }
    /// Only cycles that became due after opt-in. Recover missed runs in order.
    func dueCycles(at now: Date) -> [ReportCycle] {
        guard delivery != .manual, let enabledAt, enabledAt < now, problem == nil else { return [] }
        var result: [ReportCycle] = []
        var cycle = current(enabledAt).shift(-1)
        while cycle.end <= now {
            let date = cycle.due(after: delayDays, hour: hour)
            if date > enabledAt && date <= now { result.append(cycle) }
            cycle = cycle.shift(1)
        }
        return result
    }
}

struct SLAReminder: Identifiable {
    let plan: ReportPlan
    let project: ReportProject
    let cycle: ReportCycle
    let remaining: [SLAWork]
    var id: String { plan.id + "/" + project.id + "/" + cycle.key }
    func completionID(_ work: SLAWork) -> String { id + "/" + work.rawValue }
    func draft(_ work: SLAWork) -> EntryDraft {
        EntryDraft(client: plan.client, project: Ref(id: project.id, name: project.name), notes: work.rawValue)
    }
    func due(at now: Date) -> Bool {
        plan.reminders && !remaining.isEmpty && cycle.contains(now) &&
        now >= cycle.due(after: -plan.leadDays, hour: plan.hour)
    }
    init(plan: ReportPlan, project: ReportProject, cycle: ReportCycle, done: Set<String>) {
        self.plan = plan
        self.project = project
        self.cycle = cycle
        let key = plan.id + "/" + project.id + "/" + cycle.key + "/"
        remaining = project.tasks.filter { !done.contains(key + $0.rawValue) }
    }
}
