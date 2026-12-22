import Foundation

enum Moment: String, Codable, CaseIterable {
    case missed = "Missed timer", change = "Task switch", check = "Check-in"
    case back = "Back on task", focus = "Focus finished", review = "Time review", win = "Quest complete"

    case next = "Next job"
    case reaction = "Greetings and reactions"

    var isQuestion: Bool { self == .check || self == .missed || self == .change }

    var templates: [String] {
        switch self {
        case .reaction: return []
        case .missed: return [
            "Found {minutes} loose minutes. Want me to keep them?",
            "You started before the clock did. Count the last {minutes} minutes?",
            "The timer’s still in its pyjamas. Wake it up?",
            "I can start from {time}. Does that sound right?",
            "Was that work, or shall we let those minutes go?",
            "Need a clock for this one?",
            "Want to start now and name it later?",
            "{name}, did those {minutes} minutes count?"
        ]
        case .change: return [
            "New job, new clock?",
            "Still on this one, or shall we switch?",
            "Want to leave this running in the background?",
            "I’ve got your place. What are we timing now?",
            "Are both timers still doing useful work?",
            "Quick detour or a new task?"
        ]
        case .check: return [
            "Is this still the right timer?",
            "Keep going, switch, or stretch?",
            "How’s that first step going?",
            "Want five quiet minutes to finish up?",
            "I’ve got two clocks running. Still need both?",
            "Shall we save a note for later?",
            "Ready for a smaller step?"
        ]
        case .back: return [
            "Right where you left it.",
            "Welcome back. I kept your spot.",
            "Headphones on. I’ll keep time.",
            "Your next step is still here.",
            "Back together. Ready when you are."
        ]
        case .focus: return [
            "Block done. Your timer’s still running.",
            "That’s {minutes} minutes. Fancy a stretch?",
            "Paws off the keyboard for a minute?",
            "Good place to pause. Save a note?",
            "That block’s in the bag. Another one?",
            "Want a shorter round next?",
            "I’ll watch the clock. Go get some water.",
            "Nice work. Shall we wrap this one up?"
        ]
        case .review: return [
            "Two clocks shared {minutes} minutes. Who gets them?",
            "There’s a gap at {time}. Was that a break?",
            "One entry still needs a client.",
            "Ready to check today’s timesheet?",
            "I’ve kept your entries here. Want to review them?",
            "One last overlap to sort out."
        ]
        case .next: return [
            "Nothing on the clock. How about this one?",
            "Hands free? I found you a job.",
            "Shall we start with this?",
            "Next up, if you fancy it:"
        ]
        case .win: return [
            "You caught {minutes} minutes that nearly slipped off your timesheet.",
            "Every entry has a home. Nicely done.",
            "All checked. Tomorrow’s you says thanks.",
            "That’s the last overlap sorted. Tiny fox dance!"
        ]
        }
    }

    var calm: String {
        switch self {
        case .reaction: return "Here when you need me."
        case .missed: return "Would you like to count this time?"
        case .change: return "We can save your place here."
        case .check: return "Is this still the right task?"
        case .back: return "Take your time. You’re back."
        case .focus: return "A good moment to stretch."
        case .review: return "Your entries are ready when you are."
        case .next: return "When you’re ready, this could be next."
        case .win: return "That’s today’s goal taken care of."
        }
    }

    var direct: String {
        switch self {
        case .reaction: return "Ready."
        case .missed: return "Start from {time}?"
        case .change: return "Pause this and switch?"
        case .check: return "Continue or switch?"
        case .back: return "Back on task."
        case .focus: return "Block complete. Take a break?"
        case .review: return "Review today’s entries?"
        case .next: return "No timer running. Start this?"
        case .win: return "Goal complete. Twenty XP."
        }
    }
}

enum Frequency: String, Codable, CaseIterable {
    case text = "Text only", quiet = "Quiet", balanced = "Balanced", chatty = "Chatty", custom = "Custom"
    var defaults: (Int, Int, Set<Moment>) {
        switch self {
        case .text: return (0, 12, [])
        case .quiet: return (1, 30, [.missed, .review])
        case .balanced, .custom: return (3, 12, [.missed, .change, .check, .focus, .review])
        case .chatty: return (6, 6, Set(Moment.allCases))
        }
    }
}

struct PhraseFacts {
    var minutes: Int?
    var time: Date?
    var name: String?
    var task: String?
    var count: Int?
    var hasStep = false
    var overlapCount: Int?
    var missingClients: Int?
    var gap = false
    var resolvedOverlap = false

