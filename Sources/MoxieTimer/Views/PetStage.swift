import SwiftUI

/// What the pet on the left of its page is trying out: a line, a voice, something from the wardrobe.
@MainActor @Observable
final class PetStage {
    var line: String?
    var trying: PetAccessory?
    /// Changes when it says something new, so the pet talks even when the words are the same.
    private(set) var takes = 0
    var outLoud = UserDefaults.standard.object(forKey: "petTryOutLoud") as? Bool ?? true {
        didSet { UserDefaults.standard.set(outLoud, forKey: "petTryOutLoud") }
    }
    private(set) var isTalking = false

    /// Shows a line in the bubble and, when sound is on, says it with the current voice.
    func say(_ text: String, voice: PetVoice?) {
        let shown = PetSpeech.display(text)
        guard !shown.isEmpty else { return }
        line = shown
        takes += 1
        let take = takes
        isTalking = true
        // A pet that's set to silent stays silent; "Hear it" still plays.
        if outLoud, let voice, voice.engine != .off { voice.speak(text) }
        Task { [weak self] in
            try? await Task.sleep(for: .seconds(max(2.5, Double(shown.split(separator: " ").count) * 0.4)))
            if self?.takes == take { self?.isTalking = false }
        }
    }
}

extension PetStore {
    /// Lines it could say at this moment as things are set now, with sample details filled in. `template` finds it again to favourite or retire it.
    func samples(_ moment: Moment, settings: AppSettings) -> [(template: String, text: String)] {
        choices(moment).filter { !settings.prompts.retired.contains($0) }.compactMap { line in
            PhraseFacts.sample.render(line, for: moment).map { (line, settings.privatePetText($0)) }
        }
    }
}

struct PetStageView: View {
    let stage: PetStage
    /// Pet on the left and its card on the right, for narrow windows.
    var sideways = false
    @Environment(AppSettings.self) private var settings
    @Environment(PetStore.self) private var pet
    @Environment(PetVoice.self) private var voice
    @Environment(StatsStore.self) private var stats
    @Environment(PetSkillStore.self) private var skills
    @Environment(Clock.self) private var clock
    @State private var renaming = false
    @FocusState private var nameFocused: Bool

    private static let about = [
        "Pip": "A fox who loves a fresh start.", "Bud": "A sprout that grows on finished blocks.", "Luna": "An owl who keeps you company late.",
        "Mochi": "A cat with firm views on naps.", "Zig": "A small dragon, big on deadlines.", "Boo": "A friendly ghost. Haunts lost minutes.",
        "Byte": "A robot that runs on tidy timesheets.", "Classic": "Drawn by hand, earned one by one.",
    ]

    var body: some View {
        let layout = sideways ? AnyLayout(HStackLayout(spacing: 0)) : AnyLayout(VStackLayout(spacing: 0))
        layout {
            scene
            details.frame(maxHeight: sideways ? .infinity : nil).background(.white)
        }
        .background(Theme.lavender.opacity(0.55))
        .clipShape(.rect(cornerRadius: 18))
        .overlay(RoundedRectangle(cornerRadius: 18).strokeBorder(Theme.border))
    }

    private var scene: some View {
        VStack(spacing: 0) {
            Spacer(minLength: 6)
            ComicBubble(tail: .bottom(134), padding: 11) {
                ComicText(stage.line ?? pet.line ?? greeting, size: 13).lineLimit(4).multilineTextAlignment(.leading).frame(maxWidth: .infinity, alignment: .leading)
            }
            .padding(.horizontal, 14).id(stage.takes)
            .transition(.scale(scale: 0.8, anchor: .bottom).combined(with: .opacity))
            PetPortrait(size: 156, pose: pet.rewardVisible ? "Win" : "Pip", wearing: stage.trying, mode: stage.isTalking ? .talk : nil)
                .padding(.top, 2)
                .contentShape(Rectangle())
                .onTapGesture { speak() }
                .help("Click me")
                .accessibilityAddTraits(.isButton).accessibilityLabel("\(settings.petName). Say something")
        }
        .frame(maxWidth: .infinity).frame(minHeight: 252, maxHeight: .infinity)
        .background(alignment: .bottom) { Landscape() }
        .animation(.spring(duration: 0.3, bounce: 0.35), value: stage.takes)
        .overlay(alignment: .bottomTrailing) {
            Button { stage.outLoud.toggle(); if !stage.outLoud { voice.stop() } } label: {
                Image(systemName: stage.outLoud ? "speaker.wave.2.fill" : "speaker.slash.fill").font(.system(size: 12)).foregroundStyle(Theme.navy)
                    .frame(width: 30, height: 30).background(.white.opacity(0.85), in: Circle())
            }.buttonStyle(.plain).padding(9)
                .help(stage.outLoud ? "Says it out loud when you try something. Click for bubbles only." : "Bubbles only. Click to hear it too.")
                .accessibilityLabel(stage.outLoud ? "Mute tryouts" : "Hear tryouts")
        }
    }

