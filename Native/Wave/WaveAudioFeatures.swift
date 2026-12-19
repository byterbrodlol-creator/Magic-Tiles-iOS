import Foundation

/// Cached Phonon traits and bounded probes of downloaded local audio.
/// Nil is unknown. Phonon event intensity is not a calibrated loudness measure.
struct WaveAudioFeatures: Codable, Equatable, Sendable {
    var bpm: Double? = nil
    var attackRate: Double? = nil
    var eventIntensity: Double? = nil
    var percussionShare: Double? = nil
    var vocalRMS: Double? = nil
    var drumRMS: Double? = nil
    var sectionRate: Double? = nil

    var brightness: Double? = nil
    var bass: Double? = nil
    var silence: Double? = nil
    var dynamicRange: Double? = nil
    var contour: [Double]? = nil
    var chroma: [Double]? = nil
    var mfcc: [Double]? = nil
    var contrast: Double? = nil
    // Pitch class 0...11 for major, 12...23 for minor. Leave ambiguous probes unset.
    var tonalKey: Int? = nil
    static func estimateKey(_ pitch: [Double]) -> Int? {
        guard pitch.count == 12, pitch.allSatisfy({ $0.isFinite && $0 >= 0 }) else { return nil }
        var values: [(Int, Double)] = []
        for root in 0..<12 {
            for third in [3, 4] {
                let tones = [pitch[root], pitch[(root + third) % 12], pitch[(root + 7) % 12]]
                guard let weakest = tones.min(), weakest > 0.06 else { continue }
                values.append((root + (third == 3 ? 12 : 0), tones.reduce(0, +)))
            }
        }
        values.sort { $0.1 > $1.1 }
        guard let best = values.first, best.1 >= 0.42,
              best.1 - (values.dropFirst().first?.1 ?? 0) > 0.045 else { return nil }
        return best.0
    }

    var rhythmVariation: Double? = nil

    func similarity(to other: Self) -> Double? {
        var distance = 0.0, count = 0.0
        func add(_ a: Double?, _ b: Double?, _ weight: Double, _ scale: (Double) -> Double) {
            guard let a, let b, a.isFinite, b.isFinite, a >= 0, b >= 0 else { return }
            distance += min(1, abs(scale(a) - scale(b))) * weight
            count += weight
        }
        add(bpm, other.bpm, 0.22) { log2(max(1, $0) / 35) }
        add(attackRate, other.attackRate, 0.21) { log1p($0) / log(13) }
        add(eventIntensity, other.eventIntensity, 0.15) { $0 }
        add(percussionShare, other.percussionShare, 0.10) { $0 }
        add(vocalRMS, other.vocalRMS, 0.14) { sqrt(min(1, $0)) }
        add(drumRMS, other.drumRMS, 0.10) { sqrt(min(1, $0)) }
        add(sectionRate, other.sectionRate, 0.08) { $0 / 4 }
        if let a = tonalKey, let b = other.tonalKey {
            let fifths = abs((a % 12) * 7 - (b % 12) * 7) % 12
            distance += 0.06 * Double(min(fifths, 12 - fifths)) / 6
            if (a < 12) != (b < 12) { distance += 0.04 }
            count += 0.10
        }
        add(contrast, other.contrast, 0.08) { $0 }
        add(brightness, other.brightness, 0.13) { sqrt($0) }
        add(bass, other.bass, 0.15) { $0 }
        add(dynamicRange, other.dynamicRange, 0.09) { $0 }
        add(rhythmVariation, other.rhythmVariation, 0.08) { $0 }
        if let a = contour, let b = other.contour, a.count == 3, b.count == 3 {
            for i in a.indices { add(a[i], b[i], 0.03) { $0 } }
        }
        if let a = chroma, let b = other.chroma, a.count == 12, b.count == 12 {
            for i in a.indices { add(a[i], b[i], 0.01) { $0 * 6 } }
        }
        if let a = mfcc, let b = other.mfcc, a.count == 12, b.count == 12 {
            for i in a.indices where a[i].isFinite && b[i].isFinite {
                distance += 0.02 * min(1, abs(a[i] - b[i]) / 0.75)
                count += 0.02
            }
        }
        return count > 0 ? 1 - distance / count : nil
    }

