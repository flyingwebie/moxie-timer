import SwiftUI

/// Bar colours for time, checked for colour-blind separation. Rows, the day chart and Reports share them.
enum TimeColor {
    static let billable = Theme.navy
    static let nonBillable = Color(red: 0.098, green: 0.620, blue: 0.439)
    static let overlap = Color(red: 0.851, green: 0.349, blue: 0.149)
    /// Lighter for an entry with pauses, since only part of its bar was worked.
    static let pausedOpacity = 0.35

    static func of(_ entry: LoggedEntry) -> Color { entry.isBillable ? billable : nonBillable }
}

struct LegendItem: View {
    let title: String
    var color: Color?

    var body: some View {
        HStack(spacing: 5) {
            RoundedRectangle(cornerRadius: 2.5).fill(color ?? .clear)
                .overlay {
                    if color == nil {
                        RoundedRectangle(cornerRadius: 2.5).strokeBorder(Theme.muted, style: StrokeStyle(lineWidth: 1, dash: [2, 2]))
                    }
                }
                .frame(width: 12, height: 10)
            Text(title).font(.caption).foregroundStyle(Theme.muted)
        }
    }
}

/// One day of recorded time. It zooms to the hours in use, so a night off isn't drawn as a hole.
struct DayTimeline: View {
    let rows: [LoggedEntry]
    let day: DateInterval
    let overlaps: [DateInterval]
    var working: DateInterval?
    var onSelect: (LoggedEntry) -> Void = { _ in }
    var onAdd: (DateInterval) -> Void = { _ in }

    /// Whole hours covering everything recorded plus your working hours, never outside the day.
    static func range(_ rows: [LoggedEntry], day: DateInterval, working: DateInterval?, calendar: Calendar = .current) -> DateInterval {
        var spans = rows.compactMap { $0.interval.intersection(with: day) }.filter { $0.duration > 0 }
        if let working = working?.intersection(with: day) { spans.append(working) }
        guard let first = spans.map(\.start).min(), let last = spans.map(\.end).max() else {
            return DateInterval(start: day.start.addingTimeInterval(8 * 3600), duration: 10 * 3600)
        }
        let start = max(day.start, calendar.dateInterval(of: .hour, for: first)?.start ?? first)
        var end = calendar.dateInterval(of: .hour, for: last).map { $0.start == last ? last : $0.end } ?? last
        if end.timeIntervalSince(start) < 4 * 3600 { end = start.addingTimeInterval(4 * 3600) }
        end = min(day.end, end)
        return DateInterval(start: min(start, max(day.start, end.addingTimeInterval(-4 * 3600))), end: end)
    }

    /// Stretches of five minutes or more with nothing recorded.
    static func empty(_ rows: [LoggedEntry], in range: DateInterval, until now: Date) -> [DateInterval] {
        let end = min(range.end, max(range.start, now))
        var cursor = range.start
        var result: [DateInterval] = []
        let window = DateInterval(start: range.start, end: end)
        for span in Billing.union(rows.compactMap { $0.interval.intersection(with: window) }) {
            if span.start.timeIntervalSince(cursor) >= 300 { result.append(DateInterval(start: cursor, end: span.start)) }
            cursor = max(cursor, span.end)
        }
        if end.timeIntervalSince(cursor) >= 300 { result.append(DateInterval(start: cursor, end: end)) }
        return result
    }

