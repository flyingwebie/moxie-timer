import Foundation

// MARK: - Moxie API payloads (only the fields the widget uses)

struct MoxieClient: Codable, Identifiable, Hashable {
    let id: String
    let name: String
}

struct MoxieProject: Codable, Identifiable, Hashable {
    let id: String
    let name: String
    let active: Bool?
    let clientId: String?
    let hexColor: String?

    var isActive: Bool { active ?? true }
}

struct MoxieTask: Codable, Identifiable, Hashable {
    struct Micro: Codable, Hashable {
        let id: String
        let name: String?
    }

    let id: String
    let name: String
    let projectId: String?
    let status: String?
    let parentTaskId: String?
    // Fields used by the focus inbox; all optional because Moxie omits empty ones.
    var clientId: String? = nil
    var projectTypeId: String? = nil
    var statusId: String? = nil
    var client: Micro? = nil
    var project: Micro? = nil
    var description: String? = nil
    var priority: Int? = nil
    var taskPriority: String? = nil
    var assignedToList: [Int]? = nil
    var startDate: String? = nil
    var dueDate: String? = nil
    var created: String? = nil
    var completed: String? = nil
    var archived: Bool? = nil
    var isSubTask: Bool? = nil
    /// Set when this inbox item stands for a Moxie ticket rather than a task.
    var sourceTicketId: String? = nil

    var isTicket: Bool { sourceTicketId != nil }

    var isOpen: Bool { (completed ?? "").isEmpty && archived != true }

    /// `dueDate` is a plain `yyyy-MM-dd` date; interpreted in the local time zone.
    var due: Date? {
        guard let dueDate, !dueDate.isEmpty else { return nil }
        return MoxieTask.dayFormatter.date(from: String(dueDate.prefix(10)))
    }

    /// 0 (none/low) … 4 (urgent).
    var priorityRank: Int {
        switch taskPriority {
        case "Urgent": return 4
        case "High": return 3
        case "Medium": return 2
        case "Normal": return 1
        default: return min(max(priority ?? 0, 0), 4)
        }
    }

    static let dayFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.calendar = Calendar(identifier: .gregorian)
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyy-MM-dd"
        return formatter
    }()
}

extension MoxieTask.Micro {
    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = (try? container.decodeIfPresent(String.self, forKey: .id)) ?? ""
        name = (try? container.decodeIfPresent(String.self, forKey: .name)) ?? nil
    }
}

extension MoxieTask {
    /// Tolerant decoding: only `id` is required. Moxie omits empty fields and some types vary between records,
    /// so a field that's missing or the wrong type becomes nil instead of failing the whole task.
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        func value<T: Decodable>(_ key: CodingKeys) -> T? { (try? c.decodeIfPresent(T.self, forKey: key)) ?? nil }
        id = try c.decode(String.self, forKey: .id)
        let rawName: String? = value(.name)
        name = (rawName?.isEmpty == false) ? rawName! : "Untitled task"
        projectId = value(.projectId)
        status = value(.status)
        parentTaskId = value(.parentTaskId)
        clientId = value(.clientId)
        projectTypeId = value(.projectTypeId)
        statusId = value(.statusId)
        client = value(.client)
        project = value(.project)
        description = value(.description)
        priority = value(.priority)
        taskPriority = value(.taskPriority)
        assignedToList = value(.assignedToList)
        startDate = value(.startDate)
        dueDate = value(.dueDate)
        created = value(.created)
        completed = value(.completed)
        archived = value(.archived)
        isSubTask = value(.isSubTask)
    }

    /// Client as a picker reference, falling back to the top-level `clientId`.
    var clientRef: Ref? {
        guard let name = client?.name, !name.isEmpty else { return nil }
        let id = (client?.id).flatMap { $0.isEmpty ? nil : $0 } ?? clientId
        return id.map { Ref(id: $0, name: name) }
    }

    var projectRef: Ref? {
        guard let name = project?.name, !name.isEmpty else { return nil }
        let id = (project?.id).flatMap { $0.isEmpty ? nil : $0 } ?? projectId
        return id.map { Ref(id: $0, name: name) }
    }
}

struct MoxieTaskStage: Decodable, Hashable {
    let id: String
    let label: String?
    let complete: Bool?
}

/// `POST tickets/create`. The client is set through `formData.clientId`; the requester is the user themself,
/// so the client isn't emailed about it.
struct TicketCreateRequest: Encodable {
    struct FormData: Encodable { let clientId: String }
    let userEmail: String
    let subject: String
    let comment: String?
    let ticketType: String?
    let formData: FormData?
}

/// `POST tasks/create` — resolves client and project by exact name.
struct TaskCreateRequest: Encodable {
    let name: String
    let clientName: String?
    let projectName: String?
    let dueDate: String?
    let assignedTo: [String]?
}

struct MoxieTicket: Codable, Identifiable, Hashable {
    let id: String
    let ticketNumber: Int?
    let subject: String?
    let open: Bool?
    let status: String?
    var clientId: String? = nil
    var client: MoxieTask.Micro? = nil
    var assignedTo: [Int]? = nil
    var dueDate: String? = nil
    var created: String? = nil

