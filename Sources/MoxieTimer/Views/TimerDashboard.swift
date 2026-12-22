import SwiftUI

extension EntryDraft {
    var contextLabel: String { standaloneID != nil ? "Standalone task" : [client?.name, project?.name].compactMap { $0 }.joined(separator: "  /  ") }
}

extension WorkClock {
    @MainActor func status(_ timer: TimerStore) -> String {
        if timer.stoppingID == id { return "Stopping…" }
        if id == timer.mirrorID {
            if timer.live?.syncIssue != nil || pendingRunning != nil { return "Needs attention" }
            if timer.live?.remoteActive != true || timer.live?.isActive != true || timer.live?.lastError != nil { return "Waiting to sync" }
            if let originalDraft, !originalDraft.sameAssignment(as: draft) { return "New links on Stop" }
            return session.isRunning ? "Live in Moxie" : "Paused · Moxie"
        }
        return session.isRunning ? "Running locally" : "Paused"
    }

    func elapsed(_ date: Date) -> String {
        let duration = session.elapsed(at: date)
        return (duration < 36000 ? "0" : "") + DurationFormat.clock(duration)
    }
}

struct Landscape: View {
    var dark = false
    var body: some View {
        Canvas { context, size in
            let w = size.width, h = size.height
            context.fill(Path(ellipseIn: CGRect(x: w - 99, y: 17, width: 66, height: 66)),
                         with: .color(dark ? .white.opacity(0.16) : Color(red: 1, green: 0.974, blue: 0.84)))
            for n in 0...2 {
                let rise = CGFloat(n) * 31
                var hill = Path()
                hill.move(to: CGPoint(x: w * 0.38, y: h))
                hill.addCurve(to: CGPoint(x: w, y: h * 0.45 + rise),
                              control1: CGPoint(x: w * 0.66, y: h * 0.47 + rise),
                              control2: CGPoint(x: w * 0.74, y: h * 1.14 - rise))
                hill.addLine(to: CGPoint(x: w, y: h))
                hill.closeSubpath()
                context.fill(hill, with: .color((dark ? Color.white : Theme.navy).opacity(0.09 + 0.035 * Double(n))))
            }
            for (x,y,r,tint) in [(0.58,0.1,7.0,Color.orange),(0.96,0.38,6,.white),(0.56,0.55,5,Color.purple.opacity(0.5)),(0.66,0.21,3,.white),(0.91,0.12,3,.white)] {
                var star = Path()
                for i in 0..<8 {
                    let a = Double(i) * .pi / 4
                    let radius = i.isMultiple(of: 2) ? r : r * 0.38
                    let point = CGPoint(x: x*w + cos(a)*radius, y: y*h + sin(a)*radius)
                    if i == 0 { star.move(to: point) } else { star.addLine(to: point) }
                }
                star.closeSubpath()
                context.fill(star, with: .color(tint))
            }
        }
        .background(dark ? Color(red: 0.23, green: 0.22, blue: 0.4) : Theme.lavender)
    }
}

/// The companion, always alive: it breathes, sways, hops and blinks in its own way, and moves with what's going on.
struct PetPortrait: View {
    var size: CGFloat
    var pose = "Pip"
    /// Another pet than the chosen one, for pickers.
    var preview: String?
    /// Trying something on in the wardrobe.
    var wearing: PetAccessory?
    /// Overrides the mood it would show by itself.
    var mode: PetMotion.Mode?
    @Environment(AppSettings.self) private var settings
    @Environment(PetStore.self) private var pet
    @Environment(\.accessibilityReduceMotion) private var still

    static let names = ["Pip", "Bud", "Luna", "Mochi", "Zig", "Boo", "Byte"]
    static let images: [String: NSImage] = {
        #if SWIFT_PACKAGE
        let bundle = Bundle.module
        #else
        let bundle = Bundle.main
        #endif
        return Dictionary(uniqueKeysWithValues: (names + ["Work","Win"]).compactMap { name -> (String, NSImage)? in
            guard let url = bundle.url(forResource: name, withExtension: "png", subdirectory: "Resources"),
                  let image = NSImage(contentsOf: url) else { return nil }
            return (name, image)
        })
    }()

    private var movement: PetMotion.Mode {
        if still { return .still }
        if let mode { return mode }
        return preview == nil ? pet.motion : .idle
    }

    var body: some View {
        let choice = preview ?? settings.companion
        // The fox has its own pictures for working and winning.
        let name = choice == "Pip" ? (movement == .cheer ? "Win" : pose) : choice
        Group {
            if let image = Self.images[name] {
                PetSprite(name: name, image: image, size: size, mode: movement,
                          accessory: wearing ?? (preview == nil ? pet.accessory : .none))
                    .allowsHitTesting(false)
            } else {
                PetView(size: size, expression: mode == .cheer ? .celebrating : nil, accessory: wearing)
            }
        }
        .frame(width: size, height: size)
        .contentShape(Rectangle())
        .accessibilityHidden(true)
    }
}

struct SoundMenu: View {
    @Environment(AppSettings.self) private var settings
    @Environment(WidgetUI.self) private var ui
    @Environment(PetVoice.self) private var voice
    @Environment(Clock.self) private var clock

    var body: some View {
        let muted = settings.prompts.mutedUntil > clock.minute
        Menu {
            if muted { Button("Unmute now") { settings.prompts.mutedUntil = .distantPast } }
            Button("Mute for 30 minutes") { mute(until: Date.now.addingTimeInterval(1800)) }
            Button("Mute until tomorrow") { mute(until: Calendar.current.dateInterval(of: .day, for: .now)!.end) }
            Divider()
            Button("Voice settings") { ui.settingsPage = "Voice & phrases"; ui.expand(route: .settings) }
        } label: { Image(systemName: muted ? "speaker.slash" : "waveform").font(.title3) }
        .menuIndicator(.hidden).menuStyle(.borderlessButton).fixedSize().help("Voice and mute options")
    }

    private func mute(until date: Date) { settings.prompts.mutedUntil = date; voice.stop() }
}

struct PillBar: View {
    @Environment(TimerStore.self) private var timer
    @Environment(Clock.self) private var clock
    @Environment(WidgetUI.self) private var ui
    @Environment(AppSettings.self) private var settings
    @Environment(CallDetector.self) private var calls
    @Environment(MoxieLiveTimer.self) private var live
    @Environment(Catalog.self) private var catalog
    @Environment(TaskInbox.self) private var inbox
    @State private var choosing = false
    @State private var quickEditingMain = false
    @State private var quickEditingOther: UUID?
    @FocusState private var highlighted: UUID?
    private static let visibleOthers = 3

    /// Every timer except the main one, running ones first.
    private var others: [WorkClock] {
        let rest = timer.clocks.filter { $0.id != timer.selectedID }
        return rest.filter(\.session.isRunning) + rest.filter { !$0.session.isRunning }
    }

    /// Shared with the bubble under the bar, so its tail starts at the pet.
    static func width(_ display: CGSize) -> CGFloat { min(492, max(320, display.width - 28)) }

    /// With nothing running, the second line names what could be next.
    private var idleHint: String {
        guard let job = NextJob.list(timer: timer, inbox: inbox, now: clock.minute).first else { return "Open timers" }
        return "Next: " + job.title
    }

    private var callHelp: String {
        if calls.inCall {
            let duration = calls.callStartedAt.map { DurationFormat.short(clock.now.timeIntervalSince($0)) }
            let apps = calls.micApps.isEmpty ? "" : " (\(calls.micApps.joined(separator: ", ")))"
            let timePart = duration.map { " · \($0)" } ?? ""
            return "In a call\(timePart)\(apps) — breaks, idle prompts and nudges wait while the timer keeps tracking. Click when the call is over."
        }
        return "Outside call mode — click when you're on a phone/external call so breaks, idle prompts and nudges pause while the timer keeps tracking."
    }

    var body: some View {
        VStack(spacing: 0) {
            main
            TimerSyncStrip(compact: true)
            if !others.isEmpty || live.pendingRemote != nil {
                Rectangle().fill(.white.opacity(0.12)).frame(height: 1).padding(.horizontal, 18)
                VStack(spacing: 0) {
                    ForEach(others.prefix(Self.visibleOthers)) { otherRow($0) }
                    if others.count > Self.visibleOthers {
                        Button("\(others.count - Self.visibleOthers) more…") { choosing = true }
                            .font(.system(size: 12, weight: .medium)).foregroundStyle(.white.opacity(0.75)).frame(height: 24)
                    }
                    if let remote = live.pendingRemote {
                        remoteRow(remote)
                    }
                }.padding(.vertical, 6)
            }
        }
        .buttonStyle(.plain).font(.system(size: 14, weight: .semibold)).foregroundStyle(.white)
        .frame(width: Self.width(ui.displaySize))
        .background(Theme.night, in: .rect(cornerRadius: 27)).shadow(color: .black.opacity(0.2), radius: 11, y: 6)
    }

    private func otherRow(_ item: WorkClock) -> some View {
        let running = item.session.isRunning
        return HStack(spacing: 8) {
            HStack(spacing: 10) {
                Image(systemName: timer.mirrorID == item.id ? "cloud.fill" : running ? "play.fill" : "pause.fill")
                    .foregroundStyle(running ? Color.mint : .gray).frame(width: 44)
                    .accessibilityLabel(item.status(timer))
                Text(item.title).lineLimit(1).frame(maxWidth: .infinity, alignment: .leading)
                ClockDigits(item: item).monospacedDigit()
            }
            .foregroundStyle(.white.opacity(running ? 0.95 : 0.82))
            .frame(height: 40).overlay(WindowDragArea { timer.select(item.id) })
            .accessibilityElement(children: .combine).accessibilityAddTraits(.isButton)
            .accessibilityAction { timer.select(item.id) }
            .help(item.title + "\n" + item.status(timer) + "\nClick to make this the main timer")
            if item.isUntitled {
                Button { quickEditingOther = item.id } label: {
                    Image(systemName: "pencil").font(.system(size: 10, weight: .bold))
                        .foregroundStyle(.orange)
                        .frame(width: 24, height: 24)
                        .background(.orange.opacity(0.18), in: Circle())
                        .contentShape(Circle())
                }
                .help("Name this timer")
                .popover(isPresented: Binding(get: { quickEditingOther == item.id }, set: { if !$0 { quickEditingOther = nil } }), arrowEdge: .bottom) {
                    QuickEditClockPopover(clockID: item.id) { quickEditingOther = nil }
                }
            }
            Button {
                if running { timer.setRunning(false, id: item.id) } else { ui.resume(item, timer: timer) }
            } label: {
                Image(systemName: running ? "pause.fill" : "play.fill").font(.system(size: 10, weight: .bold))
                    .frame(width: 30, height: 30).background(.white.opacity(0.17), in: Circle()).contentShape(Circle())
            }.help(running ? "Pause" : "Resume").accessibilityLabel((running ? "Pause " : "Resume ") + item.title)
            stopButton(item, compact: true)
        }
        .font(.system(size: 13, weight: .medium)).padding(.leading, 10).padding(.trailing, 18)
    }

