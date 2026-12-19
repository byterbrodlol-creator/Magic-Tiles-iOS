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

/// Positive and negative evidence are separate from source/eligibility logic.
struct WaveTasteVector: Sendable {
    struct Features: Codable, Equatable, Sendable {
        let artist: String?
        let genre: String?
        let mood: WaveMood?
        let releaseYear: Int?
        let subgenre: String?

        /// A missing provider tag is unknown, not a negative feature.
        init(artist: String? = nil, genre: String? = nil, mood: WaveMood? = nil,
             releaseYear: Int? = nil, subgenre: String? = nil) {
            self.artist = artist.map { String($0.prefix(250)) }
            self.genre = genre.map { String($0.prefix(120)) }
            self.mood = mood
            self.releaseYear = releaseYear
            self.subgenre = subgenre.map { String($0.prefix(120)) }
        }

        fileprivate var axes: [String: String] {
            var out: [String: String] = [:]
            if let artist, let key = WaveTasteFeatureKey.artist(String(artist.prefix(250))) { out["artist"] = key }
            if let genre, let key = WaveTasteFeatureKey.genre(String(genre.prefix(120))) { out["genre"] = key }
            if let subgenre, let key = WaveTasteFeatureKey.genre(String(subgenre.prefix(120))) { out["subgenre"] = key }
            if let mood, mood != .any { out["mood"] = mood.rawValue }
            if let year = releaseYear, (1800...2100).contains(year) { out["era"] = String(year / 10 * 10) }
            return out
        }

        fileprivate func resembles(_ other: Self) -> Bool {
            let mine = axes, theirs = other.axes
            return ["artist", "subgenre", "genre"].contains { name in
                mine[name].map { $0 == theirs[name] } ?? false
            }
        }
    }

    struct Seed: Codable, Equatable, Sendable {
        enum Signal: String, Codable, Equatable, Sendable {
            case qualifiedListen, like, dislike, completed, halfListened, replay, earlySkip, skipStreak
            case libraryAffinity, libraryFavorite

            var strength: Double {
                switch self {
                case .like: return 5
                case .dislike: return -5
                case .completed: return 3
                case .replay: return 4
                case .earlySkip: return -2
                case .skipStreak: return -3
                case .qualifiedListen, .halfListened: return 1
                case .libraryAffinity: return 0.30
                case .libraryFavorite: return 0.75
                }
            }

            var isExplicit: Bool { self == .like || self == .dislike }

            /// Call only for real playback. System-driven ends must use nil;
            /// seeking should not be included in listenedSeconds.
            static func playback(listenedSeconds: Double, duration: Double,
                                 explicitSkip: Bool = false, replayed: Bool = false) -> Self? {
                guard listenedSeconds.isFinite, listenedSeconds >= 0,
                      duration.isFinite, duration > 0 else { return nil }
                let fraction = min(1, listenedSeconds / duration)
                if fraction >= 0.9 { return replayed ? .replay : .completed }
                if fraction >= 0.5 { return replayed ? .replay : .halfListened }
                if explicitSkip, listenedSeconds >= min(1, duration * 0.1), fraction <= 0.1 { return .earlySkip }
                return nil
            }
        }

        let at: Date
        let features: Features
        let signal: Signal
    }

    struct Session: Sendable {
        struct Entry: Sendable {
            let key: String
            let exposure: UUID
            let seed: Seed
        }

        private static let maximumEntries = 24
        private static let halfLife: TimeInterval = 30 * 60
        private var entries: [Entry] = []

        mutating func reset() { entries.removeAll(keepingCapacity: true) }

        func taste(now: Date = Date()) -> WaveTasteVector {
            WaveTasteVector(seeds: entries.map(\.seed), now: now, halfLife: Self.halfLife)
        }

