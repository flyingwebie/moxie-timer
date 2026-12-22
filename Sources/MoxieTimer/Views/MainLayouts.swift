import SwiftUI

/// Settings → Views: how the main screen is arranged and what task cards show, each with a drawn example.
struct ViewSettings: View {
    @Environment(AppSettings.self) private var settings

    var body: some View {
        @Bindable var settings = settings
        VStack(alignment: .leading, spacing: 18) {
            VStack(alignment: .leading, spacing: 5) {
                Text("Main screen").font(.headline)
                Text("Click one to use it. You can also switch from the \(Image(systemName: "rectangle.3.group")) button on the Timers page.")
                    .font(.caption).foregroundStyle(Theme.muted)
            }
            LayoutPicker()
            Divider()
            Text("Task cards").font(.headline)
            TaskCardOptions()
            Divider()
            Toggle(isOn: $settings.suggestNextJob) {
                VStack(alignment: .leading, spacing: 3) {
                    Text("Suggest my next job when nothing is running")
                    Text("\(settings.petEnabled ? settings.petName : "The widget") offers a task under the bar, during your working hours.")
                        .font(.caption).foregroundStyle(Theme.muted)
                }
            }
        }
    }
}

struct LayoutPicker: View {
    @Environment(AppSettings.self) private var settings
    var body: some View {
        LazyVGrid(columns: [GridItem(.flexible(), spacing: 14), GridItem(.flexible())], spacing: 14) {
            ForEach(MainLayout.allCases) { layout in
                let active = settings.mainLayout == layout
                Button { settings.mainLayout = layout } label: {
                    VStack(alignment: .leading, spacing: 9) {
                        LayoutPreview(layout: layout).frame(height: 150)
                        HStack {
                            Text(layout.title).font(.system(size: 14, weight: .bold))
                            Spacer()
                            if active { Label("In use", systemImage: "checkmark.circle.fill").font(.system(size: 11.5, weight: .semibold)).foregroundStyle(Theme.navy) }
                        }
                        Text(layout.detail).font(.system(size: 11.5)).foregroundStyle(Theme.muted).multilineTextAlignment(.leading)
                            .lineLimit(2, reservesSpace: true)
                    }
                    .padding(11).frame(maxWidth: .infinity, alignment: .leading)
                    .background(active ? Theme.lavender : Theme.cream, in: .rect(cornerRadius: 14))
                    .overlay(RoundedRectangle(cornerRadius: 14).strokeBorder(active ? Theme.navy : Theme.border, lineWidth: active ? 2 : 1))
                    .contentShape(Rectangle())
                }.buttonStyle(.plain).accessibilityLabel(layout.title + ". " + layout.detail).accessibilityAddTraits(active ? .isSelected : [])
            }
        }
    }
}

/// A miniature of one arrangement, drawn with the same colours as the real screen.
struct LayoutPreview: View {
    let layout: MainLayout
    @Environment(AppSettings.self) private var settings

    var body: some View {
        Group {
            switch layout {
            case .balanced:
                HStack(spacing: 6) {
                    VStack(spacing: 5) { hero(pet: 34); line(); line(); Spacer(minLength: 0); button }
                    VStack(alignment: .leading, spacing: 4) {
                        block(Theme.cream, height: 20)
                        label("Project"); row(Theme.cream); row(Theme.cream)
                        label("Standalone"); row(Theme.lavender); row(Theme.lavender)
                        Spacer(minLength: 0)
                    }
                }
            case .columns:
                HStack(spacing: 6) {
                    VStack(spacing: 5) { hero(pet: 24); line(); line(); Spacer(minLength: 0); button }
                    list("Project", Theme.cream)
                    list("Standalone", Theme.lavender)
                }
            case .tasks:
                VStack(spacing: 6) {
                    HStack(spacing: 6) {
                        portrait(20)
                        RoundedRectangle(cornerRadius: 2).fill(Theme.faint.opacity(0.6)).frame(width: 60, height: 5)
                        Spacer()
                        Text("0:42:10").font(.system(size: 10, weight: .bold)).monospacedDigit()
                        Capsule().fill(Theme.navy).frame(width: 26, height: 10)
                    }.padding(.horizontal, 6).frame(height: 26).background(Theme.lavender.opacity(0.6), in: .rect(cornerRadius: 6))
                    HStack(spacing: 6) { list("Project", Theme.cream); list("Standalone", Theme.lavender) }
                }
            case .single:
                VStack(spacing: 5) {
                    HStack(spacing: 4) {
                        portrait(34)
                        Text("One thing!").font(.system(size: 8, weight: .bold, design: .rounded)).padding(.horizontal, 7).padding(.vertical, 4)
                            .background(.white, in: .rect(cornerRadius: 6)).overlay(RoundedRectangle(cornerRadius: 6).strokeBorder(Theme.ink))
                    }
                    Text("0:42:10").font(.system(size: 22, weight: .bold)).monospacedDigit()
                    Capsule().fill(Theme.navy).frame(width: 44, height: 11)
                    VStack(spacing: 4) { row(Theme.cream); row(Theme.cream); row(Theme.lavender) }.frame(width: 130)
                    Spacer(minLength: 0)
                }
            }
        }
        .padding(8).frame(maxWidth: .infinity, maxHeight: .infinity).background(.white, in: .rect(cornerRadius: 9))
        .overlay(RoundedRectangle(cornerRadius: 9).strokeBorder(Theme.border))
        .foregroundStyle(Theme.ink).accessibilityHidden(true)
    }

    @ViewBuilder private func portrait(_ size: CGFloat) -> some View {
        if settings.petEnabled { PetPortrait(size: size, mode: .still) }
    }

    private func hero(pet: CGFloat) -> some View {
        ZStack(alignment: .leading) {
            Theme.lavender
            HStack { Spacer(); portrait(pet) }.padding(.trailing, 2)
            VStack(alignment: .leading, spacing: 4) {
                RoundedRectangle(cornerRadius: 2).fill(Theme.muted.opacity(0.5)).frame(width: 34, height: 4)
                Text("0:42:10").font(.system(size: 11, weight: .bold)).monospacedDigit()
                Capsule().fill(Theme.navy).frame(width: 26, height: 9)
            }.padding(.leading, 7)
        }.frame(height: 54).clipShape(.rect(cornerRadius: 7))
    }

    private var button: some View { Capsule().fill(Theme.navy).frame(height: 10) }
    private func block(_ color: Color, height: CGFloat) -> some View { RoundedRectangle(cornerRadius: 5).fill(color).overlay(RoundedRectangle(cornerRadius: 5).strokeBorder(Theme.border)).frame(height: height) }
    private func line() -> some View { block(Theme.cream, height: 15) }
    private func label(_ text: String) -> some View { Text(text).font(.system(size: 7.5, weight: .bold)).foregroundStyle(Theme.muted) }

    private func row(_ color: Color) -> some View {
        HStack(spacing: 4) {
            Circle().strokeBorder(Theme.navy.opacity(0.5)).frame(width: 6, height: 6)
            RoundedRectangle(cornerRadius: 2).fill(Theme.muted.opacity(0.4)).frame(height: 4)
            Circle().fill(Theme.navy).frame(width: 7, height: 7)
        }.padding(.horizontal, 5).frame(height: 14).background(color, in: .rect(cornerRadius: 4))
    }

    private func list(_ title: String, _ color: Color) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            label(title)
            ForEach(0..<5, id: \.self) { _ in row(color) }
            Spacer(minLength: 0)
        }.frame(maxWidth: .infinity)
    }
}