    private func remoteRow(_ remote: MoxieTimeEntry) -> some View {
        let resolved = remote.resolvedDraft(using: catalog)
        let title = RemoteTimerBanner.workLabel(remote, resolved: resolved)
        let elapsed = remote.elapsed(at: clock.now)
        return HStack(spacing: 8) {
            HStack(spacing: 8) {
                Image(systemName: "cloud.fill")
                    .font(.system(size: 11))
                    .foregroundStyle(remote.isPaused ? .gray : Color.mint)
                    .frame(width: 44)
                Text("Moxie: " + title)
                    .lineLimit(1)
                    .frame(maxWidth: .infinity, alignment: .leading)
                Text((elapsed < 36000 ? "0" : "") + DurationFormat.clock(elapsed))
                    .monospacedDigit()
            }
            .foregroundStyle(.white.opacity(0.84))
            .frame(height: 32)
            .overlay(WindowDragArea { ui.home() })
            .help("Running in Moxie: \(title)\nClick to open timers")
            Button(timer.recovery.isEmpty ? "Use" : "Compare") {
                if timer.recovery.isEmpty { live.acceptPendingRemote() } else { ui.expand(route: .sync) }
            }
                .font(.system(size: 11, weight: .bold))
                .padding(.horizontal, 9).frame(height: 24)
                .background(Theme.navy, in: Capsule())
                .help("Adopt this Moxie timer alongside your local timers")
            Button { live.ignorePendingRemote() } label: {
                Image(systemName: "xmark").font(.system(size: 9, weight: .bold))
                    .foregroundStyle(.white.opacity(0.7))
                    .frame(width: 22, height: 22)
                    .background(.white.opacity(0.12), in: Circle())
                    .contentShape(Circle())
            }
            .help("Keep local — ignore this remote timer")
        }
        .font(.system(size: 12.5, weight: .medium)).padding(.leading, 10).padding(.trailing, 18)
    }

    private func stopButton(_ item: WorkClock, compact: Bool = false) -> some View {
        Button { timer.requestStop(item.id) } label: {
            HStack(spacing: 5) {
                Image(systemName: "stop.fill").font(.caption.bold())
                if !compact { Text("Stop").font(.callout.bold()) }
            }
            .foregroundStyle(Theme.night)
            .padding(.horizontal, compact ? 10 : 13)
            .frame(height: compact ? 30 : 36)
            .background(Color(red: 1, green: 0.72, blue: 0.66), in: Capsule())
        }
        .help("Stop " + item.title + (timer.holdsForReview ? " and keep time in Today" : " and save time"))
        .accessibilityLabel("Stop " + item.title)
        .disabled(timer.isSaving)
    }

    private var main: some View {
        HStack(spacing: 8) {
            if settings.petEnabled {
                PetPortrait(size: 42, pose: timer.running.isEmpty ? "Pip" : "Work")
                    .overlay(WindowDragArea { ui.home(.pet) })
                    .accessibilityElement().accessibilityAddTraits(.isButton)
                    .accessibilityLabel("Open companions").accessibilityAction { ui.home(.pet) }
            }
            // The bar itself: click for the dashboard, drag to move. Editing has its own button.
            VStack(alignment: .leading, spacing: 2) {
                Text(timer.selected?.title ?? "No timer running").lineLimit(1)
                Text(timer.selected?.status(timer) ?? idleHint).font(.caption.weight(.medium))
                    .foregroundStyle(timer.selected.map { item in
                        item.id == timer.mirrorID && timer.live?.syncIssue != nil ? Color.orange :
                            item.session.isRunning ? Color.mint : .white.opacity(0.78)
                    } ?? .white.opacity(0.78))
                    .lineLimit(1)
            }
            .frame(maxWidth: .infinity, alignment: .leading).frame(height: 58)
            .overlay(WindowDragArea { ui.home() })
            .accessibilityElement(children: .combine).accessibilityAddTraits(.isButton)
            .accessibilityHint("Opens timers").accessibilityAction { ui.home() }
            .help((timer.selected.map { $0.title + "\n" + $0.draft.contextLabel + "\n" } ?? "") + "Click to open timers. Drag to move.")
            .popover(isPresented: $quickEditingMain, arrowEdge: .bottom) {
                if let item = timer.selected {
                    QuickEditClockPopover(clockID: item.id) { quickEditingMain = false }.id(item.id)
                }
            }
            if timer.selected?.isUntitled == true {
                Button { quickEditingMain = true } label: {
                    Image(systemName: "pencil").font(.system(size: 10, weight: .bold)).foregroundStyle(.orange)
                        .frame(width: 24, height: 24).background(.orange.opacity(0.18), in: Circle()).contentShape(Circle())
                }.help("Name this timer").accessibilityLabel("Name this timer")
            }
            if calls.inCall {
                CircleIconButton(systemName: "phone.fill", size: 28, filled: true, help: callHelp) { calls.toggle() }
                    .accessibilityLabel("End call mode")
            }
            if timer.clocks.count > 1 {
                switcher
            }
            Menu {
                Button("Open timers") { ui.home() }
                if timer.selected != nil { Button("Edit this timer…") { quickEditingMain = true } }
                Button("New timer") { ui.compose() }
                Button("Add time") { ui.expand(route: .addEntry) }
                Button(calls.inCall ? "End call mode" : "Start call mode") { calls.toggle() }
                Button("Voice & phrases") { ui.settingsPage = "Voice & phrases"; ui.expand(route: .settings) }
                Button("Mute for 30 minutes") { settings.prompts.mutedUntil = .now.addingTimeInterval(1800) }
                Button("Compare timers") { ui.expand(route: .sync) }
            } label: { Image(systemName: "ellipsis").foregroundStyle(.white).frame(width: 28, height: 28)
                    .background(.white.opacity(0.13), in: Circle()) }
                .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize().environment(\.colorScheme, .dark).accessibilityLabel("Timer options")
            if let item = timer.selected {
                ClockDigits(item: item)
                    .monospacedDigit().fixedSize().frame(height: 44)
                    .overlay(WindowDragArea { ui.home() })
                    .help("Open timers or drag to move")
                    .accessibilityAddTraits(.isButton).accessibilityAction { ui.home() }
                CircleIconButton(systemName: item.session.isRunning ? "pause.fill" : "play.fill", size: 34,
                                 help: (item.session.isRunning ? "Pause " : "Resume ") + item.title) {
                    if item.session.isRunning { timer.setRunning(false, id: item.id) } else { ui.resume(item, timer: timer) }
                }.disabled(timer.isSaving)
                stopButton(item)
            } else {
                CircleIconButton(systemName: "plus", size: 34, filled: true, help: "New timer") { ui.compose() }
            }
        }
        .padding(.leading, 10).padding(.trailing, 12).frame(height: 58)
        // The gaps between controls move the widget too.
        .background(WindowDragArea { ui.home() })
    }

    private var switcher: some View {
            // Timer count & quick switcher popover.
            Button { choosing = true } label: {
                let running = timer.running.count
                let total = timer.clocks.count
                let label = total > running ? "\(running)/\(total)" : "\(running)"
                HStack(spacing: 5) {
                    Circle().fill(running > 0 ? Color.mint : (live.pendingRemote != nil ? .orange : .gray)).frame(width: 7, height: 7)
                    Text(label).monospacedDigit()
                    if live.pendingRemote != nil {
                        Image(systemName: "cloud.fill").font(.system(size: 9)).foregroundStyle(.orange)
                    }
                }.padding(.horizontal, 10).frame(height: 30).background(.white.opacity(0.1), in: Capsule())
            }
            .accessibilityLabel("\(timer.running.count) of \(timer.clocks.count) running. Choose a timer")
            .help("Show all timers (\(timer.running.count) running, \(timer.clocks.count) open)")
            .popover(isPresented: $choosing, arrowEdge: .bottom) {
                VStack(alignment: .leading, spacing: 10) {
                    Text("Active timers").font(.headline)
                    if timer.clocks.isEmpty && live.pendingRemote == nil {
                        Text("No open timers right now.").font(.caption).foregroundStyle(Theme.muted)
                    } else {
                        ScrollViewReader { reader in
                            ScrollView {
                                VStack(spacing: 6) {
                                    ForEach(timer.clocks) { item in
                                        HStack(spacing: 6) {
                                            Button { timer.select(item.id); choosing = false } label: {
                                                HStack {
                                                    Circle().fill(item.session.isRunning ? Theme.mint : Theme.muted).frame(width: 7, height: 7)
                                                    VStack(alignment: .leading, spacing: 1) {
                                                        Text(item.title).bold().lineLimit(1)
                                                        Text(item.status(timer)).font(.caption).foregroundStyle(Theme.muted)
                                                    }
                                                    Spacer()
                                                    ClockDigits(item: item).monospacedDigit()
                                                    if item.id == timer.selectedID { Image(systemName: "checkmark").foregroundStyle(Theme.navy) }
                                                }
                                                .contentShape(Rectangle())
                                            }
                                            .buttonStyle(.plain)
                                            .focused($highlighted, equals: item.id)
                                            .onMoveCommand { direction in
                                                guard let i = timer.clocks.firstIndex(where: { $0.id == item.id }) else { return }
                                                let next = i + (direction == .down ? 1 : direction == .up ? -1 : 0)
                                                guard timer.clocks.indices.contains(next) else { return }
                                                highlighted = timer.clocks[next].id
                                                reader.scrollTo(timer.clocks[next].id)
                                            }
                                            Button {
                                                choosing = false
                                                ui.editDetails(for: item.id, timer: timer, focusTitle: item.isUntitled)
                                            } label: {
                                                Image(systemName: "pencil").font(.system(size: 11)).foregroundStyle(Theme.navy)
                                                    .frame(width: 24, height: 24).contentShape(Rectangle())
                                            }.buttonStyle(.plain).help("Edit timer details")
                                        }
                                        .padding(9)
                                        .background(item.id == timer.selectedID ? Theme.lavender : Theme.cream, in: .rect(cornerRadius: 9))
                                        .id(item.id)
                                    }
                                }
                            }.frame(height: min(280, CGFloat(timer.clocks.count * 60)))
                            .onAppear {
                                highlighted = timer.selectedID
                                if let highlighted { reader.scrollTo(highlighted) }
                            }
                        }
                    }
                    if let remote = live.pendingRemote {
                        let resolved = remote.resolvedDraft(using: catalog)
                        VStack(alignment: .leading, spacing: 6) {
                            HStack {
                                Label(RemoteTimerBanner.workLabel(remote, resolved: resolved), systemImage: "cloud.fill")
                                    .font(.caption.bold()).lineLimit(1)
                                Spacer()
                                Text(DurationFormat.clock(remote.elapsed(at: clock.now))).font(.caption.monospacedDigit())
                            }
                            HStack(spacing: 6) {
                                Button("Use this timer") { live.acceptPendingRemote(); choosing = false }.disabled(!timer.recovery.isEmpty).buttonStyle(ChipButtonStyle())
                                Button("Keep local") { live.ignorePendingRemote() }.buttonStyle(ChipButtonStyle())
                            }
                        }
                        .padding(9)
                        .background(Theme.navy.opacity(0.07), in: .rect(cornerRadius: 9))
                    }
                    HStack {
                        Button("Add time") { choosing = false; ui.expand(route: .addEntry) }
                        if let id = timer.selectedID {
                            Button("Stop & save") { choosing = false; timer.requestStop(id) }
                        }
                        Spacer()
                        SoundMenu()
                    }.buttonStyle(.link)
                }.padding().frame(width: 365).foregroundStyle(Theme.ink).background(.white)
            }
    }
}

