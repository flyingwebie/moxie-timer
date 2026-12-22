import SwiftUI

/// One week of logged time next to the week before it. Worked out once per render, from entries already loaded.
struct HistoryWeek {
    struct Day: Identifiable {
        let date: Date
        var billable: TimeInterval = 0
        var nonBillable: TimeInterval = 0
        /// The same weekday one week earlier.
        var before: TimeInterval = 0
        var total: TimeInterval { billable + nonBillable }
        var id: Date { date }
    }

    struct Client: Identifiable {
        let name: String
        var now: TimeInterval = 0
        var before: TimeInterval = 0
        var id: String { name }
    }

    private(set) var days: [Day] = []
    private(set) var clients: [Client] = []
    /// Seconds worked, by day of the week shown and hour of the day.
    private(set) var hours: [[TimeInterval]] = []
    let total: TimeInterval
    let billable: TimeInterval
    /// Last week, but only as far as this week has got, so a Tuesday isn't compared with a whole week.
    let beforeSoFar: TimeInterval
    let isCurrent: Bool

    init(week: DateInterval, entries: [LoggedEntry], before previous: [LoggedEntry], now: Date) {
        let calendar = Calendar.current
        let entries = entries.compactMap { $0.clipped(to: week) }
        let start = calendar.date(byAdding: .weekOfYear, value: -1, to: week.start) ?? week.start
        let earlier = DateInterval(start: start, end: max(start, week.start))
        let previous = previous.compactMap { $0.clipped(to: earlier) }
        let all = Billing.worked(entries, by: .day), paid = Billing.worked(entries.filter(\.isBillable), by: .day)
        let old = Billing.worked(previous, by: .day), byHour = Billing.worked(entries, by: .hour)

        var date = week.start
        while date < week.end, days.count < 7 {
            let sum = all[date] ?? 0, billed = min(sum, paid[date] ?? 0)
            let lastWeek = calendar.date(byAdding: .day, value: -7, to: date).flatMap { old[$0] } ?? 0
            days.append(Day(date: date, billable: billed, nonBillable: sum - billed, before: lastWeek))
            var row = [TimeInterval](repeating: 0, count: 24)
            for (hour, seconds) in byHour where calendar.isDate(hour, inSameDayAs: date) { row[calendar.component(.hour, from: hour)] += seconds }
            hours.append(row)
            guard let next = calendar.date(byAdding: .day, value: 1, to: date) else { break }
            date = next
        }
        total = days.reduce(0) { $0 + $1.total }
        billable = days.reduce(0) { $0 + $1.billable }
        isCurrent = now < week.end
        let cut = isCurrent ? DateInterval(start: earlier.start, duration: min(max(0, now.timeIntervalSince(week.start)), earlier.duration)) : earlier
        let comparable = previous.compactMap { $0.clipped(to: cut) }
        beforeSoFar = Billing.tracked(comparable)

        var rows: [String: Client] = [:]
        for (name, list) in Dictionary(grouping: entries, by: Self.client) { rows[name, default: Client(name: name)].now = Billing.tracked(list) }
        for (name, list) in Dictionary(grouping: comparable, by: Self.client) { rows[name, default: Client(name: name)].before = Billing.tracked(list) }
        clients = rows.values.sorted { ($0.now, $0.before, $1.name) > ($1.now, $1.before, $0.name) }
    }

    static func client(_ entry: LoggedEntry) -> String {
        entry.draft.client?.name ?? (entry.draft.standaloneID != nil ? "Standalone tasks" : "No client yet")
    }
}

/// Hours per day, billable and not, with a dashed mark where the same day ended last week. Click a day to list only that day.
struct HistoryDaysChart: View {
    let week: HistoryWeek
    @Binding var selected: Date?
    @Environment(Clock.self) private var clock
    @State private var hovered: Date?
    private let height: CGFloat = 116

    var body: some View {
        let peak = week.days.map { max($0.total, $0.before) }.max() ?? 0
        let step: Double = peak > 8 * 3600 ? 4 : peak > 4 * 3600 ? 2 : 1
        let top = max(step * 2, (peak / 3600 / step).rounded(.up) * step)
        let shown = week.days.first { $0.date == hovered ?? selected }
        HistoryCard {
            HStack {
                CapsLabel("Hours per day")
                Spacer()
                LegendItem(title: "Billable", color: TimeColor.billable)
                LegendItem(title: "Non-billable", color: TimeColor.nonBillable)
                HStack(spacing: 5) {
                    Line().stroke(Theme.ink, style: StrokeStyle(lineWidth: 1.6, dash: [3, 2])).frame(width: 12, height: 2)
                    Text("Week before").foregroundStyle(Theme.muted)
                }.font(.system(size: 11))
            }
            Text(shown.map(describe) ?? "Click a day to list only that day.")
                .font(.system(size: 11.5)).foregroundStyle(shown == nil ? Theme.muted : Theme.ink).lineLimit(1)
            HStack(alignment: .top, spacing: 8) {
                VStack(alignment: .trailing) {
                    Text("\(Int(top))h"); Spacer(); Text("\((top / 2).formatted())h"); Spacer(); Text("0")
                }.font(.system(size: 9.5)).monospacedDigit().foregroundStyle(Theme.muted).frame(width: 24, height: height + 10).offset(y: -5)
                ZStack(alignment: .top) {
                    VStack(spacing: 0) {
                        ForEach(0..<3) { index in
                            Rectangle().fill(Theme.border).frame(height: 1)
                            if index < 2 { Spacer(minLength: 0) }
                        }
                    }.frame(height: height)
                    HStack(spacing: 0) { ForEach(week.days) { column($0, scale: height / (top * 3600)) } }
                }
            }
        }
    }

