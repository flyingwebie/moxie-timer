import CoreAudio
import Observation

/// Turns music and other sound down while the pet talks, and back up afterwards.
///
/// macOS does the mixing: it lowers every other app on a speaker and leaves this one alone. So Spotify, Apple Music and
/// YouTube in any browser all work, without a permission and without touching anyone's volume slider. If this app quits
/// or crashes mid-sentence, macOS puts the sound back by itself.
@MainActor @Observable
final class OtherAudio {
    typealias Player = (name: String, bundleId: String)

    /// What it needs from the system, so tests can stand in for it.
    struct Speakers {
        /// Speakers in use now, and the one a song would start on.
        var current: @MainActor () -> [AudioDeviceID]
        /// Sets how loud other apps are on a speaker (1 = normal), over a number of seconds.
        var setOthers: @MainActor (_ speaker: AudioDeviceID, _ loudness: Double, _ seconds: Double) -> Bool
        /// The other apps playing sound.
        var players: @MainActor () -> [Player]
    }

    /// Other sound is down right now.
    private(set) var isLowered = false

    @ObservationIgnored private let settings: AppSettings
    @ObservationIgnored private let speakers: Speakers
    @ObservationIgnored private var lowered: Set<AudioDeviceID> = []
    @ObservationIgnored private var watcher: Task<Void, Never>?
    @ObservationIgnored private var release: Task<Void, Never>?
    /// Someone is talking to people on this Mac: never turn them down.
    @ObservationIgnored var micInUse: () -> Bool = { false }

    /// Lines follow each other closely; the music shouldn't pump up and down in between.
    private let pause: Duration
    /// Should a voice never report that it finished, the music still comes back.
    private let limit: Duration

    init(settings: AppSettings, speakers: Speakers? = nil, pause: Duration = .milliseconds(500), limit: Duration = .seconds(45)) {
        self.settings = settings
        self.speakers = speakers ?? .system
        self.pause = pause
        self.limit = limit
    }

    /// Names of the apps playing now, for display.
    var players: [String] { Self.names(speakers.players()) }

    /// How long to wait before the first word, so it doesn't start over loud music.
    var headStart: Double { isWanted && !isLowered && !speakers.players().isEmpty ? 0.35 : 0 }

    private var isWanted: Bool { settings.petLowersMusic && !micInUse() }

    /// The pet starts talking.
    func lower() {
        release?.cancel()
        release = nil
        guard isWanted else { return }
        lowerSpeakers()
        guard !lowered.isEmpty else { return }
        isLowered = true
        watcher?.cancel()
        let end = ContinuousClock.now + limit
        watcher = Task { [weak self] in
            while ContinuousClock.now < end {
                try? await Task.sleep(for: .milliseconds(400))
                guard !Task.isCancelled, let self else { return }
                guard self.isWanted else { break }
                // Headphones plugged in mid-sentence, or music started on another speaker.
                self.lowerSpeakers()
            }
            self?.raise()
        }
    }

    /// The pet is done talking.
    func restore() {
        guard isLowered else { return }
        release?.cancel()
        release = Task { [weak self, pause] in
            try? await Task.sleep(for: pause)
            guard !Task.isCancelled else { return }
            self?.raise()
        }
    }

    private func lowerSpeakers() {
        for speaker in speakers.current() where !lowered.contains(speaker) {
            if speakers.setOthers(speaker, settings.petMusicLevel, 0.25) { lowered.insert(speaker) }
        }
    }

    private func raise() {
        watcher?.cancel()
        watcher = nil
        release = nil
        for speaker in lowered { _ = speakers.setOthers(speaker, 1, 0.8) }
        lowered.removeAll()
        isLowered = false
    }
}

// MARK: The system's side