private struct ClockDigits: View {
    let item: WorkClock
    @Environment(Clock.self) private var clock
    @Environment(TimerStore.self) private var timer
    var body: some View {
        Text(item.elapsed(timer.stoppingID == item.id ? timer.stoppedAt ?? clock.now : clock.now))
            .monospacedDigit().accessibilityLabel("Elapsed time for " + item.title)
            .accessibilityValue(item.elapsed(timer.stoppingID == item.id ? timer.stoppedAt ?? clock.now : clock.now))
    }
}

struct ExpandedCard: View {
    @Environment(WidgetUI.self) private var ui
    @Environment(TimerStore.self) private var timer
    @Environment(FocusStore.self) private var focus
    @Environment(CallDetector.self) private var calls
    @Environment(HistoryStore.self) private var history
    @Environment(ReportStore.self) private var reports
    @Environment(Clock.self) private var clock
    private var showNavigation: Bool { ui.route == nil || [.tasks, .review, .reports, .settings].contains(ui.route) }

    /// The dot on Today: what it's about, and why it's there.
    private var todayDot: (color: Color, reason: String, signals: Set<String>)? {
        let day = Calendar.current.dateInterval(of: .day, for: clock.minute)!
        let allToday = ReconciledTime.entries(in: day, history: history, timer: timer, now: .now).map(\.entry)
        let conflicts = Set(Billing.conflicts(allToday).map { "overlap:" + $0.entries.map(\.id).joined(separator: "+") })
        let unsure = Set(timer.recovery.map { "check:" + $0.id })
        let unsent = Set(history.pending.map { "unsent:" + $0.id })
        let signals = conflicts.union(unsure).union(unsent)
        if !conflicts.isEmpty { return (Theme.coral, "Some billable time overlaps today", signals) }
        if !unsure.isEmpty { return (Theme.coral, "\(unsure.count) \(unsure.count == 1 ? "timer needs" : "timers need") a look", signals) }
        if !unsent.isEmpty { return (Theme.navy, "\(unsent.count) \(unsent.count == 1 ? "entry" : "entries") not sent to Moxie yet", signals) }
        return nil
    }

    private var reportsDot: (color: Color, reason: String, signals: Set<String>)? {
        let signals = reports.signals(at: clock.minute)
        guard !signals.isEmpty else { return nil }
        let due = signals.filter { $0.hasPrefix("due:") }.count, look = signals.count - due
        let reasons = [due == 0 ? nil : "\(due) maintenance \(due == 1 ? "checklist" : "checklists") due",
                       look == 0 ? nil : "\(look) \(look == 1 ? "report needs" : "reports need") a look"].compactMap { $0 }
        return (Theme.coral, reasons.joined(separator: ", "), signals)
    }

    /// Opening a page counts as having seen what its dot was about.
    @ViewBuilder private func dot(_ page: String, _ dot: (color: Color, reason: String, signals: Set<String>)?, open: Bool) -> some View {
        let signals = dot?.signals ?? []
        ZStack {
            if let dot, !open, ui.hasNew(page, signals) {
                Circle().fill(dot.color).frame(width: 7, height: 7).padding(3).allowsHitTesting(false)
                    .accessibilityLabel(dot.reason)
            }
        }
        .onChange(of: open, initial: true) { _, open in if open { ui.markSeen(page, signals) } }
        .onChange(of: signals) { _, signals in if open { ui.markSeen(page, signals) } }
    }

    var body: some View {
        let size = ui.isForm ? ui.formSize : ui.expandedSize
        VStack(spacing: 0) {
            if showNavigation { header }
            if ui.isForm {
                FittedPage(maxHeight: size.height) { page }.id(ui.route)
            } else if ui.route == .sync {
                page.frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
            } else if ui.route == nil && ui.tab == .insights {
                // One column when narrow, and it scrolls by itself.
                page.frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
            } else if size.width < 860 && (ui.showingTasks || ui.route == .review || (ui.route == nil && [.timer, .recent, .pet].contains(ui.tab))) {
                ScrollView {
                    page.frame(width: size.width, height: max(920, size.height))
                }
            } else if size.width < 860 || size.height < 550 {
                ScrollView([.horizontal, .vertical]) {
                    page.frame(width: max(860, size.width), height: max(550, size.height) - (showNavigation ? 95 : 0))
                }
            } else {
                page.frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
            }
            if showNavigation { dock }
        }
        .frame(width: size.width, height: ui.isForm ? nil : size.height).foregroundStyle(Theme.ink).tint(Theme.navy)
        .background(.white).clipShape(.rect(cornerRadius: 22))
        .overlay(RoundedRectangle(cornerRadius: 22).strokeBorder(Theme.border))
        .shadow(color: .black.opacity(0.16), radius: 13, y: 6)
        .background { keyboardShortcuts }
        .onExitCommand {
            if ui.route == .details { ui.leaveDetails(timer: timer) }
            else if ui.route == .capture, ui.composeBackTitle != nil { ui.leaveCompose() }
            else { ui.collapse() }
        }
        .onChange(of: focus.block == nil) { _, ended in if ended && ui.route == .block { ui.home() } }
    }

    private var keyboardShortcuts: some View {
        Group {
            Button("") { ui.compose() }.keyboardShortcut("n", modifiers: .command)
            Button("") {
                if let id = timer.selectedID { ui.editDetails(for: id, timer: timer, focusTitle: true) }
            }.keyboardShortcut("e", modifiers: .command)
            Button("") { calls.toggle() }.keyboardShortcut(".", modifiers: .command)
            Button("") { ui.home() }.keyboardShortcut("1", modifiers: .command)
            Button("") { ui.route = .tasks }.keyboardShortcut("2", modifiers: .command)
            Button("") { ui.reviewDate = .now; ui.route = .review }.keyboardShortcut("3", modifiers: .command)
            Button("") { ui.home(.recent) }.keyboardShortcut("4", modifiers: .command)
            Button("") { ui.home(.insights) }.keyboardShortcut("5", modifiers: .command)
            Button("") { ui.route = .reports }.keyboardShortcut("6", modifiers: .command)
        }
        .labelsHidden()
        .opacity(0)
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }

    @ViewBuilder private var page: some View {
        switch ui.route {
        case .sync: TimerComparisonView()
        case .reports: ReportsView()
        case .settings: SettingsView()
        case .review: ReviewView()
        case .tasks: TaskWorkspace()
        case .capture:
            NewClockView(draft: ui.newDraft, since: ui.startAt, resume: ui.resumeID)
                .id(ui.resumeID)
        case .addTask: CaptureView()
        case .addEntry: ManualEntryView()
        case .details:
            ScrollView {
                VStack(alignment: .leading) {
                    Button { ui.leaveDetails(timer: timer) } label: { Label("Back", systemImage: "chevron.left").font(.headline) }
                        .buttonStyle(.plain).padding([.top, .horizontal])
                    TimerTab().id(timer.selectedID)
                }.frame(maxWidth: 740)
            }
        case .block: ScrollView { FocusDashboard().frame(maxWidth: 740) }
        case nil:
            switch ui.tab {
            case .timer: TimerDashboard()
            case .focus: TaskWorkspace()
            case .recent: RecentTab()
            case .insights: InsightsTab()
            case .pet: CompanionDashboard()
            }
        }
    }

