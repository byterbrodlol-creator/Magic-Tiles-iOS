import AVFoundation
import Foundation

/// One prepared successor. The existing transport owns the outgoing player,
/// the queue and the finish delegate until the overlap commits.
@MainActor final class CrossfadeDeck {
    let target: UUID
    private weak var outgoing: AVAudioPlayer?
    private var incoming: AVAudioPlayer?
    private var plan: CrossfadePlan?
    private var work: Task<Void, Never>?
    private var level: Float
    private var activeStart: Double?
    private var paused = false
    private let commit: (CrossfadeDeck) -> Void

    init(target: UUID, player: AVAudioPlayer, volume: Float, commit: @escaping (CrossfadeDeck) -> Void) {
        self.target = target
        outgoing = player
        level = volume
        self.commit = commit
    }

    func prepare(from source: URL, to destination: URL, settings: CrossfadeSettings,
                 override: TrackCrossfade?, bpm: Double?, nextBPM: Double?) {
        guard let outgoing else { return }
        let duration = outgoing.duration, position = outgoing.currentTime
        work = Task { [weak self] in
            let worker = Task.detached(priority: .userInitiated) { () -> (AVAudioPlayer, CrossfadePlan)? in
                guard !Task.isCancelled, let next = try? AVAudioPlayer(contentsOf: destination) else { return nil }
                let sync = (settings.beatSync || settings.point == .beats) && override?.mode != .manual && bpm != nil
                let evidence = override?.mode != .manual && (settings.silenceDB > -80 || sync)
                    ? CrossfadeAnalysis.inspect(source, bpm: sync ? bpm : nil) : CrossfadeEvidence()
                guard !Task.isCancelled else { return nil }
                let offset = sync && nextBPM != nil ? CrossfadeAnalysis.inspect(destination, bpm: nextBPM).firstBeat : nil
                guard let plan = CrossfadePlan.make(settings: settings, override: override, duration: duration,
                        incoming: next.duration, bpm: bpm, evidence: evidence, incomingBeat: offset,
                        earliestStart: position),
                      plan.end > position, !Task.isCancelled else { return nil }
                next.volume = 0
                guard next.prepareToPlay(), !Task.isCancelled else { return nil }
                return (next, plan)
            }
            let result = await withTaskCancellationHandler(operation: { await worker.value }, onCancel: { worker.cancel() })
            guard let self, !Task.isCancelled, let (audio, cue) = result else { return }
            self.incoming = audio
            self.plan = cue
            if !self.paused { self.run() }
        }
    }

    private func run() {
        guard let plan else { return }
        work = Task { [weak self] in
            while !Task.isCancelled {
                guard let delay = self?.step(plan) else { return }
                do { try await Task.sleep(nanoseconds: UInt64(delay * 1_000_000_000)) }
                catch { return }
            }
        }
    }

    // Follow audio time, including on the lock screen where the UI timer sleeps.
    // Sleep until the cue, then interpolate short gain ramps during the overlap.
    private func step(_ plan: CrossfadePlan) -> Double? {
        guard !paused, let outgoing, let incoming else { return nil }
        let time = outgoing.currentTime
        guard outgoing.isPlaying else { return nil }
        if time < plan.start { return max(0.002, min(30, plan.start - time)) }
        if activeStart == nil {
            guard plan.end - time > 0.045, incoming.play() else { return nil }
            activeStart = time
        }
        guard incoming.isPlaying else { cancel(); return nil }
        if time >= plan.end { commit(self); return nil }
        updateGains(time: time)
        return 0.016
    }

    private func updateGains(time: Double) {
        guard let start = activeStart, let plan else { return }
        let pair = plan.curve.gains(at: (time + 0.016 - start) / max(0.001, plan.end - start))
        outgoing?.setVolume(level * pair.outgoing, fadeDuration: 0.016)
        incoming?.setVolume(level * pair.incoming, fadeDuration: 0.016)
    }

    func setVolume(_ value: Float) {
        level = value
        if activeStart != nil { updateGains(time: outgoing?.currentTime ?? 0) }
        else { outgoing?.volume = value }
    }

    func pause() {
        paused = true
        if plan != nil { work?.cancel() }
        if activeStart != nil { incoming?.pause() }
    }

    func resume() {
        guard paused else { return }
        paused = false
        if activeStart != nil, incoming?.play() != true { cancel(); return }
        if plan != nil { run() }
    }

    func takePlaying() -> AVAudioPlayer? {
        guard activeStart != nil, let next = incoming, next.isPlaying else { return nil }
        work?.cancel()
        incoming = nil
        next.volume = level
        return next
    }

    func cancel() {
        work?.cancel()
        incoming?.stop()
        incoming = nil
        if activeStart != nil { outgoing?.volume = level }
        activeStart = nil
    }

    deinit { work?.cancel() }
}
