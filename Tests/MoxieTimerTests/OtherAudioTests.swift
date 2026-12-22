import XCTest
@testable import MoxieTimer

/// Turning music down while the pet talks. A stand-in for the speakers, except in the one test that asks for real ones.
@MainActor
final class OtherAudioTests: MoxieTestCase {
    private final class FakeSpeakers {
        var current: [UInt32] = [1]
        var loudness: [UInt32: Double] = [:]
        var changes = 0
        var players: [OtherAudio.Player] = [("Spotify", "com.spotify.client")]
        var speakers: OtherAudio.Speakers {
            .init(current: { self.current }, setOthers: { speaker, loudness, _ in self.loudness[speaker] = loudness; self.changes += 1; return true }, players: { self.players })
        }
    }

    private func make(_ fake: FakeSpeakers, limit: Duration = .seconds(5)) -> (OtherAudio, AppSettings) {
        let settings = AppSettings(skipKeychainForTesting: true)
        return (OtherAudio(settings: settings, speakers: fake.speakers, pause: .milliseconds(60), limit: limit), settings)
    }

    private func wait(_ milliseconds: Int) async { try? await Task.sleep(for: .milliseconds(milliseconds)) }

    func testMusicGoesDownAndComesBack() async {
        let fake = FakeSpeakers(), (audio, _) = make(fake)
        fake.current = [1, 7]
        XCTAssertGreaterThan(audio.headStart, 0, "Wait for the music to go down before the first word")
        audio.lower()
        XCTAssertEqual(fake.loudness, [1: 0.2, 7: 0.2])
        XCTAssertTrue(audio.isLowered)
        audio.restore()
        await wait(200)
        XCTAssertEqual(fake.loudness, [1: 1, 7: 1])
        XCTAssertFalse(audio.isLowered)
        fake.players = [("An app", "")]
        XCTAssertGreaterThan(audio.headStart, 0, "Even when we can’t name it")
        XCTAssertTrue(audio.players.isEmpty)
        fake.players = []
        XCTAssertEqual(audio.headStart, 0, "No wait when nothing plays")
    }

    func testMusicStaysDownBetweenTwoLines() async {
        let fake = FakeSpeakers(), (audio, _) = make(fake)
        audio.lower()
        audio.restore()
        XCTAssertEqual(audio.headStart, 0, "Already down")
        audio.lower()
        await wait(200)
        XCTAssertEqual(fake.loudness, [1: 0.2])
        XCTAssertEqual(fake.changes, 1)
        audio.restore()
        await wait(200)
        XCTAssertEqual(fake.loudness, [1: 1])
    }

    func testCallsAndTheSwitchAreRespected() async {
        let fake = FakeSpeakers(), (audio, settings) = make(fake)
        audio.micInUse = { true }
        audio.lower()
        XCTAssertTrue(fake.loudness.isEmpty, "People on a call are never turned down")
        audio.micInUse = { false }
        settings.petLowersMusic = false
        audio.lower()
        XCTAssertTrue(fake.loudness.isEmpty)
        settings.petLowersMusic = true
        audio.lower()
        XCTAssertEqual(fake.loudness, [1: 0.2])
        audio.micInUse = { true }
        await wait(700)
        XCTAssertEqual(fake.loudness, [1: 1], "A call that starts mid-sentence gets its sound back")
        XCTAssertFalse(audio.isLowered)
    }

    func testAnotherSpeakerMidSentence() async {
        let fake = FakeSpeakers(), (audio, _) = make(fake)
        audio.lower()
        fake.current = [2]
        await wait(700)
        XCTAssertEqual(fake.loudness, [1: 0.2, 2: 0.2])
        audio.restore()
        await wait(200)
        XCTAssertEqual(fake.loudness, [1: 1, 2: 1])
    }

    func testMusicComesBackWhenAVoiceNeverFinishes() async {
        let fake = FakeSpeakers(), (audio, _) = make(fake, limit: .milliseconds(300))
        audio.lower()
        await wait(900)
        XCTAssertEqual(fake.loudness, [1: 1])
        XCTAssertFalse(audio.isLowered)
    }

    func testChoicesAreKept() {
        let settings = AppSettings(skipKeychainForTesting: true)
        XCTAssertTrue(settings.petLowersMusic)
        settings.petLowersMusic = false
        settings.petMusicLevel = 0.35
        let again = AppSettings(skipKeychainForTesting: true)
        XCTAssertFalse(again.petLowersMusic)
        XCTAssertEqual(again.petMusicLevel, 0.35)
    }

    func testPlayerNames() {
        XCTAssertEqual(OtherAudio.names([("Spotify", "com.spotify.client"), ("Google Chrome", "com.google.Chrome.helper"), ("Google Chrome", "com.google.Chrome"),
                                         ("Safari Graphics and Media", "com.apple.WebKit.GPU"), ("com.apple.WebKit.GPU", "com.apple.WebKit.GPU"),
                                         ("com.apple.audio.something", "com.apple.audio.something"), ("Helium Helper (Aperitif)", "net.imput.helium.helper"), ("An app", "")]),
                       ["Spotify", "Google Chrome", "Safari", "Helium"])
    }

    func testMusicSnapshots() throws {
        let model = AppModel(skipKeychainForTesting: true)
        let shots = try Snapshots(model)
        model.settings.petVoiceEngine = "system"
        model.settings.companion = "Zig"
        model.ui.expand()
        model.ui.settingsPage = "Voice & phrases"
        model.ui.route = .settings
        try shots.draw(ExpandedCard(), "settings-voice", settle: 0.5)
        model.ui.home(.pet)
        model.ui.petSection = "Personality"
        model.ui.displaySize = CGSize(width: 1280, height: 800)
        try shots.draw(PersonalityPanel(stage: PetStage()).frame(width: 612, height: 640).padding(16).background(.white), "personality-voice", settle: 0.5)
    }

    /// The real voice on the real speakers, at volume zero. Run it with something playing and a meter next to it.
    func testWithRealSpeakers() async throws {
        guard ProcessInfo.processInfo.environment["MOXIE_TEST_AUDIO"] != nil else { throw XCTSkip("Set MOXIE_TEST_AUDIO to use this Mac’s speakers") }
        let settings = AppSettings(skipKeychainForTesting: true)
        settings.petVoiceEngine = "system"
        settings.petVoiceVolume = 0
        let voice = PetVoice(settings: settings, ai: AIService())
        print("PLAYERS", voice.others.players, "head start", voice.others.headStart)
        voice.speak("Hello there, this is a line about your next job.")
        XCTAssertTrue(voice.others.isLowered)
        let started = Date.now
        while voice.isSpeaking, Date.now.timeIntervalSince(started) < 12 { await wait(50) }
        print("SPOKE", Date.now.timeIntervalSince(started))
        XCTAssertTrue(voice.others.isLowered, "Still down for a moment, in case another line follows")
        await wait(1000)
        XCTAssertFalse(voice.others.isLowered)
        await wait(1200)
    }
}
