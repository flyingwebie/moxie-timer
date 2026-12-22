import SwiftUI

/// Who the pet is and how it sounds. Every change here is said by the pet right away.
struct PersonalityPanel: View {
    let stage: PetStage
    @Environment(PetStore.self) private var pet
    @Environment(PetVoice.self) private var voice
    @Environment(PetSkillStore.self) private var skills
    @Environment(AppSettings.self) private var settings
    @Environment(WidgetUI.self) private var ui
    @State private var moment = Moment.back
    @State private var index = 0

    /// Everything that changes what it says or how. A new value means: say something.
    private struct Setup: Equatable {
        var persona: String, rotate: Bool, style: String, engine: String, names: Bool, moment: Moment
    }
    private var setup: Setup {
        Setup(persona: skills.persona()?.id ?? PetSkillStore.quietID, rotate: settings.petPersonaRotate, style: settings.prompts.personality,
              engine: settings.petVoiceEngine, names: settings.prompts.sayNames, moment: moment)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            personas
            tryIt
            HStack(alignment: .top, spacing: 12) {
                style
                sound
            }
            recent
        }
        .onChange(of: setup) { index = 0; speak() }
    }

    // MARK: Who

    private var personas: some View {
        @Bindable var settings = settings
        return VStack(alignment: .leading, spacing: 8) {
            HStack {
                CapsLabel("Who is \(settings.petName)?")
                Spacer()
                Toggle("Someone new every day", isOn: $settings.petPersonaRotate).toggleStyle(.switch).controlSize(.mini).font(.system(size: 12))
            }
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 8), count: 4), spacing: 8) {
                ForEach(skills.personas) { persona in
                    let on = skills.persona()?.id == persona.id
                    card(persona.name, quote(persona), icon: Self.icon(persona), on: on, today: on && settings.petPersonaRotate) {
                        choose(persona.id)
                    }.contextMenu { Button("Edit what it says…") { PetSkillsWindow.shared.show(persona.id) } }
                }
                card("Quiet", "Emoji only. No words.", icon: "moon.zzz.fill", on: skills.isQuiet, today: false) { choose(PetSkillStore.quietID) }
            }
        }
    }

    private func choose(_ id: String) {
        settings.petPersonaRotate = false
        if settings.petPersona == id { index += 1; speak() } else { settings.petPersona = id }
        if id == PetSkillStore.quietID { stage.say("💜", voice: nil) }
    }

    private func quote(_ persona: PetSkill) -> String {
        guard let line = persona.examples[.praise]?.first(where: { !$0.contains("{") }) else { return String(persona.instructions.prefix(70)) }
        return "“" + PetSpeech.display(line) + "”"
    }

    static func icon(_ skill: PetSkill) -> String {
        switch skill.template ?? "" {
        case "coach": return "figure.run"
        case "hype-friend": return "party.popper.fill"
        case "calm-mentor": return "leaf.fill"
        case "drill-sergeant": return "megaphone.fill"
        case "dry-sarcastic": return "theatermasks.fill"
        case "italian-nonna": return "fork.knife"
        default: return "face.smiling.fill"
        }
    }

    private func card(_ title: String, _ detail: String, icon: String, on: Bool, today: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            VStack(alignment: .leading, spacing: 5) {
                HStack(spacing: 6) {
                    Image(systemName: icon).font(.system(size: 11)).foregroundStyle(on ? .white : Theme.navy)
                        .frame(width: 24, height: 24).background(on ? Theme.navy : Theme.lavender, in: Circle())
                    Text(title).font(.system(size: 12.5, weight: .bold)).foregroundStyle(Theme.ink).lineLimit(1).minimumScaleFactor(0.85)
                    Spacer(minLength: 0)
                    if today { Text("Today").font(.system(size: 9.5, weight: .bold)).foregroundStyle(Theme.navy) }
                }
                Text(detail).font(.system(size: 11.5)).foregroundStyle(Theme.muted).lineLimit(2, reservesSpace: true).multilineTextAlignment(.leading)
            }
            .padding(9).frame(maxWidth: .infinity, alignment: .leading)
            .background(on ? Theme.lavender : Theme.cream, in: .rect(cornerRadius: 13))
            .overlay { RoundedRectangle(cornerRadius: 13).strokeBorder(on ? Theme.navy : Theme.border, lineWidth: on ? 1.5 : 1) }
            .contentShape(Rectangle())
        }.buttonStyle(.plain).accessibilityAddTraits(on ? .isSelected : [])
    }

    // MARK: Try it

    private var samples: [(template: String, text: String)] { pet.samples(moment, settings: settings) }

    private var tryIt: some View {
        let samples = samples, rules = pet.activeRules(moment).map(\.name)
        let current = samples.isEmpty ? nil : samples[index % samples.count]
        return VStack(alignment: .leading, spacing: 9) {
            HStack {
                CapsLabel("What it says when…")
                Spacer()
                if !rules.isEmpty { Label("Now: " + rules.joined(separator: " + "), systemImage: "bolt.fill").font(.system(size: 11, weight: .semibold)).foregroundStyle(Theme.navy).help("Situation rules that apply right now") }
            }
            TagFlow(spacing: 6) {
                ForEach(Moment.allCases.filter { $0 != .reaction }, id: \.self) { item in
                    let on = item == moment
                    Button { if on { index += 1; speak() } else { moment = item } } label: {
                        Text(item.tryTitle).font(.system(size: 12, weight: on ? .bold : .medium)).foregroundStyle(on ? .white : Theme.ink)
                            .padding(.horizontal, 11).frame(height: 28).background(on ? Theme.navy : Theme.cream, in: Capsule())
                            .overlay { if !on { Capsule().strokeBorder(Theme.border) } }.contentShape(Capsule())
                    }.buttonStyle(.plain)
                }
            }
            HStack(spacing: 8) {
                Text(current.map { PetSpeech.display($0.text) } ?? (skills.isQuiet ? "Quiet pets use emoji only." : "No line for this yet."))
                    .font(.system(size: 14, weight: .semibold, design: .rounded)).fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 6)
                if let current {
                    let loved = settings.prompts.favorites.contains(current.template)
                    icon(loved ? "heart.fill" : "heart", loved ? "Remove from favourites" : "Say this one more often", tint: loved ? .pink : Theme.muted) {
                        if loved { settings.prompts.favorites.remove(current.template) } else { settings.prompts.favorites.insert(current.template) }
                    }
                    icon("hand.thumbsdown", "Never say this again", tint: Theme.muted) {
                        settings.prompts.retired.insert(current.template)
                        settings.prompts.favorites.remove(current.template)
                        speak()
                    }
                }
                Button { index += 1; speak() } label: { Label("Another", systemImage: "arrow.clockwise") }.buttonStyle(ChipButtonStyle()).disabled(samples.isEmpty)
                Button { if voice.isSpeaking || voice.isGenerating { voice.stop() } else if let current { voice.preview(current.text) } } label: {
                    Label(voice.isSpeaking || voice.isGenerating ? "Stop" : "Hear it", systemImage: voice.isSpeaking || voice.isGenerating ? "stop.fill" : "play.fill")
                }.buttonStyle(PrimaryButtonStyle()).disabled(current == nil)
            }.padding(12).background(Theme.lavender, in: .rect(cornerRadius: 13))
        }
    }

    private func icon(_ name: String, _ help: String, tint: Color, action: @escaping () -> Void) -> some View {
        Button(action: action) { Image(systemName: name).font(.system(size: 13)).foregroundStyle(tint).frame(width: 26, height: 26).contentShape(Rectangle()) }
            .buttonStyle(.plain).help(help).accessibilityLabel(help)
    }

    private func speak() {
        let samples = samples
        guard !samples.isEmpty else { return }
        stage.say(samples[index % samples.count].text, voice: voice)
    }

    // MARK: How

    private var style: some View {
        VStack(alignment: .leading, spacing: 7) {
            CapsLabel("Mood of the words")
            ForEach([("Playful", "Jokes first, then work"), ("Direct", "Short and clear"), ("Calm", "Gentle, no hurry")], id: \.0) { name, note in
                let on = settings.prompts.personality == name
                Button { if on { index += 1; speak() } else { settings.prompts.personality = name } } label: {
                    HStack(spacing: 8) {
                        Image(systemName: on ? "largecircle.fill.circle" : "circle").foregroundStyle(on ? Theme.navy : Theme.muted)
                        VStack(alignment: .leading, spacing: 1) {
                            Text(name).font(.system(size: 13, weight: .semibold))
                            Text(note).font(.system(size: 11.5)).foregroundStyle(Theme.muted)
                        }
                        Spacer(minLength: 0)
                    }.contentShape(Rectangle())
                }.buttonStyle(.plain)
            }
        }.padding(12).frame(maxWidth: .infinity, alignment: .topLeading).background(Theme.cream, in: .rect(cornerRadius: 13))
    }

    private var sound: some View {
        @Bindable var settings = settings
        return VStack(alignment: .leading, spacing: 7) {
            CapsLabel("Voice")
            OptionMenu(title: voice.engine == .off ? "Silent" : voice.engine.title) {
                Button("Silent") { settings.petVoiceEngine = PetVoice.Engine.off.rawValue }
                Button(PetVoice.Engine.system.title) { settings.petVoiceEngine = PetVoice.Engine.system.rawValue }
                if voice.engine.isLocal { Button(voice.engine.title) {} }
                Divider()
                Button("All voices and downloads…") { ui.settingsPage = "Voice & phrases"; ui.route = .settings }
            }
            slider("Volume", value: $settings.petVoiceVolume, in: 0...1)
            slider("Speed", value: $settings.petVoiceSpeed, in: 0.6...1.6)
            Text(voice.playbackStatus).font(.system(size: 11)).foregroundStyle(Theme.muted)
            if voice.engine != .off { MusicControl(compact: true, tryIt: speak) }
            Toggle("Use my name and task names", isOn: $settings.prompts.sayNames).toggleStyle(.switch).controlSize(.mini).font(.system(size: 12))
        }.padding(12).frame(maxWidth: .infinity, alignment: .topLeading).background(Theme.cream, in: .rect(cornerRadius: 13))
    }

    private func slider(_ title: String, value: Binding<Double>, in range: ClosedRange<Double>) -> some View {
        HStack(spacing: 8) {
            Text(title).font(.system(size: 12)).frame(width: 48, alignment: .leading)
            Slider(value: value, in: range) { editing in if !editing { speak() } }.controlSize(.small).accessibilityLabel(title)
        }
    }

    // MARK: Said before

    @ViewBuilder private var recent: some View {
        if !pet.recentLines.isEmpty {
            DisclosureGroup("What it said lately") {
                VStack(spacing: 0) {
                    ForEach(pet.recentLines) { message in
                        let key = message.template
                        let loved = settings.prompts.favorites.contains(key), retired = settings.prompts.retired.contains(key)
                        HStack(spacing: 6) {
                            Text(message.text).strikethrough(retired).font(.system(size: 12.5)).frame(maxWidth: .infinity, alignment: .leading)
                            icon(loved ? "heart.fill" : "heart", loved ? "Remove from favourites" : "Say this one more often", tint: loved ? .pink : Theme.muted) {
                                if loved { settings.prompts.favorites.remove(key) } else { settings.prompts.favorites.insert(key); settings.prompts.retired.remove(key) }
                            }
                            icon(retired ? "arrow.uturn.backward" : "hand.thumbsdown", retired ? "Allow it again" : "Never say this again", tint: Theme.muted) {
                                if retired { settings.prompts.retired.remove(key) } else { settings.prompts.retired.insert(key); settings.prompts.favorites.remove(key) }
                            }
                        }.padding(.vertical, 3)
                        Divider()
                    }
                }.padding(.top, 6)
            }.font(.system(size: 13, weight: .semibold))
        }
    }
}

extension Moment {
    /// Finishes "What it says when…".
    var tryTitle: String {
        switch self {
        case .missed: return "I forgot the timer"
        case .change: return "I switch task"
        case .check: return "It checks in"
        case .back: return "I’m back on it"
        case .focus: return "A focus block ends"
        case .review: return "It’s time to review"
        case .win: return "A quest is done"
        case .next: return "Nothing is running"
        case .reaction: return "Hello and reactions"
        }
    }
}
