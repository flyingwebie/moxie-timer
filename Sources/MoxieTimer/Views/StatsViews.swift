import SwiftUI

/// "Today: 2 blocks · 1h 10m focus · 3 done · 🔥 4 days" — small, visible wins.
struct TodayStrip: View {
    @Environment(StatsStore.self) private var stats
    @Environment(HistoryStore.self) private var history
    @Environment(Clock.self) private var clock

    var body: some View {
        let today = stats.day(clock.now)
        let streak = stats.streak(now: clock.now)
        let tracked = history.total(today: clock.now)
        HStack(spacing: 6) {
            chip("\(today.blocksCompleted)", today.blocksCompleted == 1 ? "block" : "blocks", icon: "scope")
            chip(DurationFormat.short(today.focusSeconds), "focus", icon: "timer")
            chip("\(today.tasksDone)", "done", icon: "checkmark.circle")
            if streak > 0 {
                chip("\(streak)", streak == 1 ? "day" : "days", icon: "flame.fill", tint: Theme.onBreak)
            }
            Spacer(minLength: 0)
        }
        .help("Today: \(DurationFormat.short(tracked)) tracked · \(today.drifts) drifts caught · came back \(today.cameBack)×")
    }

    private func chip(_ value: String, _ label: String, icon: String, tint: Color = Theme.navy) -> some View {
        HStack(spacing: 3) {
            Image(systemName: icon).font(.system(size: 9, weight: .bold)).foregroundStyle(tint)
            Text(value).font(.system(size: 11, weight: .bold)).foregroundStyle(Theme.ink)
            Text(label).font(.system(size: 10)).foregroundStyle(Theme.muted)
        }
        .padding(.horizontal, 7)
        .frame(height: 22)
        .background(Capsule().fill(tint.opacity(0.07)))
    }
}

/// One-line recap for the end-of-day review.
struct DayRecap: View {
    @Environment(StatsStore.self) private var stats
    @Environment(HistoryStore.self) private var history
    @Environment(Clock.self) private var clock

    var body: some View {
        let today = stats.day(clock.now)
        let tracked = history.total(today: clock.now)
        let streak = stats.streak(now: clock.now)
        var parts = ["\(DurationFormat.short(tracked)) tracked"]
        if today.blocksCompleted > 0 { parts.append("\(today.blocksCompleted) focus block\(today.blocksCompleted == 1 ? "" : "s")") }
        if today.tasksDone > 0 { parts.append("\(today.tasksDone) done") }
        if today.cameBack > 0 { parts.append("came back from \(today.cameBack) drift\(today.cameBack == 1 ? "" : "s")") }
        return HStack(alignment: .top, spacing: 8) {
            Text(streak >= 2 ? "🔥" : "✨")
            VStack(alignment: .leading, spacing: 2) {
                Text("Today: " + parts.joined(separator: " · "))
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(Theme.ink)
                    .fixedSize(horizontal: false, vertical: true)
                if streak >= 2 {
                    Text("\(streak)-day focus streak — keep it going tomorrow.")
                        .font(.system(size: 11))
                        .foregroundStyle(Theme.muted)
                }
            }
            Spacer(minLength: 0)
        }
        .padding(10)
        .background(RoundedRectangle(cornerRadius: 10).fill(Theme.running.opacity(0.1)))
    }
}