    private var header: some View {
        HStack(spacing: 9) {
            HStack(spacing: 0) {
                segment("Timers", icon: "timer", selected: ui.route == nil && ui.tab == .timer) { ui.home() }
                segment("Tasks", icon: "checklist", selected: ui.showingTasks) {
                    ui.route = .tasks
                }
                segment("Today", icon: "calendar", selected: ui.route == .review) { ui.reviewDate = .now; ui.route = .review }
                    .overlay(alignment: .topTrailing) { dot("today", todayDot, open: ui.route == .review) }
                    .help(todayDot?.reason ?? "Today’s time")
                if ui.expandedSize.width < 920 {
                    Menu {
                        Button("History") { ui.home(.recent) }
                        Button("Insights") { ui.home(.insights) }
                        Button("Reports") { ui.route = .reports }
                        Button("Compare timers") { ui.route = .sync }
                    } label: { Label("More", systemImage: "ellipsis") }
                    .menuStyle(.borderlessButton).fixedSize().padding(.horizontal, 10)
                } else {
                segment("History", icon: "clock.arrow.circlepath", selected: ui.route == nil && ui.tab == .recent) { ui.home(.recent) }
                segment("Insights", icon: "chart.bar.xaxis", selected: ui.route == nil && ui.tab == .insights) { ui.home(.insights) }
                segment("Reports", icon: "doc.text", selected: ui.route == .reports) { ui.route = .reports }
                    .overlay(alignment: .topTrailing) { dot("reports", reportsDot, open: ui.route == .reports) }
                    .help(reportsDot?.reason ?? "Reports and agreements")
                }
            }.padding(3).frame(maxWidth: 680).background(Theme.pill, in: .rect(cornerRadius: 10))
            Image(systemName: "line.3.horizontal").font(.system(size: 12, weight: .semibold)).foregroundStyle(Theme.faint)
                .frame(minWidth: 36, maxWidth: .infinity).frame(height: 52).accessibilityHidden(true)
                .overlay(WindowDragArea()).help("Drag to move").layoutPriority(-1)
            Button { ui.route = .settings } label: {
                Label("Settings", systemImage: "gearshape")
                    .font(.system(size: 13, weight: .semibold))
                    .padding(.horizontal, 14).frame(height: 36)
                    .foregroundStyle(ui.route == .settings ? .white : Theme.navy)
                    .background(ui.route == .settings ? Theme.navy : Theme.cream, in: .rect(cornerRadius: 10))
                    .contentShape(Rectangle())
            }.help("Settings (⌘,)").keyboardShortcut(",", modifiers: .command)
            Button { ui.collapse() } label: {
                Image(systemName: "chevron.up").frame(width: 36, height: 36).contentShape(Rectangle())
            }.help("Collapse (Esc)")
        }.buttonStyle(.plain).padding(.horizontal, 16).frame(height: 52)
            .background(WindowDragArea())
    }

    private var dock: some View {
        VStack(spacing: 0) {
            Divider()
            HStack(spacing: 13) {
                Button { ui.home(.pet) } label: {
                    Label("Pets", systemImage: "pawprint")
                        .foregroundStyle(ui.route == nil && ui.tab == .pet ? Theme.navy : Theme.muted)
                        .padding(.horizontal, 5).frame(height: 36).contentShape(Rectangle())
                }
                Spacer(minLength: 0)
                Button { calls.toggle() } label: {
                    let longCall = calls.isLongManualCall(at: clock.minute)
                    let elapsed = calls.callStartedAt.map { clock.minute.timeIntervalSince($0) } ?? 0
                    let label = calls.inCall
                        ? (elapsed >= 60 ? "In call · \(DurationFormat.short(elapsed))" : "In call")
                        : "Outside call"
                    Label(label, systemImage: calls.inCall ? "phone.fill" : "phone")
                        .font(.system(size: 11.5, weight: calls.inCall ? .semibold : .medium))
                        .foregroundStyle(calls.inCall ? .white : Theme.muted)
                        .padding(.horizontal, 10)
                        .frame(height: 26)
                        .background(
                            Capsule().fill(calls.inCall ? (longCall ? Theme.onBreak : Theme.running) : Theme.cream)
                        )
                        .overlay(Capsule().strokeBorder(calls.inCall ? .clear : Theme.border))
                        .contentShape(Capsule())
                }
                .help(calls.inCall ? "End call mode (⌘.)" : "Start outside call mode — pauses breaks, idle prompts and nudges (⌘.)")
                SoundMenu()
            }.buttonStyle(.plain).font(.system(size: 12, weight: .medium)).foregroundStyle(Theme.muted)
                .padding(.horizontal, 18).frame(height: 42)
        }
    }

    private func segment(_ title: String, icon: String, selected: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 5) {
                Image(systemName: icon)
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(selected ? Theme.navy : Theme.muted)
                    .accessibilityHidden(true)
                Text(title).font(.system(size: 12, weight: selected ? .bold : .medium))
            }
                .lineLimit(1).frame(maxWidth: .infinity).frame(height: 30)
                .foregroundStyle(selected ? Theme.ink : Theme.muted)
                .background(selected ? Color.white : .clear, in: .rect(cornerRadius: 7)).contentShape(Rectangle())
        }
        .accessibilityAddTraits(selected ? .isSelected : [])
        // Click to switch page, or drag from here to move the window.
        .overlay(WindowDragArea(onClick: action))
    }
}

/// Sizes a short form to its content. Scrolls only when the display is too small for it.
struct FittedPage<Content: View>: View {
    let maxHeight: CGFloat
    @ViewBuilder let content: Content
    @State private var height: CGFloat = 0

    var body: some View {
        ScrollView {
            content.onGeometryChange(for: CGFloat.self, of: \.size.height) { height = $0 }
        }
        .scrollBounceBehavior(.basedOnSize)
        .frame(height: min(maxHeight, height > 0 ? height : 400))
    }
}

struct TimerDashboard: View {
    @Environment(ReportStore.self) private var reports
    @Environment(TimerStore.self) private var timer
    @Environment(HistoryStore.self) private var history
    @Environment(WidgetUI.self) private var ui
    @Environment(Clock.self) private var clock
    @Environment(FocusStore.self) private var focus
    @Environment(AppSettings.self) private var settings
    @Environment(ActivityWatcher.self) private var activity
    @Environment(PetStore.self) private var pet
    @Environment(MoxieLiveTimer.self) private var live
    @Environment(TaskInbox.self) private var inbox
    @Environment(StatsStore.self) private var stats
    @Environment(Catalog.self) private var catalog
    @Environment(CallDetector.self) private var calls
    @Environment(AIService.self) private var ai

    @State private var quickTitle = ""
    @State private var showAllRecent = false
    @State private var isPicking = false

    private var otherClocks: [WorkClock] {
        let rest = timer.clocks.filter { $0.id != timer.selectedID }
        return rest.filter(\.session.isRunning) + rest.filter { !$0.session.isRunning }
    }

    private var todayInterval: DateInterval {
        Calendar.current.dateInterval(of: .day, for: clock.minute)!
    }

    var body: some View {
        let day = todayInterval
        let allTodayEntries = ReconciledTime.entries(in: day, history: history, timer: timer, now: .now)
        let recentToday = allTodayEntries.filter { !$0.isOpen }
        let todayTracked = Billing.tracked(allTodayEntries.map(\.entry), in: day)
        let todayBillable = Billing.tracked(allTodayEntries.map(\.entry).filter(\.isBillable), in: day)
        let todayConflict = Billing.conflicts(allTodayEntries.map(\.entry))
            .reduce(0.0) { $0 + ($1.span.intersection(with: day)?.duration ?? 0) }
        let todayHeldCount = recentToday.filter { $0.entry.isPending }.count

        let summary = todaySummaryCard(allEntries: allTodayEntries.map(\.entry), tracked: todayTracked, billable: todayBillable, conflict: todayConflict)
        let total = footer(tracked: todayTracked, conflict: todayConflict, heldCount: todayHeldCount)

        let narrow = ui.expandedSize.width < 860
        let layout = narrow ? AnyLayout(VStackLayout(spacing: 0)) : AnyLayout(HStackLayout(alignment: .top, spacing: 0))
        Group {
            switch settings.mainLayout {
            case .balanced:
                layout {
                    timersColumn(total: total).frame(width: narrow ? nil : min(468, max(436, ui.expandedSize.width * 0.48)))
                        .frame(minHeight: narrow ? 490 : nil)
                    Divider()
                    rightPane(recentToday: recentToday, summary: summary)
                }
            case .columns:
                layout {
                    timersColumn(total: total, small: true).frame(width: narrow ? nil : 366).frame(height: narrow ? 420 : nil)
                    Divider()
                    HStack(spacing: 0) { taskLists }
                }
            case .tasks:
                VStack(spacing: 0) {
                    TimerSyncStrip(compact: false)
                    slimTimer(tracked: todayTracked).padding(.horizontal, 16).padding(.vertical, 10)
                    VStack(spacing: 8) { RemoteTimerBanner(); alertsStack }.padding(.horizontal, 16)
                    Divider()
                    HStack(spacing: 0) { taskLists }
                }
            case .single:
                oneThing(total: total)
            }
        }
        .task {
            if settings.isConfigured {
                async let loadTasks: () = inbox.refreshIfStale(mcp: live.isActive ? live.mcp : nil)
                async let loadClients: () = catalog.loadClients()
                _ = await (loadTasks, loadClients)
            }
            if live.isConnected && live.hasAccountAccess { await inbox.refreshStandaloneIfStale(mcp: live.mcp) }
            if live.isActive {
                await MoxieEntriesCache.shared.refresh(todayInterval)
            }
            await timer.settleUncertain()
        }
    }

    // MARK: Layouts

    private func timersColumn(total: some View, small: Bool = false) -> some View {
        VStack(spacing: 0) {
            TimerSyncStrip(compact: false)
            activeTimersHeader
            if let item = timer.selected { hero(item, small: small) } else { empty(small: small) }
            ScrollView {
                VStack(spacing: 0) {
                    CompanionMessage()
                    RemoteTimerBanner()
                    if small { alertsStack.padding(.horizontal, 16).padding(.top, 10) }
                    otherGroup("Running", running: true)
                    otherGroup("Paused", running: false)
                    total
                    if settings.petEnabled && settings.showQuest {
                        QuestProgress(compact: false).padding(16)
                            .background(Theme.cream, in: .rect(cornerRadius: 16)).padding(.horizontal, 16).padding(.bottom, 16)
                    }
                }
            }
            Button { ui.compose() } label: {
                Label("New timer", systemImage: "plus").frame(maxWidth: .infinity)
            }.buttonStyle(PrimaryButtonStyle()).padding(.horizontal, 16).padding(.vertical, 10)
        }.padding(.top, 6)
    }

