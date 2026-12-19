import Foundation

/// Turns public recording metadata into *queries*, never a local file or an
/// audio URL. Telegram remains required to resolve and supply every track.
enum WaveMusicBrainzMetadata {
    // Cold start only, not treated as preferences or written to profile.
    static let starterArtists = ["Daft Punk", "Sade", "Fleetwood Mac", "Nina Simone",
                                 "Kendrick Lamar", "The Beatles", "Massive Attack", "Björk",
                                 "The Cure", "Marvin Gaye", "Radiohead", "Stevie Wonder"]

    /// Editorial seeds for exact recordings, not a mood guessed from an
    /// artist or genre. Optional MusicBrainz lookups can add more candidates.
    /// No seed carries a URL: every recording still requires Telegram.
    static func curatedMoodCandidates(for mood: WaveMood, startAt: Int,
                                      limit: Int = 8) -> [WaveCandidate] {
        let recordings: [(String, String, String)]
        switch mood {
        case .any: return []
        case .calm:
            recordings = [
                ("Sunset Lover", "Petit Biscuit", "electronic"),
                ("By Your Side", "Sade", "soul"),
                ("Holocene", "Bon Iver", "folk"),
                ("Come Away with Me", "Norah Jones", "jazz"),
                ("Clair de lune", "Claude Debussy", "classical"),
                ("A Walk", "Tycho", "electronic"),
                ("Cherry Wine", "Hozier", "folk"),
                ("Avril 14th", "Aphex Twin", "electronic"),
                ("River Flows in You", "Yiruma", "classical"),
                ("Pink Moon", "Nick Drake", "folk"),
                ("The Girl from Ipanema", "Stan Getz", "jazz"),
                ("Gymnopédie No. 1", "Erik Satie", "classical")
            ]
        case .energy:
            recordings = [
                ("Don't Stop Me Now", "Queen", "rock"),
                ("Titanium", "David Guetta", "electronic"),
                ("Harder, Better, Faster, Stronger", "Daft Punk", "electronic"),
                ("Misery Business", "Paramore", "rock"),
                ("Eye of the Tiger", "Survivor", "rock"),
                ("Levels", "Avicii", "electronic"),
                ("Uprising", "Muse", "rock"),
                ("Till I Collapse", "Eminem", "hip hop"),
                ("Stronger", "Kanye West", "hip hop"),
                ("Song 2", "Blur", "rock"),
                ("Firestarter", "The Prodigy", "electronic"),
                ("Can't Hold Us", "Macklemore & Ryan Lewis", "hip hop")
            ]
        case .joy:
            recordings = [
                ("September", "Earth, Wind & Fire", "funk"),
                ("Walking on Sunshine", "Katrina and the Waves", "pop"),
                ("Lovely Day", "Bill Withers", "soul"),
                ("Happy", "Pharrell Williams", "pop"),
                ("Dancing Queen", "ABBA", "pop"),
                ("I Got You (I Feel Good)", "James Brown", "funk"),
                ("Three Little Birds", "Bob Marley & The Wailers", "reggae"),
                ("You Make My Dreams", "Daryl Hall & John Oates", "pop"),
                ("Ain't No Mountain High Enough", "Marvin Gaye & Tammi Terrell", "soul"),
                ("Good as Hell", "Lizzo", "pop"),
                ("Mr. Blue Sky", "Electric Light Orchestra", "rock"),
                ("Signed, Sealed, Delivered (I'm Yours)", "Stevie Wonder", "soul")
            ]
        case .sad:
            recordings = [
                ("Someone Like You", "Adele", "pop"),
                ("How to Disappear Completely", "Radiohead", "rock"),
                ("The Night We Met", "Lord Huron", "folk"),
                ("Liability", "Lorde", "pop"),
                ("Hurt", "Johnny Cash", "country"),
                ("Skinny Love", "Bon Iver", "folk"),
                ("Nothing Compares 2 U", "Sinéad O'Connor", "pop"),
                ("Everybody Hurts", "R.E.M.", "rock"),
                ("Love Is a Losing Game", "Amy Winehouse", "soul"),
                ("Tears in Heaven", "Eric Clapton", "rock"),
                ("Mad World", "Gary Jules", "pop"),
                ("Jealous", "Labrinth", "pop")
            ]
        }
        let start = max(0, startAt) % recordings.count
        let rotated = recordings[start...] + recordings[..<start]
        return rotated.prefix(max(0, limit)).compactMap { title, artist, genre in
            guard let seed = WaveCatalog.suggestion(title: title, artist: artist, duration: nil,
                                                    preferredArtist: artist) else { return nil }
            return WaveCandidate(id: seed.id, title: seed.title, artist: seed.artist, genre: genre,
                                 mood: mood, backend: .telegramQuery, canSave: false)
        }
    }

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
        "alternative rock", "indie rock", "indie pop", "dream pop", "shoegaze", "post rock", "post-rock",
        "progressive rock", "psychedelic rock", "post punk", "post-punk", "new wave", "synthpop",
        "deep house", "techno", "ambient techno", "drum and bass", "liquid funk", "trip hop", "trip-hop",
        "boom bap", "alternative hip hop", "cloud rap", "jazz rap", "lo-fi hip hop", "lo fi hip hop",
        "neo soul", "neo-soul", "contemporary r&b", "bebop", "modal jazz", "cool jazz",
        "black metal", "death metal", "doom metal", "progressive metal", "symphonic metal",
        "folk rock", "indie folk", "americana", "bluegrass", "dancehall", "dub", "ska"
    ]

    /// Optional public genre lookup; never send a local preference vector.
    /// No tag from the open catalogue is trusted as a user-supplied query.
    static func discoveryTag(for genresInOrder: [String]) -> String? {
        let tags = genresInOrder.map(normalized)
        return tags.first { subgenres.contains($0) } ?? tags.first { genres.contains($0) }
    }

    static func relatedNames(_ rows: [MusicBrainzArtist], tagged tag: String) -> [String] {
        let expected = WaveTasteFeatureKey.genre(tag)
        guard expected != nil else { return [] }
        return rows.filter { row in
            row.tags.contains { WaveTasteFeatureKey.genre($0) == expected }
        }.map(\.name)
    }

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