    private func column(_ day: HistoryWeek.Day, scale: Double) -> some View {
        let isToday = Calendar.current.isDate(day.date, inSameDayAs: clock.minute)
        let isSelected = selected == day.date, active = hovered == day.date || isSelected
        return Button {
            withAnimation(.easeOut(duration: 0.15)) { selected = isSelected ? nil : day.date }
        } label: {
            VStack(spacing: 5) {
                ZStack(alignment: .bottom) {
                    Color.clear
                    VStack(spacing: 2) {
                        if day.nonBillable > 0 {
                            UnevenRoundedRectangle(topLeadingRadius: 4, topTrailingRadius: 4).fill(TimeColor.nonBillable).frame(height: max(2, day.nonBillable * scale))
                        }
                        if day.billable > 0 {
                            UnevenRoundedRectangle(topLeadingRadius: day.nonBillable > 0 ? 0 : 4, topTrailingRadius: day.nonBillable > 0 ? 0 : 4)
                                .fill(TimeColor.billable).frame(height: max(2, day.billable * scale))
                        }
                    }.frame(width: 26).opacity(selected != nil && !isSelected ? 0.4 : 1)
                    if day.before > 0 {
                        Line().stroke(Theme.ink, style: StrokeStyle(lineWidth: 1.6, dash: [3, 2])).frame(width: 36, height: 2).offset(y: -day.before * scale + 1)
                    }
                }.frame(height: height)
                Text(day.date.formatted(.dateTime.weekday(.abbreviated)))
                    .font(.system(size: 10.5, weight: isToday || isSelected ? .bold : .regular))
                    .foregroundStyle(isSelected ? .white : isToday ? Theme.ink : Theme.muted)
                    .padding(.horizontal, 6).frame(height: 18).background(isSelected ? Theme.navy : .clear, in: .capsule)
            }
            .frame(maxWidth: .infinity).background(active ? Theme.navy.opacity(0.06) : .clear, in: .rect(cornerRadius: 6)).contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { inside in if inside { hovered = day.date } else if hovered == day.date { hovered = nil } }
        .accessibilityLabel(describe(day)).accessibilityAddTraits(isSelected ? .isSelected : [])
    }

    private func describe(_ day: HistoryWeek.Day) -> String {
        var parts = [DurationFormat.short(day.total)]
        if day.billable > 0 && day.nonBillable > 0 { parts.append("\(DurationFormat.short(day.billable)) billable") }
        parts.append("week before \(DurationFormat.short(day.before))")
        return day.date.formatted(.dateTime.weekday(.wide).day().month(.abbreviated)) + ": " + parts.joined(separator: " · ")
    }
}

/// This week against the week before, client by client. Click one to list only its entries.
struct HistoryClientsChart: View {
    let week: HistoryWeek
    @Binding var selected: String?
    @State private var all = false

    var body: some View {
        let top = max(week.clients.map { max($0.now, $0.before) }.max() ?? 1, 1)
        HistoryCard {
            HStack {
                CapsLabel("By client")
                Spacer()
                LegendItem(title: week.isCurrent ? "This week" : "That week", color: Theme.navy)
                LegendItem(title: week.isCurrent ? "Last week by now" : "Week before", color: Theme.navy.opacity(0.28))
            }
            VStack(spacing: 3) {
                ForEach(week.clients.prefix(all ? 40 : 5)) { row in
                    let isSelected = selected == row.name
                    Button { withAnimation(.easeOut(duration: 0.15)) { selected = isSelected ? nil : row.name } } label: {
                        HStack(spacing: 9) {
                            ClientAvatar(name: row.name, size: 24)
                            VStack(alignment: .leading, spacing: 4) {
                                HStack(spacing: 6) {
                                    Text(row.name).font(.system(size: 12, weight: .semibold)).lineLimit(1)
                                    Spacer(minLength: 4)
                                    Text(DurationFormat.short(row.now)).font(.system(size: 12, weight: .semibold)).monospacedDigit()
                                    HistoryDelta(now: row.now, before: row.before).frame(width: 62, alignment: .trailing)
                                }
                                bar(row.now / top, Theme.navy)
                                bar(row.before / top, Theme.navy.opacity(0.28))
                            }
                        }
                        .padding(6).background(isSelected ? Theme.lavender : .clear, in: .rect(cornerRadius: 9)).contentShape(Rectangle())
                    }.buttonStyle(.plain)
                        .help("\(row.name): \(DurationFormat.short(row.now)), week before \(DurationFormat.short(row.before))")
                        .accessibilityAddTraits(isSelected ? .isSelected : [])
                }
            }.padding(.horizontal, -6)
            if week.clients.count > 5 {
                Button(all ? "Show fewer" : "Show all \(week.clients.count)") { withAnimation(.easeOut(duration: 0.15)) { all.toggle() } }
                    .buttonStyle(.link).font(.system(size: 11.5))
            }
        }
    }

