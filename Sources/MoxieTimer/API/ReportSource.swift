import Foundation

/// Reports deliberately do not use the single-user widget cache or a lifetime project summary.
@MainActor protocol ReportSource {
    func read(_ tool: String, _ arguments: [String: Any], intent: String) async throws -> [String: Any]
}

extension MoxieMCP: ReportSource {
    func read(_ tool: String, _ arguments: [String: Any], intent: String) async throws -> [String: Any] {
        let response = try await callTool(tool, arguments, intent: intent)
        return response["structuredContent"] as? [String: Any] ?? response
    }
}

struct ReportEntry: Codable, Equatable, Identifiable {
    let id: String
    let clientId: String
    let timerStart: String
    var timerEnd: String?
    var durationSeconds: Double?
    var projectId: String?
    var projectName: String?
    var taskName: String?
    var ticketName: String?
    var notes: String?
    var billable: Bool?

    var hasProject: Bool { !(projectId ?? "").isEmpty }
    var title: String {
        [taskName, ticketName, notes].compactMap { $0?.trimmingCharacters(in: .whitespacesAndNewlines) }.first { !$0.isEmpty } ?? "No description"
    }
}

/// What someone changed on a finished entry from Reports.
struct ReportEntryChange: Equatable {
    var project: Ref?
    var billable: Bool
    var notes: String

    init(_ entry: ReportEntry) {
        project = entry.hasProject ? Ref(id: entry.projectId!, name: entry.projectName ?? Ref.unresolvedName) : nil
        billable = entry.billable ?? true
        notes = entry.notes ?? ""
    }

    /// Moxie links time to a project or to a ticket, never both; and a task belongs to one project.
    /// The name of a link that has to go is kept in the notes, so the report still says what the work was.
    func dropped(from entry: ReportEntry) -> String? {
        guard project?.id != ReportEntryChange(entry).project?.id else { return nil }
        let name = project != nil && !(entry.ticketName ?? "").isEmpty ? entry.ticketName : entry.taskName
        return name.flatMap { $0.trimmingCharacters(in: .whitespaces).isEmpty ? nil : $0 }
    }

    /// The notes as they'll be saved.
    func savedNotes(for entry: ReportEntry) -> String {
        let text = notes.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let name = dropped(from: entry), !text.localizedCaseInsensitiveContains(name) else { return text }
        return text.isEmpty ? name : name + ": " + text
    }

    /// Only the fields that differ, so nothing else in Moxie is touched. Nil when there's nothing to save.
    func arguments(for entry: ReportEntry) -> [String: Any]? {
        let old = ReportEntryChange(entry)
        var args: [String: Any] = [:]
        var clear: [String] = []
        if project?.id != old.project?.id {
            if let project {
                args["projectId"] = project.id
                if !(entry.ticketName ?? "").isEmpty { clear.append("ticketId") }
            } else { clear.append("projectId") }
            if !(entry.taskName ?? "").isEmpty { clear.append("taskId") }
        }
        if billable != old.billable { args["billable"] = billable }
        let text = savedNotes(for: entry)
        if text != old.notes.trimmingCharacters(in: .whitespacesAndNewlines) {
            if text.isEmpty { clear.append("notes") } else { args["notes"] = text }
        }
        if !clear.isEmpty { args["clearFields"] = clear }
        guard !args.isEmpty else { return nil }
        args["timeEntryId"] = entry.id
        return args
    }
}

struct ReportPayload: Encodable {
    let timeEntries: [ReportEntry]
    let projects: [ReportProject.Metadata]
    var includedProjects: [String]?
    var seconds: Double { timeEntries.reduce(0) { $0 + ($1.durationSeconds ?? 0) } }
    func seconds(for project: String) -> Double {
        timeEntries.filter { $0.projectId == project }.reduce(0) { $0 + ($1.durationSeconds ?? 0) }
    }
}

struct ReportSnapshot {
    let payload: ReportPayload
    let running: [ReportEntry]
    let selection: ReportSelection?
    // Widget-only values. Never encode notes or hours from excluded projects in the PDF input.
    let projectUsage: [String: Double]
    let discovered: [Ref]
    var undescribed: Int {
        payload.timeEntries.filter { row in
            [row.taskName, row.ticketName, row.notes].allSatisfy { ($0 ?? "").trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
        }.count
    }
}

extension ReportSource {
    private func decode<T: Decodable>(_ type: T.Type, _ json: Any) throws -> T {
        try JSONDecoder().decode(type, from: JSONSerialization.data(withJSONObject: json))
    }

