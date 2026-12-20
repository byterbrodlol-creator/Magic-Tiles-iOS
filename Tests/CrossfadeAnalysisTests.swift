import AVFoundation
import Foundation

@main struct CrossfadeAnalysisTests {
    static func main() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let quiet = directory.appendingPathComponent("quiet.caf")
        let loud = directory.appendingPathComponent("loud.caf")
        try writeFixture(quiet, tail: 0, rhythm: true)
        try writeFixture(loud, tail: 0.5, rhythm: false)

        let intro = CrossfadeAnalysis.inspect(quiet, bpm: 120)
        precondition((intro.tailDB ?? 0) <= -100, "Only the last half second is silent")
        precondition(abs((intro.firstBeat ?? -1) - 0.25) < 0.015, "Ignore the off-grid pickup")
        let ending = CrossfadeAnalysis.inspect(loud, bpm: 120)
        // A 0.5-amplitude sine in one of two channels has combined RMS 0.25.
        precondition(abs((ending.tailDB ?? 0) - 20 * log10(0.25)) < 0.05, "Measure both channels in dBFS")
        precondition(ending.firstBeat == nil, "An isolated pickup is not a beat grid")
        let noTempo = CrossfadeAnalysis.inspect(quiet, bpm: nil)
        precondition(noTempo.firstBeat == nil && noTempo.tailDB == intro.tailDB)
        precondition(CrossfadeAnalysis.inspect(quiet, bpm: .nan).firstBeat == nil)
        let missing = CrossfadeAnalysis.inspect(directory.appendingPathComponent("absent.caf"), bpm: 120)
        precondition(missing.tailDB == nil && missing.firstBeat == nil)
        let cancelled = await Task {
            withUnsafeCurrentTask { $0?.cancel() }
            return CrossfadeAnalysis.inspect(loud, bpm: 120)
        }.value
        precondition(cancelled.tailDB == nil && cancelled.firstBeat == nil)
        print("Crossfade audio probes passed")
    }

    private static func writeFixture(_ url: URL, tail: Double, rhythm: Bool) throws {
        let rate = 16_000
        let format = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: Double(rate),
                                   channels: 2, interleaved: true)!
        let frames = 9 * rate
        let output = try AVAudioFile(forWriting: url, settings: format.settings,
                                     commonFormat: .pcmFormatFloat32, interleaved: false)
        let buffer = AVAudioPCMBuffer(pcmFormat: output.processingFormat, frameCapacity: AVAudioFrameCount(frames))!
        buffer.frameLength = AVAudioFrameCount(frames)
        let channels = buffer.floatChannelData!
        for i in 0..<frames {
            let pickup = (rate / 10 ..< rate / 8).contains(i)
            let pulse = rhythm && i >= rate / 4 && (i - rate / 4) % (rate / 2) < rate / 20
            let amplitude: Double
            if i >= frames - rate / 2 { amplitude = tail }
            else if i >= 8 * rate { amplitude = 0.4 }
            else { amplitude = pickup ? 0.9 : pulse ? 0.4 : 0 }
            channels[0][i] = 0
            channels[1][i] = Float(amplitude * sin(2 * Double.pi * 200 * Double(i) / Double(rate)))
        }
        try output.write(from: buffer)
    }
}