        mutating func append(_ seed: Seed, key: String, exposure: UUID) -> Seed? {
            guard seed.at.timeIntervalSinceReferenceDate.isFinite else { return nil }
            if entries.contains(where: { entry in
                entry.exposure == exposure && (!seed.signal.isExplicit || entry.seed.signal == seed.signal)
            }) { return nil }

            var resolved = seed
            if seed.signal == .earlySkip {
                // Three distinct early skips in the same sonic/artist area in a short session window.
                // This replaces the third skip's weight; it isn't a second signal.
                var distinct: Set<String> = [key]
                for entry in entries.reversed() where !entry.seed.signal.isExplicit {
                    let age = seed.at.timeIntervalSince(entry.seed.at)
                    guard (0...8 * 60).contains(age),
                          entry.seed.signal == .earlySkip || entry.seed.signal == .skipStreak,
                          entry.seed.features.resembles(seed.features) else { break }
                    distinct.insert(entry.key)
                    if distinct.count >= 3 {
                        resolved = Seed(at: seed.at, features: seed.features, signal: .skipStreak)
                        break
                    }
                }
            }
            if seed.signal.isExplicit {
                entries.removeAll { $0.exposure == exposure || ($0.key == key && $0.seed.signal.isExplicit) }
            }
            entries.append(Entry(key: key, exposure: exposure, seed: resolved))
            if entries.count > Self.maximumEntries { entries.removeFirst(entries.count - Self.maximumEntries) }
            return resolved
        }

        mutating func removeExplicit(_ key: String) {
            entries.removeAll { $0.key == key && $0.seed.signal.isExplicit }
        }
    }

    private static let halfLife: TimeInterval = 60 * 86_400
    private let positive: SparseVector
    private let negative: SparseVector
    private let evidence: [String: [String: Double]]
    private let domainMass: [String: Double]
    let effectiveSeedWeight: Double
    var isEmpty: Bool { effectiveSeedWeight == 0 }

    /// The palette remains stable and won't colour the screen by disliked moods.
    var paletteMoods: [WaveMood] {
        WaveMood.allCases.compactMap { mood -> (WaveMood, Double)? in
            guard mood != .any, let weight = evidence["mood"]?[mood.rawValue], weight > 0 else { return nil }
            return (mood, weight)
        }.sorted { lhs, rhs in
            lhs.1 == rhs.1 ? lhs.0.rawValue < rhs.0.rawValue : lhs.1 > rhs.1
        }.prefix(3).map(\.0)
    }

    init(seeds: [Seed], now: Date) {
        self.init(seeds: seeds, now: now, halfLife: Self.halfLife)
    }

    private init(seeds: [Seed], now: Date, halfLife: TimeInterval) {
        var total = 0.0
        var signed: [String: [String: Double]] = [:]
        var mass: [String: Double] = [:]
        for seed in seeds {
            let age = now.timeIntervalSince(seed.at)
            guard age.isFinite, age >= 0 else { continue }
            let influence = pow(0.5, age / halfLife) * seed.signal.strength
            let axes = seed.features.axes
            guard !axes.isEmpty, influence != 0, influence.isFinite else { continue }
            total += abs(influence)
            // More complete metadata shouldn't create a stronger vote.
            let weight = influence / Double(axes.count).squareRoot()
            for (name, value) in axes {
                signed[name, default: [:]][value, default: 0] += weight
                mass[name, default: 0] += abs(weight)
            }
        }
        effectiveSeedWeight = total
        evidence = signed
        domainMass = mass
        var liking: [String: Double] = [:], disliking: [String: Double] = [:]
        for (domain, dimensions) in signed {
            for (key, weight) in dimensions {
                if weight > 0 { liking[domain + ":" + key] = weight }
                if weight < 0 { disliking[domain + ":" + key] = -weight }
            }
        }
        positive = SparseVector(liking)
        negative = SparseVector(disliking)
    }

    /// Compatibility for old cosine call sites.
    func similarity(to features: Features) -> Double {
        let vector = SparseVector(Dictionary(uniqueKeysWithValues:
            features.axes.map { ($0.key + ":" + $0.value, 1.0) }))
        return max(0, positive.cosine(to: vector) - negative.cosine(to: vector))
    }

    /// Read only domains shared by the candidate and the profile. Absence of
    /// evidence returns nil; evidence in other dimensions cannot turn it negative.
    /// A prior of eight comparable units makes one or two weak events modest.
    func affinity(to features: Features) -> Double? {
        var numerator = 0.0, denominator = 0.0
        let axes = features.axes
        for domain in axes.keys.sorted() {
            guard let value = axes[domain], let domainStrength = domainMass[domain], domainStrength > 0 else { continue }
            let weight = domain == "artist" ? 1.4 : 1
            let support = evidence[domain]?[value] ?? 0
            let adjusted = support / (domainStrength + 8)
            numerator += weight * adjusted
            denominator += weight
        }
        guard denominator > 0 else { return nil }
        return max(0, min(1, 0.5 + 0.5 * numerator / denominator))
    }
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
