import Foundation

/// Unit-length sparse vector over nonnegative, namespaced metadata features.
struct SparseVector: Sendable {
    fileprivate let weights: [String: Double]
    private let keys: [String]

    init(_ raw: [String: Double]) {
        let valid = raw.filter { !$0.key.isEmpty && $0.value.isFinite && $0.value > 0 }
        let ordered = valid.keys.sorted()
        guard let scale = valid.values.max() else {
            weights = [:]
            keys = []
            return
        }
        let squared = ordered.reduce(0.0) { sum, key in
            let scaled = (valid[key] ?? 0) / scale
            return sum + scaled * scaled
        }
        let norm = squared.squareRoot()
        weights = valid.mapValues { ($0 / scale) / norm }
        keys = ordered
    }

    var isEmpty: Bool { keys.isEmpty }

    func cosine(to other: Self) -> Double {
        let left = keys.count <= other.keys.count ? self : other
        let right = keys.count <= other.keys.count ? other : self
        let dot = left.keys.reduce(0.0) { partial, key in
            partial + (left.weights[key] ?? 0) * (right.weights[key] ?? 0)
        }
        return min(1, max(0, dot))
    }
}

/// Builds a local preference profile; eligibility, bans and mood gates stay with the ranker.
struct WaveTasteVector: Sendable {
    struct Features: Codable, Equatable, Sendable {
        let artist: String?
        let genre: String?
        let mood: WaveMood?
        let releaseYear: Int?

        /// Supply a verified provider/library year only. Do not infer it from titles or tags.
        init(artist: String? = nil, genre: String? = nil, mood: WaveMood? = nil, releaseYear: Int? = nil) {
            self.artist = artist
            self.genre = genre
            self.mood = mood
            self.releaseYear = releaseYear
        }

        fileprivate var vector: SparseVector {
            var weights: [String: Double] = [:]
            if let artist, let key = WaveTasteFeatureKey.artist(artist) { weights["artist:\(key)"] = 1 }
            if let genre, let key = WaveTasteFeatureKey.genre(genre) { weights["genre:\(key)"] = 1 }
            if let mood, mood != .any { weights["mood:\(mood.rawValue)"] = 1 }
            if let year = releaseYear, (1800...2100).contains(year) { weights["era:\(year / 10 * 10)"] = 1 }
            return SparseVector(weights)
        }
    }

    struct Seed: Codable, Equatable, Sendable {
        enum Signal: String, Codable, Equatable, Sendable {
            case qualifiedListen, like

            fileprivate var strength: Double { self == .like ? 3 : 1 }
        }

        let at: Date
        let features: Features
        let signal: Signal
    }

    private static let halfLife: TimeInterval = 60 * 86_400
    private let profile: SparseVector
    let effectiveSeedWeight: Double
    var isEmpty: Bool { profile.isEmpty }

    /// Stable palette order from the same local, time-decayed signals used for ranking.
    var paletteMoods: [WaveMood] {
        WaveMood.allCases.compactMap { mood -> (WaveMood, Double)? in
            guard mood != .any, let weight = profile.weights["mood:\(mood.rawValue)"], weight > 0 else { return nil }
            return (mood, weight)
        }.sorted { lhs, rhs in
            lhs.1 == rhs.1 ? lhs.0.rawValue < rhs.0.rawValue : lhs.1 > rhs.1
        }.prefix(3).map { $0.0 }
    }

    init(seeds: [Seed], now: Date) {
        var total = 0.0
        var combined: [String: Double] = [:]
        for seed in seeds {
            let age = now.timeIntervalSince(seed.at)
            // Future and invalid timestamps are not evidence of taste.
            guard age.isFinite, age >= 0 else { continue }
            let influence = pow(0.5, age / Self.halfLife) * seed.signal.strength
            let vector = seed.features.vector
            guard influence > 0, !vector.isEmpty else { continue }
            total += influence
            for (key, weight) in vector.weights { combined[key, default: 0] += influence * weight }
        }
        effectiveSeedWeight = total
        profile = SparseVector(combined)
    }

    /// Directional similarity only. effectiveSeedWeight also lets the caller prefer
    /// a cold start when even the best-aligned profile has very little recent evidence.
    func similarity(to features: Features) -> Double { profile.cosine(to: features.vector) }
}

enum WaveTasteFeatureKey {
    private static let locale = Locale(identifier: "en_US_POSIX")
    private static let guestCredit: Set<Substring> = ["feat", "ft", "featuring"]

    static func artist(_ raw: String) -> String? {
        let key = normalized(raw)
        let words = key.split(separator: " ")
        let cut = words.indices.dropFirst().first(where: { guestCredit.contains(words[$0]) })
        let name = cut.map { words[..<$0].joined(separator: " ") } ?? key
        switch name {
        case "", "unknown", "unknown artist", "various artists", "неизвестный исполнитель", "неизвестный":
            return nil
        default: return name
        }
    }

    static func genre(_ raw: String) -> String? {
        let key = normalized(raw)
        switch key {
        case "", "unknown": return nil
        case "hip hop rap", "hip hop", "hiphop", "rap": return "hip hop"
        case "r b soul", "r b", "rnb": return "r b"
        default: return key
        }
    }

    static func normalized(_ raw: String) -> String {
        raw.folding(options: [.caseInsensitive, .diacriticInsensitive, .widthInsensitive], locale: locale)
            .replacingOccurrences(of: "'", with: "")
            .replacingOccurrences(of: "’", with: "")
            .components(separatedBy: CharacterSet.alphanumerics.inverted)
            .filter { !$0.isEmpty }
            .joined(separator: " ")
    }
}
