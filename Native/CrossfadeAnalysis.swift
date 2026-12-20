import AVFoundation
import Foundation

/// Local, bounded probes for the playback worker. Missing evidence is distinct
/// from silence, so an unreadable file never looks like a silent outro.
enum CrossfadeAnalysis {
    static func inspect(_ url: URL, bpm: Double?) -> CrossfadeEvidence {
        let unknown = CrossfadeEvidence(tailDB: nil, firstBeat: nil)
        guard url.isFileURL, !Task.isCancelled,
              let file = try? AVAudioFile(forReading: url, commonFormat: .pcmFormatFloat32, interleaved: false),
              file.length > 0, (1...8).contains(file.processingFormat.channelCount) else { return unknown }
        let rate = file.processingFormat.sampleRate
        guard (8_000...384_000).contains(rate) else { return unknown }
        let tailFrames = min(file.length, Int64(rate / 2))
        let hop = Int64((rate / 100).rounded())
        guard let buffer = AVAudioPCMBuffer(pcmFormat: file.processingFormat,
                                           frameCapacity: AVAudioFrameCount(max(hop, tailFrames))) else { return unknown }

        var beat: Double?
        if let bpm, (30...300).contains(bpm) {
            let count = min(file.length, Int64(rate * 8)) / hop
            var levels: [Double] = []
            for _ in 0..<count {
                guard !Task.isCancelled else { return unknown }
                guard let level = rms(file, buffer, frames: hop) else { break }
                levels.append(level)
            }
            beat = firstBeat(levels, step: Double(hop) / rate, bpm: bpm)
        }

        guard !Task.isCancelled else { return unknown }
        file.framePosition = file.length - tailFrames
        let tail = rms(file, buffer, frames: tailFrames).map { 20 * log10(max(1e-6, $0)) }
        return Task.isCancelled ? unknown : CrossfadeEvidence(tailDB: tail, firstBeat: beat)
    }

    private static func rms(_ file: AVAudioFile, _ buffer: AVAudioPCMBuffer, frames: Int64) -> Double? {
        do { try file.read(into: buffer, frameCount: AVAudioFrameCount(frames)) }
        catch { return nil }
        guard buffer.frameLength > 0, let data = buffer.floatChannelData else { return nil }
        let count = Int(buffer.frameLength)
        let channels = Int(buffer.format.channelCount)
        var power = 0.0
        for channel in 0..<channels {
            for i in 0..<count {
                let sample = Double(data[channel][i])
                power += sample * sample
            }
        }
        return power.isFinite ? sqrt(power / Double(count * channels)) : nil
    }

    /// Score rises in the 10 ms RMS envelope against the known tempo. Require
    /// three separate hits on the same grid to reject isolated intro noises.
    private static func firstBeat(_ levels: [Double], step: Double, bpm: Double) -> Double? {
        let period = 60 / bpm / step
        let threshold = max(0.001, (levels.max() ?? 0) * 0.08)
        let attacks = levels.indices.map { i in
            max(0, levels[i] - (i == 0 ? 0 : levels[i - 1]))
        }
        var best = 0.0
        var beat: Double?
        for i in attacks.indices where attacks[i] >= threshold {
            var score = attacks[i], hits = 1
            var next = Double(i) + period
            while next < Double(attacks.count) {
                let center = Int(next.rounded())
                let nearby = attacks[(center - 2)..<min(center + 3, attacks.count)]
                if let rise = nearby.max(), rise >= threshold {
                    score += rise
                    hits += 1
                }
                next += period
            }
            if hits >= 3, score > best {
                best = score
                beat = Double(i) * step
            }
        }
        return beat
    }
}
