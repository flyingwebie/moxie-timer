import SwiftUI

/// The pet's home: the pet itself on the left, always in view, and everything you can change on the right.
struct CompanionDashboard: View {
    @Environment(AppSettings.self) private var settings
    @Environment(WidgetUI.self) private var ui
    @Environment(PetVoice.self) private var voice
    @State private var section = Section.pets
    @State private var stage = PetStage()

    enum Section: String, CaseIterable, Identifiable {
        case pets = "Pets", wardrobe = "Wardrobe", personality = "Personality", skills = "Skills", quests = "Quests", coach = "Coach"
        var id: String { rawValue }
        var icon: String {
            switch self {
            case .pets: return "pawprint.fill"
            case .wardrobe: return "tshirt.fill"
            case .personality: return "theatermasks.fill"
            case .skills: return "text.bubble.fill"
            case .quests: return "flag.checkered"
            case .coach: return "lightbulb.fill"
            }
        }
    }

    init(section: Section = .pets, stage: PetStage? = nil) {
        _section = State(initialValue: section)
        _stage = State(initialValue: stage ?? PetStage())
    }

    var body: some View {
        @Bindable var settings = settings
        let narrow = ui.expandedSize.width < 860
        let layout = narrow ? AnyLayout(VStackLayout(spacing: 14)) : AnyLayout(HStackLayout(alignment: .top, spacing: 18))
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text("Companions").font(.title2.bold())
                Spacer()
                Toggle("Show", isOn: $settings.petEnabled).toggleStyle(.switch).controlSize(.small)
                CircleIconButton(systemName: "xmark", size: 24, help: "Back to timers") { ui.home() }
            }
            layout {
                PetStageView(stage: stage, sideways: narrow).frame(width: narrow ? nil : 300).frame(height: narrow ? 262 : nil).frame(maxHeight: narrow ? nil : .infinity)
                VStack(alignment: .leading, spacing: 14) {
                    tabs
                    ScrollView {
                        Group {
                            switch section {
                            case .pets: PetsPanel()
                            case .wardrobe: WardrobePanel(stage: stage)
                            case .personality: PersonalityPanel(stage: stage)
                            case .skills: SkillsPanel(stage: stage)
                            case .quests: QuestBoard()
                            case .coach: CoachPanel()
                            }
                        }.frame(maxWidth: .infinity, alignment: .leading).padding(.bottom, 8)
                    }
                }.frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }.padding(.horizontal, 18).padding(.bottom, 16)
            .onAppear(perform: open)
            .onChange(of: ui.petSection) { open() }
            .onChange(of: section) { stage.trying = nil }
            .onDisappear { voice.stop() }
    }

    private func open() {
        guard let wanted = ui.petSection else { return }
        section = Section(rawValue: wanted) ?? section
        ui.petSection = nil
    }

    private var tabs: some View {
        HStack(spacing: 4) {
            ForEach(Section.allCases) { item in
                let on = item == section
                Button { section = item } label: {
                    VStack(spacing: 4) {
                        Image(systemName: item.icon).font(.system(size: 14)).frame(height: 17)
                        Text(item.rawValue).font(.system(size: 11.5, weight: on ? .bold : .medium)).lineLimit(1)
                    }
                    .foregroundStyle(on ? .white : Theme.muted)
                    .frame(maxWidth: .infinity).frame(height: 48)
                    .background(on ? Theme.navy : .clear, in: .rect(cornerRadius: 11))
                    .contentShape(Rectangle())
                }.buttonStyle(.plain).accessibilityAddTraits(on ? .isSelected : [])
            }
        }.padding(4).background(Theme.pill, in: .rect(cornerRadius: 14))
    }
}

/// All the pets, and how the level and pets are earned.
private struct PetsPanel: View {
    @Environment(PetStore.self) private var pet
    @Environment(AppSettings.self) private var settings
    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            CompanionPicker()
            Text("Your level, clothes and quests stay with you when you change pet.").font(.system(size: 12)).foregroundStyle(Theme.muted)
            VStack(alignment: .leading, spacing: 9) {
                CapsLabel("How \(settings.petName) grows")
                LazyVGrid(columns: [GridItem(.flexible(), spacing: 18), GridItem(.flexible())], alignment: .leading, spacing: 8) {
                    earn("timer", "Focus in a block", "+1 a minute")
                    earn("scope", "Finish a focus block", "+10")
                    earn("checkmark.circle", "Finish a task or ticket", "+20")
                    earn("arrow.uturn.backward", "Come back after drifting", "+5")
                    earn("flag.checkered", "Main quest", "+\(DailyQuest.mainXP)")
                    earn("hand.thumbsup", "Say yes at a check-in", "+2")
                }
            }.padding(14).frame(maxWidth: .infinity, alignment: .leading).background(Theme.cream, in: .rect(cornerRadius: 14))
        }
    }

    private func earn(_ icon: String, _ text: String, _ reward: String) -> some View {
        HStack(spacing: 7) {
            Image(systemName: icon).font(.system(size: 12)).foregroundStyle(Theme.navy).frame(width: 17)
            Text(text).font(.system(size: 12.5)).lineLimit(1)
            Spacer(minLength: 4)
            Text(reward + " XP").font(.system(size: 11.5, weight: .bold)).foregroundStyle(Theme.mint).fixedSize()
        }
    }
}

