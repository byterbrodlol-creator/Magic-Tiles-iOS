import Foundation

/// Turns public recording metadata into *queries*, never a local file or an
/// audio URL. Telegram remains required to resolve and supply every track.
enum WaveMusicBrainzMetadata {
    // Cold start only, not treated as preferences or written to profile.
    static let starterArtists = ["Daft Punk", "Sade", "Fleetwood Mac", "Nina Simone",
                                 "Kendrick Lamar", "The Beatles", "Massive Attack", "Björk",
                                 "The Cure", "Marvin Gaye", "Radiohead", "Stevie Wonder"]

    static func searchTags(for mood: WaveMood) -> [String] {
        switch mood {
        case .any: return []
        case .calm: return ["calm", "relaxing", "peaceful", "soothing"]
        case .energy: return ["energetic", "high energy", "high-energy"]
        case .joy: return ["happy", "joyful", "cheerful"]
        case .sad: return ["sad", "melancholic", "sorrowful"]
        }
    }

    static func mood(for tags: [String]) -> WaveMood? {
        // Only positive, literal recording tags from the catalogue. An artist
        // tag, genre, BPM or album title is not evidence of recording mood.
        let moods = Set(tags.compactMap { tag -> WaveMood? in
            let label = normalized(tag)
            return [WaveMood.calm, .energy, .joy, .sad].first { searchTags(for: $0).contains(label) }
        })
        return moods.count == 1 ? moods.first : nil
    }

    /// Keep a small, deliberately recognized list of recording tags that are
    /// genres rather than arbitrary free-form community labels.
    private static let genres: Set<String> = [
        "pop", "rock", "electronic", "hip hop", "jazz", "classical", "blues",
        "folk", "country", "soul", "r&b", "metal", "reggae", "punk", "funk",
        "dance", "gospel", "latin", "disco"
    ]

    private static let subgenres: Set<String> = [
        "alternative rock", "indie rock", "dream pop", "shoegaze", "post rock", "post-rock",
        "progressive rock", "psychedelic rock", "post punk", "post-punk", "new wave", "synthpop",
        "deep house", "techno", "ambient techno", "drum and bass", "liquid funk", "trip hop", "trip-hop",
        "boom bap", "alternative hip hop", "cloud rap", "jazz rap", "lo-fi hip hop", "lo fi hip hop",
        "neo soul", "neo-soul", "contemporary r&b", "bebop", "modal jazz", "cool jazz",
        "black metal", "death metal", "doom metal", "progressive metal", "symphonic metal",
        "folk rock", "indie folk", "americana", "bluegrass", "dancehall", "dub", "ska"
    ]

    private static func normalized(_ raw: String) -> String {
        raw.trimmingCharacters(in: .whitespacesAndNewlines)
            .folding(options: [.caseInsensitive, .diacriticInsensitive, .widthInsensitive],
                     locale: Locale(identifier: "en_US_POSIX")).lowercased()
    }

    static func compatibleDuration(_ expected: Double, _ measured: Double) -> Bool {
        guard expected.isFinite, measured.isFinite else { return false }
        guard expected > 0, measured > 0 else { return true }
        return abs(expected - measured) <= 12
    }

    static func shortlisted(telegram: [WaveTelegramSuggestion], recordings: [MusicBrainzRecording],
                            preferredArtist: String, mood selectedMood: WaveMood) -> [WaveCandidate] {
        let eligible = recordings.prefix(24).compactMap { row -> (WaveCandidate, MusicBrainzRecording)? in
            guard let base = WaveCatalog.suggestion(title: row.title, artist: row.artist,
                                                    duration: row.duration, preferredArtist: preferredArtist) else { return nil }
            return (base, row)
        }
        let byKey = Dictionary(grouping: eligible, by: { $0.0.id })
        var seen = Set<String>()
        var items: [WaveCandidate] = []

        func verifiedMetadata(_ base: WaveCandidate) -> MusicBrainzRecording? {
            guard let matching = byKey[base.id] else { return nil }
            let valid = matching.map(\.1).filter { compatibleDuration(base.duration, $0.duration ?? 0) }
            // Do not collapse different MB recordings with identical names
            // and lengths (multiple takes/releases). An exact TG option still
            // works in Any Mood but is unannotated in this case.
            guard Set(valid.map(\.id)).count == 1 else { return nil }
            return valid.first
        }

        func add(_ base: WaveCandidate, metadata: MusicBrainzRecording?) {
            let inferred = metadata.flatMap { mood(for: $0.tags) }
            guard selectedMood == .any || inferred == selectedMood else { return }
            guard seen.insert(base.id).inserted else { return }
            let tags = metadata?.tags.map(normalized) ?? []
            let genre = metadata?.genre.flatMap(WaveTasteFeatureKey.genre)
                ?? tags.first { genres.contains($0) }
            let subgenre = tags.first { subgenres.contains($0) && $0 != genre }
            items.append(.init(id: base.id, title: base.title, artist: base.artist, genre: genre,
                               mood: inferred, duration: base.duration > 0 ? base.duration : metadata?.duration ?? 0,
                               releaseYear: metadata?.releaseYear, subgenre: subgenre, album: metadata?.album,
                               musicBrainzRecordingID: metadata?.id, musicBrainzArtistID: metadata?.artistID,
                               backend: .telegramQuery, canSave: false))
        }

        for row in telegram.prefix(24) {
            guard let base = WaveCatalog.suggestion(title: row.title, artist: row.artist,
                                                    duration: row.duration, preferredArtist: preferredArtist) else { continue }
            add(base, metadata: verifiedMetadata(base))
        }
        for (base, _) in eligible {
            guard let metadata = verifiedMetadata(base) else { continue }
            add(base, metadata: metadata)
        }
        return Array(items.prefix(24))
    }

    static func attach(to resolved: WaveCandidate, query: WaveCandidate) -> WaveCandidate? {
        guard case .telegram = resolved.backend, WaveCatalog.matches(query, resolved),
              compatibleDuration(query.duration, resolved.duration) else { return nil }
        return .init(id: resolved.id, title: resolved.title, artist: resolved.artist, genre: query.genre,
                     mood: query.mood, artwork: resolved.artwork,
                     duration: resolved.duration > 0 ? resolved.duration : query.duration,
                     releaseYear: query.releaseYear, subgenre: query.subgenre, album: query.album,
                     musicBrainzRecordingID: query.musicBrainzRecordingID, musicBrainzArtistID: query.musicBrainzArtistID,
                     backend: resolved.backend, canSave: resolved.canSave)
    }
}
