import Foundation

enum WaveRanking {
    private static let locale = Locale(identifier: "en_US_POSIX")
    private static let guestCredit = #"(?i)\s*[\(\[]\s*(?:feat(?:uring)?|ft)\.?\s+[^\)\]]*[\)\]]"#

    private struct Scored {
        let candidate: WaveCandidate
        let alias: String
        let artist: String
        let score: Int
    }

    static func identity(title: String, artist: String) -> String {
        makeIdentity(title: title, artistKey: artistKey(artist))
    }

    static func rank(_ candidates: [WaveCandidate], mood: WaveMood, known: Set<String>,
                     blocked: Set<String>, preferredArtists: [String],
                     preferredGenres: [String], limit: Int) -> [WaveCandidate] {
        guard limit > 0 else { return [] }
        let excluded = known.union(blocked)
        let artists = affinities(preferredArtists, transform: artistKey)
        let genres = affinities(preferredGenres, transform: genreKey)
        let scored: [Scored] = candidates.compactMap { candidate in
            guard candidate.backend.isPlayable,
                  !candidate.id.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
                  !candidate.title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
                  !excluded.contains(candidate.id),
                  mood == .any || candidate.mood == mood else { return nil }

            let artist = artistKey(candidate.artist)
            let alias = makeIdentity(title: candidate.title, artistKey: artist)
            guard alias.isEmpty || !excluded.contains(alias) else { return nil }
            let genre = candidate.genre.map(genreKey) ?? ""
            let score = 55 * (artists[artist] ?? 0) + 45 * (genres[genre] ?? 0)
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

    private static func artistKey(_ value: String) -> String {
        let key = normalized(value)
        let words = key.split(separator: " ")
        let creditMarkers: Set<Substring> = ["feat", "ft", "featuring"]
        let suffix = words.indices.dropFirst().first { creditMarkers.contains(words[$0]) }
        let primary = suffix.map { words[..<$0].joined(separator: " ") } ?? key
        switch primary {
        case "unknown", "unknown artist", "various artists", "неизвестный исполнитель", "неизвестный": return ""
        default: return primary
        }
    }

    private static func genreKey(_ value: String) -> String {
        let key = normalized(value)
        switch key {
        case "hip hop rap", "hip hop", "hiphop", "rap": return "hip hop"
        case "r b soul", "r b", "rnb": return "r b"
        default: return key
        }
    }

    private static func normalized(_ value: String) -> String {
        value.folding(options: [.caseInsensitive, .diacriticInsensitive, .widthInsensitive], locale: locale)
            .replacingOccurrences(of: "'", with: "")
            .replacingOccurrences(of: "’", with: "")
            .components(separatedBy: CharacterSet.alphanumerics.inverted)
            .filter { !$0.isEmpty }
            .joined(separator: " ")
    }
}
