import AVFoundation

/// Owns the audio delegate and delivers only callbacks from the current player.
final class GamePlayback: NSObject, AVAudioPlayerDelegate {
    var player: AVAudioPlayer? {
        didSet {
            if oldValue !== player { oldValue?.delegate = nil }
            player?.delegate = self
        }
    }

    var didFinish: ((Bool) -> Void)?

    func audioPlayerDidFinishPlaying(_ player: AVAudioPlayer, successfully flag: Bool) {
        DispatchQueue.main.async { [weak self] in
            guard let self, self.player === player else { return }
            self.didFinish?(flag)
        }
    }
}
