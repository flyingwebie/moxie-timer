import SwiftUI

/// How the coach works: what it may talk about, in what tone, and towards what. The tip on top changes as you change it.
struct CoachPanel: View {
    @Environment(AppSettings.self) private var settings
    @Environment(Coach.self) private var coach
    @Environment(WidgetUI.self) private var ui

    var body: some View {
        @Bindable var settings = settings
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Your coach").font(.system(size: 15, weight: .bold))
                    Text("One tip at a time, from your hours, tasks and clients. You’ll find it in Insights.").font(.system(size: 12)).foregroundStyle(Theme.muted)
                }
                Spacer()
                Toggle("Coach", isOn: $settings.coach.enabled).labelsHidden().toggleStyle(.switch)
            }
            if settings.coach.enabled {
                if settings.coach.topics.isEmpty {
                    Text("Pick at least one topic below.").font(.system(size: 13, weight: .semibold)).foregroundStyle(Theme.danger)
                } else {
                    CoachCard(compact: true)
                }
                topics
                goals
                assistant
            }
        }
    }

    private var topics: some View {
        VStack(alignment: .leading, spacing: 8) {
            CapsLabel("What it helps with")
            LazyVGrid(columns: [GridItem(.flexible(), spacing: 8), GridItem(.flexible())], spacing: 8) {
                ForEach(CoachTopic.allCases) { topic in
                    let on = settings.coach.topics.contains(topic)
                    Button { if on { settings.coach.topics.remove(topic) } else { settings.coach.topics.insert(topic) } } label: {
                        HStack(spacing: 9) {
                            Image(systemName: topic.icon).font(.system(size: 13)).foregroundStyle(on ? .white : Theme.navy)
                                .frame(width: 30, height: 30).background(on ? Theme.navy : Theme.lavender, in: Circle())
                            VStack(alignment: .leading, spacing: 1) {
                                Text(topic.title).font(.system(size: 13, weight: .semibold))
                                Text(topic.detail).font(.system(size: 11)).foregroundStyle(Theme.muted).lineLimit(2, reservesSpace: true).multilineTextAlignment(.leading)
                            }
                            Spacer(minLength: 0)
                            Image(systemName: on ? "checkmark.circle.fill" : "circle").foregroundStyle(on ? Theme.navy : Theme.muted)
                        }.padding(9).background(on ? Theme.lavender : Theme.cream, in: .rect(cornerRadius: 12)).contentShape(Rectangle())
                    }.buttonStyle(.plain).accessibilityAddTraits(on ? .isSelected : [])
                }
            }
        }
    }

    private var goals: some View {
        @Bindable var settings = settings
        return VStack(alignment: .leading, spacing: 9) {
            CapsLabel("Your goals")
            HStack {
                Text("Paid hours a week").font(.system(size: 12.5))
                Spacer()
                Text(settings.coach.weeklyHours == 0 ? "No goal" : "\(settings.coach.weeklyHours) h").font(.system(size: 13, weight: .bold).monospacedDigit())
                Stepper("Paid hours a week", value: $settings.coach.weeklyHours, in: 0...60).labelsHidden()
            }
            HStack {
                Text("Working towards").font(.system(size: 12.5))
                FieldBox { TextField("Two finished websites before March", text: $settings.coach.goal).textFieldStyle(.plain).font(.system(size: 12.5)) }
            }
            Picker("Tone", selection: $settings.coach.style) { ForEach(CoachStyle.allCases) { Text($0.rawValue).tag($0) } }
                .pickerStyle(.segmented).font(.system(size: 12.5))
        }.padding(12).background(Theme.cream, in: .rect(cornerRadius: 13))
    }

    private var assistant: some View {
        @Bindable var settings = settings
        return VStack(alignment: .leading, spacing: 9) {
            Toggle("Show one tip a day in the widget bar", isOn: $settings.coach.dailyTip)
            Toggle("Let my AI write the tip of the day", isOn: $settings.coach.useAI).disabled(!coach.canAsk())
            if !coach.canAsk() {
                HStack(spacing: 6) {
                    Text("No AI is switched on, so tips come from your numbers.").foregroundStyle(Theme.muted)
                    Button("Choose an AI") { ui.settingsPage = "General"; ui.route = .settings }.buttonStyle(.link)
                }.font(.system(size: 11.5))
            } else if settings.coach.useAI {
                Toggle("Share client and task names with it", isOn: $settings.coach.shareNames)
                Text(settings.coach.shareNames
                     ? "Your AI reads the real names of clients and tasks. Notes are never sent."
                     : "Your AI reads “Client A” and “Task 1”. This Mac puts the names back. Your hours and the goal you typed are sent as they are.")
                    .font(.system(size: 11.5)).foregroundStyle(Theme.muted).fixedSize(horizontal: false, vertical: true)
            }
        }.toggleStyle(.switch).controlSize(.small).font(.system(size: 12.5)).padding(12).frame(maxWidth: .infinity, alignment: .leading).background(Theme.cream, in: .rect(cornerRadius: 13))
    }
}
