import Foundation
import Observation

/// What the coach may talk about. Each can be switched off in Pets → Coach.
enum CoachTopic: String, Codable, CaseIterable, Identifiable {
    case planning, focus, billing, followUps, balance
    var id: String { rawValue }

    var title: String {
        switch self {
        case .planning: return "Plan my day"
        case .focus: return "Deep work"
        case .billing: return "Paid work"
        case .followUps: return "Follow-ups in Moxie"
        case .balance: return "Rest and balance"
        }
    }

    var detail: String {
        switch self {
        case .planning: return "What to start with, from due dates and priorities"
        case .focus: return "Your best hours, switching and focus blocks"
        case .billing: return "Billable goal, unsent time and hours without an invoice"
        case .followUps: return "Overdue tasks, quiet clients and monthly maintenance"
        case .balance: return "Long days, late evenings and weekends"
        }
    }

    var icon: String {
        switch self {
        case .planning: return "list.number"
        case .focus: return "scope"
        case .billing: return "banknote"
        case .followUps: return "person.2.wave.2"
        case .balance: return "leaf"
        }
    }

    /// For the coach that asks instead of tells.
    var question: String {
        switch self {
        case .planning: return "Which one would make today feel done?"
        case .focus: return "What could wait for an hour?"
        case .billing: return "What would make that easy today?"
        case .followUps: return "Who would be happiest to hear from you?"
        case .balance: return "When will you stop today?"
        }
    }
}

enum CoachStyle: String, Codable, CaseIterable, Identifiable {
    case kind = "Encouraging", direct = "Straight to it", asking = "Asks me questions"
    var id: String { rawValue }
}

struct CoachPreferences: Codable, Equatable {
    var enabled = true
    var topics = Set(CoachTopic.allCases)
    var style = CoachStyle.kind
    /// "Finish two client projects before March." In the user's words.
    var goal = ""
    /// Billable hours to aim for each week; 0 = no goal.
    var weeklyHours = 0
    var useAI = true
    /// Off: the AI reads "Client A" and "Task 1", and the real names are put back on this Mac.
    var shareNames = false
    /// One tip in the widget bar per working day.
    var dailyTip = false

    init() {}
    init(from decoder: Decoder) throws {
        let box = try decoder.container(keyedBy: CodingKeys.self)
        func value<T: Decodable>(_ key: CodingKeys, _ fallback: T) -> T { (try? box.decodeIfPresent(T.self, forKey: key)) ?? fallback }
        enabled = value(.enabled, true)
        topics = value(.topics, Set(CoachTopic.allCases))
        style = value(.style, .kind)
        goal = value(.goal, "")
        weeklyHours = value(.weeklyHours, 0)
        useAI = value(.useAI, true)
        shareNames = value(.shareNames, false)
        dailyTip = value(.dailyTip, false)
    }
}

/// One piece of advice, and the button that acts on it.
struct CoachTip: Codable, Equatable, Identifiable {
    enum Action: Codable, Equatable {
        case start(task: String), openTasks, openUnsent, review(Date), openReports, focusBlock

        var title: String {
            switch self {
            case .start: return "Start it"
            case .openTasks: return "Open tasks"
            case .openUnsent: return "Review and send"
            case .review: return "Sort it out"
            case .openReports: return "Open reports"
            case .focusBlock: return "Plan a focus block"
            }
        }
    }

    var id: String
    var topic: CoachTopic
    var title: String
    var body: String
    var action: Action?
    var fromAI = false
}

/// The numbers and tasks a tip is based on. Built from what's already on this Mac.
struct CoachFacts {
    struct Job: Equatable {
        var id: String
        var name: String
        var client: String?
        /// Days until it's due; negative when late.
        var days: Int?
        var urgent = false
    }

