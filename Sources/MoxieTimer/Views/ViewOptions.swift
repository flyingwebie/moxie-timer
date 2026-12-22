import SwiftUI

/// How the Timers screen is arranged. Chosen in Settings → Views, where each one is drawn as a small example.
enum MainLayout: String, CaseIterable, Identifiable {
    case balanced, columns, tasks, single
    var id: String { rawValue }

    var title: String {
        switch self {
        case .balanced: return "Timer & day"
        case .columns: return "Three columns"
        case .tasks: return "Tasks first"
        case .single: return "One thing"
        }
    }

    var detail: String {
        switch self {
        case .balanced: return "Your timers on the left; today, project tasks and standalone tasks on the right."
        case .columns: return "Timers, project tasks and standalone tasks next to each other."
        case .tasks: return "A slim timer on top and two full lists of task cards underneath."
        case .single: return "One big timer, your companion and the next three things. Nothing else."
        }
    }
}

/// What a task card can show besides the name.
enum TaskCardField: String, CaseIterable, Identifiable {
    case client, project, due, priority, status, tracked, notes, reason, age
    var id: String { rawValue }

    static let usual: Set<TaskCardField> = [.client, .project, .due, .priority, .tracked, .reason]

    var title: String {
        switch self {
        case .client: return "Client"
        case .project: return "Project"
        case .due: return "Due date"
        case .priority: return "Priority"
        case .status: return "Status in Moxie"
        case .tracked: return "Time tracked here"
        case .notes: return "Description"
        case .reason: return "Why Moxie flagged it"
        case .age: return "How old it is"
        }
    }

    var icon: String {
        switch self {
        case .client: return "person.crop.circle"
        case .project: return "folder"
        case .due: return "calendar"
        case .priority: return "flag"
        case .status: return "circle.dashed"
        case .tracked: return "timer"
        case .notes: return "text.alignleft"
        case .reason: return "sparkles"
        case .age: return "hourglass"
        }
    }
}
