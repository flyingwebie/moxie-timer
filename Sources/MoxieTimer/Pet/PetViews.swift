import SwiftUI

struct PetSettingsSection: View {
    @Environment(PetStore.self) private var pet
    @Environment(WidgetUI.self) private var ui
    @Environment(AppSettings.self) private var settings
    @Environment(AIService.self) private var ai
    @Environment(PetSkillStore.self) private var skills

    var body: some View {
        @Bindable var settings = settings

        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text("Your companion").font(.headline)
                Spacer()
                Toggle("Show companion", isOn: $settings.petEnabled)
                Toggle("Show daily quest", isOn: $settings.showQuest)
            }.toggleStyle(.switch).controlSize(.small).padding(.bottom, 6)
            CompanionPicker()
            HStack(spacing: 12) {
                Text("Name")
                TextField(settings.companion, text: $settings.petName).textFieldStyle(.roundedBorder)
                    .frame(maxWidth: 186)
                Spacer()
                Button("Open collection") { ui.home(.pet) }.buttonStyle(ChipButtonStyle())
                Button("Coach") { ui.openCoach() }.buttonStyle(ChipButtonStyle())
                Button("Voice & phrases") { ui.settingsPage = "Voice & phrases" }.buttonStyle(ChipButtonStyle())
            }.padding(.vertical, 8)
            Divider()
            HStack {
                Text("Wardrobe")
                OptionMenu(title: settings.petAccessory == "auto" ? "Automatic" : pet.accessory.title) {
                    Button("Automatic") { settings.petAccessory = "auto" }
                    ForEach(pet.unlocked) { item in
                        Button(item.title) { settings.petAccessory = item.rawValue }
                    }
                }.frame(width: 155)
                Spacer()
                Text("Persona")
                OptionMenu(title: skills.persona()?.name ?? "Quiet (emoji only)") {
                    ForEach(skills.personas) { persona in
                        Button(persona.name) { settings.petPersona = persona.id }
                    }
                    Divider()
                    Button("Quiet (emoji only)") { settings.petPersona = PetSkillStore.quietID }
                }.frame(width: 170).disabled(settings.petPersonaRotate)
            }.padding(.vertical, 4)
            Toggle("Surprise me: a different persona each day", isOn: $settings.petPersonaRotate)
                .toggleStyle(.switch).tint(Theme.navy).controlSize(.small).font(.system(size: 12))
            HStack(spacing: 8) {
                Text(skillsSummary)
                    .font(.system(size: 10))
                    .foregroundStyle(Theme.faint)
                    .fixedSize(horizontal: false, vertical: true)
                Spacer()
                Button("Manage skills…") { PetSkillsWindow.shared.show() }.controlSize(.small)
            }

            HStack {
                Text("Your name").font(.system(size: 12))
                Spacer()
                FieldBox { TextField("David", text: $settings.petUserName).textFieldStyle(.plain).font(.system(size: 12)) }
                    .frame(width: 150)
            }
            HStack {
                Text("Call my name first").font(.system(size: 12))
                Spacer()
                Picker("Call my name first", selection: $settings.petCallMode) {
                    Text("Off").tag("off")
                    Text("When nudging me").tag("nudges")
                    Text("Every line").tag("all")
                }
                .labelsHidden()
                .frame(width: 150)
            }
            if settings.petCallMode != "off" {
                HStack {
                    Text("Hot word").font(.system(size: 12))
                    Spacer()
                    FieldBox { TextField("listen up", text: $settings.petCallWord).textFieldStyle(.plain).font(.system(size: 12)) }
                        .frame(width: 150)
                }
                Text(callPreview)
                    .font(.system(size: 10))
                    .foregroundStyle(Theme.faint)
                    .fixedSize(horizontal: false, vertical: true)
            }

