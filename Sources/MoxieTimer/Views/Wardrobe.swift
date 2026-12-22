import SwiftUI

/// Everything there is to wear, drawn. Click to put it on; what you haven't earned yet can still be tried on.
struct WardrobePanel: View {
    let stage: PetStage
    @Environment(AppSettings.self) private var settings
    @Environment(PetStore.self) private var pet

    private let columns = [GridItem(.adaptive(minimum: 118, maximum: 170), spacing: 9)]

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            if let item = stage.trying, item.unlockLevel > pet.level {
                HStack(spacing: 9) {
                    Image(systemName: "sparkles").foregroundStyle(Theme.navy)
                    Text("Trying on: \(item.title). It’s yours at level \(item.unlockLevel).").font(.system(size: 13, weight: .semibold))
                    Spacer()
                    Button("Take it off") { stage.trying = nil }.buttonStyle(.link)
                }.padding(11).background(Theme.lavender, in: .rect(cornerRadius: 12))
            }
            shelf("Basics") {
                tile(title: "Surprise me", note: "Newest one you earned", worn: automatic, locked: false) {
                    Image(systemName: "wand.and.stars").font(.system(size: 26)).foregroundStyle(Theme.navy)
                } action: { stage.trying = nil; settings.petAccessory = "auto"; stage.say("Dress me up!", voice: nil) }
                tile(title: "Nothing", note: "Just \(settings.petName)", worn: wearing(.none), locked: false) {
                    Image(systemName: "circle.slash").font(.system(size: 24)).foregroundStyle(Theme.muted)
                } action: { wear(.none) }
            }
            ForEach(PetAccessory.Slot.allCases, id: \.self) { slot in
                shelf(slot.rawValue) {
                    ForEach(PetAccessory.allCases.filter { $0.slot == slot && $0 != .none }) { item in
                        let locked = item.unlockLevel > pet.level
                        tile(title: item.title, note: locked ? "Level \(item.unlockLevel)" : wearing(item) ? "Wearing it" : "Put on", worn: wearing(item), locked: locked) {
                            let object = PetObject(accessory: item)
                            object.aspectRatio(object.aspect, contentMode: .fit).frame(maxWidth: 74, maxHeight: 48)
                                .saturation(locked ? 0.25 : 1).opacity(locked ? 0.55 : 1)
                        } action: { wear(item) }
                    }
                }
            }
        }
    }

    private var automatic: Bool { settings.petAccessory == "auto" && stage.trying == nil }

    private func wearing(_ item: PetAccessory) -> Bool {
        if let trying = stage.trying { return trying == item }
        return settings.petAccessory == item.rawValue
    }

    private func wear(_ item: PetAccessory) {
        if item.unlockLevel > pet.level {
            stage.trying = stage.trying == item ? nil : item
        } else {
            stage.trying = nil
            settings.petAccessory = item.rawValue
        }
        stage.say(remark(item), voice: nil)
    }

    private func remark(_ item: PetAccessory) -> String {
        switch item {
        case .none: return "Back to basics. I like it."
        case .sparkle: return "Do I sparkle? I feel like I sparkle."
        case .bow: return "A bow. For serious business."
        case .sprout: return "Something’s growing up there!"
        case .glasses: return "Now I can read the small print."
        case .beanie: return "Cosy. Let’s get to work."
        case .flower: return "Spring, all year round."
        case .scarf: return "Snug as a finished timesheet."
        case .bowtie: return "Client meeting? I’m ready."
        case .crown: return "You may call me Your Majesty."
        case .party: return "Is it someone’s birthday? It’s someone’s birthday."
        case .shades: return "Too cool to drift."
        case .medal: return "I’d like to thank my focus blocks."
        case .wizard: return "I can make minutes appear. Honestly tracked ones."
        case .halo: return "I have never once opened social media."
        }
    }

    private func shelf<Items: View>(_ title: String, @ViewBuilder items: () -> Items) -> some View {
        VStack(alignment: .leading, spacing: 7) {
            CapsLabel(title)
            LazyVGrid(columns: columns, alignment: .leading, spacing: 9, content: items)
        }
    }

    private func tile<Art: View>(title: String, note: String, worn: Bool, locked: Bool, @ViewBuilder art: () -> Art, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            VStack(spacing: 5) {
                art().frame(height: 52)
                Text(title).font(.system(size: 12.5, weight: .semibold)).foregroundStyle(Theme.ink).lineLimit(1)
                HStack(spacing: 3) {
                    if locked { Image(systemName: "lock.fill").font(.system(size: 9)) }
                    Text(note).font(.system(size: 11))
                }.foregroundStyle(worn ? Theme.navy : Theme.muted).lineLimit(1)
            }
            .padding(.vertical, 10).padding(.horizontal, 6).frame(maxWidth: .infinity)
            .background(worn ? Theme.lavender : Theme.cream, in: .rect(cornerRadius: 13))
            .overlay { RoundedRectangle(cornerRadius: 13).strokeBorder(worn ? Theme.navy : Theme.border, lineWidth: worn ? 1.5 : 1) }
            .contentShape(Rectangle())
        }.buttonStyle(.plain).accessibilityAddTraits(worn ? .isSelected : [])
            .accessibilityLabel(locked ? "\(title), locked, \(note)" : title)
            .help(locked ? "Try it on" : title)
    }
}