    static let sample = PhraseFacts(minutes: 8, time: Calendar.current.date(bySettingHour: 11, minute: 24, second: 0, of: .now),
                                    name: "Sam", task: "Checkout fixes", count: 2, hasStep: true,
                                    overlapCount: 1, missingClients: 1, gap: true, resolvedOverlap: true)

    func render(_ input: String, for moment: Moment) -> String? {
        if moment == .review {
            if input.hasPrefix("Two clocks") && count != 2 { return nil }
            if input.hasPrefix("There’s a gap") && !gap { return nil }
            if input.hasPrefix("One entry") && missingClients != 1 { return nil }
            if input.hasPrefix("One last") && overlapCount != 1 { return nil }
        }
        if (input.contains("two clocks running") || input.contains("both timers")) && count != 2 { return nil }
        if (input.contains("first step") || input.contains("next step")) && !hasStep { return nil }
        if input.contains("last overlap") && moment == .win && !resolvedOverlap { return nil }
        if input.contains("Every entry") && missingClients != 0 { return nil }
        var result = input
        let values = ["{minutes}": minutes.map(String.init), "{time}": time?.formatted(date: .omitted, time: .shortened),
                      "{name}": name, "{task}": task]
        for (key,value) in values where result.contains(key) {
            guard let value, !value.isEmpty else { return nil }
            result = result.replacingOccurrences(of: key, with: value)
        }
        if minutes == 1 {
            result = result.replacingOccurrences(of: "1 loose minutes", with: "one loose minute")
                .replacingOccurrences(of: "1 minutes", with: "one minute")
                .replacingOccurrences(of: "those one minute", with: "that minute")
                .replacingOccurrences(of: "keep them", with: "keep it")
                .replacingOccurrences(of: "Who gets them?", with: "Who gets it?")
        }
        return result.contains("{") ? nil : result
    }
}

struct PromptPreferences: Codable, Equatable {
    var enabled = true
    var frequency = Frequency.balanced
    var limit = 3
    var gap = 12
    var events = Frequency.balanced.defaults.2
    var quietHours = true
    var quietStart = 18 * 60
    var quietEnd = 9 * 60
    var mutedUntil = Date.distantPast
    var sayNames = false
    var personality = "Playful"
    var spoken: [Date] = []
    var custom: [String: [String]] = [:]
    var retired = Set<String>()
    var favorites = Set<String>()
    var used: [String: Set<String>] = [:]

    mutating func preset(_ value: Frequency) {
        if value == .custom && frequency == .text { (limit, gap, events) = Frequency.balanced.defaults }
        frequency = value
        if value != .custom { (limit, gap, events) = value.defaults }
    }

    func silent(at date: Date) -> Bool {
        guard enabled, date >= mutedUntil, frequency != .text, limit > 0 else { return true }
        let minute = Calendar.current.component(.hour, from: date) * 60 + Calendar.current.component(.minute, from: date)
        return quietHours && (quietStart < quietEnd ? (minute >= quietStart && minute < quietEnd) :
                                (minute >= quietStart || minute < quietEnd))
    }

    func canSpeak(_ event: Moment, at date: Date) -> Bool {
        guard events.contains(event), !silent(at: date) else { return false }
        let recent = spoken.filter { date.timeIntervalSince($0) < 3600 }
        return recent.count < limit && recent.allSatisfy { date.timeIntervalSince($0) >= Double(gap * 60) }
    }

    /// Only commit the rolling budget when the first segment actually starts.
    mutating func recordPlayback(_ event: Moment, at date: Date) -> Bool {
        guard canSpeak(event, at: date) else { return false }
        spoken.removeAll { date.timeIntervalSince($0) >= 3600 }
        spoken.append(date)
        return true
    }

    func pool(_ event: Moment) -> [String] {
        let base = personality == "Playful" ? event.templates : [personality == "Calm" ? event.calm : event.direct]
        return (custom[event.rawValue] ?? []) + base
    }

    mutating func next(_ event: Moment, facts: PhraseFacts, choices: [String]? = nil, persona: String = "") -> String? {
        guard let template = nextTemplate(event, facts: facts, choices: choices, persona: persona) else { return nil }
        return facts.render(template, for: event)
    }

    mutating func nextTemplate(_ event: Moment, facts: PhraseFacts, choices: [String]?, persona: String) -> String? {
        let key = event.rawValue + personality + persona
        let available = (choices ?? pool(event)).filter { !retired.contains($0) && facts.render($0, for: event) != nil }
        var eligible = available.filter { !(used[key] ?? []).contains($0) }
        if eligible.isEmpty { used[key] = []; eligible = available }
        guard let choice = eligible.first(where: { favorites.contains($0) }) ?? eligible.first else { return nil }
        used[key,default: []].insert(choice)
        return choice
    }
}
