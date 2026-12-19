import Foundation
import AVFoundation

@main struct WaveAudioFeaturesTests {
    static func main() async throws {
        let map: [String: Any] = ["duration": 120_000_000, "mode": "Hybrid", "events": [
            event(0, 8, 0.6), event(1_000_000, 1, 0.75), event(2_000_000, 0, 0.25),
            event(3_000_000, 6, 1), event(4_000_000, 1, 1, confidence: 0.2),
            event(60_000_000, 8, 0.7), event(130_000_000, 1, 1)
        ]]
        let input = try JSONSerialization.data(withJSONObject: ["bpm": 120, "phonon": map, "events": ["unused"]])
        let read = WaveAudioFeatures.decodeCache(input, mode: "Hybrid")
        precondition(read?.bpm == 120)
        precondition(read?.attackRate == 2.0 / 120)
        precondition(read?.eventIntensity == 0.5 && read?.percussionShare == 0.5)
        precondition(read?.sectionRate == 0.5 && read?.vocalRMS == nil && read?.drumRMS == nil)
        precondition(WaveAudioFeatures.decodeCache(input, mode: "DSP fallback") == nil)
        precondition(WaveAudioFeatures.decodeCache(Data(repeating: 0, count: WaveAudioFeatures.maximumCacheBytes + 1), mode: "Hybrid") == nil)

        let stemMap = map.merging(["mode": "Neural separation 3.0"]) { _, incoming in incoming }
        let stems = try JSONSerialization.data(withJSONObject: ["mix": ["phonon": stemMap], "instruments": [
            "revision": 3, "parts": [["stem": "vocals", "rms": 0.23, "map": "unused"], ["stem": "drums", "rms": 0.12]]
        ]])
        let mix = WaveAudioFeatures.decodeCache(stems, mode: "Neural separation 3.0", hasStems: true)
        precondition(mix?.vocalRMS == 0.23 && mix?.drumRMS == 0.12 && mix?.bpm == nil)
        let a = WaveAudioFeatures(bpm: 120, eventIntensity: 0.5), b = WaveAudioFeatures(eventIntensity: 0.5)
        precondition(a.similarity(to: b) == 1 && b.similarity(to: a) == 1)
        precondition(a.similarity(to: .init(sectionRate: 1)) == nil)
        precondition((a.similarity(to: .init(bpm: 240)) ?? 1) < 0.1)
        precondition(WaveAudioFeatures.validFingerprint(String(repeating: "a", count: 64)))
        precondition(!WaveAudioFeatures.validFingerprint("../../private"))
        let invalid = await WaveAudioFeatureCache.shared.features(fingerprint: "../private")
        precondition(invalid == nil)
        let cancelled = await Task {
            withUnsafeCurrentTask { $0?.cancel() }
            return WaveAudioFeatures.decodeCache(input, mode: "Hybrid")
        }.value
        precondition(cancelled == nil)
        precondition(WaveAudioFeatures.estimateKey([0.4,0,0,0,0.3,0,0,0.3,0,0,0,0]) == 0)
        precondition(WaveAudioFeatures.estimateKey([0.4,0,0,0.3,0,0,0,0.3,0,0,0,0]) == 12)
        precondition(WaveAudioFeatures.estimateKey(Array(repeating: 1.0 / 12, count: 12)) == nil)
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".caf")
        defer { try? FileManager.default.removeItem(at: url) }
        do {
            let format = AVAudioFormat(standardFormatWithSampleRate: 44100, channels: 1)!
            let file = try AVAudioFile(forWriting: url, settings: format.settings)
            let pcm = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 44100)!
            pcm.frameLength = 44100
            for i in 0..<44100 { pcm.floatChannelData![0][i] = Float(0.5 * sin(2 * Double.pi * 110 * Double(i) / 44100)) }
            try file.write(from: pcm)
        }
        let spectral = await WaveAudioFeatureCache.shared.probe(file: url, fingerprint: String(repeating: "b", count: 64))
        precondition((spectral?.bass ?? 0) > 0.95 && spectral?.mfcc?.count == 12 && spectral?.silence == 0)
        precondition(spectral?.chroma?.count == 12 && spectral?.contour?.count == 3)
        print("Wave audio cache and similarity fixtures passed")
    }

    private static func event(_ time: Int, _ kind: Int, _ strength: Double,
                              confidence: Double = 0.75) -> [String: Any] {
        ["time": time, "kind": kind, "intensity": strength, "confidence": confidence]
    }
}
