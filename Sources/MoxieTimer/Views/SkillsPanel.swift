import SwiftUI

/// What each personality and situation can say, at a glance: which areas have lines, and a way to fill the ones that don't.
struct SkillsPanel: View {
    let stage: PetStage
    @Environment(PetSkillStore.self) private var skills
    @Environment(PetVoice.self) private var voice
    @Environment(AppSettings.self) private var settings
    @State private var open: String?

    var body: some View {
        let empty = skills.skills.reduce(0) { $0 + skills.emptyGroups($1).count }
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 10) {
                Image(systemName: empty == 0 ? "checkmark.seal.fill" : "exclamationmark.bubble.fill").font(.system(size: 18)).foregroundStyle(empty == 0 ? Theme.running : Theme.onBreak)
                VStack(alignment: .leading, spacing: 2) {
                    Text(empty == 0 ? "Every area has something to say" : "\(empty) \(empty == 1 ? "area has" : "areas have") no lines yet").font(.system(size: 14, weight: .bold))
                    Text("Each skill has \(PetMomentGroup.allCases.count) areas, from hello to quest complete.").font(.system(size: 12)).foregroundStyle(Theme.muted)
                }
                Spacer()
                if empty > 0 { Button("Fill them all") { for skill in skills.skills where !skills.emptyGroups(skill).isEmpty { skills.save(skills.filled(skill)) } }.buttonStyle(PrimaryButtonStyle()) }
                Button("Edit in a window") { PetSkillsWindow.shared.show(open) }.buttonStyle(ChipButtonStyle())
            }.padding(12).background(Theme.cream, in: .rect(cornerRadius: 14))

