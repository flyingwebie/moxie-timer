import SwiftUI

/// Turning music and other apps down while the pet talks.
struct MusicControl: View {
    /// Under the voice in Personality, where there's less room.
    var compact = false
    /// Says something, to hear the difference.
    let tryIt: () -> Void
    @Environment(AppSettings.self) private var settings
    @Environment(PetVoice.self) private var voice
    @State private var players: [String] = []

    var body: some View {
        @Bindable var settings = settings
        VStack(alignment: .leading, spacing: compact ? 6 : 9) {
            Toggle("Turn music down while \(settings.petName) talks", isOn: $settings.petLowersMusic)
                .toggleStyle(.switch).controlSize(compact ? .mini : .small).font(.system(size: compact ? 12 : 13))
                .disabled(!OtherAudio.isSupported)
            if settings.petLowersMusic, OtherAudio.isSupported {
                HStack(spacing: 8) {
                    Text("Down to").font(.system(size: 12)).frame(width: 48, alignment: .leading)
                    Slider(value: $settings.petMusicLevel, in: 0...0.6) { editing in if !editing { tryIt() } }
                        .controlSize(.small).frame(maxWidth: compact ? .infinity : 200).accessibilityLabel("Music while talking")
                    Text(settings.petMusicLevel < 0.01 ? "Silent" : "\(Int((settings.petMusicLevel * 100).rounded()))%")
                        .font(.system(size: 11, weight: .semibold).monospacedDigit()).foregroundStyle(Theme.muted).frame(width: 40, alignment: .trailing)
                }
            }
            Label(status, systemImage: players.isEmpty || !OtherAudio.isSupported ? "music.note" : "speaker.wave.2.fill")
                .font(.system(size: 11)).foregroundStyle(Theme.muted).fixedSize(horizontal: false, vertical: true)
        }
        .task {
            while !Task.isCancelled {
                let now = voice.others.players
                if now != players { players = now }
                try? await Task.sleep(for: .seconds(2))
            }
        }
    }

    private var status: String {
        if !OtherAudio.isSupported { return "This version of macOS doesn’t allow it." }
        if !players.isEmpty { return "Playing now: " + players.formatted(.list(type: .and)) }
        return compact ? "Any app, then back as it was." : "Works with Spotify, Apple Music, YouTube and any other app. The sound comes back as it was. Calls are never turned down."
    }
}