            Toggle("Let AI write fresh lines for my skills", isOn: $settings.petUseAI)
                .toggleStyle(.switch).tint(Theme.navy).controlSize(.small).font(.system(size: 12))
                .disabled(!ai.hasEnabledEngine)
            Text(settings.petUseAI
                 ? "Lines for your persona and situation rules are rewritten once a day. Big moments also get a line written on the spot (at most once a minute), using the time, your progress today and what the pet said recently."
                 : "Your skills' example lines and the built-in lines are used. Turn on AI for fresh lines every day, in any language.")
                .font(.system(size: 10))
                .foregroundStyle(Theme.faint)
                .fixedSize(horizontal: false, vertical: true)

            PetLinesWriter()
        }
    }

    private var callPreview: String {
        let sample = PetSpeech.calling("Back to your task.", name: settings.petUserName, word: settings.petCallWord)
        let when = settings.petCallMode == "all" ? "Every line starts" : "Nudges (drifting, timer off) start"
        return settings.petUserName.trimmingCharacters(in: .whitespaces).isEmpty && settings.petCallWord.trimmingCharacters(in: .whitespaces).isEmpty
            ? "Add your name or a hot word."
            : "\(when) like this: “\(PetSpeech.display(sample))” The call keeps the line's emotion."
    }

    private var skillsSummary: String {
        let rules = skills.situations.filter(\.enabled).count
        let persona = settings.petPersonaRotate ? "Today: \(skills.persona()?.name ?? "Quiet")" : "\(skills.personas.count) personas"
        return "\(persona) · \(rules) situation rule\(rules == 1 ? "" : "s") on. Skills change what the pet says and when."
    }
}

/// Grid of live previews to choose the pet. Locked pets show what earns them.
struct SpeciesPicker: View {
    @Binding var selection: String
    var compact = false
    @Environment(PetStore.self) private var pet

    var body: some View {
        TimelineView(.animation(minimumInterval: 1.0 / 15)) { context in
            let time = context.date.timeIntervalSinceReferenceDate
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 6), count: compact ? 5 : 3), spacing: 6) {
                ForEach(PetSpecies.allCases) { species in
                    let unlocked = pet.isUnlocked(species)
                    let selected = pet.species == species
                    Button { if unlocked { selection = species.rawValue } } label: {
                        VStack(spacing: 2) {
                            ZStack(alignment: .bottomTrailing) {
                                PetBlob(expression: selected ? .happy : (unlocked ? .idle : .sleeping), mood: 80, accessory: .none,
                                        time: unlocked ? time : 0, species: species, level: 6)
                                    .frame(width: compact ? 30 : 40, height: compact ? 30 : 40)
                                    .saturation(unlocked ? 1 : 0)
                                    .opacity(unlocked ? 1 : 0.45)
                                if !unlocked {
                                    Image(systemName: "lock.fill")
                                        .font(.system(size: 8, weight: .bold))
                                        .foregroundStyle(.white)
                                        .padding(3)
                                        .background(Circle().fill(Theme.ink.opacity(0.7)))
                                }
                            }
                            if !compact {
                                Text(species.title)
                                    .font(.system(size: 10, weight: selected ? .bold : .regular))
                                    .foregroundStyle(unlocked ? (selected ? Theme.ink : Theme.muted) : Theme.faint)
                                if !unlocked {
                                    Text(species.requirement.label)
                                        .font(.system(size: 9, weight: .semibold))
                                        .foregroundStyle(Theme.onBreak)
                                }
                            }
                        }
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 6)
                        .background(RoundedRectangle(cornerRadius: 10).fill(selected ? Theme.navy.opacity(0.08) : .clear))
                        .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(selected ? Theme.navy.opacity(0.5) : Theme.border))
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .help(unlocked ? species.title : "\(species.title) — unlock at \(species.requirement.label) (\(Int(pet.progress(toward: species) * 100))% there)")
                }
            }
        }
    }
}

/// Pet & Voice tab: status and controls for the AI-written lines of the pet's skills.
struct PetLinesWriter: View {
    @Environment(AppSettings.self) private var settings
    @Environment(AIService.self) private var ai
    @Environment(PetLineLibrary.self) private var library
    @Environment(PetSkillStore.self) private var skills

