import Foundation

extension MoxieTask {
    var isStandalone: Bool {
        !isTicket && isSubTask != true && [clientId, projectId, client?.id, project?.id, parentTaskId]
            .allSatisfy { $0?.isEmpty != false } && client?.name == nil && project?.name == nil
    }
}

extension EntryDraft {
    var standaloneID: String? {
        guard client == nil, project == nil, ticket == nil, let id = task?.id,
              !id.isEmpty, !id.hasPrefix("local-") else { return nil }
        return id
    }
}

extension MoxieMCP {
    static func standaloneTask(_ row: [String: Any]) throws -> MoxieTask? {
        var task = try JSONDecoder().decode(MoxieTask.self, from: JSONSerialization.data(withJSONObject: row))
        guard task.isStandalone, task.archived != true else { return nil }
        task.assignedToList = row["assignedTo"] as? [Int] ?? task.assignedToList
        task.taskPriority = row["priority"] as? String ?? task.taskPriority
        return task
    }

    func workspaceUser(email: String) async throws -> Int {
        let users = try await callTool("workspace_users_list")["users"] as? [[String: Any]]
        let address = email.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !address.isEmpty, let user = users?.first(where: {
            ($0["email"] as? String)?.lowercased() == address
        }), let id = user["userId"] as? Int else {
            throw UpdateError("Set your workspace email in Settings → Moxie account.")
        }
        return id
    }

    private func pages(_ tool: String, key: String, arguments: [String: Any]) async throws -> [[String: Any]] {
        var args = arguments
        var rows: [[String: Any]] = []
        var cursor = 0
        repeat {
            try Task.checkCancellation()
            args["cursor"] = cursor
            args["limit"] = 100
            let result = try await callTool(tool, args)
            guard let page = result[key] as? [[String: Any]] else { throw MCPError.unreadable }
            rows += page
            guard let next = result["next_cursor"] as? Int else { break }
            guard next > cursor, !page.isEmpty else { throw MCPError.unreadable }
            cursor = next
        } while true
        return rows
    }

    func standaloneTasks(user: Int) async throws -> [MoxieTask] {
        let rows = try await pages("tasks_list", key: "tasks", arguments: ["archived": "active", "assignedTo": user])
        return try rows.compactMap(Self.standaloneTask)
    }

    private func stage(complete: Bool, type: String? = nil) async throws -> String {
        var args: [String: Any] = ["includeFields": false]
        if let type { args["projectTypeId"] = type }
        let boards = try await callTool("project_settings_get", args)["projectTypes"] as? [[String: Any]]
        let board = boards?.first { row in
            if let type { return row["id"] as? String == type }
            return row["default"] as? Bool == true
        }
        let statuses = board?["statuses"] as? [[String: Any]]
        guard let id = statuses?.first(where: {
            $0["complete"] as? Bool == complete && $0["clientApproval"] as? Bool != true
        })?["id"] as? String else { throw UpdateError("No matching task status in Moxie.") }
        return id
    }

    func createStandalone(name: String, due: Date?, user: Int) async throws -> MoxieTask {
        var args: [String: Any] = ["name": name, "assignedTo": [user], "confirmCreate": true,
                                   "statusId": try await stage(complete: false)]
        if let due { args["dueDate"] = MoxieTask.dayFormatter.string(from: due) }
        let result = try await callTool("tasks_create", args)
        let row = result["task"] as? [String: Any] ?? result
        guard let task = try? Self.standaloneTask(row), !task.id.isEmpty else {
            throw UpdateError("Creation wasn’t confirmed. Refresh before adding this task again.")
        }
        return task
    }

    func finishStandalone(_ task: MoxieTask) async throws {
        let status = try await stage(complete: true, type: task.projectTypeId)
        let result = try await callTool("tasks_update", ["taskId": task.id, "statusId": status])
        let row = result["task"] as? [String: Any] ?? result
        guard row["statusId"] as? String == status else {
            throw UpdateError("Completion wasn’t confirmed. Refresh to check the task.")
        }
    }

    func taskHours(id: String, user: Int) async throws -> TimeInterval {
        let rows = try await pages("time_entries_list", key: "timeEntries", arguments: [
            "taskId": id, "userId": user, "earliest": "1970-01-01T00:00:00Z", "latest": Date.now.formatted(.iso8601)
        ])
        return rows.reduce(0) { total, row in
            guard row["taskId"] as? String == id, row["userId"] as? Int == user,
                  row["timerEnd"] is String else { return total }
            return total + (row["durationSeconds"] as? Double ?? 0)
        }
    }

    func createStandaloneTime(_ entry: LoggedEntry) async throws -> TimerEvent {
        guard let id = entry.draft.standaloneID else { throw MCPError.unreadable }
        var args: [String: Any] = ["taskId": id, "billable": entry.isBillable,
                                   "timerStart": entry.start.formatted(.iso8601),
                                   "timerEnd": entry.end.formatted(.iso8601)]
        if let notes = entry.draft.composedNotes { args["notes"] = notes }
        let result = try await callTool("time_entries_create", args)
        guard let saved = Self.findEntry(in: result), saved.taskId == id, let entryID = saved.id else {
            throw MCPError.unreadable
        }
        return TimerEvent(id: entryID, billable: saved.billable)
    }
}