    // Match persisted field names while decoding only the small subset we use;
    // do not allocate chart notes, predictions, stem event maps or vocal curves.
    private struct Analysis: Decodable {
        struct Map: Decodable {
            struct Event: Decodable { let time: Int64; let kind: Int32; let intensity: Double; let confidence: Double }
            let duration: Int64
            let mode: String
            let events: [Event]
        }
        let bpm: Double?
        let phonon: Map?
    }
    private struct Separation: Decodable {
        struct Instruments: Decodable {
            struct Part: Decodable { let stem: String; let rms: Double }
            let revision: Int
            let parts: [Part]
        }
        let mix: Analysis
        let instruments: Instruments
    }

    static let maximumCacheBytes = 8 * 1024 * 1024

    static func decodeCache(_ data: Data, mode: String, hasStems: Bool = false) -> Self? {
        guard !data.isEmpty, data.count <= maximumCacheBytes, !Task.isCancelled else { return nil }
        let decoder = JSONDecoder()
        let analysis: Analysis
        var result = Self()
        if hasStems {
            guard let cached = try? decoder.decode(Separation.self, from: data),
                  cached.instruments.revision == 3, cached.instruments.parts.count <= 4 else { return nil }
            analysis = cached.mix
            for part in cached.instruments.parts where part.rms.isFinite && (0...1).contains(part.rms) {
                if part.stem == "vocals" { result.vocalRMS = part.rms }
                if part.stem == "drums" { result.drumRMS = part.rms }
            }
        } else {
            guard let cached = try? decoder.decode(Analysis.self, from: data) else { return nil }
            analysis = cached
        }
        guard let map = analysis.phonon, map.mode == mode, (1...2_700_000_000).contains(map.duration),
              !map.events.isEmpty, map.events.count <= 450_000 else { return nil }
        if let bpm = analysis.bpm, bpm.isFinite, (35...260).contains(bpm) { result.bpm = bpm }
        let seconds = Double(map.duration) / 1_000_000
        var attacks = 0, percussion = 0, sections = 0, intensity = 0.0
        var lastAttack: Int64 = -1, intervals = 0, mean = 0.0, squared = 0.0
        var lastSection: Int64 = -1
        for (index, event) in map.events.enumerated() {
            if index.isMultiple(of: 1024), Task.isCancelled { return nil }
            guard event.time >= 0, event.time < map.duration, (0.50...1).contains(event.confidence),
                  (0...1).contains(event.intensity) else { continue }
            // phonon.h: 0...4 are acoustic attacks, 1 percussion, 8 structural boundary.
            // Beat/downbeat grid events do not count as attacks.
            if (0...4).contains(event.kind) {
                if lastAttack >= 0, event.time > lastAttack {
                    let delta = Double(event.time - lastAttack) / 1_000_000
                    intervals += 1
                    let diff = delta - mean
                    mean += diff / Double(intervals)
                    squared += diff * (delta - mean)
                }
                lastAttack = max(event.time, lastAttack)
                attacks += 1
                intensity += event.intensity
                if event.kind == 1 { percussion += 1 }
            } else if event.kind == 8, event.time > lastSection {
                sections += 1
                lastSection = event.time
            }
        }
        guard !Task.isCancelled else { return nil }
        if intervals >= 8, mean > 0 {
            result.rhythmVariation = min(1, sqrt(max(0, squared) / Double(intervals)) / mean)
        }
        if attacks > 0, seconds >= 10 {
            result.attackRate = min(24, Double(attacks) / seconds)
            result.percussionShare = Double(percussion) / Double(attacks)
            result.eventIntensity = intensity / Double(attacks)
        }
        if seconds >= 30, sections > 0 { result.sectionRate = min(12, Double(sections - 1) * 60 / seconds) }
        return result.similarity(to: result) == nil ? nil : result
    }