    /// The server may return a short page with a continuation. A missing cursor
    /// or malformed page must never produce an apparently complete report.
    func pages(_ tool: String, key: String, args: [String: Any], intent: String) async throws -> [[String: Any]] {
        var items: [[String: Any]] = []
        var cursor = 0
        repeat {
            var params = args
            params["cursor"] = cursor
            params["limit"] = 50
            let page = try await read(tool, params, intent: intent)
            guard let array = page[key] as? [[String: Any]], let next = page["next_cursor"] else {
                throw ReportProblem("Incomplete \(key) response. Refresh before reporting.")
            }
            items.append(contentsOf: array)
            if next is NSNull {
                if let total = page["total"] as? Int, total > items.count {
                    throw ReportProblem("Some \(key) are missing. Try another refresh.")
                }
                return items
            }
            guard let value = next as? Int, value > cursor, !array.isEmpty else {
                throw ReportProblem("The \(key) list did not advance. Try again.")
            }
            cursor = value
        } while true
    }

    func reportClients(search: String = "") async throws -> [Ref] {
        var args: [String: Any] = ["archived": "all"]
        if !search.isEmpty { args["query"] = search }
        let items = try await pages("clients_list", key: "clients", args: args, intent: "Resolve exact client records including archives.")
        let clients = try decode([Ref].self, items)
        var seen = Set<String>()
        return clients.filter { seen.insert($0.id).inserted }.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }

    func reportProjects(for client: Ref) async throws -> [Ref] {
        let array = try await pages("projects_list", key: "projects", args: ["clientId": client.id],
                                    intent: "List projects for the selected client agreement.")
        var seen = Set<String>()
        return try array.compactMap { item in
            guard item["clientId"] as? String == client.id else { throw ReportProblem("A project belongs to a different client.") }
            let project = try decode(Ref.self, item)
            return seen.insert(project.id).inserted ? project : nil
        }
    }

    func snapshot(plan: ReportPlan, cycle: ReportCycle) async throws -> ReportSnapshot {
        if let message = plan.problem { throw ReportProblem(message) }
        let account = try await read("account_get", [:], intent: "Verify the reporting workspace and brand.")
        guard (account["accountName"] as? String)?.lowercased() == "flying web solutions" else {
            throw ReportProblem("Connect the Flying Web Solutions workspace to use this branded report.")
        }
        let resolved = try await reportClients(search: plan.client.name)
        guard resolved.contains(plan.client) else { throw ReportProblem("Client ID or name changed. Recheck the agreement.") }
        let rows = try await pages("time_entries_list", key: "timeEntries", args: [
            "clientId": plan.id, "earliest": cycle.earliest, "latest": cycle.latest
        ], intent: "Collect the full reporting period across all users.")
        var unique: [String: ReportEntry] = [:]
        for item in try decode([ReportEntry].self, rows) {
            guard item.clientId == plan.id, !item.id.isEmpty, let start = MoxieMCP.parseDate(item.timerStart),
                  cycle.contains(start) else { throw ReportProblem("A record falls outside this client or reporting period.") }
            if let original = unique[item.id], item != original { throw ReportProblem("A time entry changed during download. Refresh it.") }
            if let end = item.timerEnd {
                guard let finish = MoxieMCP.parseDate(end), finish >= start,
                      let seconds = item.durationSeconds, seconds.isFinite, seconds >= 0 else {
                    throw ReportProblem("A closed entry has an invalid time or duration. Check Moxie.")
                }
            }
            unique[item.id] = item
        }
        var usage: [String: Double] = [:]
        var discovered: [String: String] = [:]
        for item in unique.values {
            guard let id = item.projectId, !id.isEmpty else { continue }
            if item.timerEnd != nil { usage[id, default: 0] += item.durationSeconds ?? 0 }
            if let name = item.projectName, !name.isEmpty { discovered[id] = name }
        }
        let ordered = unique.values.filter { plan.includes($0.projectId) }.sorted { ($0.timerStart, $0.id) < ($1.timerStart, $1.id) }
        var projects: [ReportProject.Metadata] = []
        let ids = Set(plan.selection?.projects.map(\.id) ??
                      (ordered.compactMap(\.projectId).filter { !$0.isEmpty } + plan.projects.map(\.id)))
        for id in ids.sorted() {
            let item = try await read("projects_get", ["projectId": id], intent: "Verify a project and its recorded allocation.")
            guard item["id"] as? String == id, item["clientId"] as? String == plan.id,
                  let name = item["name"] as? String else { throw ReportProblem("Check the project’s client before reporting.") }
            // Only confirmed agreement values may turn an estimate into included hours.
            var project = plan.projects.first { $0.id == id } ?? ReportProject(id: id, name: name)
            project.name = name
            discovered[id] = name
            projects.append(project.metadata)
        }
        let names = plan.selection.map { selection in
            projects.map(\.name).sorted() + (selection.includeUnassigned ? ["No project"] : [])
        }
        let payload = ReportPayload(timeEntries: ordered.filter { $0.timerEnd != nil }, projects: projects, includedProjects: names)
        return ReportSnapshot(payload: payload, running: ordered.filter { $0.timerEnd == nil },
                              selection: plan.selection, projectUsage: usage,
                              discovered: discovered.map { Ref(id: $0.key, name: $0.value) })
    }
}