    var now = Date.now
    /// This week so far, and last week up to the same moment.
    var tracked: TimeInterval = 0
    var trackedBefore: TimeInterval = 0
    var billable: TimeInterval = 0
    /// The last 14 days.
    var stretches = 0
    var averageStretch: TimeInterval = 0
    var focus: TimeInterval = 0
    var recent: TimeInterval = 0
    var bestHour: Int?
    var longestDay: TimeInterval = 0
    var weekend: TimeInterval = 0
    var evening: TimeInterval = 0
    /// Working days left this week, today included.
    var workdaysLeft = 0
    /// Open work, most urgent first; standalone tasks included.
    var jobs: [Job] = []
    var unsent = 0
    var unsentHours: TimeInterval = 0
    var oldestUnsent: Date?
    var overlap: Date?
    var maintenance: [String] = []
    /// Hours in Moxie that aren't on an invoice, by client. Only when Moxie could be asked.
    var unbilled: [(client: String, hours: TimeInterval)] = []
    /// Clients with open tasks and no time in the last 14 days.
    var quiet: [Job] = []
    var topClient: (name: String, share: Double)?

    var overdue: [Job] { jobs.filter { ($0.days ?? 0) < 0 } }
    var dueToday: [Job] { jobs.filter { $0.days == 0 } }
}

/// Advice that needs no AI: each rule looks at one thing and stays quiet when it doesn't apply. The most useful comes first.
enum CoachRules {
    static func tips(_ facts: CoachFacts, _ settings: CoachPreferences) -> [CoachTip] {
        let all = planning(facts) + followUps(facts) + billing(facts, settings) + focus(facts) + balance(facts)
        var tips = all.filter { settings.topics.contains($0.1.topic) }.sorted { $0.0 > $1.0 }.map(\.1)
        if tips.isEmpty, let topic = CoachTopic.allCases.first(where: settings.topics.contains) {
            tips = [CoachTip(id: "calm", topic: topic, title: "You’re on top of things", body: "Nothing is late and nothing is waiting. Pick the task you’d be proudest to finish and give it a quiet hour.", action: .openTasks)]
        }
        if settings.style == .asking { for index in tips.indices { tips[index].body += " " + tips[index].topic.question } }
        return tips
    }

    private typealias Ranked = (Int, CoachTip)

    private static func short(_ seconds: TimeInterval) -> String { DurationFormat.short(seconds) }
    private static func quoted(_ job: CoachFacts.Job) -> String { "“\(job.name)”" + (job.client.map { " for \($0)" } ?? "") }
    static func hour(_ hour: Int) -> String {
        (Calendar.current.date(from: DateComponents(hour: hour % 24)) ?? .now).formatted(.dateTime.hour(.defaultDigits(amPM: .abbreviated)))
    }

    private static func planning(_ facts: CoachFacts) -> [Ranked] {
        var tips: [Ranked] = []
        if let first = facts.dueToday.first {
            let count = facts.dueToday.count
            tips.append((90, CoachTip(id: "due-today", topic: .planning, title: count == 1 ? "One thing is due today" : "\(count) things are due today",
                body: "Start with \(quoted(first)). " + (count == 1 ? "Do it before you open anything else." : "The rest gets easier once that one is moving."), action: .start(task: first.id))))
        }
        if let day = facts.overlap {
            tips.append((55, CoachTip(id: "overlap", topic: .planning, title: "Two timers claim the same time",
                body: "Some billable time overlaps this week. Two minutes now saves a puzzle at invoice time.", action: .review(day))))
        }
        if facts.dueToday.isEmpty, facts.overdue.isEmpty, let first = facts.jobs.first {
            tips.append((35, CoachTip(id: "pick-one", topic: .planning, title: "Nothing is on fire. Choose on purpose",
                body: "\(quoted(first)) is next in line. Give it the first hour, then decide again.", action: .start(task: first.id))))
        }
        return tips
    }