    /// Project tasks and standalone tasks, equally wide.
    @ViewBuilder private var taskLists: some View {
        TaskListView(standaloneIDs: Set(inbox.standaloneTasks.map(\.id)), brief: true)
            .frame(minWidth: 0, maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        Divider()
        StandalonePane(brief: true)
            .frame(minWidth: 0, maxWidth: .infinity, maxHeight: .infinity, alignment: .top).background(Theme.lavender.opacity(0.65))
    }

    /// The main timer as one line, for the layout that is mostly tasks.
    private func slimTimer(tracked: TimeInterval) -> some View {
        VStack(spacing: 8) {
            HStack(spacing: 12) {
                if settings.petEnabled {
                    Button { ui.home(.pet) } label: { PetPortrait(size: 52, pose: timer.selected?.session.isRunning == true ? "Work" : "Pip") }
                        .buttonStyle(.plain).accessibilityLabel("Companions")
                }
                if let item = timer.selected {
                    Button { ui.editDetails(for: item.id, timer: timer, focusTitle: true) } label: {
                        VStack(alignment: .leading, spacing: 3) {
                            Text(item.title).font(.system(size: 16, weight: .bold))
                            Text([item.status(timer), item.draft.contextLabel].filter { !$0.isEmpty }.joined(separator: " · "))
                                .font(.system(size: 11.5)).foregroundStyle(Theme.muted)
                        }.lineLimit(1).frame(maxWidth: .infinity, alignment: .leading).contentShape(Rectangle())
                    }.buttonStyle(.plain).help("Edit timer details (⌘E)")
                    ClockDigits(item: item).font(.system(size: 26, weight: .bold).monospacedDigit()).fixedSize()
                    controls(item, small: true)
                } else {
                    TextField("What are you working on?", text: $quickTitle).textFieldStyle(.roundedBorder).onSubmit { quickStart() }
                    Button { quickStart() } label: { Label("Start timer", systemImage: "play.fill") }.buttonStyle(PrimaryButtonStyle())
                }
                Button { ui.compose() } label: { Image(systemName: "plus") }.buttonStyle(ChipButtonStyle()).help("New timer (⌘N)")
                Button { ui.reviewDate = clock.minute; ui.route = .review } label: {
                    VStack(alignment: .trailing, spacing: 1) {
                        Text("Today").font(.system(size: 10.5)).foregroundStyle(Theme.muted)
                        Text(DurationFormat.short(tracked)).font(.system(size: 13.5, weight: .bold)).monospacedDigit()
                    }.contentShape(Rectangle())
                }.buttonStyle(.plain).help("Review today’s time")
                layoutMenu
            }
            if !otherClocks.isEmpty {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 6) {
                        ForEach(otherClocks) { item in
                            Button { timer.select(item.id) } label: {
                                HStack(spacing: 6) {
                                    Circle().fill(item.session.isRunning ? Theme.running : Theme.faint).frame(width: 7, height: 7)
                                    Text(item.title).lineLimit(1).frame(maxWidth: 150)
                                    ClockDigits(item: item).monospacedDigit()
                                }.font(.system(size: 11.5, weight: .semibold))
                            }.buttonStyle(ChipButtonStyle()).help("Make this the main timer").contextMenu { ClockMenu(item: item) }
                        }
                    }
                }
            }
        }
    }

    /// One timer, the pet, and the next three things.
    private func oneThing(total: some View) -> some View {
        let working = timer.selected?.session.isRunning == true
        let current = timer.selected?.draft.task?.id
        let after = NextJob.tasks(inbox: inbox, now: clock.minute).filter { $0.id != current }.prefix(3)
        return VStack(spacing: 0) {
            TimerSyncStrip(compact: false)
            ScrollView {
                VStack(spacing: 14) {
                    VStack(spacing: 8) { RemoteTimerBanner(); alertsStack }
                    PetSays(size: 120, width: settings.petEnabled ? 330 : 420, mode: working ? .work : nil) {
                        ComicText(pet.line ?? (working ? "One thing at a time. I’ve got the clock." : "Pick one thing. Just one."), size: 15)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                    if let item = timer.selected {
                        VStack(spacing: 6) {
                            Button { ui.editDetails(for: item.id, timer: timer, focusTitle: true) } label: {
                                Text(item.title).font(.system(size: 24, weight: .bold)).lineLimit(2).multilineTextAlignment(.center)
                            }.buttonStyle(.plain).help("Edit timer details (⌘E)")
                            Text([item.status(timer), item.draft.contextLabel].filter { !$0.isEmpty }.joined(separator: " · "))
                                .font(.system(size: 12.5)).foregroundStyle(Theme.muted)
                            ClockDigits(item: item).font(.system(size: 62, weight: .bold).monospacedDigit()).lineLimit(1)
                            controls(item)
                        }
                    } else {
                        HStack(spacing: 8) {
                            TextField("What are you working on?", text: $quickTitle).textFieldStyle(.roundedBorder).controlSize(.large).onSubmit { quickStart() }
                            Button { quickStart() } label: { Label("Start", systemImage: "play.fill") }.buttonStyle(PrimaryButtonStyle())
                        }
                    }
                    ForEach(otherClocks) { TimerCard(item: $0) }
                    if !after.isEmpty {
                        VStack(alignment: .leading, spacing: 7) {
                            CapsLabel(timer.selected == nil ? "Good places to start" : "After this")
                            ForEach(Array(after)) { quickRow($0) }
                        }
                    }
                    total
                }.frame(width: min(540, ui.expandedSize.width - 48)).padding(.vertical, 12).frame(maxWidth: .infinity)
            }.overlay(alignment: .topTrailing) { layoutMenu.padding(.trailing, 20).padding(.top, 14) }
        }
    }

    /// Switches the arrangement from the screen itself; the drawn examples live in Settings.
    private var layoutMenu: some View {
        @Bindable var settings = settings
        return Menu {
            Picker("View", selection: $settings.mainLayout) { ForEach(MainLayout.allCases) { Text($0.title).tag($0) } }
                .pickerStyle(.inline)
            Divider()
            Button("See examples…") { ui.settingsPage = "Views"; ui.route = .settings }
        } label: { Image(systemName: "rectangle.3.group") }
            .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize()
            .help("Choose how this screen is arranged").accessibilityLabel("Choose view")
    }

    private func controls(_ item: WorkClock, small: Bool = false) -> some View {
        let focusingThis = focus.block?.ownerID == item.id && focus.block?.isWorking == true
        return HStack(spacing: 8) {
            Button {
                if item.session.isRunning { timer.setRunning(false, id: item.id) } else { ui.resume(item, timer: timer) }
            } label: {
                Label(item.session.isRunning ? "Pause" : "Resume", systemImage: item.session.isRunning ? "pause.fill" : "play.fill")
            }.buttonStyle(PrimaryButtonStyle())
            Button { timer.requestStop(item.id) } label: {
                Label("Stop", systemImage: "stop.fill").fontWeight(.semibold)
                    .padding(.horizontal, small ? 10 : 14).frame(height: 38).background(.white, in: .rect(cornerRadius: 10))
                    .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(Theme.border))
            }.buttonStyle(.plain)
            if focus.block == nil || focusingThis {
                Button {
                    if focusingThis { ui.route = .block }
                    else {
                        timer.select(item.id)
                        focus.startFromTimer()
                        ui.route = .block
                    }
                } label: {
                    Image(systemName: "scope")
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundStyle(focusingThis ? .white : Theme.navy)
                        .frame(width: 38, height: 38)
                        .background(focusingThis ? Theme.running : .white, in: .rect(cornerRadius: 10))
                        .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(Theme.border))
                }
                .buttonStyle(.plain)
                .help(focusingThis ? "Open active focus block" : "Start a \(focus.suggestedMinutes)-minute focus block on this timer")
            }
        }.disabled(timer.isSaving)
    }

    // MARK: Left Column — Active Timers

    @ViewBuilder private func otherGroup(_ label: String, running: Bool) -> some View {
        let group = otherClocks.filter { $0.session.isRunning == running }
        if !group.isEmpty {
            Text("\(label) · \(group.count)").font(.caption.bold()).foregroundStyle(Theme.muted)
                .frame(maxWidth: .infinity, alignment: .leading).padding(.horizontal, 20).padding(.top, 12)
            ForEach(group) { item in TimerCard(item: item).padding(.horizontal, 16).padding(.top, 6) }
        }
    }

    private var activeTimersHeader: some View {
        let running = timer.running.count
        let paused = timer.clocks.count - running
        let hasRemote = live.pendingRemote != nil
        var parts: [String] = []
        if running > 0 { parts.append("\(running) running") }
        if paused > 0 { parts.append("\(paused) paused") }
        if hasRemote { parts.append("1 in Moxie") }
        let summary = parts.isEmpty ? "No active timers" : parts.joined(separator: " · ")

        return HStack(spacing: 8) {
            Text("Active timers").font(.system(size: 16, weight: .bold))
            Text(summary)
                .font(.system(size: 11.5, weight: .medium))
                .foregroundStyle(running > 0 || hasRemote ? Theme.navy : Theme.muted)
                .padding(.horizontal, 8)
                .frame(height: 22)
                .background(Capsule().fill((running > 0 || hasRemote) ? Theme.lavender : Theme.cream))
            Spacer()
            if running > 1 {
                Button("Pause all") { timer.pauseAll() }.buttonStyle(.link).font(.system(size: 12))
            }
            layoutMenu
        }.padding(.horizontal, 20).frame(height: 36).padding(.bottom, 4)
    }

    private func quickStart() {
        guard timer.clocks.isEmpty, !timer.isSaving else { return }
        timer.begin(EntryDraft(notes: quickTitle.trimmingCharacters(in: .whitespacesAndNewlines)), choice: .parallel)
        quickTitle = ""
    }

    private func empty(small: Bool) -> some View {
        ZStack(alignment: .leading) {
            Landscape()
            portrait("Pip", small: small)
            VStack(alignment: .leading, spacing: 9) {
                Text("Ready when you are").font(.system(size: 20, weight: .bold))
                TextField("What are you working on?", text: $quickTitle)
                    .textFieldStyle(.roundedBorder).frame(maxWidth: 226)
                    .onSubmit { quickStart() }
                Button { quickStart() } label: {
                    Label("Start timer", systemImage: "play.fill")
                }.buttonStyle(PrimaryButtonStyle()).keyboardShortcut(.return, modifiers: [])
            }.padding(.leading, 20)
        }.frame(height: 196).clipShape(.rect(cornerRadius: 17)).padding(.horizontal, 16)
    }

    private func portrait(_ pose: String, small: Bool) -> some View {
        HStack {
            Spacer()
            if settings.petEnabled {
                Button { ui.home(.pet) } label: { PetPortrait(size: small ? 92 : 152, pose: pose) }
                    .accessibilityLabel("Companions").buttonStyle(.plain).padding(.trailing, small ? 2 : 8).offset(y: small ? 34 : 12)
            }
        }
    }

    private func hero(_ item: WorkClock, small: Bool) -> some View {
        let start = item.session.start(at: .now)
        let longRunning = item.isLongRunning(at: clock.minute)
        return ZStack(alignment: .leading) {
            Landscape()
            portrait(item.session.isRunning ? "Work" : "Pip", small: small)
            VStack(alignment: .leading, spacing: 6) {
                HStack(spacing: 5) {
                    Circle().fill(item.session.isRunning ? Theme.mint : Theme.muted).frame(width: 7, height: 7)
                    Text(item.status(timer) + (item.draft.isBillable ? " · Billable" : " · Non-billable"))
                        .font(.system(size: 11.5, weight: .semibold))
                        .foregroundStyle(item.session.isRunning ? Theme.mint : Theme.muted)
                        .lineLimit(1)
                }
                HStack(alignment: .center, spacing: 6) {
                    Button { ui.editDetails(for: item.id, timer: timer, focusTitle: true) } label: {
                        Text(item.title)
                            .font(.system(size: 21, weight: .bold))
                            .foregroundStyle(Theme.ink)
                            .lineLimit(1)
                    }.buttonStyle(.plain)
                    Button { ui.editDetails(for: item.id, timer: timer, focusTitle: true) } label: {
                        if item.isUntitled {
                            Label("Add title", systemImage: "pencil")
                                .font(.system(size: 11, weight: .bold))
                                .foregroundStyle(.white)
                                .padding(.horizontal, 8)
                                .frame(height: 22)
                                .background(Capsule().fill(Theme.onBreak))
                        } else {
                            Image(systemName: "pencil")
                                .font(.system(size: 11, weight: .bold))
                                .foregroundStyle(Theme.navy)
                                .frame(width: 24, height: 24)
                                .background(Circle().fill(.white.opacity(0.75)))
                        }
                    }
                    .buttonStyle(.plain)
                    .help(item.isUntitled ? "Name this timer and pick a client or task (⌘E)" : "Edit timer details (⌘E)")
                }
                Button { ui.editDetails(for: item.id, timer: timer, focusTitle: item.isUntitled) } label: {
                    HStack(spacing: 4) {
                        Text(item.draft.contextLabel.isEmpty ? "Add client, project or notes ›" : item.draft.contextLabel)
                            .font(.system(size: 12))
                            .foregroundStyle(Theme.muted)
                            .lineLimit(1)
                        Text("· \(start.formatted(date: .omitted, time: .shortened))")
                            .font(.system(size: 11))
                            .foregroundStyle(Theme.faint)
                            .fixedSize()
                    }
                }.buttonStyle(.plain).help(item.title + "\n" + item.draft.contextLabel)

                if longRunning {
                    Button { ui.editDetails(for: item.id, timer: timer, focusTitle: false) } label: {
                        Label(
                            Calendar.current.isDateInToday(start) ? "Running 4h+ · Adjust time ›" : "Running since \(start.relativeDayName) · Adjust ›",
                            systemImage: "exclamationmark.triangle.fill"
                        )
                        .font(.system(size: 10.5, weight: .semibold))
                        .foregroundStyle(Color(red: 0.65, green: 0.29, blue: 0.04))
                        .padding(.horizontal, 8).frame(height: 20)
                        .background(Capsule().fill(Color.orange.opacity(0.18)))
                    }.buttonStyle(.plain)
                } else if let step = item.draft.nextStep?.trimmingCharacters(in: .whitespacesAndNewlines), !step.isEmpty {
                    Label(step, systemImage: "arrow.right.circle.fill")
                        .font(.system(size: 11, weight: .medium))
                        .foregroundStyle(Theme.navy)
                        .lineLimit(1)
                }

                ClockDigits(item: item)
                    .font(.system(size: 40, weight: .bold).monospacedDigit())
                    .minimumScaleFactor(0.7)
                    .lineLimit(1)

                controls(item, small: small)
            }.frame(width: small ? 292 : settings.petEnabled ? 250 : 370, alignment: .leading).padding(.leading, 18)
        }.frame(height: longRunning ? 212 : 196).clipShape(.rect(cornerRadius: 17)).padding(.horizontal, 16)
        .contextMenu { ClockMenu(item: item) }
        .overlay(alignment: .topTrailing) {
            Menu { ClockMenu(item: item) } label: { Image(systemName: "ellipsis") }
                .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize().padding(.trailing, 30).padding(.top, 12).help("Timer actions")
        }
    }

    private func footer(tracked: TimeInterval, conflict: TimeInterval, heldCount: Int) -> some View {
        HStack {
            Image(systemName: "clock")
            Text("Today").foregroundStyle(Theme.muted)
            Text(DurationFormat.short(tracked)).bold()
            Spacer()
            Button {
                ui.reviewDate = clock.minute
                ui.route = .review
            } label: {
                if conflict > 0 {
                    Text("Review \(conflict < 60 ? String(Int(conflict)) + "s" : DurationFormat.short(conflict)) overlap  ›")
                        .foregroundStyle(Color(red: 0.65, green: 0.29, blue: 0.04))
                } else if heldCount > 0 {
                    Text("Review \(heldCount) held  ›").foregroundStyle(Theme.navy)
                } else {
                    Text("Review time  ›").foregroundStyle(Theme.navy)
                }
            }.buttonStyle(.plain)
        }.padding(.horizontal, 22).frame(height: 44)
    }

    // MARK: Right Column — Today & Up Next

    private struct DueMaintenanceItem: Identifiable {
        let item: SLAReminder
        let work: SLAWork
        var id: String { item.completionID(work) }
    }

    private func rightPane(recentToday: [ReconciledTime.Entry], summary: some View) -> some View {
        let activeTaskIDs = Set(timer.clocks.compactMap { $0.draft.task?.id })
        let activeTicketIDs = Set(timer.clocks.compactMap { $0.draft.ticket?.id })
        let topTasks = Array(inbox.visibleTasks.filter { task in
            if let tid = task.sourceTicketId, activeTicketIDs.contains(tid) { return false }
            if !task.isTicket && activeTaskIDs.contains(task.id) { return false }
            return !inbox.standaloneTasks.contains { $0.id == task.id }
        }.prefix(3))
        let standalone = TaskInbox.ranked(inbox.standaloneTasks.filter { $0.isOpen && !activeTaskIDs.contains($0.id) }, now: clock.minute) { inbox.isFlagged($0) }
        let dueMaintenance = reports.reminders(at: clock.minute, onlyDue: true)
            .flatMap { item in item.remaining.map { DueMaintenanceItem(item: item, work: $0) } }

        return VStack(spacing: 0) {
            HStack(spacing: 10) {
                Text("Today & Up next").font(.system(size: 16, weight: .bold))
                Spacer()
                if let block = focus.block {
                    Button(block.pausedAt == nil ? "Focus block" : "Focus paused") { ui.route = .block }
                        .buttonStyle(.link).font(.system(size: 12))
                }
                Button("Tasks ›") { ui.route = .tasks }
                    .buttonStyle(.plain).font(.system(size: 12, weight: .semibold)).foregroundStyle(Theme.navy)
            }.padding(.horizontal, 20).frame(height: 44)

            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    alertsStack
                    summary
                    upNextSection(dueMaintenance: dueMaintenance, topTasks: topTasks)
                    standaloneSection(standalone)
                    recentTodaySection(recentToday)
                    if !settings.isConfigured {
                        Button("Connect to Moxie for clients and billing") {
                            ui.settingsPage = "Moxie account"
                            ui.route = .settings
                        }.buttonStyle(.link).padding(.horizontal, 4)
                    }
                }
                .padding(.horizontal, 18)
                .padding(.bottom, 18)
            }
        }
    }

    @ViewBuilder
    private var alertsStack: some View {
        UpdateBanner()
        if calls.isLongManualCall(at: clock.minute), let started = calls.callStartedAt {
            HStack(spacing: 8) {
                Image(systemName: "phone.fill").foregroundStyle(Theme.onBreak)
                Text("Call mode on for \(DurationFormat.short(clock.minute.timeIntervalSince(started))) — breaks & idle checks paused.")
                    .font(.system(size: 11.5))
                    .fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 4)
                Button("End call") { calls.toggle() }.buttonStyle(ChipButtonStyle())
            }
            .padding(10)
            .background(RoundedRectangle(cornerRadius: 10).fill(Theme.onBreak.opacity(0.12)))
        }
        SaveNoticeBanner()
        if let message = timer.lastError {
            ErrorBanner(message: message) { timer.lastError = nil }
        }
        if let message = history.storageError {
            ErrorBanner(message: message) { history.storageError = nil }
        }
        if activity.nudge != .none, let since = activity.untrackedSince {
            HStack(spacing: 8) {
                Image(systemName: "clock.badge.exclamationmark").foregroundStyle(Theme.onBreak)
                Text("Untracked activity since \(since.formatted(date: .omitted, time: .shortened))")
                    .font(.system(size: 12, weight: .medium))
                Spacer()
                Button("Track from \(since.formatted(date: .omitted, time: .shortened))") {
                    ui.compose(since: since)
                }.buttonStyle(ChipButtonStyle())
            }
            .padding(10)
            .background(RoundedRectangle(cornerRadius: 10).fill(Theme.onBreak.opacity(0.1)))
        }
    }

    private func todaySummaryCard(
        allEntries: [LoggedEntry],
        tracked: TimeInterval,
        billable: TimeInterval,
        conflict: TimeInterval
    ) -> some View {
        let todayStats = stats.day(clock.minute)
        let streak = stats.streak(now: .now)
        let billablePct = tracked > 0 ? Int((billable / tracked * 100).rounded()) : 0
        let feeEstimate = settings.rates.estimate(allEntries)
        let showFee = !feeEstimate.isEmpty && feeEstimate != "No billable time" && feeEstimate != "Rate missing"
        let unsent = history.pending.count

        return VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 12) {
                VStack(alignment: .leading, spacing: 2) {
                    CapsLabel("Tracked today")
                    Text(DurationFormat.short(tracked))
                        .font(.system(size: 20, weight: .bold).monospacedDigit())
                        .foregroundStyle(Theme.ink)
                }
                Divider().frame(height: 30)
                VStack(alignment: .leading, spacing: 2) {
                    CapsLabel("Billable")
                    HStack(alignment: .firstTextBaseline, spacing: 4) {
                        Text(tracked > 0 ? "\(billablePct)%" : "—")
                            .font(.system(size: 16, weight: .bold).monospacedDigit())
                            .foregroundStyle(Theme.ink)
                        if showFee {
                            Text("· " + feeEstimate)
                                .font(.system(size: 11.5, weight: .semibold))
                                .foregroundStyle(Theme.mint)
                                .lineLimit(1)
                        } else if billable > 0 {
                            Text("(\(DurationFormat.short(billable)))")
                                .font(.system(size: 11))
                                .foregroundStyle(Theme.muted)
                        }
                    }
                }
                Spacer(minLength: 0)
            }

            HStack(spacing: 6) {
                miniStat("\(todayStats.blocksCompleted)", todayStats.blocksCompleted == 1 ? "block" : "blocks", icon: "scope")
                miniStat("\(todayStats.tasksDone)", "done", icon: "checkmark.circle")
                if streak > 0 {
                    miniStat("\(streak)d", "streak", icon: "flame.fill", tint: Theme.onBreak)
                }
                Spacer(minLength: 0)
            }

            if conflict > 0 {
                reviewLink("\(conflict < 60 ? "\(Int(conflict))s" : DurationFormat.short(conflict)) of overlapping time today",
                           icon: "exclamationmark.triangle.fill", warning: true) {
                    ui.reviewDate = clock.minute
                    ui.route = .review
                }
            }
            if unsent > 0 {
                reviewLink("\(unsent) \(unsent == 1 ? "entry" : "entries") to review and send to Moxie", icon: "tray.full.fill", warning: false) {
                    ui.openUnsent()
                }
            }
        }
        .padding(12)
        .background(Theme.cream, in: .rect(cornerRadius: 14))
        .overlay(RoundedRectangle(cornerRadius: 14).strokeBorder(Theme.border))
    }

    private func reviewLink(_ text: String, icon: String, warning: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 6) {
                Image(systemName: icon).font(.system(size: 11))
                Text(text).font(.system(size: 11.5, weight: .semibold)).lineLimit(1)
                Spacer()
                Image(systemName: "chevron.right").font(.system(size: 10, weight: .bold))
            }
            .foregroundStyle(warning ? Color(red: 0.65, green: 0.29, blue: 0.04) : Theme.navy)
            .padding(.horizontal, 10).frame(height: 28)
            .background(RoundedRectangle(cornerRadius: 8).fill(warning ? Color.orange.opacity(0.14) : Theme.navy.opacity(0.08)))
            .contentShape(Rectangle())
        }.buttonStyle(.plain)
    }

    private func miniStat(_ value: String, _ label: String, icon: String, tint: Color = Theme.navy) -> some View {
        HStack(spacing: 3) {
            Image(systemName: icon).font(.system(size: 9, weight: .bold)).foregroundStyle(tint)
            Text(value).font(.system(size: 11, weight: .bold)).foregroundStyle(Theme.ink)
            Text(label).font(.system(size: 10)).foregroundStyle(Theme.muted)
        }
        .padding(.horizontal, 7).frame(height: 22)
        .background(Capsule().fill(.white))
        .overlay(Capsule().strokeBorder(Theme.border))
    }

    private func recentTodaySection(_ recent: [ReconciledTime.Entry]) -> some View {
        let shown = showAllRecent ? recent : Array(recent.prefix(4))
        return VStack(alignment: .leading, spacing: 6) {
            HStack {
                CapsLabel("Worked on today")
                if !recent.isEmpty {
                    Text("\(recent.count)")
                        .font(.system(size: 10, weight: .bold).monospacedDigit())
                        .foregroundStyle(Theme.muted)
                        .padding(.horizontal, 6).frame(height: 16)
                        .background(Capsule().fill(Theme.cream))
                }
                Spacer()
                Button("History ›") { ui.home(.recent) }
                    .buttonStyle(.plain).font(.system(size: 11, weight: .semibold)).foregroundStyle(Theme.navy)
            }

            if recent.isEmpty {
                Text("Finished and held sessions from today will appear here so you can resume in one click.")
                    .font(.system(size: 11.5))
                    .foregroundStyle(Theme.muted)
                    .padding(10)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(Theme.cream.opacity(0.6), in: .rect(cornerRadius: 10))
            } else {
                VStack(spacing: 5) {
                    ForEach(shown) { row in
                        let entry = row.entry
                        HStack(spacing: 9) {
                            ClientAvatar(name: entry.draft.client?.name ?? (entry.draft.standaloneID != nil ? "S" : "?"), size: 26)
                            VStack(alignment: .leading, spacing: 2) {
                                HStack(spacing: 5) {
                                    Text(entry.draft.title)
                                        .font(.system(size: 12.5, weight: .semibold))
                                        .foregroundStyle(Theme.ink)
                                        .lineLimit(1)
                                    if entry.isPending {
                                        tinyBadge("HELD", color: Theme.onBreak)
                                    } else if row.fromMoxie {
                                        tinyBadge("MOXIE", color: Theme.navy)
                                    } else if !entry.isBillable {
                                        tinyBadge("NON-BILL", color: Theme.muted)
                                    }
                                }
                                Text(recentSubtitle(entry))
                                    .font(.system(size: 11))
                                    .foregroundStyle(Theme.muted)
                                    .lineLimit(1)
                            }
                            Spacer(minLength: 4)
                            Text(DurationFormat.short(entry.duration))
                                .font(.system(size: 12, weight: .semibold).monospacedDigit())
                                .foregroundStyle(Theme.ink)
                            Button {
                                ui.compose(entry.draft.reusable)
                            } label: {
                                Image(systemName: "play.fill")
                                    .font(.system(size: 9, weight: .bold))
                                    .foregroundStyle(.white)
                                    .frame(width: 24, height: 24)
                                    .background(Circle().fill(Theme.navy))
                                    .contentShape(Circle())
                            }
                            .buttonStyle(.plain)
                            .help("Resume “\(entry.draft.title)” as a new timer")
                        }
                        .padding(.horizontal, 10).padding(.vertical, 7)
                        .background(Theme.cream, in: .rect(cornerRadius: 10))
                    }
                    if recent.count > 4 {
                        Button(showAllRecent ? "Show fewer" : "Show all \(recent.count) sessions today") {
                            withAnimation(.easeOut(duration: 0.15)) { showAllRecent.toggle() }
                        }
                        .buttonStyle(.link)
                        .font(.system(size: 11.5))
                        .padding(.top, 2)
                    }
                }
            }
        }
    }

    private func recentSubtitle(_ entry: LoggedEntry) -> String {
        let span = "\(entry.start.formatted(date: .omitted, time: .shortened))–\(entry.end.formatted(date: .omitted, time: .shortened))" + (entry.pauseNote.map { " · " + $0 } ?? "")
        let context = entry.draft.contextLabel
        return context.isEmpty ? span : "\(context) · \(span)"
    }

    private func upNextSection(dueMaintenance: [DueMaintenanceItem], topTasks: [MoxieTask]) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 6) {
                CapsLabel("Project tasks")
                Spacer()
                if !inbox.visibleTasks.isEmpty {
                    Button { Task { await pickNext() } } label: {
                        HStack(spacing: 4) {
                            if isPicking { ProgressView().controlSize(.mini) } else { Image(systemName: "sparkles") }
                            Text(isPicking ? "Choosing…" : "Pick for me")
                        }
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(Theme.navy)
                        .padding(.horizontal, 8).frame(height: 22)
                        .background(Capsule().fill(Theme.navy.opacity(0.08)))
                    }
                    .buttonStyle(.plain)
                    .disabled(isPicking)
                    .help(ai.hasEnabledEngine ? "Let AI pick the best next task to start" : "Start the highest-priority task")
                }
            }

            // 1. Saved-for-later drafts
            ForEach(timer.saved, id: \.self) { draft in
                HStack(spacing: 8) {
                    Button { ui.compose(draft) } label: {
                        HStack(spacing: 8) {
                            Image(systemName: "play.circle.fill").foregroundStyle(Theme.navy)
                            VStack(alignment: .leading, spacing: 1) {
                                Text(draft.title).font(.system(size: 12.5, weight: .semibold)).lineLimit(1)
                                if !draft.contextLabel.isEmpty {
                                    Text(draft.contextLabel).font(.system(size: 11)).foregroundStyle(Theme.muted).lineLimit(1)
                                }
                            }
                            Spacer(minLength: 4)
                        }.contentShape(Rectangle())
                    }.buttonStyle(.plain)
                    Button { timer.removeSaved(draft) } label: {
                        Image(systemName: "xmark").font(.system(size: 10, weight: .bold)).foregroundStyle(Theme.faint)
                            .frame(width: 22, height: 22).contentShape(Rectangle())
                    }.buttonStyle(.plain).help("Remove from Up next")
                }
                .padding(.horizontal, 10).padding(.vertical, 8)
                .background(Theme.lavender.opacity(0.55), in: .rect(cornerRadius: 10))
            }

            // 2. Due SLA / Maintenance checklists
            ForEach(dueMaintenance, id: \.id) { entry in
                HStack(spacing: 8) {
                    Button {
                        reports.selected = entry.item.plan.id
                        ui.route = .reports
                    } label: {
                        HStack(spacing: 8) {
                            Image(systemName: "checklist").font(.system(size: 12)).foregroundStyle(Theme.coral)
                            VStack(alignment: .leading, spacing: 1) {
                                Text("\(entry.item.plan.client.name) · \(entry.work.rawValue)")
                                    .font(.system(size: 12, weight: .semibold)).lineLimit(1)
                                Text("Due by \(ReportCycle.format(entry.item.cycle.end.addingTimeInterval(-1), "d MMM"))")
                                    .font(.system(size: 10.5)).foregroundStyle(Theme.danger)
                            }
                            Spacer(minLength: 4)
                        }.contentShape(Rectangle())
                    }.buttonStyle(.plain)
                    Button("Start") { ui.compose(entry.item.draft(entry.work)) }
                        .buttonStyle(ChipButtonStyle())
                }
                .padding(.horizontal, 10).padding(.vertical, 7)
                .background(Theme.coral.opacity(0.08), in: .rect(cornerRadius: 10))
                .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(Theme.coral.opacity(0.2)))
            }

            if dueMaintenance.isEmpty && reports.attention > 0 {
                Button("Check report delivery (\(reports.attention))  ›") { ui.route = .reports }
                    .buttonStyle(.link).font(.system(size: 12))
            }

            // 3. Top priority Moxie tasks & tickets
            if !topTasks.isEmpty {
                VStack(spacing: 5) {
                    ForEach(topTasks) { quickRow($0) }
                }
                if inbox.visibleTasks.count > topTasks.count {
                    Button { ui.route = .tasks } label: {
                        HStack(spacing: 4) {
                            Text("See all \(inbox.visibleTasks.count) project tasks")
                            Image(systemName: "arrow.right").font(.system(size: 9, weight: .bold))
                        }
                        .font(.system(size: 11.5, weight: .semibold))
                        .foregroundStyle(Theme.navy)
                    }.buttonStyle(.plain).padding(.top, 2).padding(.leading, 4)
                }
            } else if inbox.isLoading {
                HStack(spacing: 8) {
                    ProgressView().controlSize(.small)
                    Text("Loading Moxie tasks…").font(.system(size: 12)).foregroundStyle(Theme.muted)
                }.padding(.vertical, 8)
            } else if timer.saved.isEmpty && dueMaintenance.isEmpty {
                Button { ui.route = .tasks } label: {
                    HStack {
                        Label("Choose or add a task", systemImage: "checklist")
                        Spacer()
                        Image(systemName: "chevron.right")
                    }.padding(14).foregroundStyle(Theme.navy)
                        .background(Theme.cream, in: .rect(cornerRadius: 12))
                }.buttonStyle(.plain)
            }
        }
    }

    /// One task in a short list: what, for whom, by when, and a play button.
    private func quickRow(_ task: MoxieTask) -> some View {
        let own = task.isStandalone
        return HStack(spacing: 8) {
            Image(systemName: task.isTicket ? "ticket.fill" : own ? "checkmark.circle" : "checklist")
                .font(.system(size: 11)).foregroundStyle(task.isTicket ? Theme.warmup : Theme.navy).frame(width: 18)
            VStack(alignment: .leading, spacing: 2) {
                Text(task.name).font(.system(size: 12.5, weight: .medium)).foregroundStyle(Theme.ink).lineLimit(1)
                HStack(spacing: 5) {
                    let context = own ? "" : task.timerDraft.contextLabel
                    if !context.isEmpty { Text(context).font(.system(size: 10.5)).foregroundStyle(Theme.muted).lineLimit(1) }
                    if let reason = inbox.moxieReason(for: task) {
                        Label(reason, systemImage: "sparkles").font(.system(size: 10, weight: .medium)).foregroundStyle(Theme.navy).lineLimit(1)
                    }
                }
            }
            Spacer(minLength: 4)
            if let due = task.due { DueBadge(date: due) }
            Button { ui.compose(task.timerDraft) } label: {
                Image(systemName: "play.fill").font(.system(size: 9, weight: .bold)).foregroundStyle(.white)
                    .frame(width: 24, height: 24).background(Circle().fill(Theme.navy)).contentShape(Circle())
            }.buttonStyle(.plain).help("Start timer on “\(task.name)”")
        }
        .padding(.horizontal, 10).padding(.vertical, 7).frame(minHeight: 40)
        .background(own ? Theme.lavender.opacity(0.7) : Theme.cream, in: .rect(cornerRadius: 10))
    }

    /// The same visibility as project tasks: small jobs without a client are the easiest to forget.
    @ViewBuilder private func standaloneSection(_ tasks: [MoxieTask]) -> some View {
        if !tasks.isEmpty {
            VStack(alignment: .leading, spacing: 5) {
                HStack {
                    CapsLabel("Standalone tasks")
                    Spacer()
                    if tasks.count > 3 {
                        Button("See all \(tasks.count) ›") { ui.route = .tasks }
                            .buttonStyle(.plain).font(.system(size: 11, weight: .semibold)).foregroundStyle(Theme.navy)
                    }
                }.padding(.bottom, 1)
                ForEach(tasks.prefix(3)) { quickRow($0) }
            }
        }
    }

    private func tinyBadge(_ text: String, color: Color) -> some View {
        Text(text)
            .font(.system(size: 8, weight: .bold))
            .tracking(0.3)
            .foregroundStyle(color)
            .padding(.horizontal, 4.5).padding(.vertical, 1.5)
            .background(Capsule().fill(color.opacity(0.12)))
    }

    private func pickNext() async {
        isPicking = true
        defer { isPicking = false }
        let candidates = Array(inbox.visibleTasks.prefix(12))
        guard let fallback = candidates.first else { return }
        var chosen = fallback
        if ai.hasEnabledEngine, candidates.count > 1 {
            let summaries = candidates.map { task -> String in
                var parts = [task.name]
                let ctx = task.timerDraft.contextLabel
                if !ctx.isEmpty { parts.append(ctx) }
                if let due = task.due { parts.append("due \(due.formatted(date: .abbreviated, time: .omitted))") }
                if let reason = inbox.moxieReason(for: task) { parts.append("flagged: \(reason)") }
                return parts.joined(separator: " — ")
            }
            if let pick = try? await ai.pick(from: summaries), candidates.indices.contains(pick.index) {
                chosen = candidates[pick.index]
            }
        }
        ui.compose(chosen.timerDraft)
    }
}