    private var details: some View {
        @Bindable var settings = settings
        let today = stats.day(clock.minute), streak = stats.streak(now: clock.minute)
        return VStack(alignment: .leading, spacing: 9) {
            HStack(alignment: .firstTextBaseline, spacing: 7) {
                if renaming {
                    TextField("Name", text: $settings.petName).textFieldStyle(.roundedBorder).focused($nameFocused)
                        .onSubmit { renaming = false }.onAppear { nameFocused = true }
                } else {
                    Button { renaming = true } label: {
                        HStack(spacing: 6) {
                            Text(settings.petName).font(.system(size: 21, weight: .bold)).lineLimit(1)
                            Image(systemName: "pencil").font(.system(size: 12)).foregroundStyle(Theme.muted)
                        }.contentShape(Rectangle())
                    }.buttonStyle(.plain).help("Rename")
                }
                Spacer(minLength: 4)
                Text("Level \(pet.level)").font(.system(size: 12, weight: .bold)).foregroundStyle(.white)
                    .padding(.horizontal, 9).padding(.vertical, 4).background(Theme.navy, in: Capsule()).fixedSize()
            }
            Text(settings.companion == "Classic" ? pet.species.title + ". " + (Self.about["Classic"] ?? "") : Self.about[settings.companion] ?? "")
                .font(.system(size: 12)).foregroundStyle(Theme.muted).lineLimit(1)
            meter("\(Int(pet.xp).formatted()) of \(Int(pet.xpForNextLevel).formatted()) XP", pet.nextUnlock.map { "Next: \($0.title)" } ?? "Everything unlocked", value: pet.progressToNext, color: Theme.navy)
            meter("Mood", pet.moodWord, value: pet.mood / 100, color: pet.mood >= 50 ? Theme.running : Theme.onBreak)
            HStack(spacing: 0) {
                fact("\(today.blocksCompleted)", today.blocksCompleted == 1 ? "block" : "blocks")
                fact("\(today.tasksDone)", today.tasksDone == 1 ? "task" : "tasks")
                fact(DurationFormat.short(today.focusSeconds), "focus")
                fact("\(streak)", streak == 1 ? "day streak" : "days streak")
            }.padding(.vertical, 7).background(Theme.cream, in: .rect(cornerRadius: 11))
            Label((skills.persona()?.name ?? "Quiet") + " · " + (settings.petVoiceEngine == "off" ? "voice off" : voice.engine.title), systemImage: "quote.bubble")
                .font(.system(size: 11.5)).foregroundStyle(Theme.muted).lineLimit(1)
        }
        .padding(14)
    }

    private var greeting: String { pet.rewardVisible ? "We did it!" : skills.isQuiet ? "💜" : "Click me. I’ve got things to say." }

    private func speak() {
        let moment = [Moment.back, .check, .next, .focus].randomElement() ?? .back
        guard let sample = pet.samples(moment, settings: settings).randomElement() else { return }
        stage.say(sample.text, voice: voice)
    }

    private func fact(_ value: String, _ label: String) -> some View {
        VStack(spacing: 1) {
            Text(value).font(.system(size: 13.5, weight: .bold).monospacedDigit()).lineLimit(1).minimumScaleFactor(0.8)
            Text(label).font(.system(size: 10)).foregroundStyle(Theme.muted).lineLimit(1)
        }.frame(maxWidth: .infinity)
    }

    private func meter(_ left: String, _ right: String, value: Double, color: Color) -> some View {
        VStack(spacing: 4) {
            HStack { Text(left).fontWeight(.semibold); Spacer(); Text(right).foregroundStyle(Theme.muted) }.font(.system(size: 11.5)).lineLimit(1)
            GeometryReader { proxy in
                ZStack(alignment: .leading) {
                    Capsule().fill(Theme.pill)
                    Capsule().fill(color).frame(width: max(6, proxy.size.width * min(1, max(0, value))))
                }
            }.frame(height: 7)
        }.accessibilityElement(children: .combine)
    }
}