    private static func followUps(_ facts: CoachFacts) -> [Ranked] {
        var tips: [Ranked] = []
        if let first = facts.overdue.first {
            let count = facts.overdue.count, days = -(first.days ?? 0)
            tips.append((80, CoachTip(id: "overdue", topic: .followUps, title: count == 1 ? "One task is late" : "\(count) tasks are late",
                body: "\(quoted(first)) is \(days) \(days == 1 ? "day" : "days") over. Do it, move the date, or tell them. Any of the three clears it.", action: .start(task: first.id))))
        }
        if let first = facts.maintenance.first {
            let count = facts.maintenance.count
            tips.append((65, CoachTip(id: "maintenance", topic: .followUps, title: "Monthly maintenance is due",
                body: count == 1 ? "\(first) is still open. It’s usually quick, and it’s the part they pay for." : "\(first) and \(count - 1) more are open. Do them back to back.", action: .openReports)))
        }
        if let job = facts.quiet.first, let client = job.client {
            tips.append((50, CoachTip(id: "quiet-client", topic: .followUps, title: "\(client) has gone quiet",
                body: "No time on them for two weeks, but “\(job.name)” is still open. A short update today keeps them happy.", action: .start(task: job.id))))
        }
        return tips
    }

    private static func billing(_ facts: CoachFacts, _ settings: CoachPreferences) -> [Ranked] {
        var tips: [Ranked] = []
        if settings.weeklyHours > 0 {
            let goal = Double(settings.weeklyHours) * 3600, left = goal - facts.billable
            if left <= 0 {
                tips.append((45, CoachTip(id: "goal-done", topic: .billing, title: "Weekly goal reached",
                    body: "\(short(facts.billable)) of paid work, against a goal of \(settings.weeklyHours) hours. Whatever comes next is a bonus.", action: nil)))
            } else if facts.workdaysLeft > 0 {
                let daily = left / Double(facts.workdaysLeft)
                tips.append((daily > 7 * 3600 ? 60 : 58, CoachTip(id: "goal", topic: .billing, title: "\(short(daily)) of paid work a day gets you there",
                    body: "You’re at \(short(facts.billable)) of \(settings.weeklyHours) hours with \(facts.workdaysLeft) \(facts.workdaysLeft == 1 ? "day" : "days") left."
                        + (daily > 7 * 3600 ? " That’s a lot: maybe this week’s goal moves, not your bedtime." : " Put client work first and admin last."), action: .openTasks)))
            }
        }
        if facts.unsent > 0, let oldest = facts.oldestUnsent, facts.now.timeIntervalSince(oldest) > 86_400 || facts.unsent >= 8 {
            tips.append((70, CoachTip(id: "unsent", topic: .billing, title: "\(short(facts.unsentHours)) isn’t in Moxie yet",
                body: "\(facts.unsent) \(facts.unsent == 1 ? "entry is" : "entries are") waiting for your review. Check them while you still remember what you did.", action: .openUnsent)))
        }
        if let top = facts.unbilled.first, top.hours >= 2 * 3600 {
            tips.append((52, CoachTip(id: "unbilled", topic: .billing, title: "\(short(top.hours)) for \(top.client) has no invoice",
                body: "That’s this month’s billable time in Moxie. If the work is finished, today is a good day to invoice it.", action: .openReports)))
        }
        if facts.tracked >= 4 * 3600, facts.billable / facts.tracked < 0.55 {
            tips.append((40, CoachTip(id: "share", topic: .billing, title: "Only \(Int((facts.billable / facts.tracked * 100).rounded()))% of this week is paid",
                body: "\(short(facts.tracked - facts.billable)) went to unpaid work. Batch it into one slot, and start tomorrow with a client task.", action: .openTasks)))
        }
        return tips
    }

    private static func focus(_ facts: CoachFacts) -> [Ranked] {
        var tips: [Ranked] = []
        if facts.stretches >= 10, facts.averageStretch < 25 * 60 {
            tips.append((48, CoachTip(id: "switching", topic: .focus, title: "You switch every \(Int(facts.averageStretch / 60)) minutes",
                body: "Each switch costs a warm-up. Collect the small jobs into one half hour, and give one task a longer run.", action: .focusBlock)))
        }
        if let hour = facts.bestHour, facts.recent >= 5 * 3600 {
            let window = "\(self.hour(hour)) to \(self.hour(hour + 2))"
            let job = facts.jobs.first
            tips.append((42, CoachTip(id: "best-hour", topic: .focus, title: "Your best hours are \(window)",
                body: "That’s when you work the most. " + (job.map { "Keep it free for \(quoted($0))." } ?? "Keep it free for the hardest thing, not for email."), action: job.map { .start(task: $0.id) })))
        }
        if facts.recent >= 6 * 3600, facts.focus < 1500 {
            tips.append((38, CoachTip(id: "no-blocks", topic: .focus, title: "Try one focus block today",
                body: "You worked \(short(facts.recent)) in two weeks without one. Twenty-five minutes with everything else shut is enough to feel the difference.", action: .focusBlock)))
        }
        return tips
    }

