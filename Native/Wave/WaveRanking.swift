import Foundation

enum WaveRanking {
    private static let bracketGuest = try? NSRegularExpression(pattern: #"(?i)\s*[\(\[]\s*(?:feat(?:uring)?|ft)\.?\s+[^\)\]]*[\)\]]"#)
    private static let tailGuest = try? NSRegularExpression(pattern: #"(?i)\s+(?:feat(?:uring)?|ft)\.?\s+.*?(?=\s*[\(\[]|\s+[-–—]\s+|$)"#)
    private static let versionTail = try? NSRegularExpression(pattern: #"(?i)\s*(?:[\(\[][^\)\]]*\b(?:remix|cover|live|edit|version|acoustic|demo|remaster(?:ed)?)\b[^\)\]]*[\)\]]|\s+[-–—]\s+[^\(\[]*\b(?:remix|cover|live|edit|version|acoustic|demo|remaster(?:ed)?)\b[^\(\[]*)\s*$"#)

    struct RecentTrack: Sendable {
        var artist: String
        var genre: String? = nil
        var mood: WaveMood? = nil
        var title: String? = nil
        var album: String? = nil
        var musicBrainzArtistID: String? = nil
    }

    struct Factors: Equatable, Sendable {
        let longTerm: Double
        let musicalSimilarity: Double
        let session: Double
        let novelty: Double
        fileprivate var values: [Double] { [longTerm, musicalSimilarity, session, novelty] }
    }

    struct Adaptation: Codable, Equatable, Sendable {
        private static let base = [0.40, 0.25, 0.20, 0.15]
        private var samples = 0
        private var alignment = [0.0, 0, 0, 0]

        mutating func observe(_ reward: Double, factors: Factors) {
            let values = factors.values
            guard reward.isFinite, (-1...1).contains(reward), values.allSatisfy({ (0...1).contains($0) }) else { return }
            if alignment.count != 4 { alignment = [0, 0, 0, 0] }
            samples = min(999, max(0, samples)) + 1
            for i in values.indices {
                let old = alignment[i].isFinite ? max(-1, min(1, alignment[i])) : 0
                alignment[i] = old * 0.94 + 0.06 * (2 * values[i] - 1) * reward
            }
        }

        var weights: [Double] {
            guard samples >= 12, alignment.count == 4, alignment.allSatisfy(\.isFinite) else { return Self.base }
            let confidence = min(1, Double(min(1000, samples) - 11) / 40)
            let raw = zip(Self.base, alignment).map { pair in pair.0 * (1 + 0.18 * confidence * min(1, max(-1, pair.1))) }
            let total = raw.reduce(0, +)
            return raw.map { $0 / total }
        }
    }

    struct Context: Sendable {
        var sessionTaste: WaveTasteVector? = nil
        /// Played or committed entries, oldest to newest; only a bounded suffix is used.
        var recent: [RecentTrack] = []
        var adaptive: Adaptation = .init()
        /// Optional local, normalized audio similarity by candidate ID. Missing is neutral.
        var acousticSimilarity: [String: Double] = [:]
        var adjustments: [String: Double] = [:]
    }

    private struct Scored {
        let candidate: WaveCandidate
        let alias: String
        let source: String?
        let catalogue: String?
        let artist: String
        let genre: String
        let album: String
        let family: String
        let score: Double
    }
    private struct Mark {
        let artist: String
        let genre: String
        let mood: WaveMood?
        let album: String
        let family: String
    }

    struct LibraryLabel: Sendable { let title: String; let artist: String }

    /// Build the potentially large index off the UI executor. Pure data only.
    static func libraryKeys(_ labels: [LibraryLabel]) async -> Set<String>? {
        guard !Task.isCancelled else { return nil }
        let worker = Task.detached(priority: .utility) { () -> Set<String>? in
            var keys = Set<String>()
            keys.reserveCapacity(labels.count)
            for (index, label) in labels.enumerated() {
                if index.isMultiple(of: 64), Task.isCancelled { return nil }
                let id = identity(title: label.title, artist: label.artist)
                if !id.isEmpty { keys.insert(id) }
            }
            return Task.isCancelled ? nil : keys
        }
        let keys = await withTaskCancellationHandler(operation: { await worker.value }, onCancel: { worker.cancel() })
        return Task.isCancelled ? nil : keys
    }

    static func identity(title: String, artist: String) -> String {
        makeIdentity(title: stripping(tailGuest, from: stripping(bracketGuest, from: title)), artistKey: artistKey(artist))
    }

    static func legacyIdentity(title: String, artist: String) -> String {
        makeIdentity(title: stripping(bracketGuest, from: title), artistKey: artistKey(artist))
    }

    static func sourceIdentity(_ candidate: WaveCandidate) -> String? {
        guard case .telegram(let item) = candidate.backend, let value = item.remoteUniqueID, !value.isEmpty else { return nil }
        return "telegram-file:" + value
    }

    static func catalogueIdentity(_ candidate: WaveCandidate) -> String? {
        candidate.musicBrainzRecordingID.flatMap { UUID(uuidString: $0) }
            .map { "musicbrainz-recording:" + $0.uuidString.lowercased() }
    }

    private static func artistIdentity(_ raw: String, mbid: String?) -> String {
        if let mbid, let id = UUID(uuidString: mbid) { return "musicbrainz-artist:" + id.uuidString.lowercased() }
        return artistKey(raw)
    }

    static func factors(for candidate: WaveCandidate, preferredArtists: [String], preferredGenres: [String],
                        taste: WaveTasteVector?, context: Context) -> Factors {
        factors(candidate, artist: artistKey(candidate.artist), genre: candidate.genre.map(genreKey) ?? "",
                artists: affinities(preferredArtists, transform: artistKey), genres: affinities(preferredGenres, transform: genreKey),
                taste: taste, context: context)
    }

    static func rank(_ candidates: [WaveCandidate], mood: WaveMood, known: Set<String>,
                     blocked: Set<String>, preferredArtists: [String], preferredGenres: [String],
                     limit: Int, taste: WaveTasteVector? = nil, context: Context = .init()) -> [WaveCandidate] {
        guard limit > 0 else { return [] }
        var excluded = known.union(blocked)
        for legacy in known.union(blocked) where legacy.hasPrefix("meta:") && (legacy.contains(" ft ") || legacy.contains(" feat ") || legacy.contains(" featuring ")) {
            let pair = legacy.dropFirst(5).split(separator: "|", maxSplits: 1)
            if pair.count == 2 { excluded.insert(identity(title: String(pair[1]), artist: String(pair[0]))) }
        }
        let artists = affinities(preferredArtists, transform: artistKey)
        let genres = affinities(preferredGenres, transform: genreKey)
        let weights = context.adaptive.weights
        let scored: [Scored] = candidates.compactMap { candidate in
            guard (candidate.duration == 0 || WaveCatalog.fitsDuration(candidate.duration)),
                  !candidate.id.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
                  !candidate.title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
                  !excluded.contains(candidate.id), mood == .any || candidate.mood == mood else { return nil }
            let artist = artistKey(candidate.artist)
            let genre = candidate.genre.map(genreKey) ?? ""
            let alias = identity(title: candidate.title, artist: candidate.artist)
            let legacy = legacyIdentity(title: candidate.title, artist: candidate.artist)
            let source = sourceIdentity(candidate), catalogue = catalogueIdentity(candidate)
            guard alias.isEmpty || !excluded.contains(alias), legacy.isEmpty || !excluded.contains(legacy),
                  source.map({ !excluded.contains($0) }) ?? true,
                  catalogue.map({ !excluded.contains($0) }) ?? true else { return nil }
            let evidence = factors(candidate, artist: artist, genre: genre, artists: artists, genres: genres, taste: taste, context: context)
            let score = zip(weights, evidence.values).reduce(0.0) { $0 + $1.0 * $1.1 }
            let artistID = artistIdentity(candidate.artist, mbid: candidate.musicBrainzArtistID)
            let album = candidate.album.map(WaveTasteFeatureKey.normalized) ?? ""
            return Scored(candidate: candidate, alias: alias, source: source, catalogue: catalogue,
                          artist: artistID, genre: genre, album: album,
                          family: family(candidate.title, artist: artistID), score: score + (context.adjustments[candidate.id] ?? 0))
        }.sorted { lhs, rhs in
            if lhs.score != rhs.score { return lhs.score > rhs.score }
            if lhs.alias != rhs.alias { return lhs.alias < rhs.alias }
            return lhs.candidate.id < rhs.candidate.id
        }
        var ids = Set<String>(), aliases = Set<String>(), sources = Set<String>(), catalogueIDs = Set<String>()
        let unique = scored.filter { row in
            guard !ids.contains(row.candidate.id), row.alias.isEmpty || !aliases.contains(row.alias),
                  row.source.map({ !sources.contains($0) }) ?? true,
                  row.catalogue.map({ !catalogueIDs.contains($0) }) ?? true else { return false }
            ids.insert(row.candidate.id)
            if !row.alias.isEmpty { aliases.insert(row.alias) }
            if let source = row.source { sources.insert(source) }
            if let catalogue = row.catalogue { catalogueIDs.insert(catalogue) }
            return true
        }
        // Only the playlist horizon uses pairwise work; large lists keep base order afterwards.
        let count = min(limit, unique.count), horizon = min(32, count)
        var history = context.recent.suffix(4).map { row -> Mark in
            let artist = artistIdentity(row.artist, mbid: row.musicBrainzArtistID)
            return Mark(artist: artist, genre: row.genre.map(genreKey) ?? "", mood: row.mood,
                        album: row.album.map(WaveTasteFeatureKey.normalized) ?? "", family: row.title.map { family($0, artist: artist) } ?? "")
        }
        var chosen = Set<Int>()
        var output: [WaveCandidate] = []
        output.reserveCapacity(count)
        for _ in 0..<horizon {
            var best = -Double.infinity, winner: Int?
            for i in unique.indices where !chosen.contains(i) {
                let row = unique[i]
                let adjusted = row.score - redundancy(row, after: history)
                if adjusted > best { best = adjusted; winner = i }
            }
            guard let index = winner else { break }
            chosen.insert(index)
            let row = unique[index]
            output.append(row.candidate)
            history.append(Mark(artist: row.artist, genre: row.genre, mood: row.candidate.mood, album: row.album, family: row.family))
            if history.count > 4 { history.removeFirst() }
        }
        if count > output.count {
            output.append(contentsOf: unique.indices.lazy.filter { !chosen.contains($0) }.prefix(count - output.count).map { unique[$0].candidate })
        }
        return output
    }

    private static func factors(_ candidate: WaveCandidate, artist: String, genre: String,
                                artists: [String: Double], genres: [String: Double],
                                taste: WaveTasteVector?, context: Context) -> Factors {
        let artistValue = artists[artist], genreValue = genres[genre]
        let legacy = 0.5 + 0.30 * (artistValue ?? 0) + 0.20 * (genreValue ?? 0)
        let permanent = taste?.affinity(to: candidate.tasteFeatures) ?? legacy
        let metadata = 0.5 + 0.26 * (genreValue ?? 0) + 0.12 * (artistValue ?? 0)
        let acoustic = context.acousticSimilarity[candidate.id].flatMap { (0...1).contains($0) ? $0 : nil }
        let sound = acoustic.map { 0.75 * $0 + 0.25 * metadata } ?? metadata
        let session = context.sessionTaste?.affinity(to: candidate.tasteFeatures) ?? 0.5
        let hasEvidence = !artists.isEmpty || !genres.isEmpty
        let novelty = artist.isEmpty || !hasEvidence ? 0.5 : artistValue != nil ? 0.57 : genreValue != nil ? 0.78 : 0.65
        return Factors(longTerm: unit(permanent), musicalSimilarity: unit(sound), session: unit(session), novelty: novelty)
    }

    private static func redundancy(_ row: Scored, after history: [Mark]) -> Double {
        var cost = 0.0
        for (distance, prior) in history.reversed().enumerated() {
            if !row.artist.isEmpty && row.artist == prior.artist { cost += distance == 0 ? 0.28 : 0.12 / Double(distance) }
            if !row.family.isEmpty && row.family == prior.family { cost += distance == 0 ? 0.42 : 0.16 }
            if distance == 0 {
                if !row.album.isEmpty && row.album == prior.album && row.artist == prior.artist { cost += 0.06 }
                if !row.genre.isEmpty && row.genre == prior.genre && row.artist == prior.artist { cost += 0.07 }
                if let before = prior.mood, let next = row.candidate.mood,
                   (before == .calm && next == .energy) || (before == .energy && next == .calm) { cost += 0.10 }
            }
        }
        return cost
    }

    private static func makeIdentity(title: String, artistKey: String) -> String {
        let titleKey = WaveTasteFeatureKey.normalized(title)
        guard !artistKey.isEmpty, !titleKey.isEmpty else { return "" }
        return "meta:\(artistKey)|\(titleKey)"
    }
    private static func family(_ title: String, artist: String) -> String {
        let base = stripping(versionTail, from: stripping(tailGuest, from: stripping(bracketGuest, from: title)))
        return makeIdentity(title: base, artistKey: artist)
    }
    private static func stripping(_ regex: NSRegularExpression?, from raw: String) -> String {
        guard let regex else { return raw }
        return regex.stringByReplacingMatches(in: raw, range: NSRange(raw.startIndex..<raw.endIndex, in: raw), withTemplate: "")
    }
    private static func affinities(_ values: [String], transform: (String) -> String) -> [String: Double] {
        var result: [String: Double] = [:]
        for value in values.prefix(128) {
            let key = transform(value)
            if !key.isEmpty && result[key] == nil { result[key] = max(0.35, 1 - 0.065 * Double(result.count)) }
        }
        return result
    }
    private static func unit(_ value: Double) -> Double { value.isFinite ? min(1, max(0, value)) : 0.5 }
    private static func artistKey(_ value: String) -> String { WaveTasteFeatureKey.artist(value) ?? "" }
    private static func genreKey(_ value: String) -> String { WaveTasteFeatureKey.genre(value) ?? "" }
}
