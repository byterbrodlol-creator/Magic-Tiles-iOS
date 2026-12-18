import Foundation

@main struct WavePlaybackEvidenceTests {
    static func main() {
        var evidence = WavePlaybackEvidence()
        func hear(_ start: Int, _ stop: Int, at wall: Double = 0) {
            for i in start...stop {
                evidence.observe(position: Double(i), wallTime: wall + Double(i - start))
            }
        }
        precondition(evidence.signal(reason: .userSkip, duration: 100, replay: false) == nil)
        hear(0, 3)
        precondition(evidence.signal(reason: .userSkip, duration: 100, replay: false) == .earlySkip)
        for reason: WavePlaybackEvidence.End in [.contextChange, .userChange, .natural, .unavailable] {
            precondition(evidence.signal(reason: reason, duration: 100, replay: false) == nil)
        }
        evidence.markSeek()
        hear(95, 98, at: 5)
        precondition(evidence.seconds == 6)
        precondition(evidence.signal(reason: .natural, duration: 100, replay: false) == nil)
        evidence.markSeek()
        hear(1, 3, at: 20)
        precondition(evidence.seconds == 6)
        evidence.markSeek()
        hear(2, 50, at: 25)
        precondition(evidence.seconds == 53)
        precondition(evidence.signal(reason: .natural, duration: 100, replay: false) == .halfListened)
        precondition(evidence.signal(reason: .natural, duration: 100, replay: true) == .replay)
        precondition(evidence.signal(reason: .unavailable, duration: 100, replay: true) == nil)
        evidence.reset()
        hear(0, 89)
        precondition(evidence.signal(reason: .natural, duration: 100, replay: false) == .halfListened)
        evidence.observe(position: 90, wallTime: 90)
        precondition(evidence.signal(reason: .natural, duration: 100, replay: false) == .completed)
        evidence.reset()
        evidence.observe(position: 0, wallTime: 0)
        evidence.observe(position: 99, wallTime: 1) // unmarked AVPlayer jump
        evidence.observe(position: 100, wallTime: 5) // app suspended
        precondition(evidence.seconds == 0)
        _ = evidence.signal(reason: .natural, duration: .nan, replay: false)
        print("Wave playback evidence: valid audible intervals, seeks, replays, ends and faults passed")
    }
}