    private static func balance(_ facts: CoachFacts) -> [Ranked] {
        var tips: [Ranked] = []
        if facts.longestDay > 9.5 * 3600 {
            tips.append((46, CoachTip(id: "long-day", topic: .balance, title: "You had a \(short(facts.longestDay)) day",
                body: "The hours after eight are usually the slowest. Choose now when you stop today, and let the timer hold you to it.", action: nil)))
        }
        if facts.weekend > 2 * 3600 {
            tips.append((37, CoachTip(id: "weekend", topic: .balance, title: "Work got \(short(facts.weekend)) of your weekend",
                body: "If that wasn’t the plan, look at what could have waited until Monday.", action: nil)))
        }
        if facts.evening > 3 * 3600 {
            tips.append((36, CoachTip(id: "evening", topic: .balance, title: "\(short(facts.evening)) of late-evening work",
                body: "That’s after 8 pm, over two weeks. One earlier start usually beats two late finishes.", action: nil)))
        }
        if facts.trackedBefore > 8 * 3600, facts.tracked > facts.trackedBefore * 1.35 {
            tips.append((34, CoachTip(id: "more", topic: .balance, title: "A heavier week than the last one",
                body: "You’re \(short(facts.tracked - facts.trackedBefore)) ahead of last week by now. Leave a gap somewhere before the week takes it.", action: nil)))
        }
        return tips
    }
}

/// Swaps client and task names for neutral ones before anything goes to an AI, and puts them back in the answer.
struct CoachNames {
    private var clients: [String: String] = [:]
    private var tasks: [String: String] = [:]
    private let share: Bool

    init(share: Bool) { self.share = share }

    mutating func client(_ name: String) -> String {
        if share { return name }
        if let known = clients[name] { return known }
        let index = clients.count, letter = String(UnicodeScalar(UInt8(65 + index % 26)))
        clients[name] = "Client " + letter + (index < 26 ? "" : String(index / 26))
        return clients[name]!
    }

    mutating func task(_ job: CoachFacts.Job) -> String {
        if share { return "“\(job.name)”" }
        if let known = tasks[job.name] { return known }
        tasks[job.name] = "Task \(tasks.count + 1)"
        return tasks[job.name]!
    }

    func reveal(_ text: String) -> String {
        guard !share else { return text }
        var text = text
        // Longest first, so "Task 1" never eats part of "Task 12".
        let pairs = clients.map { ($0.value, $0.key) } + tasks.map { ($0.value, "“\($0.key)”") }
        for (alias, name) in pairs.sorted(by: { $0.0.count > $1.0.count }) {
            let pattern = "[“\"]?\\b" + NSRegularExpression.escapedPattern(for: alias) + "\\b[”\"]?"
            text = text.replacingOccurrences(of: pattern, with: NSRegularExpression.escapedTemplate(for: name), options: [.regularExpression, .caseInsensitive])
        }
        return text
    }
}

enum CoachPrompt {
    static func instructions(_ settings: CoachPreferences) -> String {
        let voice: String
        switch settings.style {
        case .kind: voice = "Warm and encouraging, never gushing."
        case .direct: voice = "Direct. Say what to do and why, nothing else."
        case .asking: voice = "Curious. End the tip with one short question."
        }
        return """
        You are a work coach for a freelancer with ADHD. From the facts, give ONE tip on how to use their time next. \
        Pick what matters most, be specific, use the numbers given and never invent any. \
        Only talk about: \(settings.topics.map(\.title).sorted().joined(separator: ", ")). \(voice)
        Name clients and tasks exactly as written in the facts. Plain words, no emoji, no markdown.
        Reply with exactly three lines:
        TITLE: at most 9 words
        TIP: at most 45 words, two or three sentences
        DO: one of: a task number from the list, unsent, reports, tasks, focus, none
        """
    }

