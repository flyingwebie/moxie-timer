import SwiftUI

struct RateEditor: View {
    let draft: EntryDraft
    @Environment(AppSettings.self) private var settings
    @State private var clientOnly = false
    @State private var amount = ""
    @State private var code = Locale.current.currency?.identifier ?? "EUR"
    @State private var saved = false

    private var key: String {
        guard let client = draft.client else { return "" }
        if !clientOnly, let project = draft.project { return "project:\(client.id):\(project.id)" }
        return "client:\(client.id)"
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            if let client = draft.client {
                Text(draft.contextLabel).font(.headline)
                if draft.project != nil {
                    Picker("Rate for", selection: $clientOnly) {
                        Text("This project").tag(false)
                        Text("Client default").tag(true)
                    }.pickerStyle(.segmented)
                } else { Text("Default for " + client.name) }
                HStack {
                    TextField("Hourly rate", text: $amount).textFieldStyle(.roundedBorder)
                    Picker("Currency", selection: $code) {
                        ForEach(Locale.commonISOCurrencyCodes.sorted(), id: \.self) { Text($0).tag($0) }
                    }.labelsHidden().frame(width: 92)
                    Text("/ hour")
                }
                HStack {
                    Button("Remove") { settings.rates.prices[key] = nil; load() }
                        .disabled(settings.rates.prices[key] == nil)
                    Spacer()
                    if saved { Text("Saved").foregroundStyle(Theme.mint) }
                    Button("Save rate") {
                        if let value { settings.rates.prices[key] = HourlyRate(amount: value, currency: code); saved = true }
                    }.buttonStyle(PrimaryButtonStyle()).disabled(value == nil)
                }
                Text("For estimates on this Mac. Project rates take priority.").foregroundStyle(Theme.muted).font(.caption)
            } else { Text("Select a client first.") }
        }
        .onAppear(perform: load).onChange(of: key) { load() }
        .onChange(of: amount) { saved = false }.onChange(of: code) { saved = false }
    }

    private var value: Decimal? {
        let input = amount.replacingOccurrences(of: ",", with: ".")
        guard input.range(of: #"^\d{1,8}(\.\d{1,4})?$"#, options: .regularExpression) != nil else { return nil }
        return Decimal(string: input, locale: Locale(identifier: "en_US_POSIX"))
    }

    private func load() {
        let price = settings.rates.prices[key]
        amount = price.map { "\($0.amount)" } ?? ""
        if let price { code = price.currency }
        saved = false
    }
}

struct SettingsView: View {
    @Environment(WidgetUI.self) private var ui
    @Environment(AppSettings.self) private var settings
    @Environment(MoxieLiveTimer.self) private var live
    @Environment(PetVoice.self) private var voice
    @State private var search = ""
    @State private var managing = false
    @State private var rateDraft = EntryDraft()
    private let panels = ["General","Timers & billing","Focus & breaks","Reminders","Companions","Voice & phrases","Moxie account","Local data","Views"]
    private let icons = ["slider.horizontal.3","clock","scope","bell","pawprint","waveform","cloud","externaldrive","rectangle.3.group"]
    private let keywords = ["login window updates AI","rates currency projects mirror switch pause","duration idle timer away discard keep","work hours schedule distractions calls review check-in checkins focus","pets quest wardrobe personality classic " + PetPortrait.names.joined(separator: " "),"mute prompt audio speech models quiet","login key email sync","history backups restore","layout main screen timers columns task cards suggest next job"]
    /// Views sits near the top of the list; the arrays above keep their order because pages are looked up by name.
    private let order = [0, 8, 1, 2, 3, 4, 5, 6, 7]