    static func validFingerprint(_ digest: String) -> Bool {
        digest.utf8.count == 64 && digest.utf8.allSatisfy { (48...57).contains($0) || (97...102).contains($0) }
    }
}

/// Separate executor and bounded in-memory cache. A miss never scans a
/// directory, analyzes a file, requests a stream or changes a game cache.
actor WaveAudioFeatureCache {
    static let shared = WaveAudioFeatureCache()
    private struct Entry { let value: WaveAudioFeatures?; let expires: ContinuousClock.Instant }
    private var entries: [String: Entry] = [:]
    private var newest: [String] = []

    func features(fingerprint: String) -> WaveAudioFeatures? {
        guard !Task.isCancelled, WaveAudioFeatures.validFingerprint(fingerprint) else { return nil }
#if canImport(CPhonon)
        let cache = PhononDiskCache(fingerprint)
        let key = cache.key
        if let entry = entries[key], entry.expires > ContinuousClock.now {
            newest.removeAll { $0 == key }; newest.append(key)
            return entry.value
        }
        let value = read(cache)
        guard !Task.isCancelled else { return nil }
        entries[key] = Entry(value: value, expires: ContinuousClock.now.advanced(by: .seconds(value == nil ? 90 : 3600)))
        newest.removeAll { $0 == key }; newest.append(key)
        if newest.count > 128 { entries[newest.removeFirst()] = nil }
        return value
#else
        return nil
#endif
    }

#if canImport(CPhonon)
    private func read(_ cache: PhononDiskCache) -> WaveAudioFeatures? {
        guard let root = cache.root else { return nil }
        // Suffixes mirror the producers PhononV3.prepare and PhononAudio.prepare.
        // Ignore rather than guessing if a producer changes its schema/version.
        let variants: [(String, String, String, Bool)] = [
            ("instruments", "-demucs-d6fe735f-fp16-78-fusion2-color3", "Neural separation 3.0", true),
            ("events", "-hybrid", "Hybrid", false),
            ("events", "-dsp", "DSP fallback", false)
        ]
        for (dir, suffix, mode, stems) in variants {
            if Task.isCancelled { return nil }
            let url = root.appendingPathComponent(dir, isDirectory: true)
                .appendingPathComponent(cache.key + suffix + ".json")
            guard let values = try? url.resourceValues(forKeys: [.fileSizeKey, .isRegularFileKey, .isSymbolicLinkKey]),
                  values.isRegularFile == true, values.isSymbolicLink != true,
                  let size = values.fileSize, (1...WaveAudioFeatures.maximumCacheBytes).contains(size),
                  let file = try? FileHandle(forReadingFrom: url) else { continue }
            defer { try? file.close() }
            guard let data = try? file.read(upToCount: WaveAudioFeatures.maximumCacheBytes + 1),
                  let features = WaveAudioFeatures.decodeCache(data, mode: mode, hasStems: stems) else { continue }
            return features
        }
        return nil
    }
#endif
}

/// Short local probes only. Never fetch a remote asset or run separation to rank a song.
#if canImport(AVFoundation) && canImport(Accelerate)
import AVFoundation
import Accelerate

