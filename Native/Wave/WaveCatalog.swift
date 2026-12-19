import Foundation

/// Local recommendation policy. This type has no network client; only
/// WaveTelegram may look up or resolve a recording.
enum WaveCatalog {
    static let minimumDuration: Double = 30
    static let maximumDuration: Double = 480
    static let maximumArtistLookups = 3
    static let maximumRequestsPerFill = 5

    /// A mobile path is normally marked expensive. Allow it explicitly,
    /// but respect Low Data Mode and non-cellular metered connections.
    static func permitsNetwork(online: Bool, constrained: Bool, expensive: Bool, cellular: Bool) -> Bool {
        online && !constrained && (!expensive || cellular)
    }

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

    // A small editorial bootstrap, not a live similarity service. Names
    // are seed queries only and are never treated as saved preferences.
    private static let neighborhoods: [[String]] = [
        ["Ricky Montgomery", "Cavetown", "mxmtoon", "Conan Gray", "The Happy Fits", "The Backseat Lovers", "Wallows", "boy pablo"],
        ["Taylor Swift", "Gracie Abrams", "Lorde", "Maisie Peters", "Olivia Rodrigo", "Phoebe Bridgers"],
        ["Billie Eilish", "Lana Del Rey", "Lorde", "BANKS", "Aurora", "FKA twigs"],
        ["Radiohead", "Portishead", "Massive Attack", "The Smile", "Björk", "PJ Harvey"],
        ["Daft Punk", "Justice", "Kavinsky", "Breakbot", "Parcels", "Phoenix"],
        ["Sade", "Erykah Badu", "D'Angelo", "Maxwell", "Cleo Sol", "Solange"],
        ["Kendrick Lamar", "J. Cole", "Little Simz", "Vince Staples", "Denzel Curry", "JID"],
        ["Fleetwood Mac", "Joni Mitchell", "Carole King", "Haim", "Heart", "Stevie Nicks"],
        ["The Cure", "The Smiths", "New Order", "Siouxsie and the Banshees", "Echo & the Bunnymen"]
    ]

    static func adjacentArtists(to anchors: [String]) -> [String] {
        let keys = Set(anchors.compactMap(WaveTasteFeatureKey.artist))
        return neighborhoods.filter { group in
            group.contains { WaveTasteFeatureKey.artist($0).map(keys.contains) ?? false }
        }.flatMap { $0 }.filter { name in
            WaveTasteFeatureKey.artist(name).map { !keys.contains($0) } ?? false
        }
    }

    /// Keep a familiar anchor when evidence is sparse, but use the remaining
    /// existing query slots to discover other artists. When there's no known
    /// musical neighbor, the public starter list is an exploration fallback.
    static func discoverySeeds(_ anchors: [String], related: [String] = [],
                               fallback: [String], startAt: Int) -> [String] {
        // The persisted cursor advances by the number of lookups. Rotate
        // narrow neighbor lists by batch, not by their common stride of three.
        let batch = max(0, startAt) / maximumArtistLookups
        let known = artistSeeds(anchors, startAt: batch)
        guard !known.isEmpty else { return artistSeeds(fallback, startAt: startAt) }
        let familiar = Array(known.prefix(maximumArtistLookups - 1))
        let allKnownKeys = Set(anchors.compactMap(WaveTasteFeatureKey.artist))
        let relatedNames = related + adjacentArtists(to: familiar)
        let neighbors = artistSeeds(relatedNames.filter { name in
            WaveTasteFeatureKey.artist(name).map { !allKnownKeys.contains($0) } ?? false
        }, startAt: batch)
        let starters = artistSeeds(fallback.filter { name in
            WaveTasteFeatureKey.artist(name).map { !allKnownKeys.contains($0) } ?? false
        }, startAt: startAt)
        let unfamiliar = artistSeeds(neighbors + starters)
        let result = familiar + unfamiliar
        // If a catalogue has no unused artists at all, don't exceed the
        // familiar cap merely to make the queue look full.
        return Array(result.prefix(maximumArtistLookups))
    }

    /// The upcoming queue must contain distinct artists, and the next song
    /// cannot repeat the last committed/current artist. Check at admission,
    /// not just ranking: a narrow candidate pool cannot defeat the policy.
    static func permitsArtist(_ artist: String, active: String?, upcoming: [String]) -> Bool {
        guard let key = WaveTasteFeatureKey.artist(artist) else { return false }
        let queued = Set(upcoming.compactMap(WaveTasteFeatureKey.artist))
        return !queued.contains(key)
            && (upcoming.isEmpty ? active.flatMap(WaveTasteFeatureKey.artist) != key : true)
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