            CapsLabel("Personalities")
            ForEach(skills.personas) { row($0) }
            CapsLabel("Situations, most important first").padding(.top, 4)
            ForEach(skills.situations) { row($0) }
        }
    }

    private func row(_ skill: PetSkill) -> some View {
        let empty = Set(skills.emptyGroups(skill)), isOpen = open == skill.id
        let active = skill.kind == .persona && skills.persona()?.id == skill.id
        return VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 10) {
                Button { withAnimation(.easeOut(duration: 0.15)) { open = isOpen ? nil : skill.id } } label: {
                    HStack(spacing: 10) {
                        Image(systemName: skill.kind == .persona ? PersonalityPanel.icon(skill) : Self.icon(skill.condition)).font(.system(size: 13)).foregroundStyle(Theme.navy)
                            .frame(width: 30, height: 30).background(Theme.lavender, in: Circle())
                        VStack(alignment: .leading, spacing: 2) {
                            HStack(spacing: 6) {
                                Text(skill.name).font(.system(size: 13.5, weight: .bold)).lineLimit(1)
                                if active { Text(settings.petPersonaRotate ? "Today" : "Active").font(.system(size: 10, weight: .bold)).foregroundStyle(.white).padding(.horizontal, 6).padding(.vertical, 1.5).background(Theme.navy, in: Capsule()) }
                            }
                            Text(skill.kind == .persona ? skill.instructions.replacingOccurrences(of: "\n", with: " ") : skill.condition?.title ?? "No condition")
                                .font(.system(size: 11.5)).foregroundStyle(Theme.muted).lineLimit(1)
                        }
                        Spacer(minLength: 6)
                        coverage(skill, empty)
                        Image(systemName: "chevron.right").font(.system(size: 10, weight: .bold)).foregroundStyle(Theme.muted).rotationEffect(.degrees(isOpen ? 90 : 0))
                    }.contentShape(Rectangle())
                }.buttonStyle(.plain).accessibilityLabel("\(skill.name), \(PetMomentGroup.allCases.count - empty.count) of \(PetMomentGroup.allCases.count) areas filled")
                Toggle(skill.name, isOn: Binding(get: { skill.enabled }, set: { on in var copy = skill; copy.enabled = on; skills.save(copy) }))
                    .labelsHidden().toggleStyle(.switch).controlSize(.mini)
                    .help(skill.kind == .persona ? "Can be picked by “Someone new every day”" : "Use this rule")
            }
            if isOpen { areas(skill, empty) }
        }
        .padding(10).background(.white, in: .rect(cornerRadius: 13))
        .overlay { RoundedRectangle(cornerRadius: 13).strokeBorder(isOpen ? Theme.navy.opacity(0.5) : Theme.border) }
    }

    /// One dot per area: filled in, or an empty ring.
    private func coverage(_ skill: PetSkill, _ empty: Set<PetMomentGroup>) -> some View {
        HStack(spacing: 3) {
            ForEach(PetMomentGroup.allCases) { group in
                if empty.contains(group) { Circle().strokeBorder(Theme.onBreak, lineWidth: 1.4).frame(width: 7, height: 7) }
                else { Circle().fill(Theme.running).frame(width: 7, height: 7) }
            }
        }.help(empty.isEmpty ? "All areas filled" : "Empty: " + empty.map(\.title).sorted().joined(separator: ", "))
    }

    @ViewBuilder private func areas(_ skill: PetSkill, _ empty: Set<PetMomentGroup>) -> some View {
        LazyVGrid(columns: [GridItem(.flexible(), spacing: 8, alignment: .top), GridItem(.flexible(), alignment: .top)], spacing: 8) {
            ForEach(PetMomentGroup.allCases) { group in
                let lines = (skill.examples[group] ?? []).filter { !$0.trimmingCharacters(in: .whitespaces).isEmpty }
                Button { if let line = lines.randomElement() { stage.say(PetSkillsView.sample(line), voice: voice) } } label: {
                    VStack(alignment: .leading, spacing: 3) {
                        HStack {
                            Text(group.title).font(.system(size: 11.5, weight: .bold)).foregroundStyle(Theme.navy)
                            Spacer()
                            if lines.isEmpty { Text("Empty").font(.system(size: 11, weight: .bold)).foregroundStyle(Theme.onBreak) }
                            else if !skill.reaches(group) { Text("Rule is off here").font(.system(size: 11)).foregroundStyle(Theme.muted).help("Turn it on in “Edit the lines”.") }
                            else { Text("\(lines.count)").font(.system(size: 11)).foregroundStyle(Theme.muted); Image(systemName: "play.circle.fill").foregroundStyle(Theme.navy.opacity(0.75)) }
                        }
                        Text(lines.first.map { PetSpeech.display(PetSkillsView.sample($0)) } ?? "Nothing to say here yet.")
                            .font(.system(size: 12)).foregroundStyle(lines.isEmpty ? Theme.muted : Theme.ink).lineLimit(2, reservesSpace: true).multilineTextAlignment(.leading)
                    }.padding(9).frame(maxWidth: .infinity, alignment: .leading).background(Theme.cream, in: .rect(cornerRadius: 10)).contentShape(Rectangle())
                }.buttonStyle(.plain).disabled(lines.isEmpty).help(lines.isEmpty ? "" : "Hear one")
            }
        }
        HStack(spacing: 8) {
            if skill.kind == .persona, skills.persona()?.id != skill.id || settings.petPersonaRotate {
                Button("Make this \(settings.petName)’s personality") { settings.petPersonaRotate = false; settings.petPersona = skill.id }.buttonStyle(PrimaryButtonStyle())
            }
            if !empty.isEmpty { Button("Fill \(empty.count) empty \(empty.count == 1 ? "area" : "areas")") { skills.save(skills.filled(skill)) }.buttonStyle(PrimaryButtonStyle()) }
            Button("Edit the lines") { PetSkillsWindow.shared.show(skill.id) }.buttonStyle(ChipButtonStyle())
        }
    }

    static func icon(_ condition: PetCondition?) -> String {
        switch condition {
        case .morningStart: return "sunrise.fill"
        case .lateNight: return "moon.stars.fill"
        case .weekEdge: return "calendar"
        case .dueToday: return "alarm.fill"
        case .hyperfocus: return "hourglass"
        case .roughPatch: return "cloud.rain.fill"
        case .onFire: return "flame.fill"
        case .longAway: return "door.left.hand.open"
        case nil: return "questionmark"
        }
    }
}