extension WaveAudioFeatureCache {
    func probe(file: URL, fingerprint: String) async -> WaveAudioFeatures? {
        var result = await features(fingerprint: fingerprint) ?? WaveAudioFeatures()
        guard file.isFileURL, WaveAudioFeatures.validFingerprint(fingerprint), !Task.isCancelled,
              let input = try? AVAudioFile(forReading: file, commonFormat: .pcmFormatFloat32, interleaved: false),
              (1...8).contains(input.processingFormat.channelCount),
              (8000...192000).contains(input.processingFormat.sampleRate), input.length >= 4096,
              let buffer = AVAudioPCMBuffer(pcmFormat: input.processingFormat, frameCapacity: 4096),
              let plan = vDSP_DFT_zop_CreateSetupD(nil, 4096, .FORWARD) else {
            return result.similarity(to: result) == nil ? nil : result
        }
        defer { vDSP_DFT_DestroySetupD(plan) }
        let n = 4096
        let frequency = input.processingFormat.sampleRate / Double(n)
        let zero = [Double](repeating: 0, count: n)
        var samples = zero, real = zero, imag = zero
        var energy: [Double] = [], spectrum = [Double](repeating: 0, count: n / 2)
        let phase = (2.0 * Double.pi) / Double(n)
        var window = zero
        for j in 0..<n { window[j] = 0.5 - 0.5 * cos(phase * Double(j)) }
        for i in 0..<18 {
            guard !Task.isCancelled else { return nil }
            input.framePosition = (input.length - Int64(n)) * Int64(2 * i + 1) / 36
            do { try input.read(into: buffer, frameCount: 4096) } catch { continue }
            guard buffer.frameLength == 4096, let channel = buffer.floatChannelData?[0] else { continue }
            var power = 0.0
            for j in 0..<n {
                let x = Double(channel[j])
                samples[j] = window[j] * x
                power += x * x
            }
            guard power.isFinite else { continue }
            energy.append(10 * log10(max(1e-10, power / Double(n))))
            vDSP_DFT_ExecuteD(plan, samples, zero, &real, &imag)
            for k in 1..<spectrum.count { spectrum[k] += real[k] * real[k] + imag[k] * imag[k] }
        }
        guard energy.count >= 6 else { return result.similarity(to: result) == nil ? nil : result }
        result.silence = Double(energy.filter { $0 < -65 }.count) / Double(energy.count)
        let sorted = energy.sorted()
        result.dynamicRange = (sorted[sorted.count * 9 / 10] - sorted[sorted.count / 10]) / 60
        let peak = sorted.last ?? 0
        var levels: [Double] = []
        for section in 0..<3 {
            let start = section * energy.count / 3
            let end = (section + 1) * energy.count / 3
            let average = energy[start..<end].reduce(0.0, +) / Double(end - start)
            levels.append(exp((average - peak) / 20.0))
        }
        result.contour = levels
        let total = spectrum.reduce(0, +)
        guard total > 1e-8, total.isFinite else { return result }
        var chroma = [Double](repeating: 0, count: 12)
        var mel = [Double](repeating: 0, count: 26)
        var bass = 0.0, centroid = 0.0
        let ceiling = log1p(min(12000, input.processingFormat.sampleRate / 2) / 700)
        for k in 1..<spectrum.count {
            let hz = Double(k) * frequency, power = spectrum[k] / total
            if hz < 180 { bass += power }
            centroid += power * hz
            if (100...2200).contains(hz) {
                let note = Int((69 + 12 * log2(hz / 440)).rounded())
                chroma[note % 12] += sqrt(power)
            }
            let band = 27 * log1p(hz / 700) / ceiling
            let low = Int(band), fraction = band - Double(low)
            if (1...26).contains(low) { mel[low - 1] += power * (1 - fraction) }
            if low < 26 { mel[low] += power * fraction }
        }
        result.bass = bass
        result.brightness = min(1, centroid / 5000)
        let sum = chroma.reduce(0, +)
        if sum > 0 { result.chroma = chroma.map { $0 / sum } }
        if let pitch = result.chroma { result.tonalKey = WaveAudioFeatures.estimateKey(pitch) }
        var contrasts: [Double] = []
        for lower in [100, 200, 400, 800, 1600, 3200] {
            let start = Int(Double(lower) / frequency)
            let end = min(spectrum.count, Int(Double(lower * 2) / frequency))
            guard end - start >= 5 else { continue }
            let band = spectrum[start..<end].sorted()
            let low = band[band.count / 10], high = band[band.count * 9 / 10]
            contrasts.append(min(1, log10((high + 1e-10) / (low + 1e-10)) / 6))
        }
        if !contrasts.isEmpty { result.contrast = contrasts.reduce(0, +) / Double(contrasts.count) }
        result.mfcc = (1...12).map { index -> Double in
            var value = 0.0
            for j in mel.indices {
                let angle = Double.pi * (Double(j) + 0.5) * Double(index) / 26
                value += log(max(1e-10, mel[j])) * cos(angle)
            }
            return value / 26
        }
        return result
    }
}
#endif