    static func facts(_ facts: CoachFacts, _ settings: CoachPreferences, names: inout CoachNames) -> String {
        func short(_ seconds: TimeInterval) -> String { DurationFormat.short(seconds) }
        var lines = ["It is \(facts.now.formatted(.dateTime.weekday(.wide).hour().minute()))."]
        if !settings.goal.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { lines.append("Their own goal: \(settings.goal)") }
        lines.append("This week so far: \(short(facts.tracked)) tracked, \(short(facts.billable)) of it billable. Last week by this moment: \(short(facts.trackedBefore)).")
        if settings.weeklyHours > 0 { lines.append("Weekly billable goal: \(settings.weeklyHours) hours. Working days left, today included: \(facts.workdaysLeft).") }
        if facts.recent > 0 {
            var line = "Last 14 days: \(short(facts.recent)) worked in \(facts.stretches) stretches, \(short(facts.averageStretch)) on average; \(short(facts.focus)) in focus blocks; longest day \(short(facts.longestDay))"
            if let hour = facts.bestHour { line += "; busiest around \(CoachRules.hour(hour))" }
            if facts.evening > 0 { line += "; \(short(facts.evening)) after 8 pm" }
            if facts.weekend > 0 { line += "; \(short(facts.weekend)) at the weekend" }
            lines.append(line + ".")
        }
        if let top = facts.topClient { lines.append("\(names.client(top.name)) took \(Int(top.share * 100))% of the last 14 days.") }
        if facts.unsent > 0 { lines.append("\(facts.unsent) time entries (\(short(facts.unsentHours))) are waiting to be reviewed and sent.") }
        for row in facts.unbilled.prefix(3) { lines.append("\(names.client(row.client)): \(short(row.hours)) billable this month without an invoice.") }
        for job in facts.quiet.prefix(2) { if let client = job.client { lines.append("\(names.client(client)): no time in two weeks, but still has open tasks.") } }
        if !facts.maintenance.isEmpty { lines.append("\(facts.maintenance.count) monthly maintenance checklists are due.") }
        if !facts.jobs.isEmpty {
            lines.append("Open tasks, most urgent first:")
            for (index, job) in facts.jobs.prefix(8).enumerated() {
                var parts = [names.task(job)]
                if let client = job.client { parts.append(names.client(client)) } else { parts.append("no client") }
                if let days = job.days { parts.append(days < 0 ? "\(-days) days late" : days == 0 ? "due today" : "due in \(days) days") }
                if job.urgent { parts.append("high priority") }
                lines.append("\(index + 1). " + parts.joined(separator: ", "))
            }
        }
        return lines.joined(separator: "\n")
    }

    /// Reads the three lines back. Nil when the reply isn't usable, so the caller falls back to the rules.
    static func parse(_ reply: String, facts: CoachFacts, names: CoachNames, now: Date) -> CoachTip? {
        func line(_ key: String) -> String? {
            for raw in reply.components(separatedBy: .newlines) {
                let text = raw.trimmingCharacters(in: CharacterSet(charactersIn: " *#-\t"))
                guard text.uppercased().hasPrefix(key + ":") else { continue }
                let value = text.dropFirst(key.count + 1).trimmingCharacters(in: CharacterSet(charactersIn: " *\""))
                if !value.isEmpty { return value }
            }
            return nil
        }
        guard let title = line("TITLE"), let tip = line("TIP"), title.count <= 120, tip.count <= 600 else { return nil }
        let todo = (line("DO") ?? "").lowercased()
        var action: CoachTip.Action?, topic = CoachTopic.planning
        if let number = Int(todo.filter(\.isNumber)), facts.jobs.prefix(8).indices.contains(number - 1) { action = .start(task: facts.jobs[number - 1].id) }
        else if todo.contains("unsent") { action = .openUnsent; topic = .billing }
        else if todo.contains("report") { action = .openReports; topic = .followUps }
        else if todo.contains("focus") { action = .focusBlock; topic = .focus }
        else if todo.contains("task") { action = .openTasks }
        return CoachTip(id: "ai:\(now.timeIntervalSince1970)", topic: topic, title: names.reveal(title), body: names.reveal(tip), action: action, fromAI: true)
    }
}