    private func bar(_ share: Double, _ color: Color) -> some View {
        GeometryReader { proxy in
            UnevenRoundedRectangle(bottomTrailingRadius: 3, topTrailingRadius: 3).fill(color)
                .frame(width: share > 0 ? max(3, proxy.size.width * share) : 0)
        }.frame(height: 5)
    }
}

/// When the work happened: one row per day, darker where more of the hour was worked.
struct HistoryHoursChart: View {
    let week: HistoryWeek
    @State private var hovered: (day: Int, hour: Int)?

    var body: some View {
        let used = (0..<24).filter { hour in week.hours.contains { $0[hour] > 0 } }
        let range = min(8, used.first ?? 8)...max(18, used.last ?? 18)
        HistoryCard {
            HStack {
                CapsLabel("When you worked")
                Spacer()
                Text(label).font(.system(size: 11.5)).foregroundStyle(hovered == nil ? Theme.muted : Theme.ink)
            }
            VStack(spacing: 2) {
                ForEach(week.days.indices, id: \.self) { day in
                    HStack(spacing: 2) {
                        Text(week.days[day].date.formatted(.dateTime.weekday(.abbreviated))).font(.system(size: 10)).foregroundStyle(Theme.muted)
                            .frame(width: 30, alignment: .leading)
                        ForEach(Array(range), id: \.self) { hour in
                            let seconds = week.hours[day][hour]
                            RoundedRectangle(cornerRadius: 3).fill(seconds > 0 ? Theme.navy.opacity(0.2 + 0.8 * min(1, seconds / 3600)) : Theme.navy.opacity(0.05))
                                .frame(height: 13)
                                .overlay(RoundedRectangle(cornerRadius: 3).strokeBorder(hovered?.day == day && hovered?.hour == hour ? Theme.ink : .clear))
                                .onHover { inside in
                                    if inside { hovered = (day, hour) } else if hovered?.day == day && hovered?.hour == hour { hovered = nil }
                                }
                        }
                    }
                }
                HStack(spacing: 2) {
                    Color.clear.frame(width: 30, height: 10)
                    ForEach(Array(range), id: \.self) { hour in
                        Color.clear.frame(height: 10).overlay(alignment: .leading) {
                            if hour % 3 == 0 { Text(Self.hour(hour)).font(.system(size: 9)).foregroundStyle(Theme.muted).fixedSize() }
                        }
                    }
                }
            }
        }
    }

    private var label: String {
        guard let hovered else {
            let sums = (0..<24).map { hour in week.hours.reduce(0) { $0 + $1[hour] } }
            guard let best = sums.indices.max(by: { sums[$0] < sums[$1] }), sums[best] > 0 else { return "" }
            return "Busiest: \(Self.hour(best))–\(Self.hour(best + 1))"
        }
        let day = week.days[hovered.day].date.formatted(.dateTime.weekday(.abbreviated))
        return "\(day) \(Self.hour(hovered.hour))–\(Self.hour(hovered.hour + 1)): \(DurationFormat.short(week.hours[hovered.day][hovered.hour]))"
    }

    static func hour(_ hour: Int) -> String {
        let date = Calendar.current.date(from: DateComponents(hour: hour % 24)) ?? .now
        return date.formatted(.dateTime.hour(.defaultDigits(amPM: .narrow)))
    }
}

/// "▲ 1h 20m" against the week before. More or fewer hours is neither good nor bad, so it stays neutral.
struct HistoryDelta: View {
    let now: TimeInterval, before: TimeInterval
    var body: some View {
        let change = now - before
        Text(before == 0 ? (now == 0 ? "" : "new") : abs(change) < 60 ? "same" : (change > 0 ? "▲ " : "▼ ") + DurationFormat.short(abs(change)))
            .font(.system(size: 10.5, weight: .semibold)).monospacedDigit().foregroundStyle(Theme.muted).lineLimit(1)
    }
}

struct HistoryCard<Content: View>: View {
    @ViewBuilder let content: Content
    var body: some View {
        VStack(alignment: .leading, spacing: 9) { content }
            .padding(12).frame(maxWidth: .infinity, alignment: .leading).background(Theme.cream, in: .rect(cornerRadius: 13))
            .overlay(RoundedRectangle(cornerRadius: 13).strokeBorder(Theme.border))
    }
}

struct Line: Shape {
    func path(in rect: CGRect) -> Path {
        Path { $0.move(to: CGPoint(x: rect.minX, y: rect.midY)); $0.addLine(to: CGPoint(x: rect.maxX, y: rect.midY)) }
    }
}