/// The same collection and selection behavior in Pets and Settings.
struct CompanionPicker: View {
    @Environment(AppSettings.self) private var settings
    @Environment(PetStore.self) private var pet

    var body: some View {
        LazyVGrid(columns: Array(repeating: GridItem(.flexible()), count: 4), spacing: 8) {
            ForEach(PetPortrait.names + ["Classic"], id: \.self) { name in
                let active = settings.companion == name
                Button {
                    settings.chooseCompanion(name, classic: pet.species)
                } label: {
                    VStack(spacing: 0) {
                        PetPortrait(size: 72, preview: active ? nil : name)
                        Text(name).font(.system(size: 12, weight: .semibold))
                    }.frame(maxWidth: .infinity).frame(height: 102)
                    .background(active ? Theme.lavender : Theme.cream, in: .rect(cornerRadius: 13))
                    .overlay {
                        if active { RoundedRectangle(cornerRadius: 13).strokeBorder(Theme.navy) }
                    }
                    .overlay(alignment: .topTrailing) {
                        if active { Image(systemName: "checkmark.circle.fill").foregroundStyle(Theme.navy).padding(5) }
                    }
                }.buttonStyle(.plain).accessibilityLabel(name)
                    .accessibilityAddTraits(active ? .isSelected : [])
            }
        }
        if settings.companion == "Classic" {
            CapsLabel("Classic pets").padding(.top, 12)
            SpeciesPicker(selection: Binding(get: { settings.petSpecies }, set: { id in
                guard let species = PetSpecies(rawValue: id), pet.isUnlocked(species) else { return }
                settings.chooseCompanion("Classic", classic: species)
            }))
        }
    }
}

struct QuestWin: View {
    var tail = BubbleShape.Tail.none
    @Environment(PetStore.self) private var pet
    @Environment(WidgetUI.self) private var ui
    var body: some View {
        ComicBubble(tail: tail, tint: .yellow, padding: 16) {
            VStack(alignment: .leading, spacing: 9) {
                HStack(alignment: .top) {
                    Text(pet.reward?.chest == true ? "Weekly chest open!" : "Quest complete!").font(.system(size: 20, weight: .black, design: .rounded)).foregroundStyle(Theme.navy)
                    Spacer()
                    Button { pet.rewardVisible = false } label: { Image(systemName: "xmark").font(.system(size: 9, weight: .bold)) }
                        .buttonStyle(.plain).accessibilityLabel("Dismiss")
                }
                ComicText(pet.question(.win) ?? "You reached today’s goal.")
                HStack {
                    Text("✦  +\(pet.reward?.xp ?? DailyQuest.mainXP) XP").font(.system(size: 13, weight: .heavy, design: .rounded)).foregroundStyle(Theme.onBreak)
                    Spacer()
                    Button("View day") { pet.rewardVisible = false; ui.reviewDate = .now; ui.expand(route: .review) }.buttonStyle(ComicButtonStyle())
                }
            }
        }.frame(width: 340)
    }
}

/// The pet's latest line inside the open widget: the pet with its speech bubble.
struct CompanionMessage: View {
    var size: CGFloat = 62
    @Environment(PetStore.self) private var pet
    @Environment(AppSettings.self) private var settings
    @Environment(CallDetector.self) private var calls
    @Environment(ActivityWatcher.self) private var activity
    var body: some View {
        if settings.petEnabled, settings.prompts.enabled, !calls.inCall, let line = pet.line,
           !pet.rewardVisible, !activity.checkInDue, activity.nudge != .prompted, activity.drift != .prompted {
            PetSays(size: size) {
                HStack(alignment: .top, spacing: 8) {
                    ComicText(line, size: 13.5)
                    Button { pet.clearLine() } label: {
                        Image(systemName: "xmark").font(.system(size: 9, weight: .bold)).foregroundStyle(Theme.muted)
                    }.buttonStyle(.plain).accessibilityLabel("Dismiss pet message")
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading).padding(.horizontal, 16).padding(.vertical, 10)
        }
    }
}
