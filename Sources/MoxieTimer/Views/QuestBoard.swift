import SwiftUI

extension QuestFacts {
    @MainActor static func gather(pet: PetStore, history: HistoryStore, timer: TimerStore, stats: StatsStore, focus: FocusStore, settings: AppSettings, now: Date) -> QuestFacts {
        var facts = QuestFacts()
        guard let day = Calendar.current.dateInterval(of: .day, for: now) else { return facts }
        let entries = history.entries.filter { $0.start < day.end && $0.end > day.start } + timer.openEntries(at: now)
        facts.hasClientTime = entries.contains { $0.hasCategory && $0.end > day.start }
        facts.gapsClosed = ReviewDay.gaps(entries, on: now, settings: settings).isEmpty
        facts.today = stats.day(now)
        facts.unsent = history.pending.count
        facts.onBreak = focus.block?.phase == .onBreak
        facts.done = pet.questsDone(on: now)
        return facts
    }
}

extension DailyQuest {
    @MainActor func open(ui: WidgetUI) {
        switch self {
        case .invoice: ui.reviewDate = .now; ui.expand(route: .review)
        case .focus, .rest: ui.home(.focus)
        case .tasks: ui.expand(route: .tasks)
        case .send: ui.openUnsent()
        case .comeBack: ui.home()
        }
    }

    var action: String {
        switch self {
        case .invoice: return "Open Today"
        case .focus: return "Start a block"
        case .rest: return "Open Focus"
        case .tasks: return "Open Tasks"
        case .send: return "Review and send"
        case .comeBack: return "See my timer"
        }
    }
}

/// Today's quests: one main one, bonus ones that count by themselves, and a chest for a good week.
struct QuestBoard: View {
    @Environment(AppSettings.self) private var settings
    @Environment(PetStore.self) private var pet
    @Environment(HistoryStore.self) private var history
    @Environment(TimerStore.self) private var timer
    @Environment(StatsStore.self) private var stats
    @Environment(FocusStore.self) private var focus
    @Environment(WidgetUI.self) private var ui
    @Environment(Clock.self) private var clock

    var body: some View {
        @Bindable var settings = settings
        let now = clock.minute
        let facts = QuestFacts.gather(pet: pet, history: history, timer: timer, stats: stats, focus: focus, settings: settings, now: now)
        VStack(alignment: .leading, spacing: 14) {
            if settings.showQuest {
                main(settings.quest, facts)
                week(QuestWeek(now: now, mainDays: Set(pet.mainDays), workDays: settings.workDays))
                HStack {
                    CapsLabel("Bonus quests")
                    Spacer()
                    Text("They count by themselves · +\(DailyQuest.sideXP) XP each").font(.system(size: 11.5)).foregroundStyle(Theme.muted)
                }
                LazyVGrid(columns: [GridItem(.flexible(), spacing: 9), GridItem(.flexible())], spacing: 9) {
                    ForEach(DailyQuest.allCases.filter { $0 != settings.quest }) { bonus($0, facts) }
                }
            } else {
                VStack(spacing: 8) {
                    Image(systemName: "flag.slash").font(.system(size: 26)).foregroundStyle(Theme.muted)
                    Text("Quests are off").font(.system(size: 15, weight: .bold))
                    Text("Turn them on for one small goal a day and a chest for a good week.").font(.system(size: 12.5)).foregroundStyle(Theme.muted)
                }.frame(maxWidth: .infinity).padding(.vertical, 44)
            }
            Toggle("Show quests on the main screen and in Today", isOn: $settings.showQuest).toggleStyle(.switch).controlSize(.small).font(.system(size: 12.5))
        }
    }