    var body: some View {
        let range = Self.range(rows, day: day, working: working)
        VStack(alignment: .leading, spacing: 5) {
            GeometryReader { proxy in
                let unit = proxy.size.width / range.duration
                ZStack(alignment: .topLeading) {
                    RoundedRectangle(cornerRadius: 5).fill(Theme.cream)
                    ForEach(Self.empty(rows, in: range, until: .now), id: \.start) { gap in
                        Button { onAdd(gap) } label: {
                            RoundedRectangle(cornerRadius: 4)
                                .strokeBorder(Theme.muted.opacity(0.55), style: StrokeStyle(lineWidth: 1, dash: [3, 3]))
                                .contentShape(Rectangle())
                        }.buttonStyle(.plain).frame(width: max(2, unit * gap.duration - 2), height: 24)
                            .offset(x: unit * gap.start.timeIntervalSince(range.start) + 1)
                            .help("No time recorded, \(times(gap)) (\(DurationFormat.short(gap.duration))). Click to add time.")
                    }
                    ForEach(rows.sorted { layer($0) < layer($1) }) { row in
                        if let span = row.interval.intersection(with: range), span.duration > 0 {
                            Button { onSelect(row) } label: {
                                RoundedRectangle(cornerRadius: 3).fill(TimeColor.of(row).opacity(row.pauseNote == nil ? 1 : TimeColor.pausedOpacity))
                                    .overlay(RoundedRectangle(cornerRadius: 3).strokeBorder(.white, lineWidth: unit * span.duration > 6 ? 1 : 0))
                                    .contentShape(Rectangle())
                            }.buttonStyle(.plain).frame(width: max(2, unit * span.duration), height: 24)
                                .offset(x: unit * span.start.timeIntervalSince(range.start))
                                .help("\(row.draft.title)\n\(times(span)) · \(row.isBillable ? "Billable" : "Non-billable")\(row.pauseNote.map { "\nWorked \(DurationFormat.short(row.duration)), \($0)" } ?? "")")
                        }
                    }
                    ForEach(overlaps, id: \.start) { span in
                        if let part = span.intersection(with: range), part.duration > 0 {
                            RoundedRectangle(cornerRadius: 2).fill(TimeColor.overlap)
                                .frame(width: max(3, unit * part.duration), height: 9)
                                .offset(x: unit * part.start.timeIntervalSince(range.start), y: 15)
                                .help("Overlap, \(times(part)) (\(DurationFormat.short(part.duration)))")
                        }
                    }
                }.clipped()
            }.frame(height: 24)
            GeometryReader { proxy in
                ForEach(ticks(range), id: \.self) { tick in
                    let x = proxy.size.width * tick.timeIntervalSince(range.start) / range.duration
                    Text(tick.formatted(date: .omitted, time: .shortened)).font(.caption2).monospacedDigit()
                        .foregroundStyle(Theme.muted).fixedSize().frame(width: 60)
                        .position(x: min(max(x, 18), proxy.size.width - 18), y: 6)
                }
            }.frame(height: 12)
            HStack(spacing: 14) {
                LegendItem(title: "Billable", color: TimeColor.billable)
                LegendItem(title: "Non-billable", color: TimeColor.nonBillable)
                if rows.contains(where: { $0.pauseNote != nil }) {
                    LegendItem(title: "Includes pauses", color: TimeColor.billable.opacity(TimeColor.pausedOpacity))
                }
                LegendItem(title: "Overlap", color: TimeColor.overlap)
                LegendItem(title: "No time recorded")
            }.padding(.top, 2)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Day chart, \(times(range)). \(rows.count) entries, \(overlaps.count) overlaps. Details follow.")
    }

    /// Entries with pauses go at the back: they can span the whole day.
    private func layer(_ row: LoggedEntry) -> Int { row.pauseNote != nil ? 0 : row.isBillable ? 2 : 1 }

    private func ticks(_ range: DateInterval) -> [Date] {
        let hours = range.duration / 3600
        let step = hours <= 8 ? 1 : hours <= 14 ? 2 : hours <= 18 ? 3 : 4
        return stride(from: 0, through: Int(hours.rounded()), by: step).map { range.start.addingTimeInterval(Double($0) * 3600) }
    }

    private func times(_ span: DateInterval) -> String {
        span.start.formatted(date: .omitted, time: .shortened) + " – " + span.end.formatted(date: .omitted, time: .shortened)
    }
}
