import Foundation

enum FadeCurve: String, Codable, CaseIterable {
    case linear, equalPower, sCurve

    func gains(at progress: Double) -> (outgoing: Float, incoming: Float) {
        let t = min(1, max(0, progress))
        switch self {
        case .linear: return (Float(1 - t), Float(t))
        case .equalPower: return (Float(cos(t * .pi / 2)), Float(sin(t * .pi / 2)))
        case .sCurve:
            let smooth = t * t * (3 - 2 * t)
            return (Float(1 - smooth), Float(smooth))
        }
    }
}

enum FadePoint: String, Codable, CaseIterable { case start, middle, end, beats }

struct CrossfadeSettings: Codable, Equatable {
    var enabled = false
    var duration = 5.0
    var curve: FadeCurve = .equalPower
    var point: FadePoint = .end
    var beatSync = false
    var silenceDB = -55.0

    static let key = "MT.player.crossfade.v1"
    static let overridesKey = "MT.player.crossfade.songs.v1"
    static func read<T: Decodable>(_ key: String, default fallback: T) -> T {
        guard let data = UserDefaults.standard.data(forKey: key) else { return fallback }
        return (try? JSONDecoder().decode(T.self, from: data)) ?? fallback
    }
}

struct TrackCrossfade: Codable, Equatable {
    enum Mode: String, Codable, CaseIterable { case automatic, manual, off }
    var mode: Mode
    var start: Double
    var end: Double
    var curve: FadeCurve
}

struct CrossfadeEvidence {
    var tailDB: Double?
    var firstBeat: Double?
}

/// All times are seconds on the outgoing recording. Manual cues are exact.
/// Automatic beats use the measured onset phase, with an end fade if BPM is missing.
struct CrossfadePlan {
    let start: Double
    let end: Double
    let curve: FadeCurve

    static func make(settings: CrossfadeSettings, override: TrackCrossfade?,
                     duration: Double, incoming: Double, bpm: Double?,
                     evidence: CrossfadeEvidence, incomingBeat: Double? = nil,
                     earliestStart: Double = 0) -> Self? {
        guard settings.enabled, override?.mode != .off, duration.isFinite, incoming.isFinite,
              duration >= 0.1, incoming > 0.2 else { return nil }
        let maxLength = min(12.0, duration, incoming - 0.1)
        if let edit = override, edit.mode == .manual {
            guard edit.start.isFinite, edit.end.isFinite, edit.start >= 0 else { return nil }
            let end = min(duration, edit.end)
            guard end - edit.start >= 0.0999, end - edit.start <= maxLength + 0.0001 else { return nil }
            return Self(start: edit.start, end: end, curve: edit.curve)
        }
        guard settings.duration.isFinite, settings.duration >= 0.1 else { return nil }
        if settings.silenceDB > -80, let level = evidence.tailDB, level <= settings.silenceDB { return nil }
        let length = min(settings.duration, maxLength)
        let latest = duration - length
        var start: Double
        switch settings.point {
        case .start: start = min(latest, max(0, earliestStart))
        case .middle: start = min(latest, duration / 2)
        case .end, .beats: start = latest
        }
        if (settings.beatSync || settings.point == .beats), let bpm, (30...300).contains(bpm) {
            let period = 60 / bpm
            let phase = (evidence.firstBeat ?? 0) - (incomingBeat ?? 0)
            let aligned = phase + floor((start - phase) / period) * period
            if settings.point == .start {
                start = min(latest, aligned < start ? aligned + period : aligned)
            } else {
                start = max(0, aligned)
            }
        }
        return Self(start: start, end: min(duration, start + length), curve: override?.curve ?? settings.curve)
    }
}
