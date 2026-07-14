import Foundation
import AVFoundation
import UIKit

/// Plays the rest-timer audio + haptic cues. Injected into `ActiveWorkoutModel`
/// so cue firing is testable with a mock and the model never touches AVFoundation.
/// Mock-friendly per repo convention (protocol + real impl + mock).
protocol RestCuePlaying {
    /// Preload players and prime haptics. Called when rest starts. Does NOT
    /// activate the audio session — activation (which ducks other audio) waits
    /// until a cue actually plays (BAK-230).
    func prepare()
    /// T-10s "get ready" cue: soft tick + light impact haptic.
    func warn()
    /// Rest-over cue: double chime + success notification haptic.
    func end()
    /// Hand the audio session back if no cue is mid-playback. Safety net for
    /// leaving rest / ending the workout; a playing cue deactivates itself when
    /// it finishes instead (BAK-230).
    func teardown()
}

/// Default no-op used by SwiftUI previews and any call site that doesn't supply
/// a real service. Keeps `ActiveWorkoutModel.init` ergonomic without pulling
/// AVFoundation into preview rendering.
struct NoopRestCueService: RestCuePlaying {
    func prepare() {}
    func warn() {}
    func end() {}
    func teardown() {}
}

/// Real cue player. Mixes short cues over background audio without interrupting
/// it (`.playback` + `[.mixWithOthers, .duckOthers]`) and pairs each with a haptic
/// so the cue still registers when the device is muted or quiet. Marked @MainActor
/// because haptic generators and player setup are UIKit/main-thread friendly.
///
/// Audio-session lifecycle (BAK-230): the session is activated just before a cue
/// plays and deactivated from `audioPlayerDidFinishPlaying`, so other apps' audio
/// ducks only for the ~1s the cue is audible — not the whole rest — and the end
/// chime is never cut off by an immediate `setActive(false)` (which throws
/// `AVAudioSessionErrorCodeIsBusy` or clips playback while I/O is active).
@MainActor
final class RestCueService: NSObject, RestCuePlaying, AVAudioPlayerDelegate {
    private let session = AVAudioSession.sharedInstance()
    private var warnPlayer: AVAudioPlayer?
    private var endPlayer: AVAudioPlayer?
    private let notify = UINotificationFeedbackGenerator()
    private let impact = UIImpactFeedbackGenerator(style: .light)

    override init() {
        super.init()
        warnPlayer = Self.makePlayer(named: "rest-warn")
        endPlayer = Self.makePlayer(named: "rest-end")
        warnPlayer?.delegate = self
        endPlayer?.delegate = self
    }

    private static func makePlayer(named name: String) -> AVAudioPlayer? {
        guard let url = Bundle.main.url(forResource: name, withExtension: "caf") else {
            assertionFailure("Missing bundled audio asset \(name).caf")
            return nil
        }
        let player = try? AVAudioPlayer(contentsOf: url)
        player?.prepareToPlay()
        return player
    }

    func prepare() {
        // .playback is audible even when the hardware silent switch is on
        // (important in a gym). .mixWithOthers keeps Spotify/podcasts playing;
        // .duckOthers briefly dips that audio so the cue cuts through. Category
        // only — activating here would duck the user's music for the entire
        // rest, so activation waits until a cue plays (BAK-230).
        try? session.setCategory(.playback, options: [.mixWithOthers, .duckOthers])
        warnPlayer?.prepareToPlay()
        endPlayer?.prepareToPlay()
        notify.prepare()
        impact.prepare()
    }

    func warn() {
        impact.impactOccurred()
        play(warnPlayer)
    }

    func end() {
        notify.notificationOccurred(.success)
        play(endPlayer)
    }

    /// Activate just before playing (this is the brief duck), then rely on
    /// `audioPlayerDidFinishPlaying` to hand the session back.
    private func play(_ player: AVAudioPlayer?) {
        try? session.setActive(true)
        player?.currentTime = 0
        player?.play()
    }

    func teardown() {
        // Safety net (skip-rest, endWorkout): only deactivate when no cue is
        // mid-playback — deactivating with active I/O throws (swallowed by
        // `try?`, leaving other apps ducked) or clips the chime (BAK-230). A
        // playing cue hands the session back itself when it finishes.
        deactivateIfIdle()
    }

    nonisolated func audioPlayerDidFinishPlaying(_ player: AVAudioPlayer, successfully flag: Bool) {
        // AVAudioPlayer delegate callbacks aren't guaranteed on main.
        Task { @MainActor in self.deactivateIfIdle() }
    }

    private func deactivateIfIdle() {
        guard warnPlayer?.isPlaying != true, endPlayer?.isPlaying != true else { return }
        // Hand the session back so other apps can resume full volume.
        try? session.setActive(false, options: .notifyOthersOnDeactivation)
    }
}