    var body: some View {
        @Bindable var settings = settings
        HStack(spacing: 0) {
            VStack(alignment: .leading, spacing: 8) {
                Text("Settings").font(.title.bold()).padding(.top, 12)
                TextField("Search", text: $search).textFieldStyle(.roundedBorder).padding(.bottom, 8)
                ScrollView {
                    VStack(spacing: 8) {
                        ForEach(order, id: \.self) { i in
                            if search.isEmpty || (panels[i] + keywords[i]).localizedCaseInsensitiveContains(search) {
                                let selected = panels[i] == ui.settingsPage
                                Button { ui.settingsPage = panels[i]; managing = false } label: {
                                    HStack {
                                        Image(systemName: icons[i]).frame(width: 19)
                                        Text(panels[i]).fontWeight(.medium)
                                        Spacer()
                                    }.padding(.horizontal, 12).frame(height: 37)
                                    .foregroundStyle(selected ? .white : Theme.ink)
                                    .background(selected ? Theme.navy : .clear, in: .rect(cornerRadius: 9))
                                    .contentShape(Rectangle())
                                }.buttonStyle(.plain)
                            }
                        }
                    }
                }
                Divider()
                Text(live.isActive ? "●  Moxie connected" : settings.isConfigured ? "●  API configured" : "●  Local mode")
                    .foregroundStyle(Theme.mint).padding(.vertical, 12)
            }.padding(.horizontal, 16).padding(.top, 16).frame(width: 222).background(Theme.cream)
            Divider()
            VStack(alignment: .leading, spacing: 16) {
                HStack {
                    Text(ui.settingsPage).font(.title.bold())
                    WindowDragArea().frame(maxWidth: .infinity).frame(height: 36)
                    if ui.settingsPage == panels[5] {
                        Toggle("Pet prompts", isOn: $settings.prompts.enabled).toggleStyle(.switch).controlSize(.small)
                    }
                    if ui.settingsPage == panels[1] {
                        Button("Restore defaults") {
                            settings.startChoice = .ask
                            settings.holdForReview = true
                            settings.reviewMinutes = 1050
                            live.enabled = false
                        }.buttonStyle(ChipButtonStyle())
                    }
                }
                Divider()
                ScrollView {
                    VStack(alignment: .leading, spacing: 18) {
                        switch ui.settingsPage {
                        case "Views": ViewSettings()
                        case "Timers & billing": billing
                        case "Focus & breaks": FocusSettingsSection()
                        case "Reminders":
                            ReviewSettingsSection()
                            DistractionSettingsSection()
                            CallSettingsSection()
                        case "Companions":
                            PetSettingsSection()
                        case "Voice & phrases": PromptSettings()
                        case "Moxie account": AccountSettings()
                        case "Local data": DataSettingsSection()
                        default:
                            Toggle("Keep widget above other windows", isOn: $settings.keepOnTop)
                            Toggle("Show on every Space and full-screen app", isOn: $settings.showOnAllSpaces)
                            Toggle("Close when I click outside", isOn: $settings.closeOnOutsideClick)
                            Toggle("Open at login", isOn: $settings.launchAtLogin)
                            Divider()
                            UpdatesSection()
                            AISettingsSection()
                            HStack {
                                Button("Reset position") { ui.resetPanelPosition?() }
                                Button("Hide widget") { ui.onVisibilityRequest?(false) }
                                Button("Quit Moxie Timer") { NSApp.terminate(nil) }
                            }
                        }
                    }.frame(maxWidth: .infinity, alignment: .leading).padding(3)
                }.id(ui.settingsPage)
            }.padding(30)
        }.frame(maxHeight: .infinity)
        .onChange(of: settings.prompts) { voice.cancelIfSuppressed() }
    }

    private var billing: some View {
        @Bindable var settings = settings
        @Bindable var live = live
        return VStack(alignment: .leading, spacing: 18) {
            setting("Starting another timer", "Choose whether the current timer pauses or keeps running.") {
                OptionMenu(title: settings.startChoice.rawValue) {
                    ForEach(StartChoice.allCases, id: \.self) { choice in
                        Button(choice.rawValue) { settings.startChoice = choice }
                    }
                }.frame(width: 175)
            }
            Divider()
            setting("Also run my timer in Moxie", !live.isConnected ? "Connect your account to use this." : live.enabled ? "One timer runs in both places. Others stay on this Mac." : "Off: timers run only on this Mac.") {
                Toggle("Mirror", isOn: $live.enabled).labelsHidden().toggleStyle(.switch)
            }
            Divider()
            setting("When I stop a timer", "Shared, interrupted and unassigned time waits for review.") {
                OptionMenu(title: settings.holdForReview ? "Hold for review" : "Send when ready") {
                    Button("Hold for review") { settings.holdForReview = true }
                    Button("Send when ready") { settings.holdForReview = false }
                }.frame(width: 175)
            }
            Divider()
            setting("Review reminder", "On workdays, when you have time to review.") {
                MinutePicker(label: "Review time", minutes: $settings.reviewMinutes)
            }
            Divider()
            setting("Hourly rates", "Estimate earnings with client and project rates.") {
                Button(managing ? "Close rates" : "Manage rates") { managing.toggle() }.buttonStyle(ChipButtonStyle())
            }
            if managing {
                EntryFields(draft: $rateDraft, showNotes: false)
                RateEditor(draft: rateDraft)
            }
            Label("If the connection drops, timers keep running here. Check unsent entries when Moxie reconnects.", systemImage: "laptopcomputer")
                .padding().frame(maxWidth: .infinity, alignment: .leading).foregroundStyle(Theme.mint)
                .background(Theme.mint.opacity(0.08), in: .rect(cornerRadius: 12))
        }
    }

    private func setting<V: View>(_ title: String, _ detail: String, @ViewBuilder control: () -> V) -> some View {
        HStack {
            VStack(alignment: .leading, spacing: 5) { Text(title).bold(); Text(detail).foregroundStyle(Theme.muted).font(.caption) }
            Spacer()
            control()
        }
    }
}

