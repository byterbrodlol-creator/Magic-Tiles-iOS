import Foundation

/// Local recommendation policy. This type has no network client; only
/// WaveTelegram may look up or resolve a recording.
enum WaveCatalog {
    static let minimumDuration: Double = 30
    static let maximumDuration: Double = 480
    static let maximumArtistLookups = 3
    static let maximumRequestsPerFill = 5

    static func fitsDuration(_ seconds: Double) -> Bool {
        seconds.isFinite && (minimumDuration...maximumDuration).contains(seconds)
    }

    /// The caller orders known artists by preference, never copies a library
    /// song into the candidate pool. Rotate subsets on explicit retry.
    static func artistSeeds(_ input: [String], startAt: Int = 0) -> [String] {
        var seen = Set<String>()
        let unique = input.compactMap { raw -> String? in
            guard let text = queryField(raw), let key = WaveTasteFeatureKey.artist(text),
                  seen.insert(key).inserted else { return nil }
            return text
        }
        guard !unique.isEmpty else { return [] }
        let start = max(0, startAt) % unique.count
        return Array((Array(unique[start...]) + Array(unique[..<start])).prefix(maximumArtistLookups))
    }

    /// Duration in a shortlist is optional, but known outliers must not even
    /// trigger a bot message. A resolved audio file has no such exemption.
    static func suggestion(title: String, artist: String, duration: Double?,
                           preferredArtist: String) -> WaveCandidate? {
        guard let title = queryField(title), let artist = queryField(artist),
              let artistKey = WaveTasteFeatureKey.artist(artist),
              artistKey == WaveTasteFeatureKey.artist(preferredArtist),
              duration.map(fitsDuration) ?? true else { return nil }
        let id = WaveRanking.identity(title: title, artist: artist)
        guard !id.isEmpty else { return nil }
        return WaveCandidate(id: "telegram-query:" + id, title: title, artist: artist,
                             duration: duration ?? 0, backend: .telegramQuery, canSave: false)
    }

    static func matches(_ requested: WaveCandidate, _ received: WaveCandidate) -> Bool {
        let wanted = WaveRanking.identity(title: requested.title, artist: requested.artist)
        return !wanted.isEmpty && wanted == WaveRanking.identity(title: received.title, artist: received.artist)
    }

    private static func queryField(_ raw: String) -> String? {
        let text = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty, text.utf8.count <= 200, text.first != "/",
              text.unicodeScalars.allSatisfy({ !CharacterSet.controlCharacters.contains($0) }),
              text.contains(where: { $0.isLetter || $0.isNumber }) else { return nil }
        return text
    }
}
