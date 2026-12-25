import AVFoundation
import TossCore

/// Plays cues off the main thread, because waking the audio hardware can take long
/// enough to drop animation frames. All state is confined to `queue`.
final class SoundPlayer: @unchecked Sendable {
    private let queue = DispatchQueue(label: "TossFX.sound", qos: .userInitiated)
    private var files: [SoundCue: Data] = [:]
    private var playing: [AVAudioPlayer] = []

    func play(_ cue: SoundCue, volume: Double) {
        queue.async { [self] in
            playing.removeAll { !$0.isPlaying }
            let data = files[cue] ?? SoundSynth.wav(cue.samples)
            files[cue] = data
            guard let player = try? AVAudioPlayer(data: data) else { return }
            player.volume = Float(volume)
            player.play()
            playing.append(player)
        }
    }
}

extension SoundCue {
    var samples: [Float] {
        switch self {
        case .whoosh: SoundSynth.whoosh()
        case .thunk: SoundSynth.thunk()
        case .clang: SoundSynth.clang()
        case .ignite: SoundSynth.ignite()
        case .burn: SoundSynth.burn()
        }
    }
}