    private func main(_ quest: DailyQuest, _ facts: QuestFacts) -> some View {
        let done = facts.isDone(quest), steps = facts.steps(quest)
        return HStack(alignment: .top, spacing: 14) {
            QuestRing(value: Double(facts.count(quest)) / Double(quest.goal), icon: done ? "checkmark" : quest.icon, size: 68, done: done)
            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    CapsLabel(done ? "Main quest · done" : "Today’s main quest")
                    Spacer()
                    Text("+\(DailyQuest.mainXP) XP").font(.system(size: 12, weight: .heavy, design: .rounded)).foregroundStyle(Theme.mint)
                }
                Text(quest.rawValue).font(.system(size: 19, weight: .bold)).fixedSize(horizontal: false, vertical: true)
                Text(done ? "Nicely done. A new one starts tomorrow." : quest.why).font(.system(size: 12.5)).foregroundStyle(Theme.muted)
                ForEach(steps) { step in
                    Label(step.title, systemImage: step.done ? "checkmark.circle.fill" : "circle").font(.system(size: 12.5, weight: .medium))
                        .foregroundStyle(step.done ? Theme.mint : Theme.ink)
                }
                if !done {
                    HStack(spacing: 8) {
                        Button(quest.action) { quest.open(ui: ui) }.buttonStyle(PrimaryButtonStyle())
                        if steps.isEmpty { Text(facts.status(quest)).font(.system(size: 12)).foregroundStyle(Theme.muted) }
                    }
                }
            }
        }
        .padding(16).background(Theme.lavender, in: .rect(cornerRadius: 16))
        .overlay { RoundedRectangle(cornerRadius: 16).strokeBorder(Theme.navy.opacity(0.35)) }
    }

    private func week(_ week: QuestWeek) -> some View {
        let open = week.done >= week.goal
        return HStack(spacing: 8) {
            ForEach(week.days) { day in
                VStack(spacing: 4) {
                    Image(systemName: day.done ? "star.fill" : "star").font(.system(size: 17)).foregroundStyle(day.done ? Color(red: 0.93, green: 0.68, blue: 0.12) : Theme.muted.opacity(0.45))
                    Text(day.date.formatted(.dateTime.weekday(.abbreviated))).font(.system(size: 10.5, weight: day.isToday ? .bold : .regular)).foregroundStyle(day.isToday ? Theme.ink : Theme.muted)
                }.frame(maxWidth: .infinity).accessibilityElement(children: .ignore)
                    .accessibilityLabel(day.date.formatted(.dateTime.weekday(.wide)) + (day.done ? ", main quest done" : ""))
            }
            Rectangle().fill(Theme.border).frame(width: 1, height: 36)
            VStack(spacing: 3) {
                Image(systemName: open ? "gift.fill" : "shippingbox.fill").font(.system(size: 20)).foregroundStyle(open ? Theme.running : Theme.navy)
                Text(open ? "Chest opened" : "\(week.done) of \(week.goal) days").font(.system(size: 11, weight: .semibold))
                Text("+\(DailyQuest.chestXP) XP").font(.system(size: 10.5)).foregroundStyle(Theme.muted)
            }.frame(width: 96)
        }.padding(12).background(Theme.cream, in: .rect(cornerRadius: 14))
            .help("Finish your main quest on \(week.goal) days this week to open the chest.")
    }

    private func bonus(_ quest: DailyQuest, _ facts: QuestFacts) -> some View {
        let done = facts.isDone(quest)
        return HStack(spacing: 10) {
            QuestRing(value: Double(facts.count(quest)) / Double(quest.goal), icon: done ? "checkmark" : quest.icon, size: 42, done: done)
            VStack(alignment: .leading, spacing: 3) {
                Text(quest.rawValue).font(.system(size: 13, weight: .semibold)).lineLimit(1).minimumScaleFactor(0.9)
                Text(facts.status(quest)).font(.system(size: 11.5)).foregroundStyle(done ? Theme.mint : Theme.muted).lineLimit(1)
            }
            Spacer(minLength: 0)
            Menu {
                Button(quest.action) { quest.open(ui: ui) }
                if !done && !facts.isDone(settings.quest) { Button("Make it my main quest") { settings.quest = quest } }
            } label: { Image(systemName: "ellipsis").foregroundStyle(Theme.muted).frame(width: 22, height: 22) }
                .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize().accessibilityLabel("\(quest.rawValue) options")
        }.padding(10).background(Theme.cream, in: .rect(cornerRadius: 13)).help(quest.why)
    }
}

struct QuestRing: View {
    let value: Double
    let icon: String
    var size: CGFloat = 42
    var done = false
    var body: some View {
        ZStack {
            Circle().stroke(Theme.navy.opacity(0.13), lineWidth: size * 0.09)
            Circle().trim(from: 0, to: min(1, max(0, value))).stroke(done ? Theme.running : Theme.navy, style: StrokeStyle(lineWidth: size * 0.09, lineCap: .round)).rotationEffect(.degrees(-90))
            Image(systemName: icon).font(.system(size: size * 0.34, weight: .semibold)).foregroundStyle(done ? Theme.running : Theme.navy)
        }.frame(width: size, height: size).padding(size * 0.05).animation(.easeOut(duration: 0.4), value: value)
    }
}

/// The main quest in one glance, on the main screen and in Today.
struct QuestProgress: View {
    let compact: Bool
    @Environment(AppSettings.self) private var settings
    @Environment(WidgetUI.self) private var ui
    @Environment(PetStore.self) private var pet
    @Environment(HistoryStore.self) private var history
    @Environment(TimerStore.self) private var timer
    @Environment(StatsStore.self) private var stats
    @Environment(FocusStore.self) private var focus
    @Environment(Clock.self) private var clock

    var body: some View {
        let quest = settings.quest
        let facts = QuestFacts.gather(pet: pet, history: history, timer: timer, stats: stats, focus: focus, settings: settings, now: clock.minute)
        let done = facts.isDone(quest)
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 11) {
                QuestRing(value: Double(facts.count(quest)) / Double(quest.goal), icon: done ? "checkmark" : quest.icon, size: 40, done: done)
                VStack(alignment: .leading, spacing: 2) {
                    Text(done ? "Main quest done · +\(DailyQuest.mainXP) XP" : "Today’s main quest").font(.system(size: 11.5, weight: .semibold)).foregroundStyle(done ? Theme.mint : Theme.navy)
                    Text(quest.rawValue).font(.system(size: 14, weight: .bold)).lineLimit(1)
                }
                Spacer(minLength: 4)
                Menu {
                    Button("See all quests") { ui.openPets("Quests") }
                    if !done { Divider(); ForEach(DailyQuest.allCases.filter { $0 != quest && !facts.isDone($0) }) { other in Button(other.rawValue) { settings.quest = other } } }
                } label: { Image(systemName: "ellipsis").foregroundStyle(Theme.muted).frame(width: 22, height: 22) }
                    .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize().accessibilityLabel("Quest options")
            }
            if !compact, !done {
                ForEach(facts.steps(quest)) { step in
                    Label(step.title, systemImage: step.done ? "checkmark.circle.fill" : "circle").font(.system(size: 12.5)).foregroundStyle(step.done ? Theme.mint : Theme.ink)
                }
            }
        }.contentShape(Rectangle()).onTapGesture { if done { ui.openPets("Quests") } else { quest.open(ui: ui) } }
    }
}
