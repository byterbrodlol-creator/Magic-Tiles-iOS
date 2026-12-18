import Foundation

enum WaveRanking {
    private static let guestCredit = #"(?i)\s*[\(\[]\s*(?:feat(?:uring)?|ft)\.?\s+[^\)\]]*[\)\]]"#

    private struct Scored {
        let candidate: WaveCandidate
        let alias: String
        let artist: String
        let score: Double
    }

    static func identity(title: String, artist: String) -> String {
        makeIdentity(title: title, artistKey: artistKey(artist))
    }

    static func rank(_ candidates: [WaveCandidate], mood: WaveMood, known: Set<String>,
                     blocked: Set<String>, preferredArtists: [String],
                     preferredGenres: [String], limit: Int, taste: WaveTasteVector? = nil) -> [WaveCandidate] {
        guard limit > 0 else { return [] }
        let excluded = known.union(blocked)
        let artists = affinities(preferredArtists, transform: artistKey)
        let genres = affinities(preferredGenres, transform: genreKey)
        let scored: [Scored] = candidates.compactMap { candidate in
            guard (candidate.duration == 0 || WaveCatalog.fitsDuration(candidate.duration)),
                  !candidate.id.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
                  !candidate.title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
                  !excluded.contains(candidate.id),
                  mood == .any || candidate.mood == mood else { return nil }

            let artist = artistKey(candidate.artist)
            let alias = makeIdentity(title: candidate.title, artistKey: artist)
            guard alias.isEmpty || !excluded.contains(alias) else { return nil }
            let genre = candidate.genre.map(genreKey) ?? ""
            let coldStart = Double((artists[artist] ?? 0) + (genres[genre] ?? 0)) / 2_000
            let score: Double
            if let taste, !taste.isEmpty {
                // Very old evidence approaches a neutral score, not a timeless list of favourites.
                score = min(1, taste.effectiveSeedWeight / 3) * taste.similarity(to: candidate.tasteFeatures)
            } else {
                score = coldStart
            }
            return Scored(candidate: candidate, alias: alias, artist: artist, score: score)
        }

        let sorted = scored.sorted { lhs, rhs in
            if lhs.score != rhs.score { return lhs.score > rhs.score }
            if lhs.alias != rhs.alias { return lhs.alias < rhs.alias }
            return lhs.candidate.id < rhs.candidate.id
        }
        var seenIDs = Set<String>()
        var seenAliases = Set<String>()
        var remaining = sorted.filter { row in
            guard !seenIDs.contains(row.candidate.id),
                  row.alias.isEmpty || !seenAliases.contains(row.alias) else { return false }
            seenIDs.insert(row.candidate.id)
            if !row.alias.isEmpty { seenAliases.insert(row.alias) }
            return true
        }
        var output: [WaveCandidate] = []
        var recentArtists: [String] = []
        output.reserveCapacity(min(limit, remaining.count))
        while output.count < limit, !remaining.isEmpty {
            let index = remaining.firstIndex { row in
                row.artist.isEmpty || !recentArtists.contains(row.artist)
            } ?? 0
            let row = remaining.remove(at: index)
            output.append(row.candidate)
            if !row.artist.isEmpty { recentArtists.append(row.artist) }
            if recentArtists.count > 2 { recentArtists.removeFirst() }
        }
        return output
    }

    private static func makeIdentity(title: String, artistKey: String) -> String {
        let titleKey = normalized(title.replacingOccurrences(
            of: guestCredit, with: "", options: .regularExpression))
        guard !artistKey.isEmpty, !titleKey.isEmpty else { return "" }
        return "meta:\(artistKey)|\(titleKey)"
    }

    private static func affinities(_ values: [String], transform: (String) -> String) -> [String: Int] {
        var result: [String: Int] = [:]
        for value in values {
            let key = transform(value)
            guard !key.isEmpty, result[key] == nil else { continue }
            result[key] = max(350, 1_000 - result.count * 65)
        }
        return result
    }

    private static func artistKey(_ value: String) -> String { WaveTasteFeatureKey.artist(value) ?? "" }
    private static func genreKey(_ value: String) -> String { WaveTasteFeatureKey.genre(value) ?? "" }
    private static func normalized(_ value: String) -> String { WaveTasteFeatureKey.normalized(value) }
}