    var title: String {
        let subject = (subject?.isEmpty == false) ? subject! : "Untitled ticket"
        if let ticketNumber { return "#\(ticketNumber) \(subject)" }
        return subject
    }
}

struct MoxieUser: Decodable, Hashable {
    struct Profile: Decodable, Hashable {
        let userId: Int?
        let firstName: String?
        let lastName: String?
        let email: String?
    }

    let userType: String?
    let user: Profile

    var displayName: String {
        let name = [user.firstName, user.lastName].compactMap { $0 }.joined(separator: " ")
        return name.isEmpty ? (user.email ?? "Unknown") : name
    }
}

struct TimeEntryRequest: Encodable {
    let timerStart: String
    let timerEnd: String
    let clientName: String
    /// Optional: Moxie only requires the start and end times.
    let projectName: String?
    let deliverableName: String?
    let notes: String?
    let userEmail: String
    /// Not in the documented request schema; Moxie's TimerEvent has a `billable` field, so we send it and
    /// check the response to see whether it was applied.
    let billable: Bool?
}

struct TimerEvent: Decodable {
    let id: String?
    let billable: Bool?
}

// MARK: - Local models

/// A lightweight reference to a Moxie record, persisted with drafts and history.
struct Ref: Codable, Hashable {
    static let unresolvedName = "Name unavailable"
    var unresolved: Bool { name == Self.unresolvedName }
    var id: String
    var name: String
}

/// What the time is being logged against.
struct EntryDraft: Codable, Hashable {
    var client: Ref?
    var project: Ref?
    var task: Ref?
    var ticket: Ref?
    var notes: String = ""
    /// Optional so drafts saved by older versions still decode; `nil` means billable.
    var billable: Bool? = true

    var nextStep: String?
    var background: Bool?

    var title: String {
        let note = notes.trimmingCharacters(in: .whitespacesAndNewlines)
        return task?.name ?? ticket?.name ?? (note.isEmpty ? (project?.name ?? client?.name ?? "Untitled") : note)
    }

    /// True when the timer has no task, ticket, project, client, or notes — displays as "Untitled".
    var needsAssignmentReview: Bool {
        (ticket != nil && (task != nil || project != nil)) ||
            [client, project, task, ticket].contains { $0?.unresolved == true }
    }

    var isUntitled: Bool {
        task == nil && ticket == nil && project == nil && client == nil
            && notes.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    var isBillable: Bool {
        get { billable ?? true }
        set { billable = newValue }
    }

    mutating func setClient(_ newValue: Ref?) {
        guard newValue?.id != client?.id else { client = newValue; return }
        client = newValue
        project = nil
        task = nil
        ticket = nil
    }

    mutating func setProject(_ newValue: Ref?) {
        guard newValue?.id != project?.id else { project = newValue; return }
        project = newValue
        if newValue != nil { ticket = nil }
        task = nil
    }

    mutating func setTicket(_ value: Ref?) {
        ticket = value
        if value != nil { project = nil; task = nil }
    }

    mutating func setTask(_ value: Ref?) {
        task = value
        if value != nil { ticket = nil }
    }

    mutating func assignLinks(from destination: EntryDraft) {
        client = destination.client
        project = destination.ticket == nil ? destination.project : nil
        task = destination.ticket == nil ? destination.task : nil
        ticket = destination.ticket
    }

    var destination: String {
        let components = [client, project, task, ticket].compactMap { $0?.name }
        return components.isEmpty ? "Unassigned" : components.joined(separator: " › ")
    }

    func sameAssignment(as other: EntryDraft) -> Bool {
        [client, project, task, ticket].map { $0?.id } == [other.client, other.project, other.task, other.ticket].map { $0?.id }
            && isBillable == other.isBillable
    }

    /// The Moxie create endpoint has no ticket field, so the ticket is folded into the notes.
    var composedNotes: String? {
        var parts: [String] = []
        let trimmed = notes.trimmingCharacters(in: .whitespacesAndNewlines)
        if !trimmed.isEmpty { parts.append(trimmed) }
        if let ticket { parts.append("Ticket \(ticket.name)") }
        return parts.isEmpty ? nil : parts.joined(separator: "\n")
    }

    /// Same client/project/task, fresh notes — used when starting again from a past entry.
    var reusable: EntryDraft {
        EntryDraft(client: client, project: project, task: task, ticket: ticket, notes: "", billable: billable)
    }
}

/// An entry this widget successfully pushed to Moxie.
struct LoggedEntry: Codable, Identifiable, Hashable {
    var id: String
    var moxieId: String?
    var start: Date
    var end: Date
    var draft: EntryDraft
    /// What Moxie reported back for `billable`, when it reported anything.
    var moxieBillable: Bool?
    /// True while the entry is held locally for review (nil for entries from older versions, which were all sent).
    var pending: Bool?
    /// Why the last attempt to send this entry failed.
    var sendError: String?