struct MinutePicker: View {
    let label: String
    @Binding var minutes: Int
    var body: some View {
        DatePicker(label, selection: Binding(get: {
            Calendar.current.date(bySettingHour: minutes / 60, minute: minutes % 60, second: 0, of: .now) ?? .now
        }, set: {
            minutes = Calendar.current.component(.hour, from: $0)*60 + Calendar.current.component(.minute, from: $0)
        }), displayedComponents: .hourAndMinute).labelsHidden().datePickerStyle(.field)
    }
}

struct PromptSettings: View {
    @Environment(PetStore.self) private var pet
    @Environment(WidgetUI.self) private var ui
    @Environment(AppSettings.self) private var settings
    @Environment(PetVoice.self) private var voice
    @State private var moment = Moment.missed
    @State private var editing = false
    @State private var models = false
    @State private var index = 0
    @State private var original: String?
    @State private var line = ""
    @State private var adding = false
    private var pool: [String] { pet.choices(moment) }
    private var sample: String {
        let active = pool.filter { !settings.prompts.retired.contains($0) }
        return active.isEmpty ? "" : active[index % active.count]
    }

    var body: some View {
        @Bindable var settings = settings
        VStack(alignment: .leading, spacing: 18) {
            if models {
                Button("‹  Voice & phrases") { models = false }.buttonStyle(.link)
                PetVoiceSettingsSection()
                VoiceModelsSection()
            } else if editing {
                editor
            } else {
                Text("How often should \(settings.petName) speak?").font(.headline)
                Picker("Frequency", selection: Binding(get: {
                    settings.petVoiceEngine == "off" ? Frequency.text : settings.prompts.frequency
                }, set: { choice in
                    settings.prompts.preset(choice)
                    if choice != .text, settings.petVoiceEngine == "off" { settings.petVoiceEngine = "system" }
                    voice.stop()
                })) {
                    ForEach(Frequency.allCases, id: \.self) { Text($0.rawValue).tag($0) }
                }.labelsHidden().pickerStyle(.segmented)
                let prefs = settings.prompts
                Label(settings.petVoiceEngine == "off" || prefs.frequency == .text ? "Silent cards only" :
                        "Up to \(prefs.limit) per hour, at least \(prefs.gap) minutes apart. Silent during calls.", systemImage: "clock")
                    .foregroundStyle(Theme.navy)
                if prefs.frequency == .custom {
                    HStack {
                        Stepper("\(prefs.limit) per hour", value: $settings.prompts.limit, in: 0...8)
                        Stepper("\(prefs.gap) min apart", value: $settings.prompts.gap, in: 5...60)
                    }
                }
                if settings.petVoiceEngine != "off" {
                    Divider()
                    MusicControl { listen(sample) }
                }
                Divider()
                HStack(alignment: .top, spacing: 24) {
                    VStack(alignment: .leading, spacing: 9) {
                        Text("Speak when…").font(.headline)
                        ForEach(Moment.allCases, id: \.self) { event in
                            Toggle(event.rawValue, isOn: Binding(get: { prefs.events.contains(event) }, set: { enabled in
                                if settings.petVoiceEngine != "off" && settings.prompts.frequency != .text { settings.prompts.frequency = .custom }
                                if enabled { settings.prompts.events.insert(event) } else { settings.prompts.events.remove(event) }
                            }))
                        }
                        Divider()
                        Toggle("Quiet hours", isOn: $settings.prompts.quietHours)
                        if prefs.quietHours {
                            HStack {
                                MinutePicker(label: "Quiet from", minutes: $settings.prompts.quietStart)
                                Text("to")
                                MinutePicker(label: "Until", minutes: $settings.prompts.quietEnd)
                            }
                        }
                        Toggle("Include names in speech and AI lines", isOn: $settings.prompts.sayNames)
                            .onChange(of: settings.prompts.sayNames) { _, _ in pet.clearLine(); voice.stop() }
                        Button("Choose personality") { ui.openPets("Personality") }.buttonStyle(.link)
                    }.frame(width: 252, alignment: .leading)
                    Divider()
                    VStack(alignment: .leading, spacing: 15) {
                        HStack {
                            Text("Phrase preview").font(.headline)
                            Spacer()
                            Button("Edit phrases") { editing = true }.buttonStyle(.link)
                        }
                        selectors
                        HStack {
                            PetPortrait(size: 66)
                            Text(PetSpeech.display(render(sample) ?? "No enabled phrases.")).font(.headline).fixedSize(horizontal: false, vertical: true)
                        }.padding(12).frame(maxWidth: .infinity, alignment: .leading).background(Theme.lavender, in: .rect(cornerRadius: 14))
                        HStack {
                            Button("▶  Listen") { listen(sample) }.buttonStyle(PrimaryButtonStyle()).disabled(sample.isEmpty)
                            Button("Stop") { voice.stop() }.buttonStyle(ChipButtonStyle())
                            Button("Next phrase") { index += 1 }.buttonStyle(ChipButtonStyle())
                            heart(sample)
                        }
                        Button("Voices · \(voice.engine.title)  ›") { models = true }.buttonStyle(.link)
                        Text(voice.playbackStatus).font(.caption).foregroundStyle(Theme.muted)
                        Button("Preview Mac voice") { voice.previewSystem(render(sample) ?? "Ready when you are.") }.buttonStyle(.link)
                        if let error = voice.lastError { Text(error).font(.caption).foregroundStyle(Theme.danger) }
                    }
                }
            }
        }
    }

