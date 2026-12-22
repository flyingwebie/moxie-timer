import Foundation

extension Moment {
    /// Existing rules continue to apply without rewriting anyone's Markdown.
    var skillEvent: PetEvent {
        switch self {
        case .missed: .notTracking
        case .change: .driftPrompt
        case .check: .checkInYes
        case .back: .cameBack
        case .focus: .blockDone
        case .review: .focusMilestone
        case .win: .levelUp
        case .next: .notTracking
        case .reaction: .hello
        }
    }

    var exampleGroup: PetMomentGroup {
        switch self {
        case .missed: .missed
        case .change: .change
        case .check: .check
        case .back: .comeback
        case .focus: .focus
        case .review: .review
        case .win: .win
        case .next: .next
        case .reaction: .hello
        }
    }

    /// Questions are written as questions. Reactions never supply billing facts.
    func offline(persona: String, owl: Bool) -> [String] {
        let known = PetSkillLines.table[persona] == nil ? "coach" : persona
        if self == .reaction { return [Self.greetings[known] ?? "Ready for the next round?"] }
        var lines = PetSkillLines.lines(for: known)[exampleGroup] ?? []
        if owl, known == "dry-sarcastic", self == .check { lines[0] = "I’ve swivelled my head twice. Still on this one?" }
        return lines
    }

    private static let greetings = [
        "dry-sarcastic": "I’m on clock duty. Very prestigious.", "italian-nonna": "I’m here, amore. One thing at a time.",
        "hype-friend": "Hey teammate! Let’s get one tiny win.", "calm-mentor": "I’m here. Take your time.",
        "drill-sergeant": "On duty. Ready when you are.",
    ]
}

extension PromptPreferences {
    func companionPool(_ moment: Moment, persona: PetSkill, rules: [PetSkill], owl: Bool) -> [String] {
        let customLines = custom[moment.rawValue] ?? []
        let specific = (rules + [persona]).flatMap { $0.examples[moment.exampleGroup] ?? [] }
        let soft = rules.contains { $0.condition == .roughPatch }
        let character = moment.offline(persona: soft ? "calm-mentor" : persona.template ?? persona.id, owl: owl)
        let modifier = personality == "Direct" ? [moment.direct] : personality == "Calm" ? [moment.calm] : []
        var context = [String]()
        if rules.contains(where: { $0.condition == .hyperfocus }), moment == .check {
            context.append("Long stretch! Shall we give those shoulders a break?")
        }
        if rules.contains(where: { $0.condition == .lateNight }), moment == .focus {
            context.append("Block done. Shall we call it a night?")
        }
        // On a rough hour only the gentle lines count, not the persona's own.
        let gentle = rules.filter { $0.condition == .roughPatch }.flatMap { $0.examples[moment.exampleGroup] ?? [] }
        let choices = soft ? gentle + character : context + specific + modifier + character
        let preferred = pool(moment).filter { favorites.contains($0) }
        return (customLines + choices + preferred).reduce(into: [String]()) { result, line in
            if !result.contains(line) { result.append(line) }
        }
    }
}

extension AppSettings {
    /// A hand-edited skill or a favourite can contain a literal name as well as a placeholder.
    func privatePetText(_ text: String) -> String {
        let name = petUserName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !prompts.sayNames, !name.isEmpty else { return text }
        return text.replacingOccurrences(of: name, with: "friend", options: .caseInsensitive)
    }
}
