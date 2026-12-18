import Foundation

/// Audio traits derived solely from the app's completed Phonon analysis.
/// Nil is unknown. Phonon event intensity is not a calibrated loudness measure.
struct WaveAudioFeatures: Codable, Equatable, Sendable {
    var bpm: Double? = nil
    var attackRate: Double? = nil
    var eventIntensity: Double? = nil
    var percussionShare: Double? = nil
    var vocalRMS: Double? = nil
    var drumRMS: Double? = nil
    var sectionRate: Double? = nil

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
        var lastSection: Int64 = -1
        for (index, event) in map.events.enumerated() {
            if index.isMultiple(of: 1024), Task.isCancelled { return nil }
            guard event.time >= 0, event.time < map.duration, (0.50...1).contains(event.confidence),
                  (0...1).contains(event.intensity) else { continue }
            // phonon.h: 0...4 are acoustic attacks, 1 percussion, 8 structural boundary.
            // Beat/downbeat grid events do not count as attacks.
            if (0...4).contains(event.kind) {
                attacks += 1
                intensity += event.intensity
                if event.kind == 1 { percussion += 1 }
            } else if event.kind == 8, event.time > lastSection {
                sections += 1
                lastSection = event.time
            }
        }
        guard !Task.isCancelled else { return nil }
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