    private var selectors: some View {
        return HStack {
            OptionMenu(title: moment.rawValue) {
                ForEach(Moment.allCases.filter { $0 != .reaction }, id: \.self) { event in Button(event.rawValue) { moment = event } }
            }
            OptionMenu(title: settings.prompts.personality) {
                ForEach(["Playful","Calm","Direct"], id: \.self) { style in Button(style) { settings.prompts.personality = style } }
            }
        }.onChange(of: moment) { adding = false; index = 0 }.onChange(of: settings.prompts.personality) { adding = false; index = 0 }
    }

    private func render(_ value: String) -> String? {
        guard !value.isEmpty else { return nil }
        return settings.privatePetText(PhraseFacts.sample.render(value, for: moment) ?? value)
    }

    private func listen(_ value: String) { if let text = render(value) { voice.preview(text) } }

    private func heart(_ value: String) -> some View {
        let selected = settings.prompts.favorites.contains(value)
        return Button {
            if selected { settings.prompts.favorites.remove(value) } else { settings.prompts.favorites.insert(value) }
        } label: { Image(systemName: "heart.fill").foregroundStyle(selected ? Color.pink : .gray) }
            .help("Favourite").buttonStyle(.plain).disabled(value.isEmpty)
    }

    private var editor: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                Button("‹  Phrases") { editing = false }.buttonStyle(.link)
                selectors
                Button("+  Add phrase") { original = nil; line = ""; adding = true }.buttonStyle(PrimaryButtonStyle())
            }
            if adding {
                VStack(alignment: .leading, spacing: 10) {
                    TextField("Write a phrase", text: $line).textFieldStyle(.roundedBorder)
                    HStack {
                        Text("Insert")
                        ForEach(["{minutes}","{time}","{name}","{task}"], id: \.self) { token in
                            Button(token) { line += token }.buttonStyle(ChipButtonStyle())
                        }
                    }
                    HStack {
                        Button("Listen") { listen(line) }
                        Text("Preview uses sample details.").font(.caption)
                        Spacer()
                        Button("Cancel") { adding = false }
                        Button("Save line") {
                            if let original { settings.prompts.retired.insert(original) }
                            settings.prompts.custom[moment.rawValue, default: []].insert(line, at: 0)
                            settings.prompts.retired.remove(line)
                            adding = false
                        }.disabled(line.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || pool.contains(line))
                    }
                }.padding().background(Theme.lavender, in: .rect(cornerRadius: 12))
            }
            ForEach(pool, id: \.self) { phrase in
                let retired = settings.prompts.retired.contains(phrase)
                HStack {
                    Button { listen(phrase) } label: { Image(systemName: "play.fill") }.help("Listen to sample")
                    Text(phrase).strikethrough(retired).foregroundStyle(retired ? Theme.muted : Theme.ink)
                    Spacer()
                    heart(phrase)
                    Button("Edit") { original = phrase; line = phrase; adding = true }
                    Button(retired ? "Restore" : "Retire") {
                        if retired { settings.prompts.retired.remove(phrase) } else { settings.prompts.retired.insert(phrase) }
                    }
                }.buttonStyle(.link)
                Divider()
            }
            Button("Situation rules") { PetSkillsWindow.shared.show() }.buttonStyle(.link)
        }
    }
}

struct OptionMenu<Items: View>: View {
    let title: String
    @ViewBuilder var items: () -> Items
    var body: some View {
        Menu(content: items) {
            HStack {
                Text(title).lineLimit(1)
                Spacer(minLength: 3)
                Image(systemName: "chevron.down").font(.caption)
            }.font(.system(size: 12, weight: .medium)).padding(.horizontal, 12).frame(height: 32)
                .foregroundStyle(Theme.ink).background(Theme.cream, in: .rect(cornerRadius: 9))
        }.menuStyle(.borderlessButton).menuIndicator(.hidden)
    }
}