/// Keeps today's AI tip, and falls back to the rules whenever there isn't one.
@MainActor @Observable
final class Coach {
    private struct Saved: Codable { var key: String; var tip: CoachTip }

    private(set) var isThinking = false
    private(set) var lastError: String?
    /// How many tips were passed over with "Another tip".
    private(set) var skipped = 0
    private var saved = (UserDefaults.standard.data(forKey: "coachTip")).flatMap { try? JSONDecoder().decode(Saved.self, from: $0) }
    @ObservationIgnored private var asked: String?
    @ObservationIgnored private let settings: AppSettings
    @ObservationIgnored private let generate: (String, String) async throws -> String
    /// False when no AI engine is switched on in Settings.
    @ObservationIgnored let canAsk: () -> Bool
    /// The last day a tip was shown in the bar.
    private var barDay = UserDefaults.standard.string(forKey: "coachBarDay")

    init(settings: AppSettings, canAsk: @escaping () -> Bool = { true }, generate: @escaping (String, String) async throws -> String) {
        self.settings = settings
        self.canAsk = canAsk
        self.generate = generate
    }

    /// A tip belongs to one day and to the settings it was written with.
    private func key(_ now: Date) -> String {
        let prefs = settings.coach
        return [StatsStore.key(now), prefs.style.rawValue, prefs.goal, "\(prefs.weeklyHours)", "\(prefs.shareNames)", prefs.topics.map(\.rawValue).sorted().joined(separator: ",")].joined(separator: "|")
    }

    /// Today's tips: the AI's first when there is one, then what the rules found.
    func tips(_ facts: CoachFacts) -> [CoachTip] {
        let rules = CoachRules.tips(facts, settings.coach)
        guard settings.coach.useAI, let saved, saved.key == key(facts.now) else { return rules }
        // Its task may have been finished since.
        if case let .start(task)? = saved.tip.action, !facts.jobs.contains(where: { $0.id == task }) { return rules }
        return [saved.tip] + rules
    }

    func tip(_ facts: CoachFacts) -> CoachTip? {
        let tips = tips(facts)
        return tips.isEmpty ? nil : tips[skipped % tips.count]
    }

    func another() { skipped += 1 }

    /// One tip a day in the bar, on working days, only when asked for in Pets → Coach.
    func owesBarTip(_ now: Date) -> Bool {
        settings.coach.enabled && settings.coach.dailyTip && settings.isWorkTime(now) && barDay != StatsStore.key(now)
    }

    func barTipDone(_ now: Date) {
        barDay = StatsStore.key(now)
        UserDefaults.standard.set(barDay, forKey: "coachBarDay")
    }

    /// Asks once a day by itself; `again` asks for a fresh one.
    func ask(_ facts: CoachFacts, again: Bool = false) async {
        let prefs = settings.coach, key = key(facts.now)
        guard prefs.enabled, prefs.useAI, canAsk(), !prefs.topics.isEmpty, !isThinking else { return }
        guard again || (asked != key && saved?.key != key) else { return }
        asked = key
        isThinking = true
        lastError = nil
        defer { isThinking = false }
        var names = CoachNames(share: prefs.shareNames)
        var prompt = CoachPrompt.facts(facts, prefs, names: &names)
        if again, let last = saved?.tip.title { prompt += "\nThey already read a tip called: \(prefs.shareNames ? last : "the one about \(saved?.tip.topic.title ?? "planning")"). Give a different one." }
        do {
            let reply = try await generate(CoachPrompt.instructions(prefs), prompt)
            guard let tip = CoachPrompt.parse(reply, facts: facts, names: names, now: facts.now) else {
                lastError = "The AI’s answer didn’t make sense, so this tip comes from your numbers."
                return
            }
            let fresh = Saved(key: key, tip: tip)
            saved = fresh
            skipped = 0
            UserDefaults.standard.set(try? JSONEncoder().encode(fresh), forKey: "coachTip")
        } catch {
            lastError = "No AI answered, so this tip comes from your numbers."
        }
    }
}
