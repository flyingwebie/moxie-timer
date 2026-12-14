import SwiftUI

struct CompanionDashboard: View {
    @Environment(AppSettings.self) private var settings
    @Environment(PetStore.self) private var pet
    @Environment(WidgetUI.self) private var ui
    @State private var section = "Pets"
    @State private var renaming = false

    var body: some View {
        @Bindable var settings = settings
        VStack(alignment: .leading, spacing: 15) {
            HStack {
                Text("Companions").font(.title2.bold())
                Spacer()
                Toggle("Show", isOn: $settings.petEnabled).toggleStyle(.switch).controlSize(.small)
                CircleIconButton(systemName: "xmark", size: 24, help: "Back to timers") { ui.home() }
            }
            ZStack {
                Landscape()
                HStack {
                    VStack(alignment: .leading, spacing: 12) {
                        if renaming {
                            TextField("Name", text: $settings.petName).textFieldStyle(.roundedBorder).onSubmit { renaming = false }
                        } else {
                            Button { renaming = true } label: {
                                HStack { Text(settings.petName).font(.system(size: 28, weight: .bold)).lineLimit(1); Image(systemName: "pencil") }
                            }.buttonStyle(.plain)
                        }
                        Text(settings.companion == "Classic" ? "Classic · " + pet.species.title : "Companion · " + settings.companion)
                        HStack {
                            Text("Level \(pet.level)").foregroundStyle(Theme.navy).padding(6).background(.white, in: Capsule())
                            Text("\(Int(pet.xp)) / \(Int(pet.xpForNextLevel)) XP").foregroundStyle(Theme.muted)
                        }.font(.caption.bold())
                        ProgressView(value: pet.progressToNext).tint(Theme.navy).frame(width: 315)
                    }
                    Spacer()
                    PetPortrait(size: 168, pose: pet.rewardVisible ? "Win" : "Pip")
                }.padding(.horizontal, 42)
            }.frame(height: 190).clipShape(.rect(cornerRadius: 16))
            Picker("Companions", selection: $section) {
                ForEach(["Pets","Wardrobe","Personality","Quest"], id: \.self) { Text($0) }
            }.pickerStyle(.segmented).labelsHidden()
            ScrollView {
                switch section {
                case "Wardrobe":
                    VStack(alignment: .leading) {
                        ForEach(PetAccessory.allCases) { accessory in
                            HStack {
                                Text(accessory.title)
                                Spacer()
                                if pet.unlocked.contains(accessory) {
                                    Button(settings.petAccessory == accessory.id ? "Wearing" : "Wear") { settings.petAccessory = accessory.id }
                                } else { Text("Level \(accessory.unlockLevel)").foregroundStyle(Theme.muted) }
                            }.padding(.vertical, 4)
                        }
                        Button("Use automatic accessories") { settings.petAccessory = "auto" }
                    }.padding(6)
                case "Personality":
                    VStack(alignment: .leading, spacing: 16) {
                        Picker("Voice style", selection: $settings.prompts.personality) {
                            ForEach(["Playful","Direct","Calm"], id: \.self) { Text($0) }
                        }.pickerStyle(.segmented)
                        Button("Voice & phrases") { ui.settingsPage = "Voice & phrases"; ui.route = .settings }
                        Button("Personalities and situation rules") { PetSkillsWindow.shared.show() }
                        Button("Companion settings") { ui.settingsPage = "Companions"; ui.route = .settings }
                    }.padding()
                case "Quest":
                    QuestProgress(compact: false).padding(6)
                    Toggle("Show daily quest", isOn: $settings.showQuest)
                default:
                    CompanionPicker()
                    Text("Your level and accessories stay with you.").foregroundStyle(Theme.muted).padding(.top, 6)
                }
            }.frame(maxHeight: .infinity)
        }.padding(.horizontal, 18).padding(.bottom, 16)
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

struct QuestProgress: View {
    let compact: Bool
    @Environment(AppSettings.self) private var settings
    @Environment(WidgetUI.self) private var ui
    @Environment(PetStore.self) private var pet
    @Environment(HistoryStore.self) private var history
    @Environment(TimerStore.self) private var timer
    @Environment(Clock.self) private var clock

    var body: some View {
        @Bindable var settings = settings
        let now = clock.now
        let complete = pet.rewardDay == StatsStore.key(now)
        let day = Calendar.current.dateInterval(of: .day, for: now)!
        let entries = history.entries.filter { $0.start < day.end && $0.end > day.start } + timer.openEntries(at: now)
        let client = entries.contains { $0.hasCategory && $0.end > day.start }
        let clear = ReviewDay.gaps(entries, on: now, settings: settings).isEmpty
        let invoice = settings.quest == .invoice
        let progress = complete ? 1.0 : (invoice ? Double((client ? 1 : 0) + (clear ? 1 : 0))/3 : 0)
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Label(complete ? "Quest complete!   +20 XP" : "Today’s quest", systemImage: complete ? "star.fill" : "flag")
                    .fontWeight(.semibold).foregroundStyle(Theme.navy)
                Spacer()
                if !complete {
                    Menu("Change") { ForEach(DailyQuest.allCases, id: \.self) { quest in
                        Button(quest.rawValue) { settings.quest = quest }
                    } }.menuStyle(.borderlessButton).fixedSize()
                }
            }
            Button {
                if invoice { ui.reviewDate = now; ui.route = .review } else { ui.home(.focus) }
            } label: {
                HStack { Text(settings.quest.rawValue).font(.headline); Spacer(); Image(systemName: "chevron.right") }.contentShape(Rectangle())
            }.buttonStyle(.plain)
            ProgressView(value: progress).tint(Theme.mint)
            if !compact && invoice {
                Label("Start a client timer", systemImage: client || complete ? "checkmark.circle.fill" : "circle")
                Label("Account for missing time", systemImage: clear || complete ? "checkmark.circle.fill" : "circle")
                Label("Review your day", systemImage: complete ? "checkmark.circle.fill" : "circle")
            }
        }
    }
}

struct QuestWin: View {
    @Environment(PetStore.self) private var pet
    @Environment(WidgetUI.self) private var ui
    var body: some View {
        HStack {
            PetPortrait(size: 94, pose: "Win")
            VStack(alignment: .leading, spacing: 8) {
                Text("Quest complete!").font(.title2.bold())
                Text(pet.question(.win) ?? "You reached today’s goal.")
                HStack {
                    Text("✦  +20 XP").foregroundStyle(.yellow).bold()
                    Spacer()
                    Button("View day") { pet.rewardVisible = false; ui.reviewDate = .now; ui.expand(route: .review) }
                }
            }
            Button { pet.rewardVisible = false } label: { Image(systemName: "xmark") }
        }.buttonStyle(.plain).padding().frame(width: 440).foregroundStyle(.white).background(Theme.night, in: .rect(cornerRadius: 20))
    }
}