    var excludedIdle: [DateInterval]?
    var needsVerification: Bool?
    var mirrorStop: MirrorStop?
    var allocation: AllocationSource?
    var localOnly: Bool?
    /// Shared time you chose to bill in full here and on another entry: that entry's ID and the exact spans.
    /// Making either entry longer isn't covered, so new shared time needs a new decision.
    var billedWith: [String: [DateInterval]]?
    /// Seconds Moxie says this entry was paused. Moxie doesn't say when. Time held here has none: a pause splits it.
    var paused: TimeInterval?
    var isPending: Bool { pending == true }
    var needsDurationReview: Bool { end.wholeSecond <= start.wholeSecond }
    var hasCategory: Bool { draft.client != nil || draft.standaloneID != nil }
    var hasPauses: Bool { (paused ?? 0) > 0 }
    /// Time worked: start to end without the pauses. For the full stretch use `interval`.
    var duration: TimeInterval {
        let span = end.timeIntervalSince(start)
        return hasPauses ? max(0, span - (paused ?? 0)) : span
    }
    /// Billable state as Moxie stored it, falling back to what was requested.
    var isBillable: Bool { moxieBillable ?? draft.isBillable }
}

/// One timer owns its real work intervals. Older installs only stored a duration,
/// so reconstruct that single interval once, anchored at the last pause or resume.
struct TimerSession: Codable, Equatable {
    var accumulated: TimeInterval = 0
    var runningSince: Date?
    var pausedAt: Date?
    private(set) var closed: [DateInterval]?
    private(set) var excludedIdle: [DateInterval]?

    var isRunning: Bool { runningSince != nil }
    func end(at now: Date) -> Date { isRunning ? now : (pausedAt ?? now) }
    func elapsed(at now: Date) -> TimeInterval {
        accumulated + max(0, runningSince.map { now.timeIntervalSince($0) } ?? 0)
    }
    func start(at now: Date) -> Date { intervals(at: now).first?.start ?? end(at: now) }

    private func saved(at now: Date) -> [DateInterval] {
        if let closed { return closed }
        let edge = runningSince ?? pausedAt ?? now
        return accumulated > 0 ? [DateInterval(start: edge.addingTimeInterval(-accumulated), end: edge)] : []
    }

    func intervals(at now: Date) -> [DateInterval] {
        var spans = saved(at: now)
        if let runningSince, now > runningSince { spans.append(DateInterval(start: runningSince, end: now)) }
        return Billing.union(spans)
    }

    mutating func pause(at now: Date) {
        guard isRunning else { return }
        closed = intervals(at: now)
        accumulated = closed!.reduce(0) { $0 + $1.duration }
        runningSince = nil
        pausedAt = now
    }

    mutating func resume(at now: Date) {
        guard !isRunning else { return }
        closed = saved(at: now)
        runningSince = now
        pausedAt = nil
    }

    private mutating func replace(_ spans: [DateInterval], at now: Date) {
        closed = spans
        accumulated = spans.reduce(0) { $0 + $1.duration }
        if isRunning { runningSince = now }
        else { pausedAt = spans.last?.end ?? pausedAt }
    }

    mutating func removeIdle(_ interval: DateInterval, at now: Date) {
        let removed = intervals(at: now).compactMap { $0.intersection(with: interval) }.filter { $0.duration > 0 }
        guard !removed.isEmpty else { return }
        excludedIdle = Billing.union((excludedIdle ?? []) + removed)
        exclude(interval, at: now)
    }

    mutating func restoreIdle(at now: Date) {
        guard let excludedIdle else { return }
        replace(Billing.union(intervals(at: now) + excludedIdle), at: now)
        self.excludedIdle = nil
    }

    mutating func exclude(_ interval: DateInterval, at now: Date) {
        replace(intervals(at: now).flatMap { Billing.subtract(interval, from: $0) }, at: now)
    }

    mutating func setStart(_ start: Date, at now: Date) {
        var spans = intervals(at: now)
        let end = end(at: now)
        if let first = spans.first, start <= first.start {
            spans[0] = DateInterval(start: start, end: first.end)
        } else if spans.isEmpty, start < end {
            spans = [DateInterval(start: start, end: end)]
        } else {
            spans = spans.filter { $0.end > start }
            if let first = spans.first, first.start < start { spans[0] = DateInterval(start: start, end: first.end) }
        }
        replace(spans, at: now)
    }

    mutating func setElapsed(_ value: TimeInterval, at now: Date) {
        var spans = intervals(at: now)
        var trim = elapsed(at: now) - max(0, value)
        if trim <= 0 {
            setStart(start(at: now).addingTimeInterval(trim), at: now)
            return
        }
        while let first = spans.first, trim >= first.duration {
            trim -= spans.removeFirst().duration
        }
        if let first = spans.first { spans[0] = DateInterval(start: first.start.addingTimeInterval(trim), end: first.end) }
        replace(spans, at: now)
    }
}