/// A timer that isn't the main one, sitting right under it on the Timers page.
struct TimerCard: View {
    let item: WorkClock
    @Environment(TimerStore.self) private var timer
    @Environment(Clock.self) private var clock
    @Environment(WidgetUI.self) private var ui

    var body: some View {
        let running = item.session.isRunning
        HStack(spacing: 8) {
            Button { timer.select(item.id) } label: {
                HStack(spacing: 10) {
                    VStack(alignment: .leading, spacing: 4) {
                        Text(item.title).font(.system(size: 14, weight: .bold))
                        HStack(spacing: 5) {
                            Circle().fill(running ? Theme.mint : Theme.muted).frame(width: 7, height: 7)
                            Text([item.draft.client?.name, item.status(timer)].compactMap { $0 }.joined(separator: "  ·  "))
                                .font(.system(size: 12)).foregroundStyle(Theme.muted)
                        }
                    }
                    Spacer(minLength: 0)
                    ClockDigits(item: item).font(.system(size: 19, weight: .bold).monospacedDigit())
                        .foregroundStyle(running ? Theme.ink : Theme.muted).fixedSize()
                }.lineLimit(1).frame(maxHeight: .infinity).contentShape(Rectangle())
            }.help(item.title + "\n" + item.draft.contextLabel + "\nClick to make this the main timer")
            Button { ui.editDetails(for: item.id, timer: timer, focusTitle: true) } label: {
                Image(systemName: "pencil")
                    .font(.system(size: 11, weight: .bold))
                    .foregroundStyle(item.isUntitled ? .white : Theme.navy)
                    .frame(width: 30, height: 30)
                    .background(Circle().fill(item.isUntitled ? Theme.onBreak : .white))
                    .overlay(Circle().strokeBorder(item.isUntitled ? .clear : Theme.border))
                    .contentShape(Circle())
            }.help(item.isUntitled ? "Name this timer" : "Edit timer details")
            CircleIconButton(systemName: running ? "pause.fill" : "play.fill", size: 32, help: running ? "Pause" : "Resume") {
                if running { timer.setRunning(false, id: item.id) } else { ui.resume(item, timer: timer) }
            }.disabled(timer.isSaving)
            CircleIconButton(systemName: "stop.fill", size: 32, help: "Stop and save") {
                timer.requestStop(item.id)
            }.disabled(timer.isSaving)
            Menu { ClockMenu(item: item) } label: { Image(systemName: "ellipsis") }
                .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize().help("Timer actions")
        }
        .buttonStyle(.plain).padding(.horizontal, 14).frame(height: 66)
        .background(running ? Theme.lavender.opacity(0.6) : Theme.cream, in: .rect(cornerRadius: 14))
        .overlay(RoundedRectangle(cornerRadius: 14).strokeBorder(running ? Theme.navy.opacity(0.18) : Theme.border))
        .contextMenu { ClockMenu(item: item) }
    }
}

