import Foundation

/// Small goals for the day. They complete by themselves from what you do in the app.
/// The raw value is saved, so it stays as it is.
enum DailyQuest: String, CaseIterable, Identifiable {
    case invoice = "Get ready to invoice", focus = "Complete a focus block", rest = "Take a planned break"
    case tasks = "Finish two tasks", send = "Send all your time", comeBack = "Come back from a distraction"
    var id: String { rawValue }

    static let mainXP = 20, sideXP = 10, chestXP = 60

    var goal: Int { self == .invoice ? 3 : self == .tasks ? 2 : 1 }

    var icon: String {
        switch self {
        case .invoice: return "doc.text.magnifyingglass"
        case .focus: return "scope"
        case .rest: return "cup.and.saucer.fill"
        case .tasks: return "checkmark.circle.fill"
        case .send: return "paperplane.fill"
        case .comeBack: return "arrow.uturn.backward.circle.fill"
        }
    }

    var why: String {
        switch self {
        case .invoice: return "A day you’ve checked is a day you can bill."
        case .focus: return "One block with everything else shut."
        case .rest: return "Breaks you plan are the ones that work."
        case .tasks: return "Two ticks. Small ones count."
        case .send: return "Nothing left waiting on this Mac."
        case .comeBack: return "Drifting is normal. Noticing is the skill."
        }
    }
}

struct QuestReward: Equatable {
    var quest: DailyQuest
    var xp: Int
    var main: Bool
    var chest: Bool
}

/// Main quests finished this week. The chest opens after as many days as you work, five at most.
@MainActor struct QuestWeek {
    struct Day: Identifiable {
        let date: Date
        let done: Bool
        let isToday: Bool
        var id: Date { date }
    }

    let days: [Day]
    let goal: Int
    let key: String
    var done: Int { days.filter(\.done).count }

    init(now: Date, mainDays: Set<String>, workDays: Set<Int>) {
        let calendar = Calendar.current
        let start = calendar.dateInterval(of: .weekOfYear, for: now)?.start ?? calendar.startOfDay(for: now)
        days = (0..<7).compactMap { calendar.date(byAdding: .day, value: $0, to: start) }.map {
            Day(date: $0, done: mainDays.contains(StatsStore.key($0)), isToday: calendar.isDate($0, inSameDayAs: now))
        }
        goal = min(5, max(1, workDays.count))
        key = StatsStore.key(start)
    }
}

/// What the quests are measured on.
struct QuestFacts {
    struct Step: Identifiable {
        let title: String
        let done: Bool
        var id: String { title }
    }

    var hasClientTime = false
    var gapsClosed = false
    var today = StatsStore.Day()
    var unsent = 0
    var onBreak = false
    var done: Set<DailyQuest> = []

    func isDone(_ quest: DailyQuest) -> Bool { done.contains(quest) }

    /// Only the invoice quest has steps; it's the one with an order to it.
    func steps(_ quest: DailyQuest) -> [Step] {
        guard quest == .invoice else { return [] }
        let all = isDone(.invoice)
        return [Step(title: "Track time for a client", done: hasClientTime || all),
                Step(title: "Explain the gaps in your day", done: (gapsClosed && hasClientTime) || all),
                Step(title: "Finish the review in Today", done: all)]
    }

    func count(_ quest: DailyQuest) -> Int {
        if isDone(quest) { return quest.goal }
        switch quest {
        case .invoice: return steps(.invoice).filter(\.done).count
        case .tasks: return min(today.tasksDone, quest.goal)
        case .focus: return min(today.blocksCompleted, quest.goal)
        case .comeBack: return min(today.cameBack, quest.goal)
        case .rest, .send: return 0
        }
    }

    /// "1 of 2", "3 entries to send"…
    func status(_ quest: DailyQuest) -> String {
        if isDone(quest) { return "Done" }
        switch quest {
        case .invoice, .tasks: return "\(count(quest)) of \(quest.goal)"
        case .send: return unsent == 0 ? "Track some time first" : "\(unsent) \(unsent == 1 ? "entry" : "entries") to send"
        case .rest: return onBreak ? "On a break now" : "Not yet"
        case .focus, .comeBack: return "Not yet"
        }
    }

    /// Something was tracked today or yesterday, and all of it (and everything older) is in Moxie.
    static func allSent(_ entries: [LoggedEntry], now: Date) -> Bool {
        let calendar = Calendar.current
        guard let from = calendar.date(byAdding: .day, value: -1, to: calendar.startOfDay(for: now)) else { return false }
        var recent = false
        for entry in entries {
            if entry.isPending { return false }
            if entry.end >= from, entry.moxieId != nil { recent = true }
        }
        return recent
    }
}
