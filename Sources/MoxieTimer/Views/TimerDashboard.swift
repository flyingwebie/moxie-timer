import SwiftUI

extension EntryDraft {
    var contextLabel: String { standaloneID != nil ? "Standalone task" : [client?.name, project?.name].compactMap { $0 }.joined(separator: "  /  ") }
}

extension WorkClock {
    @MainActor func status(_ timer: TimerStore) -> String {
        if id == timer.mirrorID {
            if timer.live?.remoteActive != true || timer.live?.isActive != true || timer.live?.lastError != nil { return "Waiting to sync" }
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
            for (x,y,r,tint) in [(0.57,0.2,8.0,Color.orange),(0.96,0.38,6,.white),(0.56,0.55,5,Color.purple.opacity(0.5)),(0.62,0.09,3,.white),(0.91,0.12,3,.white)] {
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

struct PetPortrait: View {
    var size: CGFloat
    var pose = "Pip"
    var preview: String?
    @Environment(AppSettings.self) private var settings
    @Environment(PetStore.self) private var pet
    @Environment(\.accessibilityReduceMotion) private var still
    @State private var floating = false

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

    var body: some View {
        let choice = preview ?? settings.companion
        let name = choice == "Pip" ? pose : choice
        ZStack {
            if let image = Self.images[name] {
                Image(nsImage: image).resizable().interpolation(.high).scaledToFit()
                if preview == nil, size > 70 {
                    if pet.accessory == .halo {
                        Ellipse().stroke(.yellow, lineWidth: size * 0.033)
                            .frame(width: size * 0.53, height: size * 0.12).offset(y: -size * 0.47)
                    } else { PetAccessoryView(accessory: pet.accessory, size: size * 0.82) }
                }
            } else {
                PetView(size: size)
            }
        }
        .frame(width: size, height: size)
        .offset(y: floating && !still ? -3 : 0)
        .onAppear {
            if !still && preview == nil && size > 70 {
                withAnimation(.easeInOut(duration: 2.4).repeatForever(autoreverses: true)) { floating = true }
            }
        }
        .accessibilityHidden(true)
    }
}

struct SoundMenu: View {
    @Environment(AppSettings.self) private var settings
    @Environment(WidgetUI.self) private var ui
    @Environment(PetVoice.self) private var voice
    @Environment(Clock.self) private var clock

    var body: some View {
        let muted = settings.prompts.mutedUntil > clock.now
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
    @Environment(ActivityWatcher.self) private var activity
    @Environment(CallDetector.self) private var calls
    @State private var choosing = false
    @FocusState private var highlighted: UUID?
    private static let visibleOthers = 3

    /// Every timer except the main one, running ones first.
    private var others: [WorkClock] {
        let rest = timer.clocks.filter { $0.id != timer.selectedID }
        return rest.filter(\.session.isRunning) + rest.filter { !$0.session.isRunning }
    }

    var body: some View {
        VStack(spacing: 0) {
            main
            if !others.isEmpty {
                Rectangle().fill(.white.opacity(0.12)).frame(height: 1).padding(.horizontal, 18)
                VStack(spacing: 0) {
                    ForEach(others.prefix(Self.visibleOthers)) { otherRow($0) }
                    if others.count > Self.visibleOthers {
                        Button("\(others.count - Self.visibleOthers) more…") { choosing = true }
                            .font(.system(size: 12, weight: .medium)).foregroundStyle(.white.opacity(0.75)).frame(height: 24)
                    }
                }.padding(.vertical, 6)
            }
        }
        .buttonStyle(.plain).font(.system(size: 14, weight: .semibold)).foregroundStyle(.white)
        .frame(width: 440)
        .background(Theme.night, in: .rect(cornerRadius: 27)).shadow(color: .black.opacity(0.2), radius: 11, y: 6)
    }

    private func otherRow(_ item: WorkClock) -> some View {
        let running = item.session.isRunning
        return HStack(spacing: 10) {
            HStack(spacing: 10) {
                Circle().fill(running ? Color.mint : .gray).frame(width: 8, height: 8).frame(width: 46)
                Text(item.title).lineLimit(1).frame(maxWidth: .infinity, alignment: .leading)
                Text(item.elapsed(clock.now)).monospacedDigit()
            }
            .foregroundStyle(.white.opacity(running ? 0.92 : 0.6))
            .frame(height: 34).overlay(WindowDragArea { timer.select(item.id) })
            .accessibilityElement(children: .combine).accessibilityAddTraits(.isButton)
            .accessibilityAction { timer.select(item.id) }
            .help(item.title + "\n" + item.status(timer) + "\nClick to make this the main timer")
            Button {
                if running { timer.setRunning(false, id: item.id) } else { ui.resume(item, timer: timer) }
            } label: {
                Image(systemName: running ? "pause.fill" : "play.fill").font(.system(size: 10, weight: .bold))
                    .frame(width: 26, height: 26).background(.white.opacity(0.14), in: Circle()).contentShape(Circle())
            }.help(running ? "Pause" : "Resume").accessibilityLabel((running ? "Pause " : "Resume ") + item.title)
        }
        .font(.system(size: 13, weight: .medium)).padding(.leading, 10).padding(.trailing, 22)
    }

    private var main: some View {
        HStack(spacing: 10) {
            if settings.petEnabled {
                Button { ui.home(.pet) } label: { PetPortrait(size: 46, pose: timer.running.isEmpty ? "Pip" : "Work") }
                    .accessibilityLabel("Companions")
            }
            HStack(spacing: 6) {
                if calls.inCall { Image(systemName: "phone.fill").foregroundStyle(.mint) }
                if activity.nudge != .none || activity.drift != .none || timer.lastError != nil || timer.live?.pendingRemote != nil {
                    Image(systemName: "exclamationmark.circle.fill").foregroundStyle(.orange)
                }
                Text(timer.selected?.title ?? (activity.nudge != .none ? "Not tracking" : "Start a timer"))
                    .lineLimit(1).frame(maxWidth: .infinity, alignment: .leading)
                if let item = timer.selected {
                    Text(item.elapsed(clock.now)).monospacedDigit().foregroundStyle(item.session.isRunning ? .white : .white.opacity(0.68))
                }
            }
            .frame(height: 48).overlay(WindowDragArea { ui.home() })
            .accessibilityElement(children: .combine).accessibilityAction { ui.home() }
            .help("Open timers or drag to move")
            Button { choosing = true } label: {
                HStack(spacing: 6) {
                    Circle().fill(timer.running.isEmpty ? Color.gray : .mint).frame(width: 8, height: 8)
                    Text("\(timer.running.count)")
                }.padding(.horizontal, 12).frame(height: 30).background(.white.opacity(0.1), in: Capsule())
            }
            .accessibilityLabel("\(timer.running.count) running. Choose a timer")
            .popover(isPresented: $choosing, arrowEdge: .bottom) {
                VStack(alignment: .leading) {
                    Text("Show in the widget").font(.headline)
                    ScrollViewReader { reader in
                        ScrollView {
                            ForEach(timer.clocks) { item in
                                Button { timer.select(item.id); choosing = false } label: {
                                    HStack {
                                        VStack(alignment: .leading) {
                                            Text(item.title).bold().lineLimit(1)
                                            Text(item.status(timer)).font(.caption).foregroundStyle(Theme.muted)
                                        }
                                        Spacer()
                                        Text(item.elapsed(clock.now)).monospacedDigit()
                                        if item.id == timer.selectedID { Image(systemName: "checkmark").foregroundStyle(Theme.navy) }
                                    }.padding(9).background(item.id == timer.selectedID ? Theme.lavender : Theme.cream, in: .rect(cornerRadius: 9))
                                }
                                .buttonStyle(.plain)
                                .focused($highlighted, equals: item.id)
                                .id(item.id)
                                .onMoveCommand { direction in
                                    guard let i = timer.clocks.firstIndex(where: { $0.id == item.id }) else { return }
                                    let next = i + (direction == .down ? 1 : direction == .up ? -1 : 0)
                                    guard timer.clocks.indices.contains(next) else { return }
                                    highlighted = timer.clocks[next].id
                                    reader.scrollTo(timer.clocks[next].id)
                                }
                            }
                        }.frame(height: min(320, CGFloat(timer.clocks.count * 62)))
                        .onAppear {
                            highlighted = timer.selectedID
                            if let highlighted { reader.scrollTo(highlighted) }
                        }
                    }
                    HStack {
                        Button("Add time") { choosing = false; ui.expand(route: .addEntry) }
                        if let id = timer.selectedID {
                            Button("Stop & save") { choosing = false; Task { await timer.stopAndSave(id) } }
                        }
                        Spacer()
                        SoundMenu()
                    }.buttonStyle(.link)
                }.padding().frame(width: 355).foregroundStyle(Theme.ink).background(.white)
            }
            if let item = timer.selected {
                CircleIconButton(systemName: item.session.isRunning ? "pause.fill" : "play.fill", size: 34,
                                 help: item.session.isRunning ? "Pause" : "Resume") {
                    if item.session.isRunning { timer.pause() } else { ui.resume(item, timer: timer) }
                }
            }
            CircleIconButton(systemName: "plus", size: 34, filled: true, help: "New timer") { ui.compose() }
        }
        .padding(.leading, 10).padding(.trailing, 18).frame(height: 54)
    }
}

struct ExpandedCard: View {
    @Environment(WidgetUI.self) private var ui
    @Environment(TimerStore.self) private var timer
    @Environment(FocusStore.self) private var focus
    @Environment(CallDetector.self) private var calls

    @Environment(ReportStore.self) private var reports
    @Environment(Clock.self) private var clock
    private var showNavigation: Bool { ui.route == nil || [.tasks, .review, .reports, .settings].contains(ui.route) }

    var body: some View {
        let size = ui.expandedSize
        VStack(spacing: 0) {
            if showNavigation { header }
            if size.width < 860 || size.height < 550 {
                ScrollView([.horizontal, .vertical]) {
                    page.frame(width: max(860, size.width), height: max(550, size.height) - (showNavigation ? 95 : 0))
                }
            } else {
                page.frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
            }
            if showNavigation { dock }
        }
        .frame(width: size.width, height: size.height).foregroundStyle(Theme.ink).tint(Theme.navy)
        .background(.white).clipShape(.rect(cornerRadius: 22))
        .overlay(RoundedRectangle(cornerRadius: 22).strokeBorder(Theme.border))
        .shadow(color: .black.opacity(0.16), radius: 13, y: 6)
        .onExitCommand { ui.collapse() }
        .onChange(of: focus.block == nil) { _, ended in if ended && ui.route == .block { ui.home() } }
    }

    @ViewBuilder private var page: some View {
        switch ui.route {
        case .reports: ReportsView()
        case .settings: SettingsView()
        case .review: ReviewView()
        case .tasks: TaskWorkspace()
        case .capture:
            NewClockView(draft: ui.newDraft, since: ui.startAt, resume: ui.resumeID)
                .id(ui.resumeID).frame(maxWidth: 740)
        case .addTask: ScrollView { CaptureView().frame(maxWidth: 740) }
        case .addEntry: ScrollView { ManualEntryView().frame(maxWidth: 740) }
        case .details:
            ScrollView {
                VStack(alignment: .leading) {
                    Button { ui.home() } label: { Label("Timer details", systemImage: "chevron.left").font(.headline) }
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
                segment("History", icon: "clock.arrow.circlepath", selected: ui.route == nil && ui.tab == .recent) { ui.home(.recent) }
                segment("Insights", icon: "chart.bar.xaxis", selected: ui.route == nil && ui.tab == .insights) { ui.home(.insights) }
                segment("Reports", icon: "doc.text", selected: ui.route == .reports) { ui.route = .reports }
                    .overlay(alignment: .topTrailing) {
                        if reports.attention > 0 || !reports.reminders(at: clock.now, onlyDue: true).isEmpty {
                            Circle().fill(Theme.coral).frame(width: 7, height: 7).allowsHitTesting(false)
                        }
                    }
            }.padding(3).frame(maxWidth: 748).background(Theme.pill, in: .rect(cornerRadius: 10))
            WindowDragArea().frame(minWidth: 36, maxWidth: .infinity).frame(height: 36).layoutPriority(-1)
            Button { ui.route = .settings } label: {
                Label("Settings", systemImage: "gearshape")
                    .font(.system(size: 13, weight: .semibold))
                    .padding(.horizontal, 14).frame(height: 36)
                    .foregroundStyle(ui.route == .settings ? .white : Theme.navy)
                    .background(ui.route == .settings ? Theme.navy : Theme.cream, in: .rect(cornerRadius: 10))
                    .contentShape(Rectangle())
            }.help("Settings").keyboardShortcut(",", modifiers: .command)
            Button { ui.collapse() } label: {
                Image(systemName: "chevron.up").frame(width: 36, height: 36).contentShape(Rectangle())
            }.help("Collapse")
        }.buttonStyle(.plain).padding(.horizontal, 16).frame(height: 52)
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
                if calls.inCall { Button { calls.toggle() } label: { Image(systemName: "phone.fill") }.help("End call mode") }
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
    @Environment(IdleMonitor.self) private var idle
    @Environment(ActivityWatcher.self) private var activity
    @Environment(PetStore.self) private var pet

    var body: some View {
        HStack(alignment: .top, spacing: 0) {
            ScrollView {
                VStack(spacing: 0) {
                    if timer.clocks.count > 1 { timersHeader }
                    if let item = timer.selected { hero(item) } else { empty }
                    ForEach(timer.clocks.filter { $0.id != timer.selectedID }) { item in
                        TimerCard(item: item).padding(.horizontal, 16).padding(.top, 8)
                    }
                    Button { ui.compose() } label: {
                        Label("New timer", systemImage: "plus").frame(maxWidth: .infinity)
                    }.buttonStyle(PrimaryButtonStyle()).padding(.horizontal, 16).padding(.vertical, 14)
                    footer
                    if settings.petEnabled && settings.showQuest {
                        QuestProgress(compact: false).padding(18)
                            .background(Theme.cream, in: .rect(cornerRadius: 16)).padding(16)
                    }
                }
            }.frame(width: min(474, max(440, ui.expandedSize.width * 0.5))).padding(.top, 8)
            Divider()
            queue
        }
    }

    private var timersHeader: some View {
        HStack {
            Text("Your timers").font(.system(size: 16, weight: .bold))
            Text("\(timer.running.count) of \(timer.clocks.count) running").foregroundStyle(Theme.muted)
            Spacer()
            if timer.running.count > 1 { Button("Pause all") { timer.pauseAll() }.buttonStyle(.link) }
        }.padding(.horizontal, 22).frame(height: 32).padding(.bottom, 6)
    }

    private var queue: some View {
        VStack(spacing: 0) {
            HStack {
                Text("Up next").font(.system(size: 16, weight: .bold))
                Spacer()
                if let block = focus.block {
                    Button(block.pausedAt == nil ? "Focus block" : "Focus paused") { ui.route = .block }.buttonStyle(.link)
                }
            }.padding(.horizontal, 24).frame(height: 48)
            ScrollView {
                VStack(spacing: 0) {
                    UpdateBanner()
                    if let due = reports.reminders(at: clock.now, onlyDue: true).first {
                        Button {
                            reports.selected = due.plan.id
                            ui.route = .reports
                        } label: {
                            Label(due.plan.client.name + " · " + due.remaining.map(\.rawValue).joined(separator: " & ") + " due",
                                  systemImage: "checklist").lineLimit(1)
                        }.buttonStyle(ChipButtonStyle()).padding(.top, 5)
                    } else if reports.attention > 0 {
                        Button("Check report delivery  ›") { ui.route = .reports }.buttonStyle(.link)
                    }
                    IdleDecisionView()
                    RemoteTimerBanner()
                    SaveNoticeBanner()
                    if let message = timer.lastError ?? history.storageError {
                        ErrorBanner(message: message) { timer.lastError = nil }.padding(.horizontal)
                    }
                    if activity.nudge != .none, let since = activity.untrackedSince {
                        Button("Track from \(since.formatted(date: .omitted, time: .shortened))…") { ui.compose(since: since) }
                            .buttonStyle(ChipButtonStyle()).padding(6)
                    }
                    ForEach(timer.saved, id: \.self) { draft in
                        Button { ui.compose(draft) } label: {
                            HStack {
                                Image(systemName: "play.circle").foregroundStyle(Theme.navy)
                                Text(draft.title).lineLimit(1)
                                Spacer()
                                Text(draft.contextLabel).lineLimit(1).foregroundStyle(Theme.muted)
                            }.padding(14).background(Theme.cream, in: .rect(cornerRadius: 10))
                        }.buttonStyle(.plain).padding(.horizontal, 20).padding(.top, 8)
                    }
                    if timer.saved.isEmpty {
                        Button { ui.route = .tasks } label: {
                            HStack {
                                Label("Choose a task", systemImage: "checklist")
                                Spacer()
                                Image(systemName: "chevron.right")
                            }.padding(16).foregroundStyle(Theme.navy)
                                .background(Theme.cream, in: .rect(cornerRadius: 12))
                        }.buttonStyle(.plain).padding(.horizontal, 20).padding(.vertical, 12)
                    }
                    if !settings.isConfigured {
                        Button("Connect to Moxie for clients and billing") { ui.settingsPage = "Moxie account"; ui.route = .settings }
                            .buttonStyle(.link).padding(8)
                    }
                }
            }
        }
    }

    private var empty: some View {
        ZStack(alignment: .leading) {
            Landscape()
            portrait("Pip")
            VStack(alignment: .leading, spacing: 9) {
                Text("Ready when you are").font(.system(size: 20, weight: .bold))
                Text("Start now. Name it later.").foregroundStyle(Theme.muted)
                Text("00:00:00").font(.system(size: 38, weight: .bold).monospacedDigit())
                Button { timer.begin(EntryDraft(), choice: .parallel) } label: {
                    Label("Start timer", systemImage: "play.fill")
                }.buttonStyle(PrimaryButtonStyle()).keyboardShortcut(.return, modifiers: [])
            }.padding(.leading, 20)
        }.frame(height: 208).clipShape(.rect(cornerRadius: 17)).padding(.horizontal, 16)
    }

    private func portrait(_ pose: String) -> some View {
        HStack {
            Spacer()
            if settings.petEnabled {
                Button { ui.home(.pet) } label: { PetPortrait(size: 164, pose: pose) }
                    .accessibilityLabel("Companions").buttonStyle(.plain).padding(.trailing, 8).offset(y: 13)
            }
        }
    }

    private func hero(_ item: WorkClock) -> some View {
        ZStack(alignment: .leading) {
            Landscape()
            portrait(item.session.isRunning ? "Work" : "Pip")
            VStack(alignment: .leading, spacing: 7) {
                HStack(spacing: 6) {
                    Circle().fill(item.session.isRunning ? Theme.mint : Theme.muted).frame(width: 8, height: 8)
                    Text(item.status(timer) + (item.draft.isBillable ? "  ·  Billable" : "  ·  Non-billable"))
                        .font(.system(size: 12, weight: .semibold)).foregroundStyle(item.session.isRunning ? Theme.mint : Theme.muted)
                }
                Button { ui.route = .details } label: {
                    VStack(alignment: .leading, spacing: 3) {
                        Text(item.title).font(.system(size: 22, weight: .bold))
                        Text(item.draft.contextLabel.isEmpty ? "Add client or notes  ›" : item.draft.contextLabel)
                            .foregroundStyle(Theme.muted)
                    }.lineLimit(1)
                }.buttonStyle(.plain).help(item.title + "\n" + item.draft.contextLabel)
                Text(item.elapsed(clock.now)).font(.system(size: 44, weight: .bold).monospacedDigit()).minimumScaleFactor(0.7).lineLimit(1)
                HStack(spacing: 9) {
                    Button {
                        if item.session.isRunning { timer.pause() } else { ui.resume(item, timer: timer) }
                    } label: {
                        Label(item.session.isRunning ? "Pause" : "Resume", systemImage: item.session.isRunning ? "pause.fill" : "play.fill")
                    }.buttonStyle(PrimaryButtonStyle())
                    Button { Task { await timer.stopAndSave(item.id) } } label: {
                        Label("Stop", systemImage: "stop.fill").fontWeight(.semibold)
                            .padding(.horizontal, 15).frame(height: 38).background(.white, in: .rect(cornerRadius: 10))
                    }.buttonStyle(.plain)
                }.disabled(timer.isSaving)
            }.frame(width: settings.petEnabled ? 218 : 355, alignment: .leading).padding(.leading, 20)
        }.frame(height: 208).clipShape(.rect(cornerRadius: 17)).padding(.horizontal, 16)
        .contextMenu { ClockMenu(item: item) }
        .overlay(alignment: .topTrailing) {
            Menu { ClockMenu(item: item) } label: { Image(systemName: "ellipsis") }
                .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize().padding(.trailing, 33).padding(.top, 12).help("Timer actions")
        }
    }

    private var footer: some View {
        let day = Calendar.current.dateInterval(of: .day, for: clock.now)!
        let entries = (history.entries + timer.openEntries(at: clock.now)).filter { $0.start < day.end && $0.end > day.start }
        let conflict = Billing.conflicts(entries).reduce(0.0) { $0 + ($1.span.intersection(with: day)?.duration ?? 0) }
        return HStack {
            Image(systemName: "clock")
            Text("Today").foregroundStyle(Theme.muted)
            Text(DurationFormat.short(Billing.tracked(entries, in: day))).bold()
            Spacer()
            Button {
                ui.reviewDate = clock.now
                ui.route = .review
            } label: {
                Text(conflict > 0 ? "Review \(conflict < 60 ? String(Int(conflict)) + "s" : DurationFormat.short(conflict)) overlap  ›" : "Review time  ›")
                    .foregroundStyle(conflict > 0 ? Color(red: 0.65, green: 0.29, blue: 0.04) : Theme.navy)
            }.buttonStyle(.plain)
        }.padding(.horizontal, 22).frame(height: 46)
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
                    Text(item.elapsed(clock.now)).font(.system(size: 19, weight: .bold).monospacedDigit())
                        .foregroundStyle(running ? Theme.ink : Theme.muted).fixedSize()
                }.lineLimit(1).frame(maxHeight: .infinity).contentShape(Rectangle())
            }.help(item.title + "\n" + item.draft.contextLabel + "\nClick to make this the main timer")
            CircleIconButton(systemName: running ? "pause.fill" : "play.fill", size: 32, help: running ? "Pause" : "Resume") {
                if running { timer.setRunning(false, id: item.id) } else { ui.resume(item, timer: timer) }
            }.disabled(timer.isSaving)
            CircleIconButton(systemName: "stop.fill", size: 32, help: "Stop and save") {
                Task { await timer.stopAndSave(item.id) }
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
                    Text(item.elapsed(clock.now)).fontWeight(.semibold).monospacedDigit()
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
        Button("Timer details and notes") { timer.select(item.id); ui.route = .details }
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
        Button("Stop and save") { Task { await timer.stopAndSave(item.id) } }
    }
}