    var body: some View {
        @Bindable var settings = settings
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 8) {
                VStack(alignment: .leading, spacing: 1) {
                    Text("AI-written lines").font(.system(size: 12))
                    Text(status).font(.system(size: 10)).foregroundStyle(Theme.faint)
                }
                Spacer()
                if library.isWriting {
                    ProgressView().controlSize(.small)
                } else {
                    if library.totalLines > 0 {
                        Button("Forget") { library.reset() }.controlSize(.small)
                            .help("Use the skills' example lines and the built-in lines until the next rewrite.")
                    }
                    Button("Rewrite now") { Task { await library.write() } }
                        .buttonStyle(PrimaryButtonStyle())
                        .controlSize(.small)
                        .disabled(!library.canWrite)
                }
            }
            HStack {
                Text("Write with").font(.system(size: 12))
                Spacer()
                Picker("Write with", selection: $settings.petWriterEngine) {
                    Text("Engine order below").tag("")
                    ForEach(AIEngine.allCases) { engine in Text(engine.title).tag(engine.rawValue) }
                }
                .labelsHidden()
                .frame(width: 170)
            }
            if let progress = library.progress {
                note(progress + " This can take a minute.")
            } else if !settings.petUseAI {
                note("Turn on “Let AI write fresh lines” above to rewrite lines every day.")
            } else if skills.isQuiet && !settings.petPersonaRotate {
                note("Quiet only uses emoji, so there's nothing to write.")
            } else {
                note("Every day: \(PetLineLibrary.personaLines) lines per moment for your persona and \(PetLineLibrary.ruleLines) per moment for each situation rule. The engine picked here is tried first, then the engines below. Claude, Codex, Gemini or a good Ollama model write livelier lines than Apple's on-device model.")
            }
            if let error = library.lastError {
                Text(error).font(.system(size: 10)).foregroundStyle(Theme.onBreak).fixedSize(horizontal: false, vertical: true)
            }
            if let persona = skills.persona(), library.entry(for: persona) != nil {
                DisclosureGroup("See today's \(persona.name) lines") { lineList(persona).padding(.top, 4) }
                    .font(.system(size: 11))
            }
        }
    }

    private var status: String {
        guard let last = library.lastWritten else { return "None yet. The skills' examples and built-in lines are used." }
        let date = last.writtenAt.formatted(date: .abbreviated, time: .shortened)
        return "\(library.totalLines) lines · last written \(date)\(last.engine.map { " by \($0)" } ?? "")"
    }

    private func lineList(_ persona: PetSkill) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            ForEach(PetEvent.allCases, id: \.self) { event in
                if let lines = library.lines(for: event, persona: persona) {
                    VStack(alignment: .leading, spacing: 1) {
                        Text(event.title).font(.system(size: 10, weight: .semibold)).foregroundStyle(Theme.muted)
                        ForEach(lines, id: \.self) { line in
                            Text("• " + PetSpeech.display(line))
                                .font(.system(size: 11))
                                .foregroundStyle(Theme.ink)
                                .help(line)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    }
                }
            }
        }
        .textSelection(.enabled)
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func note(_ text: String) -> some View {
        Text(text).font(.system(size: 10)).foregroundStyle(Theme.faint).fixedSize(horizontal: false, vertical: true)
    }
}

extension PetEvent {
    /// For the line list in Settings.
    var title: String {
        switch self {
        case .hello: return "Saying hello"
        case .warmupDone: return "Warm-up done"
        case .blockDone: return "Focus block done"
        case .taskDone: return "Task done"
        case .focusMilestone: return "Long focus stretch"
        case .cameBack: return "Came back from a distraction"
        case .checkInYes: return "Still on task"
        case .levelUp: return "Level up"
        case .newPet: return "New pet unlocked"
        case .driftStart: return "Drifting"
        case .driftFirm: return "Drifting for 2 minutes"
        case .driftPrompt: return "Drifting for 5 minutes"
        case .notTracking: return "Working without a timer"
        case .breakStart: return "Break starts"
        case .breakOver: return "Break over"
        case .welcomeBack: return "Back at the Mac"
        }
    }
}