extension OtherAudio {
    /// The call voice apps use to turn the rest down. It isn't in Apple's headers, so it's looked up and may be missing.
    private typealias Duck = @convention(c) (AudioDeviceID, Float32, UnsafePointer<AudioTimeStamp>?, Float32) -> OSStatus
    nonisolated private static let duck: Duck? = {
        // RTLD_DEFAULT
        guard let symbol = dlsym(UnsafeMutableRawPointer(bitPattern: -2), "AudioDeviceDuck") else { return nil }
        return unsafeBitCast(symbol, to: Duck.self)
    }()
    nonisolated static var isSupported: Bool { duck != nil }

    fileprivate static func setOthers(_ speaker: AudioDeviceID, _ loudness: Double, _ seconds: Double) -> Bool {
        // The system squares the level it's given: measured, 0.5 leaves a quarter of the sound.
        duck?(speaker, Float32(min(1, max(0, loudness)).squareRoot()), nil, Float32(seconds)) == noErr
    }

    fileprivate static func currentSpeakers() -> [AudioDeviceID] {
        let system = AudioObjectID(kAudioObjectSystemObject)
        var found = objects(system, kAudioHardwarePropertyDevices).filter {
            CallDetector.uint32($0, kAudioDevicePropertyDeviceIsRunningSomewhere) == 1
        }
        if let standard = CallDetector.uint32(system, kAudioHardwarePropertyDefaultOutputDevice), standard != 0 { found.append(standard) }
        // Combined speakers are lowered through the real ones they're made of.
        let real = found.flatMap { device in
            let parts = objects(device, kAudioAggregateDevicePropertyActiveSubDeviceList)
            return parts.isEmpty ? [device] : parts
        }
        return Set(real).filter { !objects($0, kAudioDevicePropertyStreams, scope: kAudioObjectPropertyScopeOutput).isEmpty }.sorted()
    }

    fileprivate static func currentPlayers() -> [Player] {
        guard #available(macOS 14.2, *) else {
            let speaker = CallDetector.uint32(AudioObjectID(kAudioObjectSystemObject), kAudioHardwarePropertyDefaultOutputDevice) ?? 0
            return speaker != 0 && CallDetector.uint32(speaker, kAudioDevicePropertyDeviceIsRunningSomewhere) == 1 ? [("Another app", "")] : []
        }
        return CallDetector.processes(using: kAudioProcessPropertyIsRunningOutput)
    }

    /// Browsers play through helpers, so show the browser. Background services without a name of their own are left out.
    nonisolated static func names(_ apps: [Player]) -> [String] {
        apps.compactMap { app -> String? in
            if app.name == app.bundleId || app.name == "An app" { return app.bundleId.hasPrefix("com.apple.WebKit") ? "Safari" : nil }
            let helper = app.name.range(of: " Graphics and Media") ?? app.name.range(of: " Helper")
            return helper.map { String(app.name[..<$0.lowerBound]) } ?? app.name
        }
        .reduce(into: []) { if !$0.contains($1) { $0.append($1) } }
    }

    private static func objects(_ object: AudioObjectID, _ selector: AudioObjectPropertySelector,
                                scope: AudioObjectPropertyScope = kAudioObjectPropertyScopeGlobal) -> [AudioObjectID] {
        var address = AudioObjectPropertyAddress(mSelector: selector, mScope: scope, mElement: kAudioObjectPropertyElementMain)
        var size: UInt32 = 0
        guard AudioObjectHasProperty(object, &address), AudioObjectGetPropertyDataSize(object, &address, 0, nil, &size) == noErr, size > 0 else { return [] }
        var found = [AudioObjectID](repeating: 0, count: Int(size) / MemoryLayout<AudioObjectID>.size)
        guard AudioObjectGetPropertyData(object, &address, 0, nil, &size, &found) == noErr else { return [] }
        return Array(found.prefix(Int(size) / MemoryLayout<AudioObjectID>.size))
    }
}

extension OtherAudio.Speakers {
    @MainActor static let system = Self(current: OtherAudio.currentSpeakers, setOthers: OtherAudio.setOthers, players: OtherAudio.currentPlayers)
}