struct ClockRow: View {
    let item: WorkClock
    @Environment(TimerStore.self) private var timer
    @Environment(Clock.self) private var clock
    @Environment(WidgetUI.self) private var ui
    var body: some View {
        HStack(spacing: 12) {
            Capsule().fill(item.session.isRunning ? Theme.coral : Color.indigo.opacity(0.45)).frame(width: 4, height: 37)
            Button {
                timer.select(item.id)
                ui.home()
            } label: {
                HStack {
                    VStack(alignment: .leading, spacing: 5) {
                        Text(item.title).font(.system(size: 14, weight: .semibold))
                        Text([item.draft.client?.name, item.status(timer)].compactMap { $0 }.joined(separator: "  ·  "))
                            .foregroundStyle(Theme.muted).font(.system(size: 12))
                    }
                    Spacer()
                    ClockDigits(item: item).fontWeight(.semibold).monospacedDigit()
                }.contentShape(Rectangle()).lineLimit(1)
            }.help(item.title + "\n" + item.draft.contextLabel)
            CircleIconButton(systemName: item.session.isRunning ? "pause.fill" : "play.fill", size: 32,
                             help: item.session.isRunning ? "Pause" : "Resume") {
                if item.session.isRunning { timer.setRunning(false, id: item.id) }
                else { ui.resume(item, timer: timer) }
            }
            Menu { ClockMenu(item: item) } label: { Image(systemName: "ellipsis") }
                .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize().help("Timer actions")
        }.buttonStyle(.plain).frame(height: 69)
    }
}

struct ClockMenu: View {
    let item: WorkClock
    @Environment(TimerStore.self) private var timer
    @Environment(WidgetUI.self) private var ui
    @Environment(FocusStore.self) private var focus
    var body: some View {
        Button("Timer details and notes") { ui.editDetails(for: item.id, timer: timer, focusTitle: item.isUntitled) }
        if timer.mirrorID == nil && item.session.isRunning && timer.live?.isActive == true {
            Button("Mirror in Moxie") { timer.mirror(item.id) }
        }
        if focus.block == nil && item.session.isRunning {
            Button("Focus for \(focus.suggestedMinutes) minutes") {
                timer.select(item.id)
                focus.startFromTimer()
                ui.route = .block
            }
        }
        if focus.block == nil || focus.block?.ownerID == item.id {
            Button("Finish task…") { timer.select(item.id); ui.home(.focus) }
        }
        Button("Stop and save") { timer.requestStop(item.id) }
    }
}
